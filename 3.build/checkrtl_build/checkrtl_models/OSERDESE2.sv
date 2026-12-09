// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// OSERDESE2 in plain RTL, for run-checkrtl.sh only. With it instead of a black
// box, the checker sees that CLKDIV samples D1-D8 and T1-T4, that CLK shifts
// them out and samples OCE, TCE and SHIFTIN1/2 (from a slave OSERDESE2), and
// that RST resets the block asynchronously; UG471 asks for its release
// synchronous to CLKDIV.
//
// The word is taken from CLKDIV to CLK inside, as the primitive does: the two
// clocks are related (one MMCM). Left out: the order and width of the bits,
// DDR, TBYTE, INIT_* and SRVAL_*. They change no clock and no reset.

module OSERDESE2 #(
    parameter DATA_RATE_OQ = "DDR",
    parameter DATA_RATE_TQ = "DDR",
    parameter integer DATA_WIDTH = 4,
    parameter [0:0] INIT_OQ = 1'b0,
    parameter [0:0] INIT_TQ = 1'b0,
    parameter [0:0] IS_CLKDIV_INVERTED = 1'b0,
    parameter [0:0] IS_CLK_INVERTED = 1'b0,
    parameter [0:0] IS_D1_INVERTED = 1'b0,
    parameter [0:0] IS_D2_INVERTED = 1'b0,
    parameter [0:0] IS_D3_INVERTED = 1'b0,
    parameter [0:0] IS_D4_INVERTED = 1'b0,
    parameter [0:0] IS_D5_INVERTED = 1'b0,
    parameter [0:0] IS_D6_INVERTED = 1'b0,
    parameter [0:0] IS_D7_INVERTED = 1'b0,
    parameter [0:0] IS_D8_INVERTED = 1'b0,
    parameter [0:0] IS_T1_INVERTED = 1'b0,
    parameter [0:0] IS_T2_INVERTED = 1'b0,
    parameter [0:0] IS_T3_INVERTED = 1'b0,
    parameter [0:0] IS_T4_INVERTED = 1'b0,
    parameter SERDES_MODE = "MASTER",
    parameter [0:0] SRVAL_OQ = 1'b0,
    parameter [0:0] SRVAL_TQ = 1'b0,
    parameter TBYTE_CTL = "FALSE",
    parameter TBYTE_SRC = "FALSE",
    parameter integer TRISTATE_WIDTH = 4
) (
    output logic OFB,
    output logic OQ,
    output logic SHIFTOUT1,
    output logic SHIFTOUT2,
    output logic TBYTEOUT,
    output logic TFB,
    output logic TQ,
    input  logic CLK,
    input  logic CLKDIV,
    input  logic D1,
    input  logic D2,
    input  logic D3,
    input  logic D4,
    input  logic D5,
    input  logic D6,
    input  logic D7,
    input  logic D8,
    input  logic OCE,
    input  logic RST,
    input  logic SHIFTIN1,
    input  logic SHIFTIN2,
    input  logic T1,
    input  logic T2,
    input  logic T3,
    input  logic T4,
    input  logic TBYTEIN,
    input  logic TCE
);

  logic [7:0] d_q;  // the word, in CLKDIV
  logic [3:0] t_q;
  always_ff @(posedge CLKDIV or posedge RST) begin
    if (RST) begin
      d_q <= '0;
      t_q <= '0;
    end
    else begin
      d_q <= {D8, D7, D6, D5, D4, D3, D2, D1};
      t_q <= {T4, T3, T2, T1};
    end
  end

  logic [7:0] sh;  // the bits shifted out, in CLK
  logic oq_q, tq_q;
  always_ff @(posedge CLK or posedge RST) begin
    if (RST) begin
      sh   <= '0;
      oq_q <= 1'b0;
      tq_q <= 1'b0;
    end
    else begin
      sh <= d_q ^ {6'd0, SHIFTIN2, SHIFTIN1};
      if (OCE) oq_q <= sh[0];
      if (TCE) tq_q <= ^t_q ^ TBYTEIN;
    end
  end

  assign OQ        = oq_q;
  assign OFB       = oq_q;
  assign TQ        = tq_q;
  assign TFB       = tq_q;
  assign TBYTEOUT  = tq_q;
  assign SHIFTOUT1 = sh[7];
  assign SHIFTOUT2 = sh[6];

endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
