// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// BUFR divides its input clock: the output is synchronous to it
// without: cdc/single_flop
// with:    none

module t (
    input  logic clk,
    input  logic d,
    output logic y
);
  logic clk_div, a_q;
  BUFR #(.BUFR_DIVIDE ("4")) u_bufr (.I (clk), .CE (1'b1), .CLR (1'b0), .O (clk_div));
  always_ff @(posedge clk) a_q <= d;
  always_ff @(posedge clk_div) y <= a_q;
endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
