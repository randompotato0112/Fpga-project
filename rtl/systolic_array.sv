`timescale 1ns/1ps
`default_nettype none
module systolic_array #(
    parameter integer N = 4,
    localparam integer TW = $clog2(3*N)
) (
    input wire clk, rst, clear_acc, step,
    input wire [TW-1:0] tick,
    input wire [8*N*N-1:0] acts, weights,
    output wire [32*N*N-1:0] sums
);
    // At tick t, lane i injects inner index t-i. Zero-pad both tails.
    wire signed [7:0] east [0:N-1][0:N];
    wire signed [7:0] south [0:N][0:N-1];
    for (genvar i=0; i<N; i=i+1) begin : lane
        wire [TW-1:0] k = tick - TW'(i);
        wire valid_k = k < TW'(N);
        assign east[i][0] = valid_k ? acts[8*(i*N+32'(k)) +: 8] : 8'b0;
        assign south[0][i] = valid_k ? weights[8*(32'(k)*N+i) +: 8] : 8'b0;
        for (genvar j=0; j<N; j=j+1) begin : col
            pe u_pe (
                .clk(clk), .rst(rst), .clear_acc(clear_acc), .step(step),
                .act_in(east[i][j]), .weight_in(south[i][j]),
                .act_out(east[i][j+1]), .weight_out(south[i+1][j]),
                .acc(sums[32*(i*N+j) +: 32])
            );
        end
    end
endmodule
`default_nettype wire
