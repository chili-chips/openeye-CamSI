"""
MIPI CSI-2 camera model: drives the D-PHY data lanes of top (cam_dphy_dat).

Each packet is one D-PHY HS burst on every data lane:
  LP-11 (stop), LP-01, LP-00 (HS-prepare), HS-zero, sync 0xB8, packet
  bytes, HS-trail, LP-11.
Packet bytes go round-robin to the lanes: byte k on lane k % num_lane.
Long packets carry the data type of the format (DT_RAW) and the CSI-2
CRC-16 footer.

P and N are single-ended levels, 1 bit each (diff_t: P = bit 1, N = bit 0):
LP-xy is P = x, N = y; HS-1 is P=1 N=0, HS-0 is P=0 N=1. The clock lane is
continuous HS (driven by the bench), which CSI-2 allows.

dinvert[i] = 1: lane i has P and N swapped on the board (top_pkg DINVERT
bit i); the model swaps them, in LP and HS alike.

fault: None (compliant), or for the negative tests, on line packets only:
  'dt'  RAW6 data type (0x28) for RAW8 (else RAW8's 0x2A)
  'crc' CRC footer with one bit flipped
  'ecc' header ECC with one bit flipped
"""

import math

from cocotb.triggers import Timer

# CSI-2 data types
DT_FS, DT_FE, DT_EMBEDDED = 0x00, 0x01, 0x12
DT_RAW = {6: 0x28, 7: 0x29, 8: 0x2A, 10: 0x2B, 12: 0x2C, 14: 0x2D}

# Lane states (P << 1) | N
LP11, LP01, LP00 = 0b11, 0b01, 0b00
HS0, HS1 = 0b01, 0b10

SYNC = 0xB8


def csi2_crc16(data):
   """
   CSI-2 packet footer CRC: x^16+x^12+x^5+1, seed 0xFFFF, bytes LSB first,
   no final XOR. Sent LSB byte first.
   """
   crc = 0xFFFF
   for b in data:
      crc ^= b
      for _ in range(8):
         crc = (crc >> 1) ^ 0x8408 if crc & 1 else crc >> 1
   return crc


def swap_pn(s):
   return ((s & 1) << 1) | (s >> 1)


class CSI:
   def __init__(self, dut, signal, period_ns, fps_Hz, line_length, frame_length, frame_blank, num_lane, dinvert, raw=8, uniform_data=True, start_value=0x00, line_data=None, fault=None):
      """
      period_ns: one UI (half the D-PHY clock period).
      line_data: optional function (frame, line) -> the payload bytes of
      that line (line_length bytes); frame and line count from 0.
      """
      self.dut          = dut
      self.line_data    = line_data
      self.frame        = 0
      self.line         = 0
      self.signal       = signal
      self.period_ns    = period_ns
      self.ui_ps        = round(period_ns * 1000)
      self.fps_Hz       = fps_Hz
      self.line_length  = (
                          line_length if raw == 8 else
                          int(line_length * (5 / 4)) if raw == 10 else
                          int(line_length * (3 / 2)) if raw == 12 else
                          line_length
                          )
      self.frame_length = frame_length
      self.frame_blank  = frame_blank
      self.num_lane     = num_lane
      self.dinvert      = dinvert
      self.raw          = raw
      self.dt           = DT_RAW[raw]
      self.fault        = fault
      self.uniform_data = uniform_data
      self.start_value  = start_value
      self.temp_var     = (1_000_000_000 / fps_Hz) / (8 * period_ns)
      self.line_blank   = int(self.temp_var / (frame_length + frame_blank)) - int(self.line_length / num_lane)
      # a line (burst and LP-11 after it) lasts as many byte times as before
      # the LP states were modelled: payload bytes per lane + line_blank
      self.line_ui      = (int(self.line_length / num_lane) + self.line_blank) * 8

      # D-PHY HS burst timing, in UIs, with margin over the D-PHY limits
      # (global operation timing table): T_LPX >= 50 ns; T_HS-PREPARE
      # 40 ns + 4 UI .. 85 ns + 6 UI; T_HS-PREPARE + T_HS-ZERO >= 145 ns +
      # 10 UI; T_HS-TRAIL >= max(8 UI, 60 ns + 4 UI); T_HS-EXIT >= 100 ns
      ui = self.ui_ps / 1000
      self.n_lpx     = self.n_ui(60)
      self.n_prepare = self.n_ui(62.5 + 5 * ui)
      self.n_zero    = self.n_ui(145 + 10 * ui + 20) - self.n_prepare
      self.n_trail   = self.n_ui(max(8 * ui, 60 + 4 * ui) + 10)
      self.n_exit    = self.n_ui(120)

      self.lp11      = (1 << (2 * num_lane)) - 1  # all lanes LP-11
      self.started   = False
      self.signal.value = self.lp11

   def n_ui(self, ns):
      return math.ceil(ns * 1000 / self.ui_ps)

   def calculate_ecc(self, byte1, byte2, byte3):
      """
      Calculate the ECC for the given three bytes.
      The ECC is computed over the 24 bits formed by concatenating the three bytes.
      """
      data = (byte1 << 16) | (byte2 << 8) | byte3

      ecc = 0

      ecc_bit5 = ((data >> 10) & 1) ^ ((data >> 11) & 1) ^ ((data >> 12) & 1) ^ ((data >> 13) & 1) ^ ((data >> 14) & 1) ^ ((data >> 15) & 1) ^ ((data >> 16) & 1) ^ ((data >> 17) & 1) ^ ((data >> 18) & 1) ^ ((data >> 19) & 1) ^ ((data >> 21) & 1) ^ ((data >> 22) & 1) ^ ((data >> 23) & 1)
      ecc |= ecc_bit5 << 5

      ecc_bit4 = ((data >> 4) & 1) ^ ((data >> 5) & 1) ^ ((data >> 6) & 1) ^ ((data >> 7) & 1) ^ ((data >> 8) & 1) ^ ((data >> 9) & 1) ^ ((data >> 16) & 1) ^ ((data >> 17) & 1) ^ ((data >> 18) & 1) ^ ((data >> 19) & 1) ^ ((data >> 20) & 1) ^ ((data >> 22) & 1) ^ ((data >> 23) & 1)
      ecc |= ecc_bit4 << 4

      ecc_bit3 = ((data >> 1) & 1) ^ ((data >> 2) & 1) ^ ((data >> 3) & 1) ^ ((data >> 7) & 1) ^ ((data >> 8) & 1) ^ ((data >> 9) & 1) ^ ((data >> 13) & 1) ^ ((data >> 14) & 1) ^ ((data >> 15) & 1) ^ ((data >> 19) & 1) ^ ((data >> 20) & 1) ^ ((data >> 21) & 1) ^ ((data >> 23) & 1)
      ecc |= ecc_bit3 << 3

      ecc_bit2 = ((data >> 0) & 1) ^ ((data >> 2) & 1) ^ ((data >> 3) & 1) ^ ((data >> 5) & 1) ^ ((data >> 6) & 1) ^ ((data >> 9) & 1) ^ ((data >> 11) & 1) ^ ((data >> 12) & 1) ^ ((data >> 15) & 1) ^ ((data >> 18) & 1) ^ ((data >> 20) & 1) ^ ((data >> 21) & 1) ^ ((data >> 22) & 1)
      ecc |= ecc_bit2 << 2

      ecc_bit1 = ((data >> 0) & 1) ^ ((data >> 1) & 1) ^ ((data >> 3) & 1) ^ ((data >> 4) & 1) ^ ((data >> 6) & 1) ^ ((data >> 8) & 1) ^ ((data >> 10) & 1) ^ ((data >> 12) & 1) ^ ((data >> 14) & 1) ^ ((data >> 17) & 1) ^ ((data >> 20) & 1) ^ ((data >> 21) & 1) ^ ((data >> 22) & 1) ^ ((data >> 23) & 1)
      ecc |= ecc_bit1 << 1

      ecc_bit0 = ((data >> 0) & 1) ^ ((data >> 1) & 1) ^ ((data >> 2) & 1) ^ ((data >> 4) & 1) ^ ((data >> 5) & 1) ^ ((data >> 7) & 1) ^ ((data >> 10) & 1) ^ ((data >> 11) & 1) ^ ((data >> 13) & 1) ^ ((data >> 16) & 1) ^ ((data >> 20) & 1) ^ ((data >> 21) & 1) ^ ((data >> 22) & 1) ^ ((data >> 23) & 1)
      ecc |= ecc_bit0

      return ecc

   #---------------------------------------------------------------------
   # D-PHY: lane states of one HS burst, and driving them
   #---------------------------------------------------------------------
   def burst(self, packet):
      """The pin values (all lanes) of one HS burst, one per UI."""
      n = self.num_lane
      lanes = []
      for i in range(n):
         s = [LP01] * self.n_lpx + [LP00] * self.n_prepare + [HS0] * self.n_zero
         last = 0
         for b in [SYNC] + list(packet[i::n]):
            for k in range(8):
               last = (b >> k) & 1
               s.append(HS1 if last else HS0)
         s += [HS0 if last else HS1] * self.n_trail  # HS-trail: not the last bit
         lanes.append(s)
      length = max(map(len, lanes))
      vals = [0] * length
      for i, s in enumerate(lanes):
         s += [LP11] * (length - len(s))  # a shorter lane ends sooner
         if self.dinvert[i]:
            s = [swap_pn(x) for x in s]
         for t, x in enumerate(s):
            vals[t] |= x << (2 * i)
      return vals

   async def drive(self, vals):
      """Drives one value per UI; a run of equal values is one Timer."""
      i = 0
      while i < len(vals):
         j = i
         while j < len(vals) and vals[j] == vals[i]:
            j += 1
         self.signal.value = vals[i]
         await Timer((j - i) * self.ui_ps, unit='ps')
         i = j

   async def send_packet(self, dt, wc, payload=None, period_ui=0):
      """
      One packet in one HS burst, then LP-11 for T_HS-EXIT, or up to
      period_ui UIs from the start of the burst. payload=None: short packet
      (wc is its data field).
      """
      fault = self.fault if payload is not None else None
      if fault == 'dt':
         dt = DT_RAW[6] if dt != DT_RAW[6] else DT_RAW[8]
      hdr = [dt & 0x3F, wc & 0xFF, (wc >> 8) & 0xFF]  # virtual channel 0
      ecc = self.calculate_ecc(hdr[2], hdr[1], hdr[0])
      if fault == 'ecc':
         ecc ^= 0x01
      packet = hdr + [ecc]
      if payload is not None:
         assert len(payload) == wc
         crc = csi2_crc16(payload)
         if fault == 'crc':
            crc ^= 0x0001
         packet += list(payload) + [crc & 0xFF, crc >> 8]
      vals = self.burst(packet)
      vals += [self.lp11] * max(self.n_exit, period_ui - len(vals))
      await self.drive(vals)

   #---------------------------------------------------------------------
   # Payloads
   #---------------------------------------------------------------------
   def incrementing_payload(self, start_value):
      n = self.num_lane
      value0, value1, value2, value3 = (start_value,) * 4
      out = []
      for i in range(int(self.line_length / n)):
         out += [v & 0xFF for v in (value3, value2, value1, value0)[:n]]  # lane 0 first

         if (self.raw == 8):
            value0, value1, value2, value3 = map(lambda v: v + 1, (value0, value1, value2, value3))
         elif (self.raw == 10):
            if (i % 5 == 0):
               value1, value2, value3 = map(lambda v: v + 1, (value1, value2, value3))
            elif (i % 5 == 1):
               value0, value2, value3 = map(lambda v: v + 1, (value0, value2, value3))
            elif (i % 5 == 2):
               value0, value1, value3 = map(lambda v: v + 1, (value0, value1, value3))
            elif (i % 5 == 3):
               value0, value1, value2 = map(lambda v: v + 1, (value0, value1, value2))
            elif (i % 5 == 4):
               value0, value1, value2, value3 = map(lambda v: v + 1, (value0, value1, value2, value3))
         elif (self.raw == 12):
            if (i % 3 == 0):
               value2, value3 = map(lambda v: v + 1, (value2, value3))
            elif (i % 3 == 1):
               value0, value1 = map(lambda v: v + 1, (value0, value1))
            elif (i % 5 == 2):
               value0, value1, value2, value3 = map(lambda v: v + 1, (value0, value1, value2, value3))
      return out

   def line_payload(self, data):
      if self.line_data is not None:
         return [b & 0xFF for b in self.line_data(self.frame, self.line)]
      if self.uniform_data:
         return [data & 0xFF] * self.line_length
      return self.incrementing_payload(self.start_value)

   #---------------------------------------------------------------------
   # Packets and frames
   #---------------------------------------------------------------------
   def frame_number(self):
      return self.frame % 0xFFFF + 1  # 1, 2, ... (CSI-2: non-zero when used)

   async def start_frame(self):
      """Frame Start short packet."""
      if not self.started:  # the lanes in LP-11 before the first burst
         self.started = True
         await self.drive([self.lp11] * self.n_exit)
      await self.send_packet(DT_FS, self.frame_number())

   async def end_frame(self):
      """Frame End short packet."""
      await self.send_packet(DT_FE, self.frame_number())

   async def send_embedded_data(self, data):
      """Embedded 8-bit non-image data, line_length bytes of data."""
      await self.send_packet(DT_EMBEDDED, self.line_length, [data & 0xFF] * self.line_length,
                             self.line_ui)

   async def send_line(self, data):
      """One line: a long packet of the format's data type."""
      await self.send_packet(self.dt, self.line_length, self.line_payload(data), self.line_ui)

   async def send_frame(self, num_lines=5):
      """
      Coroutine to send a frame of num_lines lines (a full frame takes hours).
      """
      await self.start_frame()
      line_data = 0xFF  # Example data for a line

      for i in range(num_lines):  # (self.frame_length + self.frame_blank) for a full frame
         if i > 2:        # (self.frame_length - 1) instead of 2
            line_data = 0x11
         self.line = i
         await self.send_line(line_data)

      await self.end_frame()
      self.frame += 1

   async def run(self, num_frames, num_lines=5):
      """
      Coroutine to run the sequence of frame transmissions.
      """
      for _ in range(num_frames):
         await self.send_frame(num_lines)
