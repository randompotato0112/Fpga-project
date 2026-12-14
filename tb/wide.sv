`timescale 1ns/1ps
`default_nettype none
module wide #(parameter N=8, W=64);
    localparam L=W/8, B=N*N/L;
    logic clk=0, rst=1, reuse, v=0, last, ready=0;
    logic [W-1:0] din;
    logic [L-1:0] keep, strb;
    wire [W-1:0] dout;
    wire [L-1:0] ok, os;
    wire r, ov, ol, err;
    integer weights[0:N*N-1], acts[0:N*N-1];
    integer cycles, sum, idx, val, seed;
    logic [W-1:0] held;
    always #5 clk=~clk;
    accelerator_top #(.N(N), .STREAM_WIDTH(W)) dut (
        .clk(clk), .rst(rst), .reuse_weights(reuse),
        .s_axis_tdata(din), .s_axis_tkeep(keep), .s_axis_tstrb(strb),
        .s_axis_tvalid(v), .s_axis_tready(r), .s_axis_tlast(last),
        .m_axis_tdata(dout), .m_axis_tkeep(ok), .m_axis_tstrb(os),
        .m_axis_tvalid(ov), .m_axis_tready(ready), .m_axis_tlast(ol),
        .cfg_bias({N{32'd0}}), .cfg_shift(5'd0), .cfg_relu(1'b0), .frame_error(err)
    );
    initial begin
        seed=417; seed=$urandom(seed);
        @(negedge clk); rst=0;
        for (integer t=0;t<32;t++) begin
            cycles=0;
            for (integer k=t%2*B;k<2*B;k++) begin
                v=0;
                while (t>1 && $urandom_range(3)==0) begin
                    @(negedge clk); cycles++;
                end
                reuse=cycles==0 || k==t%2*B ? t[0] : !t[0];
                v=1; last=k==2*B-1;
                keep=t<2 ? '1 : L'($urandom);
                strb=t<2 ? '1 : L'($urandom);
                for (integer j=0;j<L;j++) begin
                    val=integer'($urandom_range(6))-3;
                    din[8*j+:8]=val[7:0];
                    if (!keep[j] || !strb[j]) val=0;
                    if (k<B) weights[k*L+j]=val;
                    else acts[(k-B)*L+j]=val;
                end
                @(posedge clk); if (r!==1) $fatal(1,"load");
                @(negedge clk); cycles++;
            end
            v=0;
            repeat(3*N-2) begin
                if (r!==0 || ov!==0) $fatal(1,"compute");
                @(negedge clk); cycles++;
            end
            for (integer k=0;k<B;k++) begin
                held=dout;
                do begin
                    ready=t<2 || $urandom_range(1)!=0;
                    if (ov!==1 || ol!==(k==B-1) || dout!==held || err!==0 ||
                        ok!=='1 || os!=='1 || r!==0) $fatal(1,"drain");
                    for (integer j=0;j<L;j++) begin
                        idx=k*L+j; sum=0;
                        for (integer h=0;h<N;h++)
                            sum+=acts[(idx/N)*N+h]*weights[h*N+idx%N];
                        if (dout[8*j+:8]!==sum[7:0]) $fatal(1,"lane mismatch");
                    end
                    @(negedge clk); cycles++;
                end while (!ready);
            end
            if (t<2 && cycles!=(3-t)*B+3*N-2) $fatal(1,"latency");
        end
        rst=1; @(negedge clk); rst=0; reuse=1; v=1; last=0;
        @(negedge clk); if (err!==1) $fatal(1,"cold reuse");
        $display("PASS wide N=%0d W=%0d full=%0d reuse=%0d",N,W,3*B+3*N-2,2*B+3*N-2);
        $finish;
    end
    initial #1000000 $fatal(1,"timeout");
endmodule
`default_nettype wire
