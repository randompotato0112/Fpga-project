`timescale 1ns/1ps
`default_nettype none
// Rows are images. SINGLE stores only row zero for the serial demo.
module mnist_engine #(parameter integer BATCHES=13, parameter bit SINGLE=0) (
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
    localparam SW=SINGLE ? 1 : 7, AW=SINGLE ? 7 : 14;
    logic [63:0] weights[0:6399], inputs_mem[0:ROWS*98-1], hidden[0:ROWS*8-1];
    logic [255:0] biases[0:9], partial[0:ROWS-1];
    logic [63:0] low[0:ROWS-1], weight;
    initial begin
        $readmemh("build/mnist/weights.hex",weights);
        $readmemh("build/mnist/bias.hex",biases);
    end
    typedef enum logic [1:0] {IDLE, WEIGHT, ACT, DRAIN} phase_t;
    phase_t phase;
    logic [12:0] address;
    logic [3:0] block, batch_idx;
    logic [6:0] inner;
    logic [2:0] row;
    wire final_layer=block>=8;
    wire final_k=inner==(final_layer ? 7 : 97);
    wire [6:0] slot=SINGLE ? 0 : {batch_idx,row};
    wire [63:0] activation=SINGLE && row!=0 ? 64'b0 :
        (final_layer ? hidden[slot*8+inner] : inputs_mem[slot*98+inner]);
    wire r, ov, last;
    wire [7:0] keep, strb;
    wire [255:0] sums, total;
    wire [63:0] output_bytes;
    accelerator_top #(.N(8),.RAW(1)) core (
        .clk(clk),.rst(rst),.reuse_weights(batch_idx!=0),
        .s_axis_tdata(phase==WEIGHT ? weight : activation),
        .s_axis_tkeep(8'hff),.s_axis_tstrb(8'hff),
        .s_axis_tvalid(phase==WEIGHT || phase==ACT),.s_axis_tready(r),
        .s_axis_tlast(phase==ACT && row==7),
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
    // Prefetch consecutive weight words including the first word of the next tile.
    always_ff @(posedge clk) begin
        if (write_pixel) inputs_mem[AW'(pixel_addr)]<=pixels;
        weight<=weights[phase==IDLE ? 0 : address>=6399 ? 6399 : address+(phase==WEIGHT && r ? 13'd1 : 13'd0)];
        if (rst) begin
            phase<=IDLE; busy<=0; cycles<=0; row<=0; block<=0;
            inner<=0; batch_idx<=0; address<=0;
        end else begin
            if (busy) cycles<=cycles+1;
            case (phase)
                IDLE: if (start) begin
                    phase<=WEIGHT; busy<=1; cycles<=0; address<=0;
                    inner<=0; block<=0; batch_idx<=0; row<=0;
                end
                WEIGHT: if (r) begin
                    address<=address+1;
                    row<=row+1;
                    if (row==7) phase<=ACT;
                end
                ACT: if (r) begin
                    row<=row+1;
                    if (row==7) phase<=DRAIN;
                end
                DRAIN: if (ov) begin
                    if (!SINGLE || row==0) begin
                        partial[SW'(slot)]<=total;
                        if (final_k && !final_layer) hidden[slot*8+32'(block)]<=output_bytes;
                        if (final_k && block==8) low[SW'(slot)]<=output_bytes;
                    end
                    row<=row+1;
                    if (last) begin
                        if (batch_idx!=4'(BATCHES-1)) begin
                            batch_idx<=batch_idx+1;
                            phase<=ACT;
                        end else begin
                            batch_idx<=0;
                            phase<=WEIGHT;
                            if (!final_k) inner<=inner+1;
                            else begin
                                inner<=0;
                                if (block==9) begin
                                    phase<=IDLE; busy<=0;
                                end else block<=block+1;
                            end
                        end
                    end
                end
            endcase
        end
    end
endmodule
`default_nettype wire
