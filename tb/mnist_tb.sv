`timescale 1ns/1ps
`default_nettype none
module mnist_tb;
    logic clk=0,rst=1,start=0,write_pixel=0;
    logic [13:0] pixel_addr;
    logic [63:0] samples[0:10191],pixels;
    wire result_valid,frame_error,busy;
    wire [7:0] image;
    wire [79:0] logits;
    wire [31:0] cycles;
    integer fd, count=0;
    mnist_engine dut(.*);
    always #5 clk=~clk;
    always @(posedge clk) if (result_valid) begin
        if (image!==count[7:0]) $fatal(1,"image order");
        $fdisplay(fd,"%020h",logits);
        count<=count+1;
    end
    initial begin
        $readmemh("build/mnist/images.hex",samples);
        fd=$fopen("build/mnist/logits.hex","w");
        @(negedge clk); rst=0; write_pixel=1;
        for (integer i=0;i<10192;i++) begin
            pixel_addr=i[13:0]; pixels=samples[i]; @(negedge clk);
        end
        write_pixel=0; start=1; @(negedge clk); start=0;
        while (busy) @(negedge clk);
        if (frame_error || cycles!=800*(46+12*38) || count!=104) $fatal(1,"schedule");
        $display("MNIST cycles=%0d PE_utilization=%0.3f%%",cycles,100.0*10400*8/cycles);
        $fclose(fd);
        $finish;
    end
    initial #6000000 $fatal(1,"watchdog");
endmodule
`default_nettype wire
