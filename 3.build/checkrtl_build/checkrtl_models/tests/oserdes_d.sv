// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// the word of an OSERDESE2 from another clock than its CLKDIV
// without: none
// with:    cdc/single_flop

module t (
    input  logic       clk,
    input  logic       clk_div,
    input  logic       clk_b,
    input  logic [7:0] d,
    output logic       q
);
  logic [7:0] d_q;
  always_ff @(posedge clk_b) d_q <= d;
  OSERDESE2 #(.DATA_WIDTH (8)) u_oserdes (
      .CLK (clk), .CLKDIV (clk_div), .RST (1'b0), .OCE (1'b1), .TCE (1'b0),
      .D1 (d_q[0]), .D2 (d_q[1]), .D3 (d_q[2]), .D4 (d_q[3]),
      .D5 (d_q[4]), .D6 (d_q[5]), .D7 (d_q[6]), .D8 (d_q[7]),
      .T1 (1'b0), .T2 (1'b0), .T3 (1'b0), .T4 (1'b0), .TBYTEIN (1'b0),
      .SHIFTIN1 (1'b0), .SHIFTIN2 (1'b0), .OQ (q)
  );
endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
