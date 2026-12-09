// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// ISERDESE2 in plain RTL, for run-checkrtl.sh only. With it instead of a black
// box, the checker sees that CLK shifts the serial data in (D, or DDLY with
// IOBDELAY IFD or BOTH), that CLKDIV takes the word and drives Q1-Q8, that
// CLKDIV samples CE1, CE2 and BITSLIP, and that RST resets the block
// asynchronously; UG471 asks for its release synchronous to CLKDIV.
//
// The word is taken from CLK to CLKDIV inside, as the primitive does: the two
// clocks are related (BUFIO and BUFR of one clock). Left out: the second edge
// of DDR (CLKB), bit order and width, BITSLIP's rotation, OCLK and the
// MEMORY modes, the INIT_* and SRVAL_* values, the dynamic inversions. They
// change no clock and no reset.

module ISERDESE2 #(
    parameter DATA_RATE = "DDR",
    parameter integer DATA_WIDTH = 4,
    parameter DYN_CLKDIV_INV_EN = "FALSE",
    parameter DYN_CLK_INV_EN = "FALSE",
    parameter [0:0] INIT_Q1 = 1'b0,
    parameter [0:0] INIT_Q2 = 1'b0,
    parameter [0:0] INIT_Q3 = 1'b0,
    parameter [0:0] INIT_Q4 = 1'b0,
    parameter INTERFACE_TYPE = "MEMORY",
    parameter IOBDELAY = "NONE",
    parameter [0:0] IS_CLKB_INVERTED = 1'b0,
    parameter [0:0] IS_CLKDIVP_INVERTED = 1'b0,
    parameter [0:0] IS_CLKDIV_INVERTED = 1'b0,
    parameter [0:0] IS_CLK_INVERTED = 1'b0,
    parameter [0:0] IS_D_INVERTED = 1'b0,
    parameter [0:0] IS_OCLKB_INVERTED = 1'b0,
    parameter [0:0] IS_OCLK_INVERTED = 1'b0,
    parameter integer NUM_CE = 2,
    parameter OFB_USED = "FALSE",
    parameter SERDES_MODE = "MASTER",
    parameter [0:0] SRVAL_Q1 = 1'b0,
    parameter [0:0] SRVAL_Q2 = 1'b0,
    parameter [0:0] SRVAL_Q3 = 1'b0,
    parameter [0:0] SRVAL_Q4 = 1'b0
) (
    output logic O,
    output logic Q1,
    output logic Q2,
    output logic Q3,
    output logic Q4,
    output logic Q5,
    output logic Q6,
    output logic Q7,
    output logic Q8,
    output logic SHIFTOUT1,
    output logic SHIFTOUT2,
    input  logic BITSLIP,
    input  logic CE1,
    input  logic CE2,
    input  logic CLK,
    input  logic CLKB,
    input  logic CLKDIV,
    input  logic CLKDIVP,
    input  logic D,
    input  logic DDLY,
    input  logic DYNCLKDIVSEL,
    input  logic DYNCLKSEL,
    input  logic OCLK,
    input  logic OCLKB,
    input  logic OFB,
    input  logic RST,
    input  logic SHIFTIN1,
    input  logic SHIFTIN2
);

  logic din;  // the serial input the shift register takes
  if ((IOBDELAY == "IFD") || (IOBDELAY == "BOTH")) begin : g_ddly
    assign din = DDLY;
  end
  else begin : g_d
    assign din = D;
  end

  logic [7:0] sh;  // the serial bits, in CLK
  always_ff @(posedge CLK or posedge RST) begin
    if (RST) sh <= '0;
    else sh <= {sh[6:0], din ^ SHIFTIN1 ^ SHIFTIN2};
  end

  logic ce_q, bitslip_q;  // CLKDIV samples its controls
  logic [7:0] q;  // the word, in CLKDIV
  always_ff @(posedge CLKDIV or posedge RST) begin
    if (RST) begin
      ce_q      <= 1'b0;
      bitslip_q <= 1'b0;
      q         <= '0;
    end
    else begin
      ce_q      <= CE1 & ((NUM_CE == 1) | CE2);
      bitslip_q <= BITSLIP;
      if (ce_q) q <= sh ^ {7'd0, bitslip_q};
    end
  end

  assign {Q8, Q7, Q6, Q5, Q4, Q3, Q2, Q1} = q;
  assign O = din;
  assign SHIFTOUT1 = sh[7];
  assign SHIFTOUT2 = sh[6];

endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
