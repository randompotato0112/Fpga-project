`timescale 1ns/1ps
`default_nettype none
module requantize (
    input wire signed [31:0] acc, bias,
    input wire [4:0] shift_amt,
    input wire relu,
    output wire signed [7:0] result
);
    wire signed [31:0] biased = acc + bias;
    wire signed [31:0] scaled = biased >>> shift_amt;
    assign result = (relu && scaled < 0) ? 8'h00 :
                    (scaled > 127) ? 8'h7f :
                    (scaled < -128) ? 8'h80 : scaled[7:0];
endmodule
`default_nettype wire
