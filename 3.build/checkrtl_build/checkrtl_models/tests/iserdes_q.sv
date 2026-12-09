// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// the word of an ISERDESE2 (CLKDIV) taken by another clock
// without: none
// with:    cdc/single_flop

module t (
    input  logic       clk,
    input  logic       clk_b,
    input  logic       din,
    output logic [7:0] y
);
  logic clk_div;
  logic [7:0] q;
  BUFR #(.BUFR_DIVIDE ("4")) u_bufr (.I (clk), .CE (1'b1), .CLR (1'b0), .O (clk_div));
  ISERDESE2 #(.DATA_WIDTH (8), .IOBDELAY ("NONE")) u_iserdes (
      .CLK (clk), .CLKB (~clk), .CLKDIV (clk_div), .D (din), .DDLY (1'b0), .RST (1'b0),
      .CE1 (1'b1), .CE2 (1'b1), .BITSLIP (1'b0),
      .Q1 (q[0]), .Q2 (q[1]), .Q3 (q[2]), .Q4 (q[3]), .Q5 (q[4]), .Q6 (q[5]), .Q7 (q[6]), .Q8 (q[7])
  );
  always_ff @(posedge clk_b) y <= q;
endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
