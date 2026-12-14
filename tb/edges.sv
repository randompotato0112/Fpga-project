`timescale 1ns/1ps
`default_nettype none
module edges #(parameter integer N=4);
    localparam M=N*N;
    logic clk=0, rst=1, v=0, last=0, ready=0;
    wire r, ov, ol, err;
    wire [7:0] data;
    logic [31:0] b;
    logic [4:0] shift;
    logic relu;
    always #5 clk=~clk;
    accelerator_top #(.STREAM_WIDTH(8), .N(N)) dut (
        .reuse_weights(1'b0), .s_axis_tkeep(1'b1), .s_axis_tstrb(1'b1), .m_axis_tkeep(), .m_axis_tstrb(),
        .clk(clk), .rst(rst), .s_axis_tdata(8'h80), .s_axis_tvalid(v),
        .s_axis_tlast(last), .s_axis_tready(r), .m_axis_tdata(data),
        .m_axis_tvalid(ov), .m_axis_tlast(ol), .m_axis_tready(ready),
        .cfg_bias({N{b}}), .cfg_shift(shift), .cfg_relu(relu), .frame_error(err)
    );
    task automatic reset_dut;
        rst=1; v=0; last=0; ready=0;
        @(negedge clk); rst=0; #1;
        if (err!==0 || r!==1 || ov!==0) $fatal(1,"reset");
    endtask
    task automatic send(input integer count, input bit mark);
        v=1;
        for (integer j=0;j<count;j++) begin
            last=mark && j==count-1;
            if (r!==1) $fatal(1,"unexpected stall");
            @(negedge clk);
        end
        v=0; last=0;
    endtask
    initial begin
        reset_dut(); send(1,1);
        if (err!==1) $fatal(1,"early weight");
        send(2,0); if (err!==1) $fatal(1,"not sticky");
        reset_dut(); send(M+1,1);
        if (err!==1) $fatal(1,"early activation");
        reset_dut(); send(2*M,0); v=1;
        @(negedge clk);
        if (err!==1 || r!==0) $fatal(1,"overrun");
        reset_dut(); send(2*M,1); repeat(2) @(negedge clk); reset_dut();
        send(2*M,1); wait(ov); @(negedge clk); reset_dut();
        for (integer i=0;i<128;i++) begin
            integer signed expected;
            b=i[6] ? 32'h7fffffff : 0;
            shift=i[4:0]; relu=i[5];
            expected=$signed(b)+N*16384;
            expected=expected >>> shift;
            if (expected>127) expected=127;
            if (expected < (relu ? 0 : -128)) expected=relu ? 0 : -128;
            send(1,0); b=123; shift=17; relu=!relu;
            send(2*M-1,1); wait(ov); @(negedge clk); ready=1;
            for (integer j=0;j<M;j++) begin
                if (data!==expected[7:0] || ov!==1 || err!==0 || ol!==(j==M-1))
                    $fatal(1,"edge case %d beat %d",i,j);
                @(negedge clk);
            end
        end
        $display("PASS edges N=%d configurations=128",N);
        $finish;
    end
    initial #1000000 $fatal(1,"edge timeout");
endmodule
`default_nettype wire
