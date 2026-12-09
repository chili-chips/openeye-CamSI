// SPDX-FileCopyrightText: 2024 Chili.CHIPS*ba
// SPDX-FileCopyrightText: 2026 Chili.CHIPS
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
// Description: de-Bayer filter for MIPI CSI-2 RAW8/10/12/14 lines, any
//  lane count: the pixel width is that of lane_raw_data_t (top_pkg).
//  For more, see: https://en.wikipedia.org/wiki/Bayer_filter
//
// Input: words of NUM_LANE pixels, the first pixel in the low bits (CSI-2
//  byte order: lane 0 carries the first byte). Bayer pattern BGGR: even
//  frame lines B G B G .., odd lines G R G R .. (line 0 is the first of
//  the frame).
//
// Output: one pixel a clock while 'reading', 8 bits a channel, from the
//  3x3 window around it:
//  - R or B at its own site: the sample itself
//  - R or B elsewhere: the mean of the 2 or 4 samples of that colour in
//    the window
//  - G: the mean of the 4 other G samples in the window (the cross at an
//    R or B site, the diagonals at a G site)
//  A mean is truncated; then the low PIX_W-8 bits are dropped.
//
// Edges: left and right, the window is mirrored about the edge pixel
//  (column -1 = column 1, column W = column W-2), which keeps the Bayer
//  phase. The first and last line of a frame are not output: a frame of
//  N lines gives N-2 (the sensor sends 2 extra lines, README).
//
// Line buffers: 4. A line is output from the 3 that hold it, the line
//  above and the line below, which is being written. Reading a line takes
//  NUM_LANE times as long as writing one, so it starts with the write of
//  the line below; a read of a word of that line waits until the word is
//  written (rd_ok). The 4th buffer takes the next line.
//
// rgb_valid (rgb2hdmi): low from the frame start until line 2 starts, so
//  lines are output from frame line 2 on; its fall restarts the count of
//  lines.
//========================================================================

module raw2rgb
  import top_pkg::*;
#(
    parameter int LINE_LENGTH = 640,  // words per line, NUM_LANE pixels each
    parameter int RGB_WIDTH   = 24    // 3 channels of 8 bits
) (
    input logic clk,  // byte_clock
    input logic rst,

    input lane_raw_data_t data_in,
    input logic           data_valid,
    input logic           rgb_valid,

    output logic                 reading,  // rgb_out holds a pixel
    output logic [RGB_WIDTH-1:0] rgb_out
);

  localparam int PIX_W  = $bits(lane_raw_data_t) / NUM_LANE;
  localparam int ADDR_W = (LINE_LENGTH > 1) ? $clog2(LINE_LENGTH) : 1;
  localparam int LANE_W = (NUM_LANE > 1) ? $clog2(NUM_LANE) : 1;

  typedef logic [PIX_W-1:0] raw_t;
  typedef logic [ADDR_W-1:0] addr_t;
  typedef logic [LANE_W-1:0] lane_t;
  typedef logic [1:0] buf_t;  // one of the 4 line buffers

  localparam addr_t LAST_WORD = addr_t'(LINE_LENGTH - 1);
  localparam lane_t LAST_LANE = lane_t'(NUM_LANE - 1);

  //---------------------------------------------
  // Write side
  //---------------------------------------------
  addr_t wr_addr;  // next word of the line in wr_buf
  buf_t  wr_buf;  // buffer of the line being written
  logic  wr_hold;  // line full: wait for data_valid low
  logic  wr_en;
  logic  line_start;
  logic  line_end;

  assign wr_en      = data_valid & ~wr_hold;
  assign line_start = wr_en & (wr_addr == '0);
  assign line_end   = wr_en & (wr_addr == LAST_WORD);

  always_ff @(posedge clk) begin
    if (rst == 1'b1) begin
      wr_addr <= '0;
      wr_buf  <= '0;
      wr_hold <= 1'b0;
    end else if (line_end == 1'b1) begin
      wr_addr <= '0;
      wr_buf  <= buf_t'(wr_buf + 2'd1);
      wr_hold <= 1'b1;
    end else if (wr_en == 1'b1) begin
      wr_addr <= addr_t'(wr_addr + addr_t'(1));
    end else if (data_valid == 1'b0) begin
      wr_hold <= 1'b0;
    end
  end

  // Lines of the frame: a line from line 2 on asks for the line above it
  logic       rgb_valid_q;
  logic       frame_start;
  logic [1:0] lines;  // lines started in this frame, up to 2
  logic       wr_odd;  // the next line to start is odd
  logic [1:0] lines_now;  // the same, with frame_start of this clock
  logic       wr_odd_now;
  logic       pend;  // a line waits to be output
  buf_t       pend_bot;  // buffer of the line below it
  logic       pend_odd;  // it is an odd line
  logic       rd_start;

  assign frame_start = rgb_valid_q & ~rgb_valid;
  assign lines_now   = (frame_start == 1'b1) ? 2'd0 : lines;
  assign wr_odd_now  = wr_odd & ~frame_start;

  always_ff @(posedge clk) begin
    if (rst == 1'b1) begin
      rgb_valid_q <= 1'b0;
      lines       <= '0;
      wr_odd      <= 1'b0;
      pend        <= 1'b0;
      pend_bot    <= '0;
      pend_odd    <= 1'b0;
    end else begin
      rgb_valid_q <= rgb_valid;
      lines       <= lines_now;
      wr_odd      <= wr_odd_now;

      if ((frame_start == 1'b1) || (rd_start == 1'b1)) begin
        pend <= 1'b0;
      end

      if (line_start == 1'b1) begin
        lines  <= (lines_now == 2'd2) ? 2'd2 : 2'(lines_now + 2'd1);
        wr_odd <= ~wr_odd_now;
        if (lines_now == 2'd2) begin
          pend     <= 1'b1;
          pend_bot <= wr_buf;
          pend_odd <= ~wr_odd_now;  // the line above the one that starts
        end
      end
    end
  end

  // 4 line buffers, one write and one read port each
  addr_t          rd_addr;
  lane_raw_data_t rd_q    [4];

  for (genvar b = 0; b < 4; b++) begin : g_buf
    lane_raw_data_t mem[LINE_LENGTH];

    always_ff @(posedge clk) begin
      if ((wr_en == 1'b1) && (wr_buf == buf_t'(b))) begin
        mem[wr_addr] <= data_in;
      end
    end

    always_ff @(posedge clk) begin
      rd_q[b] <= mem[rd_addr];
    end
  end : g_buf

  //---------------------------------------------
  // Read side: a pixel a step into a 3x3 window
  //---------------------------------------------
  // A line takes W+1 steps: pixels 0 to W-1 enter the window, then one
  // more step for the right edge (rd_tail). Output x is in the window when
  // pixel x+1 has entered.
  logic  rd_on;  // a line is read
  logic  rd_tail;  // the step after the last pixel
  logic  rd_none;  // no pixel of the line in the window yet
  logic  rd_one;  // pixel 0 only
  logic  rd_ok;  // rd_q holds the word of rd_word, written
  logic  rd_adv;  // a step this clock
  logic  rd_last;  // the pixel that enters next is the last
  addr_t rd_word;  // word of the pixel that enters next
  lane_t rd_lane;  // and its lane
  addr_t rd_word_nxt;
  lane_t rd_lane_nxt;
  buf_t  rd_bot;  // buffer of the line below
  buf_t  rd_bot_nxt;
  logic  rd_odd;  // the line read is odd

  assign rd_start = pend & ~rd_on & rgb_valid;
  assign rd_adv   = rd_on & (rd_ok | rd_tail);
  assign rd_last  = (rd_word == LAST_WORD) & (rd_lane == LAST_LANE);

  always_comb begin
    rd_word_nxt = rd_word;
    rd_lane_nxt = rd_lane;
    if ((rd_adv == 1'b1) && (rd_tail == 1'b1)) begin
      rd_word_nxt = '0;
      rd_lane_nxt = '0;
    end else if ((rd_adv == 1'b1) && (rd_last == 1'b0)) begin
      if (rd_lane == LAST_LANE) begin
        rd_word_nxt = addr_t'(rd_word + addr_t'(1));
        rd_lane_nxt = '0;
      end else begin
        rd_lane_nxt = lane_t'(rd_lane + lane_t'(1));
      end
    end
  end

  // A word is read the clock before it is used. The line below may still
  // be written: read only a word written before this clock
  assign rd_addr    = rd_word_nxt;
  assign rd_bot_nxt = (rd_start == 1'b1) ? pend_bot : rd_bot;

  always_ff @(posedge clk) begin
    if (rst == 1'b1) begin
      rd_on   <= 1'b0;
      rd_tail <= 1'b0;
      rd_none <= 1'b0;
      rd_one  <= 1'b0;
      rd_ok   <= 1'b0;
      rd_word <= '0;
      rd_lane <= '0;
      rd_bot  <= '0;
      rd_odd  <= 1'b0;
    end else begin
      rd_word <= rd_word_nxt;
      rd_lane <= rd_lane_nxt;
      rd_ok   <= (wr_buf != rd_bot_nxt) | (rd_word_nxt < wr_addr);
      rd_bot  <= rd_bot_nxt;

      if (rd_start == 1'b1) begin
        rd_on   <= 1'b1;
        rd_none <= 1'b1;
        rd_one  <= 1'b0;
        rd_tail <= 1'b0;
        rd_odd  <= pend_odd;
      end else if (rd_adv == 1'b1) begin
        rd_none <= 1'b0;
        rd_one  <= rd_none;
        if (rd_tail == 1'b1) begin
          rd_on   <= 1'b0;
          rd_tail <= 1'b0;
        end else if (rd_last == 1'b1) begin
          rd_tail <= 1'b1;
        end
      end
    end
  end

  // The pixel that enters, of the lines above (0), centre (1), below (2)
  lane_raw_data_t row_word[3];
  raw_t           row_pix [3];

  always_comb begin
    for (int r = 0; r < 3; r++) begin
      row_word[r] = rd_q[buf_t'(rd_bot-buf_t'(2-r))];
      row_pix[r]  = row_word[r][rd_lane*PIX_W+:PIX_W];
    end
  end

  // Window: win[line][0..2] = columns x-1, x, x+1
  raw_t win[3][3];

  always_ff @(posedge clk) begin
    if (rd_adv == 1'b1) begin
      for (int r = 0; r < 3; r++) begin
        win[r][0] <= win[r][1];
        win[r][1] <= win[r][2];
        win[r][2] <= row_pix[r];
      end
    end
  end

  logic out_vld;  // the window holds output pixel x
  logic out_first;  // x = 0
  logic out_last;  // x = W-1
  logic out_xodd;  // x odd
  logic out_yodd;  // line odd

  always_ff @(posedge clk) begin
    if (rst == 1'b1) begin
      out_vld   <= 1'b0;
      out_first <= 1'b0;
      out_last  <= 1'b0;
      out_xodd  <= 1'b0;
      out_yodd  <= 1'b0;
    end else begin
      out_vld <= rd_adv & ~rd_none;
      if (rd_adv == 1'b1) begin
        out_first <= rd_one;
        out_last  <= rd_tail;
        out_xodd  <= ~out_xodd & ~rd_one;  // x = 0 when pixel 1 enters
        out_yodd  <= rd_odd;
      end
    end
  end

  //---------------------------------------------
  // Interpolation
  //---------------------------------------------
  function automatic logic [7:0] avg2(input raw_t a, input raw_t b);
    logic [PIX_W:0] s;
    s = (PIX_W + 1)'(a) + (PIX_W + 1)'(b);
    return 8'(s >> (PIX_W - 7));  // (a + b) / 2, top 8 bits
  endfunction

  function automatic logic [7:0] avg4(input raw_t a, input raw_t b, input raw_t c, input raw_t d);
    logic [PIX_W+1:0] s;
    s = (PIX_W + 2)'(a) + (PIX_W + 2)'(b) + (PIX_W + 2)'(c) + (PIX_W + 2)'(d);
    return 8'(s >> (PIX_W - 6));  // (a + b + c + d) / 4, top 8 bits
  endfunction

  raw_t lft[3];  // column x-1, mirrored at the left edge
  raw_t ctr[3];  // column x
  raw_t rgt[3];  // column x+1, mirrored at the right edge
  logic [7:0] plus;  // the 4 neighbours left, right, above, below
  logic [7:0] diag;  // the 4 diagonal neighbours
  logic [7:0] horiz;  // left and right
  logic [7:0] vert;  // above and below
  logic [7:0] own;  // the pixel itself
  logic [7:0] red, green, blue;
  logic [1:0] site;  // {line odd, x odd}

  always_comb begin
    for (int r = 0; r < 3; r++) begin
      lft[r] = (out_first == 1'b1) ? win[r][2] : win[r][0];
      ctr[r] = win[r][1];
      rgt[r] = (out_last == 1'b1) ? win[r][0] : win[r][2];
    end

    plus  = avg4(lft[1], rgt[1], ctr[0], ctr[2]);
    diag  = avg4(lft[0], rgt[0], lft[2], rgt[2]);
    horiz = avg2(lft[1], rgt[1]);
    vert  = avg2(ctr[0], ctr[2]);
    own   = ctr[1][PIX_W-1-:8];

    red   = '0;
    green = '0;
    blue  = '0;
    site  = {out_yodd, out_xodd};
    unique case (site)
      2'b00: begin  // B
        red   = diag;
        green = plus;
        blue  = own;
      end
      2'b01: begin  // G, on a B line
        red   = vert;
        green = diag;
        blue  = horiz;
      end
      2'b10: begin  // G, on an R line
        red   = horiz;
        green = diag;
        blue  = vert;
      end
      default: begin  // 2'b11: R
        red   = own;
        green = plus;
        blue  = diag;
      end
    endcase
  end

  logic [RGB_WIDTH-1:0] rgb_out1;

  always_ff @(posedge clk) begin
    if (rst == 1'b1) begin
      reading <= 1'b0;
    end else begin
      reading <= out_vld;
    end
  end

  always_ff @(posedge clk) begin
    if (out_vld == 1'b1) begin
      rgb_out1 <= {red, green, blue};
    end
  end

`ifdef PUZHI
  //this pattern of RGB is for HDMI out on Puzhi board
  assign rgb_out = {rgb_out1[7:0], rgb_out1[15:8], rgb_out1[23:16]};
`else
  //this pattern of RGB inversions is for CRUVI A
  assign rgb_out = {~rgb_out1[23:16], ~rgb_out1[15:8], rgb_out1[7:0]};
`endif

endmodule : raw2rgb

/*
------------------------------------------------------------------------------
Version History:
------------------------------------------------------------------------------
 2024/4/14 Armin Zunic: initial creation
 2026/12/8 one module for all RAW widths and lane counts; a line buffer is
           written from the first word and read only once written; pixels
           out in order; left and right edges mirrored
*/
