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
//------------------------------------------------------------------------
// Description: Module for crossing from Camera to HDMI domain. It includes:
//   - AsyncFIFO for CDC, acting as a video Line Buffer
//   - Logic for synchronization of HDMI output to Camera input
//========================================================================

module rgb2hdmi
   import top_pkg::*;
   import hdmi_pkg::*;
(
 //from/to CSI and RGB block
   input  logic csi_clk,
   input  logic reset, // active-1 synchronous reset

   input  logic csi_in_line,
   input  logic csi_in_frame,

   input  pix_t rgb_pix,
   input  logic rgb_reading,
   output logic rgb_valid,

 //from/to HDMI block
   input  logic hdmi_clk,
   input  logic hdmi_srst_n,  // active-0 reset in hdmi_clk

   input  logic hdmi_frame,
   input  logic hdmi_blank,
   output logic hdmi_reset_n, // active-0, in hdmi_clk
   output pix_t hdmi_pix,

   output bus4_t debug_fifo
);

//--------------------------------
// Synchronization Logic
//--------------------------------
   logic   csi_in_line_dly, csi_in_frame_dly, csi_in_frame_dl2;   
   bus11_t csi_line_count;
   logic   hdmi_rst_csi_n; // the HDMI reset, in csi_clk
`ifdef OV2740
   bus2_t  csi_frame_count;
`endif
   
   always_ff @(posedge csi_clk) begin 
      if (reset == 1'b1) begin         
         csi_in_line_dly  <= 1'b0;
         csi_in_frame_dly <= 1'b0;
         csi_in_frame_dl2 <= 1'b0;
         csi_line_count   <= '0;
`ifdef OV2740
         csi_frame_count  <= '0;
`endif
         
         rgb_valid       <= 1'b0;
         hdmi_rst_csi_n  <= 1'b0;
      end 
      else begin
         csi_in_line_dly <= csi_in_line;
         csi_in_frame_dly <= csi_in_frame; 
         csi_in_frame_dl2 <= csi_in_frame_dly;
         
         // skip first 3 CMOS lines to start calculate RGB values
         rgb_valid       <= (csi_line_count >= 11'd3);
         
`ifdef OV2740
         if ({csi_in_frame_dly, csi_in_frame} == 2'b01) begin
            if (csi_frame_count == 2'd1)
                csi_frame_count <= 2'd0;
            else
                csi_frame_count <= 2'(csi_frame_count + 2'd1);
                csi_line_count <= 11'd0; 
         end         
         else if ({csi_in_line_dly, csi_in_line} == 2'b01) begin
            csi_line_count <= 11'(csi_line_count + 11'd1);
         end 
         
         if ((csi_frame_count == 2'd0) && (csi_line_count == 11'd0))
            hdmi_rst_csi_n <= 1'b0;  
         else
            hdmi_rst_csi_n <= 1'b1;
                     
`else
         // Keep HDMI in reset between start of CMOS frame and rising edge on first CMOS line  
//         hdmi_reset_n    <= (csi_line_count >= 11'd1);
         hdmi_rst_csi_n  <= ({csi_in_frame_dl2, csi_in_frame} == 2'b01) ? 1'b0 : 1'b1;
         
         if ({csi_in_frame_dly, csi_in_frame} == 2'b01) begin //Rising edge of csi_in_frame
            csi_line_count <= 11'd0;
         end
         else if ({csi_in_line_dly, csi_in_line} == 2'b01) begin  //Rising edge of csi_in_line
            if (csi_line_count < 11'd1300) begin
               csi_line_count <= 11'(csi_line_count + 11'd1);
            end
         end          
`endif

      end // else: !if(reset == 1'b1)
   end // always_ff @ (posedge csi_clk)


//--------------------------------
// HDMI reset, from csi_clk to hdmi_clk
//--------------------------------
// hdmi_run (csi_clk) falls while hdmi_rst_csi_n is low and stays low until
// hdmi_clk has seen it (hdmi_run_back): a request of one csi_clk is not lost,
// whatever the two clocks. hdmi_clk holds HDMI in reset while it sees
// hdmi_run low, so hdmi_reset_n is a reset of hdmi_clk.
// Low means reset, in hdmi_run and all its copies: so is the value a flop
// powers up with (INIT 0), and HDMI stays in reset from power-up until the
// camera clock runs, as with the former hdmi_reset_n of csi_clk
   logic hdmi_srst;      // hdmi_srst_n, active-1
   logic hdmi_run;       // in csi_clk: 0 = hold HDMI in reset
   logic hdmi_run_pix;   // hdmi_run in hdmi_clk
   logic hdmi_run_back;  // hdmi_run_pix back in csi_clk

   assign hdmi_srst = ~hdmi_srst_n;

   always_ff @(posedge csi_clk) begin
      if (reset == 1'b1) begin
         hdmi_run <= 1'b0;
      end
      else if (hdmi_rst_csi_n == 1'b0) begin
         hdmi_run <= 1'b0;
      end
      else if (hdmi_run_back == 1'b0) begin  // hdmi_clk is in reset
         hdmi_run <= 1'b1;
      end
   end

   cdc_sync #(
      .RST_VAL (1'b0)
   )
   u_hdmi_run_sync (
      .clk  (hdmi_clk),      //i
      .arst (hdmi_srst),     //i
      .d    (hdmi_run),      //i
      .q    (hdmi_run_pix)   //o
   );

   // back to csi_clk: two flops, with the synchronous reset of this side
   // (cdc_sync's is asynchronous); reset to 1, so hdmi_run is released only
   // once hdmi_clk has been seen in reset
   (* ASYNC_REG = "TRUE" *) logic hdmi_run_back_meta;
   (* ASYNC_REG = "TRUE" *) logic hdmi_run_back_sync;

   always_ff @(posedge csi_clk) begin
      if (reset == 1'b1) begin
         hdmi_run_back_meta <= 1'b1;
         hdmi_run_back_sync <= 1'b1;
      end
      else begin
         hdmi_run_back_meta <= hdmi_run_pix;
         hdmi_run_back_sync <= hdmi_run_back_meta;
      end
   end

   assign hdmi_run_back = hdmi_run_back_sync;

   assign hdmi_reset_n = hdmi_run_pix;


//--------------------------------
// AsyncFIFO reset: while neither side is in a frame
//--------------------------------
// Made in hdmi_clk, which always runs (the camera clock can stop between
// frames), from csi_in_frame synchronized and hdmi_frame, and registered:
// an asynchronous reset must not glitch. The FIFO asserts it at once in both
// clocks and releases it in each through two flops (axis_data_fifo)
   logic csi_in_frame_pix;  // csi_in_frame in hdmi_clk
   logic fifo_aresetn;

   cdc_sync u_frame_sync (
      .clk  (hdmi_clk),         //i
      .arst (hdmi_srst),        //i
      .d    (csi_in_frame),     //i
      .q    (csi_in_frame_pix)  //o
   );

   always_ff @(posedge hdmi_clk or posedge hdmi_srst) begin
      if (hdmi_srst == 1'b1) begin
         fifo_aresetn <= 1'b0;
      end
      else begin
         fifo_aresetn <= csi_in_frame_pix | hdmi_frame;
      end
   end


//--------------------------------
// AsyncFIFO
//--------------------------------
   axis_data_fifo u_afifo(
      .s_axis_aresetn (fifo_aresetn), //i

     //FIFO Write side: Camera 
      .s_axis_aclk    (csi_clk),     //i
      .s_axis_tvalid  (rgb_reading), //i
      .s_axis_tready  (  /*LINT:OK*/), //o: a camera line cannot wait
      .s_axis_tdata   (rgb_pix),     //i[23:0] 

     //FIFO Read side: HDMI 
      .m_axis_aclk    (hdmi_clk),    //i
      .m_axis_tvalid  (  /*LINT:OK*/), //o: HDMI reads on every visible pixel
      .m_axis_tready  (~hdmi_blank), //i
      .m_axis_tdata   ( hdmi_pix),   //o[23:0]

      .debug_fifo     (debug_fifo)   //o[3:0]
   );

endmodule: rgb2hdmi

/*
------------------------------------------------------------------------------
Version History:
------------------------------------------------------------------------------
 2024/5/3 AnelH: Initial creation
*/
