// SPDX-FileCopyrightText: 2026 Chili.CHIPS
//
// SPDX-License-Identifier: BSD-3-Clause
//
// IBUFDS in plain RTL, for run-checkrtl.sh only: the differential input buffer
// passes its P pin on. As a clock buffer of the plugin's list it would give its
// output both pins of the pair as clocks ({cam_dphy_clk [0], cam_dphy_clk [1]}),
// a clock of no constraint. IB is the complement of I, not a second signal.

module IBUFDS #(
    parameter CAPACITANCE = "DONT_CARE",
    parameter DIFF_TERM = "FALSE",
    parameter DQS_BIAS = "FALSE",
    parameter IBUF_DELAY_VALUE = "0",
    parameter IBUF_LOW_PWR = "TRUE",
    parameter IFD_DELAY_VALUE = "AUTO",
    parameter IOSTANDARD = "DEFAULT"
) (
    output logic O,
    input  logic I,
    input  logic IB   // the complement of I: not read
);

  assign O = I;

endmodule

// -----------------------------------------------------------------------------
// Project:     openEye-CamSI
// Description: NLnet-sponsored open-source core for Camera I/F with ISP
// -----------------------------------------------------------------------------
