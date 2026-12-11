// SPDX-FileCopyrightText: 2024 Chili.CHIPS*ba
//
// SPDX-License-Identifier: BSD-3-Clause

//======================================================================== 
// openeye-CamSI * NLnet-sponsored open-source core for Camera I/F with ISP
//------------------------------------------------------------------------
//                   Copyright (C) 2024 Chili.CHIPS*ba
// 
// Redistribution and use in source and binary forms, with or without 
// modification, are permitted provided that the following conditions 
// are met:
//
// 1. Redistributions of source code must retain the above copyright 
// notice, this list of conditions and the following disclaimer.
//
// 2. Redistributions in binary form must reproduce the above copyright 
// notice, this list of conditions and the following disclaimer in the 
// documentation and/or other materials provided with the distribution.
//
// 3. Neither the name of the copyright holder nor the names of its 
// contributors may be used to endorse or promote products derived
// from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS 
// IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED 
// TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A 
// PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT 
// HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, 
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT 
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, 
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY 
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT 
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE 
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
//              https://opensource.org/license/bsd-3-clause
//--------------------------------------------------------------------------
// Description: Simulation testbench for FPGA. It provides models of
//              external resources, as connected on the actual board:
//              board clock, reset, D-PHY clock lane and an I2C sensor
//              that ACKs. Checks that the I2C master writes the register
//              table, and that the HDMI and CSI clocks run. Ends with
//              PASS, or FAIL ($fatal, non-zero exit)
//==========================================================================

`timescale 1ps/1ps

module tb #(
   parameter int RUN_SIM_US = 15_000  // time limit; +run_sim_us=N overrides
)();

   import top_pkg::*;

//--------------------------------------------------------------
// Clocks and reset
//--------------------------------------------------------------
`ifdef PUZHI
   localparam int HALF_PERIOD_PS = 2_500;  // 200MHz board clock
`else
   localparam int HALF_PERIOD_PS = 5_000;  // 100MHz board clock
`endif
   localparam int DPHY_HALF_PS   = 1_095;  // D-PHY clock lane: 456MHz, as test_top.py

   logic  clk_ext;
   logic  reset;
   diff_t cam_dphy_clk;

   initial begin
      clk_ext = 1'b0;
      forever #(HALF_PERIOD_PS * 1ps) clk_ext = ~clk_ext;
   end

   initial begin
      cam_dphy_clk = 2'b01;
      forever #(DPHY_HALF_PS * 1ps) cam_dphy_clk = ~cam_dphy_clk;
   end

   initial begin
      reset = 1'b1;
      #1us;
      reset = 1'b0;
   end

//--------------------------------------------------------------
// DUT
//--------------------------------------------------------------
   tri1        i2c_sda, i2c_scl;  // pull-ups on the board
   lane_diff_t cam_dphy_dat;
   logic       cam_en;
   bus8_t      debug_pins;

   assign cam_dphy_dat = '0;  // data lanes idle: no camera model here (see 2.sim/cocotb)

   top dut (
      .areset        (reset),        //i
      .clk_ext       (clk_ext),      //i

     //I2C_Master to Camera
      .i2c_sda       (i2c_sda),      //io
      .i2c_scl       (i2c_scl),      //io

     //MIPI DPHY from/to Camera
      .cam_dphy_clk  (cam_dphy_clk), //i'diff_t
      .cam_dphy_dat  (cam_dphy_dat), //i'lane_diff_t

      .cam_en        (cam_en),       //o

     //HDMI output, goes directly to connector
      .hdmi_clk_p    (),             //o
      .hdmi_clk_n    (),             //o
      .hdmi_dat_p    (),             //o'bus3_t
      .hdmi_dat_n    (),             //o'bus3_t

     //Misc/Debug
      .led           (),             //o'bus3_t
      .debug_pins    (debug_pins)    //o'bus8_t
   );

//--------------------------------------------------------------
// I2C sensor model: ACKs every byte and records the register writes:
// START, address+W, register address MSB and LSB, data, STOP
//--------------------------------------------------------------
   bus32_t i2c_table [NUM_REGISTERS];  // {address, data, pause}, as i2c_top
   initial $readmemh(I2C_INIT_MEM_FILE, i2c_table);

   logic  sda_ack = 1'b0;
   assign i2c_sda = sda_ack ? 1'b0 : 1'bz;

   bit    i2c_busy = 1'b0;
   int    i2c_bit  = 0;      // bit of the current byte; 8 is the ACK
   int    i2c_nbyte;         // bytes since START
   bus8_t i2c_shift;
   bus8_t i2c_byte [4];
   int    i2c_writes = 0, i2c_errors = 0;

   always @(negedge i2c_sda) if (i2c_scl === 1'b1) begin  // START
      i2c_busy  = 1'b1;
      i2c_bit   = 0;
      i2c_nbyte = 0;
   end

   always @(posedge i2c_sda) if (i2c_scl === 1'b1 && i2c_busy) begin  // STOP
      i2c_busy = 1'b0;
      if (i2c_nbyte != 4 || i2c_byte[0] != {I2C_SLAVE_ADDR, 1'b0}) begin
         i2c_errors++;
         $display("%t: I2C ERROR: %0d bytes, first %h", $time, i2c_nbyte, i2c_byte[0]);
      end
      else if (i2c_writes >= NUM_REGISTERS) begin
         i2c_errors++;
         $display("%t: I2C ERROR: more than %0d writes", $time, NUM_REGISTERS);
      end
      else if ({i2c_byte[1], i2c_byte[2], i2c_byte[3]} != i2c_table[i2c_writes][31:8]) begin
         i2c_errors++;
         $display("%t: I2C ERROR: write %0d: %h%h <= %h, table %h <= %h", $time, i2c_writes,
                  i2c_byte[1], i2c_byte[2], i2c_byte[3],
                  i2c_table[i2c_writes][31:16], i2c_table[i2c_writes][15:8]);
      end
      i2c_writes++;
   end

   always @(posedge i2c_scl) if (i2c_busy && i2c_bit < 8) begin
      i2c_shift = {i2c_shift[6:0], i2c_sda};
      i2c_bit++;
   end
   else if (i2c_busy) begin
      i2c_bit++;
   end

   always @(negedge i2c_scl) if (i2c_busy) begin
      if (i2c_bit == 8) begin       // byte in: ACK
         sda_ack <= 1'b1;
         if (i2c_nbyte < 4) i2c_byte[i2c_nbyte] = i2c_shift;
         i2c_nbyte++;
      end
      else if (i2c_bit == 9) begin  // ACK done
         sda_ack <= 1'b0;
         i2c_bit  = 0;
      end
   end

//--------------------------------------------------------------
// Activity counters: HDMI lines (hsync), CSI byte clock
//--------------------------------------------------------------
   int hdmi_lines = 0, csi_byte_clks = 0;

   always @(posedge debug_pins[6]) hdmi_lines++;
   always @(posedge dut.csi_byte_clk) csi_byte_clks++;

//--------------------------------------------------------------
// Run until the I2C master is done (plus 50us), or the time limit; then check
//--------------------------------------------------------------
   int run_sim_us = RUN_SIM_US;

   initial begin
      void'($value$plusargs("run_sim_us=%d", run_sim_us));
      fork
         wait (i2c_writes >= NUM_REGISTERS);
         #(run_sim_us * 1us);
      join_any
      #50us;

      $display("I2C writes %0d of %0d, errors %0d; cam_en %b; HDMI lines %0d; CSI byte clocks %0d",
               i2c_writes, NUM_REGISTERS, i2c_errors, cam_en, hdmi_lines, csi_byte_clks);
      if (i2c_writes == NUM_REGISTERS && i2c_errors == 0 && cam_en === 1'b1
          && hdmi_lines > 0 && csi_byte_clks > 0) begin
         $display("PASS");
         $finish;
      end
      else begin
         $fatal(1, "FAIL");
      end
   end

endmodule: tb

/*
------------------------------------------------------------------------------
Version History:
------------------------------------------------------------------------------
 2024/05/02 AnelH: initial creation
 2026/12/10 Release reset, I2C sensor model, PASS/FAIL check
*/
