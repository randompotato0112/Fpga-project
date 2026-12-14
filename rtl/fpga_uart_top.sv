`timescale 1ns/1ps
`default_nettype none
// ULX3S 25 MHz. One request = 784 Q7 bytes. Reply = ten Q2 bytes + LE32 clocks.
module fpga_uart_top(
    input wire clk, reset_button, rx,
    output wire tx,
    output wire [2:0] led
);
    localparam integer DIV=(25000000+460800)/921600;
    logic [3:0] startup=4'hf;
    logic [1:0] sync_rx=3, sync_reset=3;
    always_ff @(posedge clk) begin
        sync_rx<={sync_rx[0],rx};
        sync_reset<={sync_reset[0],reset_button};
        startup<={startup[2:0],1'b0};
    end
    wire rst=sync_reset[1] || startup[3];
    logic [4:0] rx_timer, tx_timer;
    logic [3:0] rx_bit, tx_bit, tx_byte;
    logic [7:0] received;
    logic [9:0] outgoing, count;
    logic [63:0] word_in;
    logic [6:0] address;
    logic write_pixel, start, done, bad_stop, waiting;
    wire busy, frame_error, result_valid;
    wire [31:0] cycles;
    wire [79:0] logits;
    wire [7:0] image;
    logic [79:0] saved;
    logic [111:0] reply;
    wire sending=tx_byte<14;
    assign led={done,bad_stop || frame_error,busy || sending || waiting || count!=0};
    assign tx=tx_bit==0 || !sending ? 1'b1 : outgoing[0];

    mnist_engine #(.BATCHES(1),.SINGLE(1)) engine(
        .clk(clk),.rst(rst),.start(start),.write_pixel(write_pixel),
        .pixel_addr({7'b0,address}),.pixels(word_in),.result_valid(result_valid),
        .image(image),.logits(logits),.frame_error(frame_error),.busy(busy),.cycles(cycles)
    );

    always_ff @(posedge clk) begin
        write_pixel<=0;
        start<=write_pixel && address==97;
        if (rst) begin
            rx_bit<=0; count<=0; bad_stop<=0; done<=0;
            tx_byte<=14; tx_bit<=0; start<=0; waiting<=0;
        end else begin
            if (!busy && !waiting && !sending && !start && !write_pixel) begin
                if (rx_bit==0) begin
                    if (!sync_rx[1]) begin
                        rx_bit<=1; rx_timer<=5'(DIV/2);
                    end
                end else if (rx_timer!=0) rx_timer<=rx_timer-1;
                else begin
                    rx_timer<=5'(DIV-1); rx_bit<=rx_bit+1;
                    if (rx_bit==1) begin
                        if (sync_rx[1]) rx_bit<=0;
                    end else if (rx_bit<=9)
                        received<={sync_rx[1],received[7:1]};
                    else begin
                        rx_bit<=0;
                        done<=0;
                        if (!sync_rx[1]) begin
                            bad_stop<=1; count<=0;
                        end else begin
                            word_in<={received,word_in[63:8]};
                            address<=count[9:3];
                            write_pixel<=count[2:0]==7;
                            count<=count==783 ? 0 : count+1;
                        end
                    end
                end
            end
            if (result_valid && image==0) begin
                saved<=logits;
                waiting<=1;
            end
            if (waiting && !busy) begin
                reply<={cycles,saved};
                waiting<=0; tx_byte<=0;
            end else if (sending) begin
                if (tx_bit==0) begin
                    outgoing<={1'b1,reply[7:0],1'b0};
                    reply<={8'b0,reply[111:8]};
                    tx_bit<=1; tx_timer<=5'(DIV-1);
                end else if (tx_timer!=0) tx_timer<=tx_timer-1;
                else begin
                    tx_timer<=5'(DIV-1);
                    outgoing<={1'b1,outgoing[9:1]};
                    if (tx_bit==10) begin
                        tx_bit<=0; tx_byte<=tx_byte+1;
                        if (tx_byte==13) done<=1;
                    end else tx_bit<=tx_bit+1;
                end
            end
        end
    end
endmodule
`default_nettype wire
