`timescale 1ns/1ps
`default_nettype none
module accelerator_top #(
    parameter integer N = 4,
    parameter integer STREAM_WIDTH = N==8 ? 64 : 8,
    parameter bit RAW = 0,
    parameter bit OVERLAP = 0,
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
    localparam integer CW = 32*N+6;
    logic [8*N*N-1:0] acts, weights;
    logic [CW-1:0] config_in;
    logic [IW-1:0] in_idx, out_idx;
    logic [TW-1:0] tick;
    logic resident, loading_acts, loaded, computing, finished, draining;

    // One bank fills, one feeds the array, and the output bank absorbs stalls.
    // The serialized configuration bypasses both sets of extra registers.
    wire first = !loading_acts && in_idx==0;
    wire end_input = loading_acts && in_idx==IW'(B-1);
    assign s_axis_tready = !rst && !loaded && (OVERLAP || (!computing && !draining));
    wire accept = s_axis_tvalid && s_axis_tready;
    assign m_axis_tvalid = !rst && draining;
    assign m_axis_tlast = m_axis_tvalid && out_idx==IW'(B-1);
    wire consume = m_axis_tvalid && m_axis_tready;
    wire end_output = consume && m_axis_tlast;

    wire end_compute = computing && tick==TW'(3*N-3);
    wire publish = OVERLAP ? finished && (!draining || end_output) : end_compute;
    wire launch = OVERLAP ? loaded && !computing && (!finished || publish)
                          : accept && end_input;
    wire [8*N*N-1:0] grid_acts, grid_weights;
    wire [32*N*N-1:0] sums, grid_sums;
    wire [32*N-1:0] bias;
    wire [4:0] shift_amt;
    wire relu;
    if (OVERLAP) begin : banks
        logic [8*N*N-1:0] active_acts, active_weights;
        logic [CW-1:0] active_config, output_config;
        logic [32*N*N-1:0] output_sums;
        always_ff @(posedge clk) begin
            if (launch) begin
                active_acts <= acts;
                active_weights <= weights;
                active_config <= config_in;
            end
            if (publish) begin
                output_sums <= grid_sums;
                output_config <= active_config;
            end
        end
        assign grid_acts = active_acts;
        assign grid_weights = active_weights;
        assign sums = output_sums;
        assign {bias,shift_amt,relu} = output_config;
    end else begin : direct
        assign grid_acts = acts;
        assign grid_weights = weights;
        assign sums = grid_sums;
        assign {bias,shift_amt,relu} = config_in;
    end

    systolic_array #(.N(N)) grid (
        .clk(clk), .rst(rst), .clear_acc(launch), .step(computing),
        .tick(tick), .acts(grid_acts), .weights(grid_weights), .sums(grid_sums)
    );
    assign m_axis_tkeep = '1;
    assign m_axis_tstrb = '1;
    wire [STREAM_WIDTH-1:0] payload;
    for (genvar lane=0; lane<L; lane++) begin : lanes
        assign payload[8*lane +: 8] = s_axis_tkeep[lane] && s_axis_tstrb[lane]
            ? s_axis_tdata[8*lane +: 8] : 8'b0;
        if (RAW) begin : partial
            assign m_axis_tdata[32*lane +: 32] = sums[32*(L*32'(out_idx)+lane) +: 32];
        end else begin : quantized
            requantize post (
                .acc(sums[32*(L*32'(out_idx)+lane) +: 32]),
                .bias(bias[32*((L*32'(out_idx)+lane)%N) +: 32]),
                .shift_amt(shift_amt), .relu(relu), .result(m_axis_tdata[8*lane +: 8])
            );
        end
    end

    // Never advance a byte position without a handshake. A reuse request
    // samples only on beat zero, so later control changes cannot split a frame.
    always_ff @(posedge clk) begin
        if (rst) begin
            resident <= 0;
            loading_acts <= 0;
            loaded <= 0;
            frame_error <= 0;
            in_idx <= 0;
        end else begin
            if (launch) loaded <= 0;
            if (accept) begin
                if (s_axis_tlast != end_input) frame_error <= 1;
                if (first) config_in <= {cfg_bias,cfg_shift,cfg_relu};
                if (first && reuse_weights && !resident) begin
                    weights <= '0;
                    frame_error <= 1;
                end
                if (loading_acts || (first && reuse_weights)) begin
                    acts[STREAM_WIDTH*32'(in_idx) +: STREAM_WIDTH] <= payload;
                    loading_acts <= !end_input;
                    if (end_input) loaded <= OVERLAP;
                end else begin
                    weights[STREAM_WIDTH*32'(in_idx) +: STREAM_WIDTH] <= payload;
                    if (in_idx==IW'(B-1)) begin
                        resident <= 1;
                        loading_acts <= 1;
                    end
                end
                in_idx <= in_idx==IW'(B-1) ? 0 : in_idx+1'b1;
            end
        end
    end

    // The old tile can retire, the completed tile publish and the new tile
    // launch on one edge. No partial sum changes while its bank is blocked.
    always_ff @(posedge clk) begin
        if (rst) begin
            tick <= 0;
            computing <= 0;
            finished <= 0;
            draining <= 0;
            out_idx <= 0;
        end else begin
            if (launch) begin
                tick <= 0;
                computing <= 1;
            end else if (end_compute) begin
                computing <= 0;
                finished <= OVERLAP;
            end else if (computing) tick <= tick+1'b1;
            if (publish) begin
                finished <= 0;
                draining <= 1;
                out_idx <= 0;
            end else if (consume) begin
                if (end_output) draining <= 0;
                else out_idx <= out_idx+1'b1;
            end
        end
    end
endmodule
`default_nettype wire
