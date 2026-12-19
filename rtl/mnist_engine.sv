`timescale 1ns/1ps
`default_nettype none
// Rows are images. SINGLE stores only row zero for the serial demo.
module mnist_engine #(
    parameter integer BATCHES=13, parameter bit SINGLE=0,
    parameter WEIGHT_FILE="build/mnist/weights.hex",
    parameter BIAS_FILE="build/mnist/bias.hex"
) (
    input wire clk, rst, start, write_pixel,
    input wire [13:0] pixel_addr,
    input wire [63:0] pixels,
    output wire result_valid,
    output wire [7:0] image,
    output wire [79:0] logits,
    output wire frame_error,
    output logic busy,
    output logic [31:0] cycles
);
    localparam ROWS=SINGLE ? 1 : BATCHES*8;
    localparam SW=SINGLE ? 1 : $clog2(ROWS), AW=$clog2(ROWS*98);
    logic [63:0] weights[0:6399], inputs_mem[0:ROWS*98-1], hidden[0:ROWS*8-1];
    logic [255:0] biases[0:9], partial[0:ROWS-1];
    logic [63:0] low[0:ROWS-1], weight;
    initial begin
        $readmemh(WEIGHT_FILE,weights);
        $readmemh(BIAS_FILE,biases);
    end
    // Feed each layer independently. The receiver walks the same tile order
    // on output handshakes, so in-flight tiles need no explicit tags.
    typedef enum logic [1:0] {IDLE, WEIGHT, ACT, BARRIER} phase_t;
    phase_t phase;
    logic [12:0] address;
    logic [3:0] block, batch_idx, send_block, send_batch;
    logic [6:0] inner, send_inner;
    logic [2:0] row, send_row;
    wire final_layer=block>=8;
    wire final_k=inner==(final_layer ? 7 : 97);
    wire [6:0] slot=SINGLE ? 0 : {batch_idx,row};
    wire [6:0] source_slot=SINGLE ? 0 : {send_batch,send_row};
    wire [63:0] activation=SINGLE && send_row!=0 ? 64'b0 :
        (send_block>=8 ? hidden[source_slot*8+send_inner] :
                         inputs_mem[source_slot*98+send_inner]);
    wire r, ov, last;
    wire [7:0] keep, strb;
    wire [255:0] sums, total;
    wire [63:0] output_bytes;
    accelerator_top #(.N(8),.RAW(1),.OVERLAP(1)) core (
        .clk(clk),.rst(rst),.reuse_weights(send_batch!=0),
        .s_axis_tdata(phase==WEIGHT ? weight : activation),
        .s_axis_tkeep(8'hff),.s_axis_tstrb(8'hff),
        .s_axis_tvalid(phase==WEIGHT || phase==ACT),.s_axis_tready(r),
        .s_axis_tlast(phase==ACT && send_row==7),
        .m_axis_tdata(sums),.m_axis_tvalid(ov),.m_axis_tready(1'b1),
        .m_axis_tkeep(keep),.m_axis_tstrb(strb),.m_axis_tlast(last),
        .cfg_bias(256'b0),.cfg_shift(5'b0),.cfg_relu(1'b0),.frame_error(frame_error)
    );
    for (genvar j=0;j<8;j++) begin : lanes
        assign total[32*j+:32]=sums[32*j+:32]+(inner==0 ? 32'b0 : partial[SW'(slot)][32*j+:32]);
        requantize post(.acc(total[32*j+:32]),.bias(biases[block][32*j+:32]),
            .shift_amt(final_layer ? 5'd9 : 5'd10),.relu(!final_layer),
            .result(output_bytes[8*j+:8]));
    end
    assign image={1'b0,slot};
    assign logits={output_bytes[15:0],low[SW'(slot)]};
    assign result_valid=ov && block==9 && final_k && (!SINGLE || row==0);
    // Prefetch the next weight word only on a transfer. Keep it stable if
    // all banks are occupied. A layer barrier protects the hidden RAM from
    // reads before the final batch of the first layer has retired.
    wire advance_weight=phase==WEIGHT && r;
    wire layer_done=ov && last && final_k && batch_idx==4'(BATCHES-1);
    always_ff @(posedge clk) begin
        if (write_pixel) inputs_mem[AW'(pixel_addr)]<=pixels;
        weight<=weights[phase==IDLE ? 0 : address>=6399 ? 6399 :
                        address+(advance_weight ? 13'd1 : 13'd0)];
        if (rst) begin
            phase<=IDLE;
            send_row<=0;
            send_inner<=0;
            send_block<=0;
            send_batch<=0;
            address<=0;
        end else begin
            case (phase)
                IDLE: if (start) begin
                    phase<=WEIGHT;
                    address<=0;
                    send_block<=0;
                end
                WEIGHT: if (r) begin
                    address<=address+1;
                    send_row<=send_row+1;
                    if (send_row==7) phase<=ACT;
                end
                ACT: if (r) begin
                    send_row<=send_row+1;
                    if (send_row==7) begin
                        if (send_batch!=4'(BATCHES-1)) send_batch<=send_batch+1;
                        else begin
                            send_batch<=0;
                            phase<=WEIGHT;
                            if (send_inner==(send_block>=8 ? 7 : 97)) begin
                                send_inner<=0;
                                send_block<=send_block+1;
                                if (send_block==7 || send_block==9) phase<=BARRIER;
                            end else send_inner<=send_inner+1;
                        end
                    end
                end
                BARRIER: if (layer_done) phase<=block==7 ? WEIGHT : IDLE;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst || (phase==IDLE && start)) begin
            busy<=!rst;
            cycles<=0;
            row<=0;
            block<=0;
            inner<=0;
            batch_idx<=0;
        end else begin
            if (busy) cycles<=cycles+1;
            if (ov) begin
                if (!SINGLE || row==0) begin
                    partial[SW'(slot)]<=total;
                    if (final_k && !final_layer) hidden[slot*8+32'(block)]<=output_bytes;
                    if (final_k && block==8) low[SW'(slot)]<=output_bytes;
                end
                row<=row+1;
                if (last) begin
                    if (batch_idx!=4'(BATCHES-1)) batch_idx<=batch_idx+1;
                    else begin
                        batch_idx<=0;
                        if (!final_k) inner<=inner+1;
                        else begin
                            inner<=0;
                            if (block==9) busy<=0;
                            else block<=block+1;
                        end
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
