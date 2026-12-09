// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// a clock through an IBUFDS is the clock of its P pin, not a pair of clocks
// without: cdc/single_flop
// with:    none

module t (
    input  logic [1:0] clk,  // 1 is P, 0 is N
    input  logic       d,
    output logic       y
);
  logic clk_in, a_q;
  IBUFDS u_ibuf (.I (clk[1]), .IB (clk[0]), .O (clk_in));
  always_ff @(posedge clk[1]) a_q <= d;
  always_ff @(posedge clk_in) y <= a_q;
endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
