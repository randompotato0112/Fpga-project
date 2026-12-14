module stream(input wire clk, valid, ready, input wire [7:0] data,
              input wire [63:0] bias, input wire [4:0] shift, input wire relu);
    reg rst = 1;
    reg [3:0] count = 0;
    reg stalled = 0;
    reg [8:0] previous;
    wire accept_ready, out_valid, last, error;
    wire [7:0] out_data;
    accelerator_top #(.STREAM_WIDTH(8), .N(2)) dut (
        .reuse_weights(1'b0), .s_axis_tkeep(1'b1), .s_axis_tstrb(1'b1),
        .m_axis_tkeep(), .m_axis_tstrb(),
        .clk(clk), .rst(rst), .s_axis_tvalid(valid), .s_axis_tdata(data),
        .s_axis_tlast(count==7), .s_axis_tready(accept_ready),
        .m_axis_tready(ready), .m_axis_tvalid(out_valid), .m_axis_tlast(last),
        .m_axis_tdata(out_data), .cfg_bias(bias), .cfg_shift(shift), .cfg_relu(relu),
        .frame_error(error)
    );
    always @(posedge clk) begin
        rst <= 0;
        if (!rst) begin
            assert(!error);
            assert(accept_ready == (count < 8));
            if (out_valid) begin
                assert(count >= 8 && count <= 11);
                assert(last == (count == 11));
            end
            if (stalled) assert(out_valid && {last,out_data} == previous);
            if (valid && accept_ready) count <= count + 1;
            if (out_valid && ready) count <= last ? 0 : count + 1;
        end
        stalled <= out_valid && !ready;
        previous <= {last,out_data};
    end
endmodule
