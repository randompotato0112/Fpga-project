`timescale 1ns/1ps
`default_nettype none
// Independent source, sink and scalar scoreboard. Exercise simultaneous
// handoffs with full and reused frames, then fill every bank behind a stall.
module pipeline #(parameter integer N=8, W=64, parameter bit RAW=0);
    localparam L=W/8, M=N*N, B=M/L, T=48, D=RAW ? 32 : 8;
    localparam FULL_II=2*B+1>3*N-1 ? 2*B+1 : 3*N-1;
    localparam REUSE_II=B+1>3*N-1 ? B+1 : 3*N-1;
    logic clk=0, rst=1, valid=0, ready=0, last, reuse, relu;
    logic [W-1:0] din;
    logic [L-1:0] keep, strb;
    logic [32*N-1:0] bias;
    logic [4:0] shift;
    wire r, ov, ol, err;
    wire [D*L-1:0] dout;
    wire [L-1:0] ok, os;
    integer a[0:M-1], w[0:M-1], expected[0:T*M-1];
    integer cycles, sent, received, beat, slot, seed, stalls, full_wait, first_latency;
    logic [D*L:0] held;
    logic stalled, accepted;
    always #5 clk=~clk;
    accelerator_top #(.N(N),.STREAM_WIDTH(W),.OVERLAP(1),.RAW(RAW)) dut (
        .clk(clk),.rst(rst),.s_axis_tvalid(valid),.s_axis_tready(r),
        .s_axis_tdata(din),.s_axis_tlast(last),.s_axis_tkeep(keep),.s_axis_tstrb(strb),
        .reuse_weights(reuse),.cfg_bias(bias),.cfg_shift(shift),.cfg_relu(relu),
        .m_axis_tvalid(ov),.m_axis_tready(ready),.m_axis_tdata(dout),
        .m_axis_tlast(ol),.m_axis_tkeep(ok),.m_axis_tstrb(os),.frame_error(err)
    );

    function automatic bit reuse_tile(input integer t);
        return t>=6 && (t<12 || t%4!=0);
    endfunction
    function automatic integer offset(input integer t, col);
        return (31*t+17*col)%199-99;
    endfunction
    task automatic drive;
        integer val, idx;
        reuse=beat==0 ? reuse_tile(sent) : !reuse_tile(sent);
        shift=5'(beat==0 ? sent%7 : 23);
        relu=beat==0 ? sent[0] : !sent[0];
        for (integer j=0;j<N;j++)
            bias[32*j+:32]=beat==0 ? offset(sent,j) : 32'h7fffffff;
        slot=beat+(reuse_tile(sent) ? B : 0);
        last=slot==2*B-1;
        keep=L'($urandom); strb=L'($urandom);
        if (sent<12) begin keep='1; strb='1; end
        for (integer j=0;j<L;j++) begin
            idx=(slot%B)*L+j;
            val=integer'($urandom_range(30))-15;
            din[8*j+:8]=val[7:0];
            if (!keep[j] || !strb[j]) val=0;
            if (slot<B) w[idx]=val;
            else a[idx]=val;
        end
    endtask
    task automatic score;
        integer v;
        for (integer i=0;i<M;i++) begin
            v=0;
            for (integer k=0;k<N;k++) v+=a[i/N*N+k]*w[k*N+i%N];
            if (!RAW) begin
                v=(v+offset(sent,i%N)) >>> (sent%7);
                if (v>127) v=127;
                if (v< -128) v=-128;
                if (sent[0] && v<0) v=0;
            end
            expected[sent*M+i]=v;
        end
    endtask
    task automatic initialize;
        rst=1; valid=0; ready=0;
        repeat(2) @(negedge clk);
        if (ov!==0 || r!==0 || err!==0) $fatal(1,"reset");
        rst=0; cycles=0; sent=0; received=0; beat=0; stalled=0; stalls=0; full_wait=0;
    endtask
    task automatic cycle(input bit stop_sink);
        if (!valid && sent<T && (sent<12 || $urandom_range(3)!=0)) begin
            valid=1;
            drive();
        end
        ready=!stop_sink && (received<12*B || $urandom_range(2)!=0);
        @(posedge clk);
        cycles++;
        if (err!==0) $fatal(1,"unexpected framing error");
        if (stalled && (ov!==1 || held!=={ol,dout})) $fatal(1,"stalled output changed");
        stalled=ov && !ready;
        held={ol,dout};
        if (stalled) stalls++;
        if (valid && !r && stalled) full_wait++;
        if (ov) begin
            if (received>=sent*B || ol!==(received%B==B-1) || ok!=='1 || os!=='1)
                $fatal(1,"out-of-order output or incorrect masks");
            for (integer j=0;j<L;j++)
                if (dout[D*j+:D]!==expected[received*L+j][D-1:0])
                    $fatal(1,"beat %d lane %d expected %d got %d",
                        received,j,expected[received*L+j],$signed(dout[D*j+:D]));
            if (ready) begin
                received++;
                if (received==B) begin
                    first_latency=cycles;
                    if (cycles!=3*B+3*N) $fatal(1,"latency %d",cycles);
                end
                if (received%B==0 && received<=6*B &&
                    cycles!=first_latency+(received/B-1)*FULL_II) $fatal(1,"full II");
                if (received%B==0 && received>6*B && received<=12*B &&
                    cycles!=first_latency+5*FULL_II+(received/B-6)*REUSE_II) $fatal(1,"reuse II");
            end
        end
        accepted=valid && r;
        if (accepted) begin
            if (last) begin score(); beat=0; sent++; end
            else beat++;
        end
        @(negedge clk);
        if (accepted) valid=0;
    endtask
    initial begin
        seed=417; seed=$urandom(seed);
        initialize();
        repeat(10*M+100) cycle(1);
        if (sent!=3 || full_wait==0) $fatal(1,"pipeline did not fill");
        initialize();
        while (received<T*B) cycle(received==12*B+1 && stalls<4*M+40);
        if (sent!=T || full_wait==0 || err!==0) $fatal(1,"insufficient coverage");
        repeat(8) cycle(0);
        if (ov || !r) $fatal(1,"did not drain");
        $display("PASS pipeline N=%0d W=%0d RAW=%0d first=%0d full_ii=%0d reuse_ii=%0d tiles=%0d",
                 N,W,RAW,first_latency,FULL_II,REUSE_II,T);
        $finish;
    end
    initial #2000000 $fatal(1,"pipeline timeout");
endmodule
`default_nettype wire
