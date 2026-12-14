`timescale 1ns/1ps
`default_nettype none
module accelerator_top #(
    parameter integer N = 4,
    localparam integer IW = $clog2(N*N),
    localparam integer TW = $clog2(3*N)
) (
    input wire clk, rst,
    input wire [7:0] s_axis_tdata,
    input wire s_axis_tvalid, s_axis_tlast,
    output wire s_axis_tready,
    output wire [7:0] m_axis_tdata,
    output wire m_axis_tvalid, m_axis_tlast,
    input wire m_axis_tready,
    input wire [32*N-1:0] cfg_bias,
    input wire [4:0] cfg_shift,
    input wire cfg_relu,
    output logic frame_error
);
    typedef enum logic [2:0] {IDLE, LOAD_WEIGHTS, LOAD_ACTS,
                              STREAM_COMPUTE, DRAIN_OUTPUT} state_t;
    state_t state;
    logic [8*N*N-1:0] acts, weights;
    logic [32*N-1:0] bias;
    logic [4:0] shift_amt;
    logic relu;
    logic [IW-1:0] idx;
    logic [TW-1:0] tick;
    wire [32*N*N-1:0] sums;
    wire last_idx = idx == IW'(N*N-1);
    assign s_axis_tready = !rst && (state == IDLE || state == LOAD_WEIGHTS || state == LOAD_ACTS);
    wire accept = s_axis_tvalid && s_axis_tready;
    assign m_axis_tvalid = !rst && state == DRAIN_OUTPUT;
    assign m_axis_tlast = m_axis_tvalid && last_idx;

    systolic_array #(.N(N)) grid (
        .clk(clk), .rst(rst), .clear_acc(state == IDLE && accept),
        .step(state == STREAM_COMPUTE), .tick(tick),
        .acts(acts), .weights(weights), .sums(sums)
    );
    requantize post (
        .acc(sums[32*32'(idx) +: 32]),
        .bias(bias[32*(32'(idx)%N) +: 32]),
        .shift_amt(shift_amt), .relu(relu), .result(m_axis_tdata)
    );

    // Buffers are fully overwritten before use. Framing errors stick until reset.
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            idx <= 0;
            tick <= 0;
            frame_error <= 0;
        end else begin
            if (accept && (s_axis_tlast != (state == LOAD_ACTS && last_idx)))
                frame_error <= 1;
            case (state)
                IDLE: if (accept) begin
                    weights[7:0] <= s_axis_tdata;
                    bias <= cfg_bias;
                    shift_amt <= cfg_shift;
                    relu <= cfg_relu;
                    idx <= 1;
                    state <= LOAD_WEIGHTS;
                end
                LOAD_WEIGHTS: if (accept) begin
                    weights[8*32'(idx) +: 8] <= s_axis_tdata;
                    idx <= last_idx ? 0 : idx + 1'b1;
                    if (last_idx) state <= LOAD_ACTS;
                end
                LOAD_ACTS: if (accept) begin
                    acts[8*32'(idx) +: 8] <= s_axis_tdata;
                    idx <= last_idx ? 0 : idx + 1'b1;
                    if (last_idx) begin
                        tick <= 0;
                        state <= STREAM_COMPUTE;
                    end
                end
                STREAM_COMPUTE: begin
                    if (tick == TW'(3*N-3)) state <= DRAIN_OUTPUT;
                    else tick <= tick + 1'b1;
                end
                DRAIN_OUTPUT: if (m_axis_tvalid && m_axis_tready) begin
                    idx <= last_idx ? 0 : idx + 1'b1;
                    if (last_idx) state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
