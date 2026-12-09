// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause

//========================================================================
// openeye-CamSI * NLnet-sponsored open-source core for Camera I/F with ISP
//------------------------------------------------------------------------
// Description: Two-flop synchronizer of one bit into the clock 'clk'.
//
//  - A level from another clock:   d = the signal, arst = the reset of 'clk'
//    (from a reset synchronizer of this kind), RST_VAL = its value in reset.
//
//  - A reset synchronizer:         d = ~RST_VAL, arst = the reset to bring
//    into 'clk' (from a flop: an asynchronous reset must not glitch). 'q'
//    takes RST_VAL at once, with no clock, and leaves it on the second edge
//    of 'clk' after 'arst' goes away: asynchronous assert, synchronous
//    release. A short pulse on 'arst' is not lost.
//
// Both flops carry ASYNC_REG, so Vivado places them together and reports
// them as a synchronizer.
//========================================================================

module cdc_sync #(
   parameter logic RST_VAL = 1'b0  // value of q while arst is 1
)(
   input  logic clk,
   input  logic arst,  // active-1 asynchronous reset
   input  logic d,     // from another clock, or a constant (reset synchronizer)
   output logic q      // d in clk
);

   (* ASYNC_REG = "TRUE" *) logic meta;
   (* ASYNC_REG = "TRUE" *) logic sync;

   always_ff @(posedge clk or posedge arst) begin
      if (arst == 1'b1) begin
         meta <= RST_VAL;
         sync <= RST_VAL;
      end
      else begin
         meta <= d;
         sync <= meta;
      end
   end

   assign q = sync;

endmodule: cdc_sync

/*
------------------------------------------------------------------------------
Version History:
------------------------------------------------------------------------------
 2026/12/08 Chili.CHIPS: Initial creation
*/
