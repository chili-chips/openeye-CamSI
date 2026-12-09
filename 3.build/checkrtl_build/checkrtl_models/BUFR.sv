// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// BUFR in plain RTL, for run-checkrtl.sh only: the regional clock buffer that
// divides by BUFR_DIVIDE. With it instead of a black box, the checker sees
// that the output is the input clock divided (synchronous to it, as the
// ISERDES's CLK and CLKDIV are), that CE enables the divider on the input
// clock, and that CLR clears it asynchronously (UG472). In BYPASS, CE and CLR
// do nothing and the output is the input.
//
// The divide ratio is not modeled (a divide by two, whatever BUFR_DIVIDE
// says): it changes the frequency, not the clock.

module BUFR #(
    parameter BUFR_DIVIDE = "BYPASS",
    parameter SIM_DEVICE = "7SERIES"
) (
    output logic O,
    input  logic CE,
    input  logic CLR,
    input  logic I
);

  if (BUFR_DIVIDE == "BYPASS") begin : g_bypass
    assign O = I;
  end
  else begin : g_divide
    logic div_q;  // the divided clock
    always_ff @(posedge I or posedge CLR) begin
      if (CLR) div_q <= 1'b0;
      else if (CE) div_q <= ~div_q;
    end
    assign O = div_q;
  end

endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
