`timescale 1ns/1ps
`default_nettype none
// One Q7 image per invocation. Use the single-row board configuration.
module digit_tb;
    logic clk=0, rst=1, start=0, write_pixel=0;
    logic [13:0] pixel_addr;
    logic [63:0] pixels, sample[0:97];
    wire result_valid, frame_error, busy;
    wire [7:0] image;
    wire [79:0] logits;
    wire [31:0] cycles;
    logic [79:0] captured;
    integer results=0, measured=0;
    string filename;
    mnist_engine #(.BATCHES(1),.SINGLE(1),
        .WEIGHT_FILE("demo/weights.hex"),.BIAS_FILE("demo/bias.hex")) dut(.*);
    always #5 clk=~clk;
    always @(posedge clk) if (result_valid) begin
        if (image!=0) $fatal(1,"unexpected result index");
        captured<=logits;
        results<=results+1;
    end
    initial begin
        if (!$value$plusargs("IMAGE=%s",filename)) $fatal(1,"missing input");
        $readmemh(filename,sample);
        @(negedge clk); rst=0; write_pixel=1;
        for (integer i=0;i<98;i++) begin
            pixel_addr=i[13:0]; pixels=sample[i]; @(negedge clk);
        end
        write_pixel=0; start=1; @(negedge clk); start=0;
        while (busy) begin
            @(negedge clk); measured++;
            if (measured>18450) $fatal(1,"timeout");
        end
        if (results!=1 || frame_error || measured!=cycles || cycles!=18450)
            $fatal(1,"bad inference");
        $display("RESULT %020h %0d",captured,cycles);
        $finish;
    end
endmodule
`default_nettype wire
