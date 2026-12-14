`default_nettype none
// Identity weights. Symbolic byte lanes must emerge in order on both frames.
module packed_proof(input wire clk, valid, ready, input wire [15:0] data,
              input wire [1:0] keep, strb);
    reg rst=1, second=0;
    reg [3:0] pos=0;
    reg [15:0] row0,row1;
    wire r,ov,last,err;
    wire [15:0] result;
    wire [1:0] ok,os;
    wire loading=pos<2;
    wire [15:0] masked=data & {{8{keep[1]&strb[1]}},{8{keep[0]&strb[0]}}};
    accelerator_top #(.N(2),.STREAM_WIDTH(16)) dut(
        .clk(clk),.rst(rst),.reuse_weights(second),
        .s_axis_tdata(loading ? (pos==0 ? 16'h0001 : 16'h0100) : data),
        .s_axis_tkeep(loading ? 2'b11 : keep),.s_axis_tstrb(loading ? 2'b11 : strb),
        .s_axis_tvalid(valid),.s_axis_tready(r),.s_axis_tlast(pos==3),
        .m_axis_tready(ready),.m_axis_tvalid(ov),.m_axis_tlast(last),
        .m_axis_tdata(result),.m_axis_tkeep(ok),.m_axis_tstrb(os),
        .cfg_bias(64'b0),.cfg_shift(5'b0),.cfg_relu(1'b0),.frame_error(err)
    );
    always @(posedge clk) begin
        rst<=0;
        if (!rst) begin
            assert(!err && r==(pos<4) && ov==(pos>=8));
            if (ov) begin
                assert(last==(pos==9) && &ok && &os);
                assert(result==(pos==8 ? row0 : row1));
            end
            if (pos<4 && valid) begin
                if (pos==2) row0<=masked;
                if (pos==3) row1<=masked;
                pos<=pos+1;
            end else if (pos>=4 && (pos<8 || ready)) begin
                if (pos==9) begin
                    second<=1;
                    pos<=2;
                end else pos<=pos+1;
            end
        end
    end
endmodule
`default_nettype wire
