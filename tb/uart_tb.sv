`timescale 1ns/1ps
`default_nettype none
module uart_tb;
    logic clk=0,reset_button=1,rx=1;
    wire tx;
    wire [2:0] led;
    logic [63:0] samples[0:10191];
    logic [79:0] golden[0:103];
    logic [111:0] response;
    always #20 clk=~clk;
    fpga_uart_top dut(.*);
    initial begin
        $readmemh("build/mnist/images.hex",samples);
        $readmemh("build/mnist/logits.hex",golden);
        #500; reset_button=0; #500;
        for (integer t=0;t<2;t++) begin
            for (integer i=0;i<784;i++) begin
                rx=0; #1085;
                for (integer j=0;j<8;j++) begin
                    rx=samples[98*t+i/8][8*(i%8)+j]; #1085;
                end
                rx=1; #1085;
            end
            for (integer i=0;i<14;i++) begin
                @(negedge tx); #1628;
                for (integer j=0;j<8;j++) begin
                    response[8*i+j]=tx; #1085;
                end
                if (!tx) $fatal(1,"stop bit");
            end
            #1200;
            if (led!==3'b100 || response!=={32'd18450,golden[t]})
                $fatal(1,"UART result %h expected %h status %b",response,golden[t],led);
        end
        $display("UART PASS frames=2 cycles=18450");
        $finish;
    end
    initial begin repeat (30) #1000000; $fatal(1,"UART timeout"); end
endmodule
`default_nettype wire
