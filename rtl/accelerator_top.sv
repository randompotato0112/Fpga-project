`timescale 1ns/1ps
`default_nettype none
module accelerator_top #(
    parameter integer N = 4,
    parameter integer STREAM_WIDTH = N==8 ? 64 : 8,
    parameter bit RAW = 0,
    localparam integer L = STREAM_WIDTH/8,
    localparam integer B = N*N/L,
    localparam integer IW = $clog2(B),
    localparam integer TW = $clog2(3*N)
) (
    input wire clk, rst,
    input wire [STREAM_WIDTH-1:0] s_axis_tdata,
    input wire [L-1:0] s_axis_tkeep, s_axis_tstrb,
    input wire reuse_weights,
    input wire s_axis_tvalid, s_axis_tlast,
    output wire s_axis_tready,
    output wire [(RAW ? 4 : 1)*STREAM_WIDTH-1:0] m_axis_tdata,
    output wire [L-1:0] m_axis_tkeep, m_axis_tstrb,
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
    wire last_idx = idx == IW'(B-1);
    assign s_axis_tready = !rst && (state == IDLE || state == LOAD_WEIGHTS || state == LOAD_ACTS);
    wire accept = s_axis_tvalid && s_axis_tready;
    assign m_axis_tvalid = !rst && state == DRAIN_OUTPUT;
    assign m_axis_tlast = m_axis_tvalid && last_idx;

    systolic_array #(.N(N)) grid (
        .clk(clk), .rst(rst), .clear_acc(state == IDLE && accept),
        .step(state == STREAM_COMPUTE), .tick(tick),
        .acts(acts), .weights(weights), .sums(sums)
    );
    logic resident;
    assign m_axis_tkeep = '1;
    assign m_axis_tstrb = '1;
    wire [STREAM_WIDTH-1:0] payload;
    for (genvar lane=0; lane<L; lane++) begin : lanes
        assign payload[8*lane +: 8] = s_axis_tkeep[lane] && s_axis_tstrb[lane]
            ? s_axis_tdata[8*lane +: 8] : 8'b0;
        if (RAW) begin : partial
            assign m_axis_tdata[32*lane +: 32] = sums[32*(L*32'(idx)+lane) +: 32];
        end else begin : quantized
            requantize post (
                .acc(sums[32*(L*32'(idx)+lane) +: 32]),
                .bias(bias[32*((L*32'(idx)+lane)%N) +: 32]),
                .shift_amt(shift_amt), .relu(relu), .result(m_axis_tdata[8*lane +: 8])
            );
        end
    end

    // Buffers are fully overwritten before use. Framing errors stick until reset.
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            idx <= 0;
            tick <= 0;
            frame_error <= 0;
            resident <= 0;
        end else begin
            if (accept && ((s_axis_tlast != (state == LOAD_ACTS && last_idx)) ||
                           (state == IDLE && reuse_weights && !resident)))
                frame_error <= 1;
            case (state)
                IDLE: if (accept) begin
                    // A cold reuse request consumes an activation frame and flags the error.
                    if (reuse_weights) begin
                        if (!resident) weights <= '0;
                        acts[STREAM_WIDTH-1:0] <= payload;
                        state <= LOAD_ACTS;
                    end else begin
                        weights[STREAM_WIDTH-1:0] <= payload;
                        state <= LOAD_WEIGHTS;
                    end
                    bias <= cfg_bias;
                    shift_amt <= cfg_shift;
                    relu <= cfg_relu;
                    idx <= 1;
                end
                LOAD_WEIGHTS: if (accept) begin
                    weights[STREAM_WIDTH*32'(idx) +: STREAM_WIDTH] <= payload;
                    idx <= last_idx ? 0 : idx + 1'b1;
                    if (last_idx) begin
                        resident <= 1;
                        state <= LOAD_ACTS;
                    end
                end
                LOAD_ACTS: if (accept) begin
                    acts[STREAM_WIDTH*32'(idx) +: STREAM_WIDTH] <= payload;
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
