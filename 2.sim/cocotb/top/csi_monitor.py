# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause

"""
CSI-2 monitor: decodes the D-PHY lanes at top's pins (cam_dphy_dat) and
checks what a CSI-2 receiver would. Written apart from the camera model
(cocotbext_csi.py): it shares no code with it.

Per lane (P and N single-ended, 1 bit each; dinvert[i] = P/N swapped):
  - SoT: LP-11, LP-01, LP-00, then HS; LP-11 >= T_HS-EXIT between bursts,
    LP-01 >= T_LPX, LP-00 (T_HS-PREPARE) and HS-zero within D-PHY limits
  - sync byte 0xB8 after the HS-zero
  - EoT: HS-trail (the inverse of the last bit) >= T_HS-TRAIL, then LP-11
Per packet (lanes merged, byte k from lane k % num_lane):
  - header ECC, virtual channel 0
  - long packets: data type of the configured format (or embedded data),
    CRC-16 footer
  - short packets: FS and FE alternate, FE has the frame number of its FS

Limits: LP-01 and HS-0 (and LP-10 and HS-1) are the same 1-bit levels, so
the monitor tells LP from HS by the sequence only, not by voltage. The
clock lane is not checked (continuous HS clock).

check() raises the error class of the errors found: CsiEccError,
CsiDtError, CsiCrcError, CsiLpError, CsiPacketError; CsiError if several
kinds.
"""

import cocotb
from cocotb.utils import get_sim_time


class CsiError(Exception):
   pass

class CsiEccError(CsiError):
   pass

class CsiDtError(CsiError):
   pass

class CsiCrcError(CsiError):
   pass

class CsiLpError(CsiError):
   pass

class CsiPacketError(CsiError):
   pass

ERROR_CLASS = {'ecc': CsiEccError, 'dt': CsiDtError, 'crc': CsiCrcError,
               'lp': CsiLpError, 'packet': CsiPacketError}

# CSI-2 data types
FORMAT_DT = {6: 0x28, 7: 0x29, 8: 0x2A, 10: 0x2B, 12: 0x2C, 14: 0x2D}
DT_EMBEDDED = 0x12

# Header ECC: data bits D0..D23 that feed each parity bit P0..P5 (CSI-2
# header ECC table; D0 = bit 0 of the data identifier)
ECC_BITS = [
   (0, 1, 2, 4, 5, 7, 10, 11, 13, 16, 20, 21, 22, 23),
   (0, 1, 3, 4, 6, 8, 10, 12, 14, 17, 20, 21, 22, 23),
   (0, 2, 3, 5, 6, 9, 11, 12, 15, 18, 20, 21, 22),
   (1, 2, 3, 7, 8, 9, 13, 14, 15, 19, 20, 21, 23),
   (4, 5, 6, 7, 8, 9, 16, 17, 18, 19, 20, 22, 23),
   (10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23),
]

def header_ecc(d24):
   return sum((sum((d24 >> b) & 1 for b in bits) & 1) << p for p, bits in enumerate(ECC_BITS))


def crc16_serial(data):
   """
   CSI-2 CRC-16 as a serial LFSR: x^16+x^12+x^5+1, seed 0xFFFF, each byte
   LSB first.
   """
   crc = 0xFFFF
   for byte in data:
      for k in range(8):
         fb = ((byte >> k) ^ crc) & 1
         crc >>= 1
         if fb:
            crc ^= 0x8408  # x^16+x^12+x^5+1, bit-reversed
   return crc

# The two checksum examples of the CSI-2 specification (packet data, CRC)
assert crc16_serial(bytes.fromhex('FF000002B9DCF372BBD4B85AC875C27C81F805DFFF000001')) == 0x00F0
assert crc16_serial(bytes.fromhex('FF0000001EF01EC74F8278C582E08C70D23C78E9FF000001')) == 0xE569


LP11, LP01, LP00, LP10 = 0b11, 0b01, 0b00, 0b10
HS0, HS1 = 0b01, 0b10
NAME = {LP11: 'LP-11', LP01: 'LP-01/HS-0', LP00: 'LP-00', LP10: 'LP-10/HS-1'}
SYNC_BITS = [(0xB8 >> k) & 1 for k in range(8)]


class CsiMonitor:
   def __init__(self, clk, dat, num_lane, raw, dinvert, log=None):
      self.clk, self.dat, self.n = clk, dat, num_lane
      self.dt = FORMAT_DT[raw]
      self.dinvert = dinvert
      self.log = log
      self.errors = []          # (kind, message)
      self.counts = {'bursts': 0, 'fs': 0, 'fe': 0, 'long': 0, 'short_other': 0}
      self.in_frame = False
      self.frame_number = None
      self.lanes = [{'mode': 'init'} for _ in range(num_lane)]
      self.pending = [None] * num_lane
      cocotb.start_soon(self.run())

   def error(self, kind, msg):
      msg = f'{get_sim_time(unit="ns"):.0f} ns: {msg}'
      self.errors.append((kind, msg))
      if self.log and len(self.errors) <= 10:
         self.log.warning(f'CSI-2 monitor: {msg}')

   def ns(self, n_ui):
      return n_ui * self.ui_ps / 1000

   #---------------------------------------------------------------------
   async def run(self):
      # the UI: half a period of the (continuous) clock lane
      await self.clk.value_change
      t = get_sim_time(unit='ps')
      await self.clk.value_change
      self.ui_ps = get_sim_time(unit='ps') - t
      ui = self.ui_ps / 1000
      self.min_lpx = 50
      self.prepare = (40 + 4 * ui, 85 + 6 * ui)
      self.min_prep_zero = 145 + 10 * ui
      self.min_trail = max(8 * ui, 60 + 4 * ui)
      self.min_exit = 100

      cur = [self.lane_state(i) for i in range(self.n)]
      t0 = [get_sim_time(unit='ps')] * self.n
      for i in range(self.n):  # already in LP-11 (stop): ready for a SoT
         if cur[i] == LP11:
            self.lanes[i] = {'mode': 'stop', 'first': True}
      while True:
         await self.dat.value_change
         t = get_sim_time(unit='ps')
         for i in range(self.n):
            s = self.lane_state(i)
            if s != cur[i]:
               n_ui = round((t - t0[i]) / self.ui_ps)
               self.lane(i, cur[i], n_ui, s)
               cur[i], t0[i] = s, t

   def lane_state(self, i):
      try:
         v = int(self.dat.value)
      except ValueError:
         v = 0
      s = (v >> (2 * i)) & 3
      return ((s & 1) << 1) | (s >> 1) if self.dinvert[i] else s

   #---------------------------------------------------------------------
   def lane_error(self, i, kind, msg, new):
      self.error(kind, f'lane {i}: {msg}')
      if self.pending[i] is None:
         self.pending[i] = 'bad'
         self.merge()
      self.lanes[i] = {'mode': 'stop', 'first': True} if new == LP11 else {'mode': 'init'}

   def lane(self, i, old, n_ui, new):
      """Lane i was in state old for n_ui UIs and is now in state new."""
      L = self.lanes[i]
      m = L['mode']
      if m == 'init':
         if new == LP11:
            self.lanes[i] = {'mode': 'stop', 'first': True}
      elif m == 'stop':  # LP-11 ended
         if new != LP01:
            return self.lane_error(i, 'lp', f'LP-11 to {NAME[new]}, LP-01 expected', new)
         if not L['first'] and self.ns(n_ui) < self.min_exit:
            self.error('lp', f'lane {i}: LP-11 {self.ns(n_ui):.1f} ns, T_HS-EXIT >= {self.min_exit} ns')
         self.lanes[i] = {'mode': 'lpx'}
      elif m == 'lpx':  # LP-01 ended
         if new != LP00:
            return self.lane_error(i, 'lp', f'LP-01 to {NAME[new]}, LP-00 expected', new)
         if self.ns(n_ui) < self.min_lpx:
            self.error('lp', f'lane {i}: LP-01 {self.ns(n_ui):.1f} ns, T_LPX >= {self.min_lpx} ns')
         self.lanes[i] = {'mode': 'prep'}
      elif m == 'prep':  # LP-00 ended
         if new != HS0:
            return self.lane_error(i, 'lp', f'LP-00 to {NAME[new]}, HS-0 expected', new)
         lo, hi = self.prepare
         if not lo <= self.ns(n_ui) <= hi:
            self.error('lp', f'lane {i}: T_HS-PREPARE {self.ns(n_ui):.1f} ns, {lo:.1f}..{hi:.1f} expected')
         self.lanes[i] = {'mode': 'hs', 'prep': n_ui, 'bits': []}
      elif m == 'hs':  # an HS bit run ended
         L['bits'] += [1 if old == HS1 else 0] * n_ui
         if new == LP11:
            self.end_of_burst(i, L)
            self.lanes[i] = {'mode': 'stop', 'first': False}
         elif new == LP00:
            self.lane_error(i, 'lp', 'LP-00 in an HS burst', new)

   def end_of_burst(self, i, L):
      bits = L['bits']
      z = bits.index(1) if 1 in bits else len(bits)
      if z < 3 or bits[z - 3:z + 5] != SYNC_BITS:
         self.error('lp', f'lane {i}: no sync byte 0xB8 after the HS-zero')
         self.pending[i] = 'bad' if self.pending[i] is None else self.pending[i]
         return self.merge()
      zero = z - 3
      if self.ns(L['prep'] + zero) < self.min_prep_zero:
         self.error('lp', f'lane {i}: T_HS-PREPARE + T_HS-ZERO {self.ns(L["prep"] + zero):.1f} ns, '
                          f'>= {self.min_prep_zero:.1f} ns expected')
      if self.pending[i] is not None:
         self.error('lp', f'lane {i}: a burst while other lanes have not ended theirs')
         return
      self.pending[i] = bits[z + 5:]
      self.merge()

   #---------------------------------------------------------------------
   def merge(self):
      """All lanes have ended a burst: the packet."""
      if any(p is None for p in self.pending):
         return
      lanes, self.pending = self.pending, [None] * self.n
      self.counts['bursts'] += 1
      if 'bad' in lanes:
         return
      n = self.n

      def byte(k):
         b = lanes[k % n][8 * (k // n):8 * (k // n) + 8]
         return sum(v << j for j, v in enumerate(b)) if len(b) == 8 else None

      hdr = [byte(k) for k in range(4)]
      if None in hdr:
         return self.error('packet', 'burst shorter than a packet header')
      di, wc_l, wc_h, ecc = hdr
      wc, dt, vc = wc_l | (wc_h << 8), di & 0x3F, di >> 6
      total = 4 + (wc + 2 if dt >= 0x10 else 0)

      # EoT: after its last byte, each lane sends HS-trail, then LP-11
      for i in range(n):
         nbytes = len(range(i, total, n))
         rest = lanes[i][8 * nbytes:]
         if len(lanes[i]) < 8 * nbytes:
            return self.error('packet', f'lane {i}: {len(lanes[i]) // 8} bytes, {nbytes} expected '
                                        f'(DT {dt:#04x}, WC {wc})')
         last = lanes[i][8 * nbytes - 1] if nbytes else 0
         if any(b == last for b in rest):
            self.error('lp', f'lane {i}: HS-trail is not the inverse of the last bit')
         elif self.ns(len(rest)) < self.min_trail:
            self.error('lp', f'lane {i}: HS-trail {self.ns(len(rest)):.1f} ns, '
                             f'>= {self.min_trail:.1f} ns expected')

      exp_ecc = header_ecc(di | (wc_l << 8) | (wc_h << 16))
      if ecc != exp_ecc:
         self.error('ecc', f'header ECC {ecc:#04x}, {exp_ecc:#04x} expected (DT {dt:#04x}, WC {wc})')
      if vc:
         self.error('packet', f'virtual channel {vc}, 0 expected')

      if dt >= 0x10:  # long packet
         self.counts['long'] += 1
         if dt not in (self.dt, DT_EMBEDDED):
            self.error('dt', f'long packet DT {dt:#04x}, {self.dt:#04x} expected for the format')
         if not self.in_frame:
            self.error('packet', f'long packet DT {dt:#04x} outside FS..FE')
         payload = [byte(4 + k) for k in range(wc)]
         footer = byte(4 + wc) | (byte(5 + wc) << 8)
         crc = crc16_serial(payload)
         if footer != crc:
            self.error('crc', f'CRC footer {footer:#06x}, {crc:#06x} expected (DT {dt:#04x}, WC {wc})')
      elif dt == 0x00:  # FS
         self.counts['fs'] += 1
         if self.in_frame:
            self.error('packet', 'FS in a frame (no FE)')
         self.in_frame, self.frame_number = True, wc
      elif dt == 0x01:  # FE
         self.counts['fe'] += 1
         if not self.in_frame:
            self.error('packet', 'FE without FS')
         elif wc != self.frame_number:
            self.error('packet', f'FE frame number {wc}, FS had {self.frame_number}')
         self.in_frame = False
      else:
         self.counts['short_other'] += 1

   #---------------------------------------------------------------------
   def check(self):
      """Raises the error class of the errors found."""
      if not self.counts['bursts']:
         self.error('packet', 'no HS burst seen')
      if self.errors:
         kinds = {k for k, _ in self.errors}
         cls = ERROR_CLASS[kinds.pop()] if len(kinds) == 1 else CsiError
         raise cls(f'{len(self.errors)} CSI-2 errors, first: {self.errors[0][1]}')
