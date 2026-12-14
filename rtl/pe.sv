`timescale 1ns/1ps
`default_nettype none
module pe (
    input wire clk, rst, clear_acc, step,
    input wire signed [7:0] act_in, weight_in,
    output logic signed [7:0] act_out, weight_out,
    output logic signed [31:0] acc
);
    wire signed [15:0] product = act_in * weight_in;
    always_ff @(posedge clk) begin
        if (rst || clear_acc) begin
            acc <= 0;
            act_out <= 0;
            weight_out <= 0;
        end else if (step) begin
            acc <= acc + {{16{product[15]}}, product};
            act_out <= act_in;
            weight_out <= weight_in;
        end
    end
endmodule
`default_nettype wire
