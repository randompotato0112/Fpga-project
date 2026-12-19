`default_nettype none
// A separate FIFO predicts each row for identity weights, including reuse.
// Split the proof cone: saturate ingress for symbolic arithmetic, then
// vary both handshakes independently for occupancy and frame control.
// Six rows occupy all three banks.
module overlap_proof #(parameter bit CONTROL=0)
    (input wire clk, request, ready, input wire [15:0] payload);
    wire valid=CONTROL ? request : 1'b1;
    wire [15:0] data=CONTROL ? 16'b0 : payload;
    reg rst=1;
    reg [1:0] pos=0;
    reg resident=0;
    wire r, ov, last, error;
    wire [15:0] result;
    wire [1:0] keep, strb;
    wire push=valid && r && pos>=2;
    wire pop=ov && ready;
    reg [2:0] queued=0;
    reg [95:0] fifo;
    reg blocked=0;
    reg [16:0] previous;
    reg output_row=0;
    reg [4:0] age=0;
    reg continuous=1;
    accelerator_top #(.N(2),.STREAM_WIDTH(16),.OVERLAP(1)) dut(
        .clk(clk),.rst(rst),.reuse_weights(resident),
        .s_axis_tdata(pos==0 ? 16'h0001 : pos==1 ? 16'h0100 : data),
        .s_axis_tkeep(2'b11),.s_axis_tstrb(2'b11),.s_axis_tvalid(valid),
        .s_axis_tready(r),.s_axis_tlast(pos==3),.m_axis_tready(ready),
        .m_axis_tvalid(ov),.m_axis_tlast(last),.m_axis_tdata(result),
        .m_axis_tkeep(keep),.m_axis_tstrb(strb),.frame_error(error),
        .cfg_bias(64'b0),.cfg_shift(5'b0),.cfg_relu(1'b0)
    );
    always @(posedge clk) begin
        rst<=0;
        if (!rst) begin
            age<=age+1;
            if (!valid || !ready) continuous<=0;
            if (continuous && age<19)
                assert(ov==(age==10 || age==11 || age==15 || age==16));
            assert(!error && queued<=6);
            if (blocked) begin
                assert(ov && last==previous[16]);
                if (!CONTROL) assert(result==previous[15:0]);
            end
            if (ov) begin
                assert(queued!=0 && last==output_row && &keep && &strb);
                if (!CONTROL) assert(result==fifo[16*(queued-1) +: 16]);
            end
            if (valid && r) begin
                if (pos==3) begin
                    resident<=1;
                    pos<=2;
                end else pos<=pos+1;
            end
            if (push) fifo<={fifo[79:0],data};
            if (pop) output_row<=!output_row;
            queued<=queued+push-pop;
            blocked<=ov && !ready;
            previous<={last,result};
        end
    end
endmodule
`default_nettype wire
