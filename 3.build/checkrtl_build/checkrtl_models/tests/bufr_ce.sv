// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// the clock enable of a BUFR from another clock (an enable: kind logic)
// without: none
// with:    cdc/logic

module t (
    input  logic clk,
    input  logic clk_b,
    input  logic ce,
    input  logic d,
    output logic y
);
  logic clk_div, ce_q;
  always_ff @(posedge clk_b) ce_q <= ce;
  BUFR #(.BUFR_DIVIDE ("4")) u_bufr (.I (clk), .CE (ce_q), .CLR (1'b0), .O (clk_div));
  always_ff @(posedge clk_div) y <= d;
endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
