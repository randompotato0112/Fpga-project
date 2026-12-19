`timescale 1ns/1ps
`default_nettype none
module mnist_tb #(parameter integer GROUPS=1, BATCHES=13);
    localparam ROWS=8*BATCHES, WORDS=ROWS*98;
    // Each layer fills one 48-clock tile and then retires a tile every 23 clocks.
    localparam EXPECTED=2*(48-23)+800*BATCHES*23;
    logic clk=0, rst=1, start=0, write_pixel=0;
    logic [13:0] pixel_addr;
    logic [63:0] samples[0:GROUPS*WORDS-1], pixels;
    wire result_valid, frame_error, busy;
    wire [7:0] image;
    wire [79:0] logits;
    wire [31:0] cycles;
    integer fd, count=0, total=0, measured;
    mnist_engine #(.BATCHES(BATCHES)) dut(.*);
    always #5 clk=~clk;
    always @(posedge clk) if (result_valid) begin
        if (image!==8'(count%ROWS)) $fatal(1,"image order");
        $fdisplay(fd,"%020h",logits);
        count<=count+1;
    end
    initial begin
        if (GROUPS==1) begin
            $readmemh("build/mnist/images.hex",samples);
            fd=$fopen("build/mnist/logits.hex","w");
        end else begin
            $readmemh("build/mnist/full-images.hex",samples);
            fd=$fopen("build/mnist/full-logits.hex","w");
        end
        if (fd==0) $fatal(1,"logit file");
        @(negedge clk); rst=0;
        for (integer g=0;g<GROUPS;g++) begin
            write_pixel=1;
            for (integer i=0;i<WORDS;i++) begin
                pixel_addr=i[13:0]; pixels=samples[g*WORDS+i]; @(negedge clk);
            end
            write_pixel=0; start=1; @(negedge clk); start=0;
            measured=0;
            while (busy) begin
                @(negedge clk);
                measured++;
                if (measured>EXPECTED) $fatal(1,"timeout group %0d",g);
            end
            if (frame_error || cycles!=EXPECTED || measured!=EXPECTED || count!=(g+1)*ROWS)
                $fatal(1,"group %0d cycles %0d measured %0d count %0d",g,cycles,measured,count);
            total+=measured;
        end
        $display("MNIST groups=%0d cycles=%0d PE_utilization=%0.3f%%",
                 GROUPS,total,100.0*GROUPS*BATCHES*800*8/total);
        $fclose(fd);
        $finish;
    end
endmodule
`default_nettype wire
