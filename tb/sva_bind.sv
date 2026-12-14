`timescale 1ns/1ps
`default_nettype none
// Instantiate explicitly for Icarus. Immediate assertions sample before NBA updates.
module sva_bind #(parameter integer N=4) (
    input wire clk, rst,
    input wire [7:0] s_axis_tdata, m_axis_tdata,
    input wire s_axis_tvalid, s_axis_tready, s_axis_tlast,
    input wire m_axis_tvalid, m_axis_tready, m_axis_tlast
);
    integer si, mi;
    logic stalled_s, stalled_m;
    logic [8:0] saved_s, saved_m;
    always @(posedge clk) begin
        if (rst) begin
            si <= 0;
            mi <= 0;
            stalled_s <= 0;
            stalled_m <= 0;
        end else begin
            assert (!$isunknown(m_axis_tvalid)) else $fatal(1,"unknown valid");
            assert (!$isunknown(s_axis_tready)) else $fatal(1,"unknown ready");
            if (stalled_s) begin
                assert (s_axis_tvalid && {s_axis_tlast,s_axis_tdata} === saved_s)
                    else $fatal(1,"source changed during stall");
            end
            if (stalled_m) begin
                assert (m_axis_tvalid && {m_axis_tlast,m_axis_tdata} === saved_m)
                    else $fatal(1,"sink payload changed during stall");
            end
            if (m_axis_tvalid) begin
                assert (!$isunknown(m_axis_tdata)) else $fatal(1,"unknown output");
                assert (m_axis_tlast === (mi == N*N-1)) else $fatal(1,"bad output last");
                if (m_axis_tready) mi <= m_axis_tlast ? 0 : mi+1;
            end
            if (s_axis_tvalid) begin
                assert (!$isunknown(s_axis_tdata)) else $fatal(1,"unknown input");
                assert (s_axis_tlast === (si == 2*N*N-1)) else $fatal(1,"bad input last");
                if (s_axis_tready) si <= s_axis_tlast ? 0 : si+1;
            end
            stalled_s <= s_axis_tvalid && !s_axis_tready;
            stalled_m <= m_axis_tvalid && !m_axis_tready;
            saved_s <= {s_axis_tlast,s_axis_tdata};
            saved_m <= {m_axis_tlast,m_axis_tdata};
        end
    end
endmodule
`default_nettype wire
