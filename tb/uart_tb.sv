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
    // Shorten the hardware's 100 ms idle threshold for fault injection.
    localparam integer GAP=5000;
    fpga_uart_top #(.RX_IDLE_CLOCKS(GAP)) dut(.*);

    task automatic send_byte(input logic [7:0] value, input bit good_stop);
        rx=0; #1085;
        for (integer j=0;j<8;j++) begin
            rx=value[j]; #1085;
        end
        rx=good_stop; #1085;
        rx=1;
    endtask
    task automatic expect_abort;
        repeat(GAP+10) @(negedge clk);
        if (led!==3'b010 || !tx) $fatal(1,"failed to discard request");
    endtask
    initial begin
        $readmemh("build/mnist/images.hex",samples);
        $readmemh("build/mnist/logits.hex",golden);
        #500; reset_button=0; #500;
        // Abort after a partial word and after a RAM write. The following
        // complete request must overwrite every byte of the discarded frame.
        for (integer t=0;t<2;t++) begin
            if (t==0) begin
                repeat (11) send_byte(8'hff,1);
                if (led!==3'b001) $fatal(1,"not receiving partial frame");
            end else begin
                send_byte(8'haa,1);
                send_byte(8'h42,0);
                repeat (784) send_byte(8'h7f,1);
                if (led!==3'b011) $fatal(1,"did not quarantine damaged frame");
            end
            expect_abort();
            for (integer i=0;i<784;i++) begin
                if (i==400) repeat(GAP/2) @(negedge clk);
                send_byte(samples[98*t+i/8][8*(i%8)+:8],1);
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
        $display("UART PASS frames=2 cycles=18450 aborted=2");
        $finish;
    end
    initial begin repeat (40) #1000000; $fatal(1,"UART timeout"); end
endmodule
`default_nettype wire
