`timescale 1ns/1ps
`default_nettype none
module tb_accelerator #(parameter integer N=4);
    localparam integer T=64, M=N*N, IDEAL=3*M+3*N-2;
    logic clk, rst;
    logic [7:0] s_axis_tdata;
    logic s_axis_tvalid, s_axis_tlast, m_axis_tready;
    wire m_axis_tkeep, m_axis_tstrb;
    wire s_axis_tready, m_axis_tvalid, m_axis_tlast, frame_error;
    wire [7:0] m_axis_tdata;
    logic [32*N-1:0] cfg_bias;
    logic [4:0] cfg_shift;
    logic cfg_relu;
    logic [7:0] w[0:T*M-1], a[0:T*M-1], expected[0:T*M-1];
    logic [31:0] biases[0:T*N-1];
    logic [7:0] settings[0:T-1];
    integer sent, got, cycles, stalls, bubbles, held, tile, beat, seed;
    logic accepted;
    string dir, tracefile;
    accelerator_top #(.STREAM_WIDTH(8), .N(N)) dut (
        .reuse_weights(1'b0), .s_axis_tkeep(1'b1), .s_axis_tstrb(1'b1),
        .*);
    sva_bind #(.N(N)) monitor(.*);
    initial clk = 0;
    always #5 clk = ~clk;
    initial begin
        if (!$value$plusargs("DIR=%s",dir)) dir="vectors/4";
        if (!$value$plusargs("VCD=%s",tracefile)) tracefile="build/trace.vcd";
        if (!$value$plusargs("SEED=%d",seed)) seed=417;
        $display("seed=%0d",seed);
        seed = $urandom(seed);
        $readmemh({dir,"/weights.hex"},w);
        $readmemh({dir,"/inputs.hex"},a);
        $readmemh({dir,"/bias.hex"},biases);
        $readmemh({dir,"/config.hex"},settings);
        $readmemh({dir,"/golden_expected.hex"},expected);
        $dumpfile(tracefile);
        $dumpvars(0,tb_accelerator);
        rst=1; s_axis_tvalid=0; s_axis_tdata=0; s_axis_tlast=0;
        m_axis_tready=0; cfg_shift=0; cfg_relu=0; cfg_bias=0;
        sent=0; got=0; cycles=0; stalls=0; bubbles=0; held=0; accepted=0;
        repeat (4) @(posedge clk);
        while (got < T*M) begin
            @(negedge clk);
            rst=0;
            if (!s_axis_tvalid || accepted) begin
                tile=sent/(2*M);
                beat=sent%(2*M);
                s_axis_tvalid=(tile<T) && (tile==0 || $urandom_range(3,0)!=0);
                if (s_axis_tvalid) begin
                    s_axis_tdata=(beat<M) ? w[tile*M+beat] : a[tile*M+beat-M];
                    s_axis_tlast=(beat==2*M-1);
                    cfg_shift=settings[tile][4:0];
                    cfg_relu=settings[tile][5];
                    for (integer j=0;j<N;j=j+1) cfg_bias[32*j +: 32]=biases[tile*N+j];
                end
            end
            // First tile measures minimum latency. Force a long final-beat stall on tile 2.
            if (got == 2*M-1 && held < 12) begin
                m_axis_tready=0;
                held=held+1;
            end else m_axis_tready=(got<M || $urandom_range(1,0)!=0);
            @(posedge clk);
            cycles=cycles+1;
            if (cycles>T*IDEAL*20) $fatal(1,"watchdog, got %0d",got);
            if (frame_error !== 0) $fatal(1,"frame_error");
            accepted=s_axis_tvalid && s_axis_tready;
            if (accepted) sent=sent+1;
            if (!s_axis_tvalid && s_axis_tready) bubbles=bubbles+1;
            if (m_axis_tvalid && !m_axis_tready) stalls=stalls+1;
            if (m_axis_tvalid && m_axis_tready) begin
                if (!m_axis_tkeep || !m_axis_tstrb) $fatal(1,"mask");
                if (sent < 2*M*(got/M+1)) $fatal(1,"premature output");
                if (m_axis_tdata !== expected[got])
                    $fatal(1,"FAIL byte=%0d got=%h expected=%h",got,m_axis_tdata,expected[got]);
                got=got+1;
                if (got==M && cycles!=IDEAL) $fatal(1,"latency=%0d expected=%0d",cycles,IDEAL);
            end
        end
        @(negedge clk);
        s_axis_tvalid=0; m_axis_tready=1;
        repeat(4) begin
            @(posedge clk);
            if (m_axis_tvalid || !s_axis_tready) $fatal(1,"bad return to idle");
        end
        if (sent!=2*T*M || stalls<12 || bubbles==0) $fatal(1,"insufficient coverage");
        $display("PASS N=%0d bytes=%0d cycles=%0d ideal=%0d stalls=%0d bubbles=%0d",
                 N,got,cycles,IDEAL,stalls,bubbles);
        $finish;
    end
endmodule
`default_nettype wire
