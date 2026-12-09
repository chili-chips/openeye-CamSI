# SPDX-FileCopyrightText: 2024 Chili.CHIPS*ba
#
# SPDX-License-Identifier: BSD-3-Clause

import hashlib
import json
import os

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer, FallingEdge
from cocotb.utils import get_sim_time
from cocotbext_csi import CSI

import fpga_pll

from cocotb.handle import Force, Release
from cocotb.triggers import with_timeout

try:
   from cocotbext.i2c import I2cMemory
except ImportError:  # only test_0 needs it
   I2cMemory = None


class OpenDrain:
   """Drives a bus line open-drain: 0 pulls it low (force), 1 lets it go
   (release)."""
   def __init__(self, sig):
      self.sig = sig
      self.low = False

   @property
   def value(self):
      return self.sig.value

   @value.setter
   def value(self, v):
      if self.low == bool(v):  # only on a change: Icarus 14 crashed on others
         self.sig.value = Release() if v else Force(0)
         self.low = not v

   def setimmediatevalue(self, v):
      self.value = v


class Sensor(I2cMemory if I2cMemory else object):
   """I2cMemory with its register pointer cleared at each start: 0.1.2 keeps
   bits of the previous pointer when it sets the high byte (its mask lacks
   the * 8)."""
   def handle_start(self):
      super().handle_start()
      self.ptr = 0


class NoStretch:
   """SCL of a device that never holds it low."""
   value = 1

   def setimmediatevalue(self, v):
      pass


@cocotb.test(skip=I2cMemory is None)
async def test_0(dut):
   """I2C: the master writes its register table to the sensor."""
   pllt = fpga_pll.fpga_pll(dut, 'top')
   pllh = fpga_pll.fpga_pll(dut, 'hdmi')
   cocotb.start_soon(Clock(dut.clk_ext, 10, unit="ns").start())

   # the sensor: 16-bit register addresses, at the RTL's slave address. It
   # pulls SDA where the master reads it (u_i2c IOBUF O): wired-AND with the
   # pad. It answers at once, so it does not stretch SCL
   sda, scl = dut.u_i2c.i2c_sda_di, dut.u_i2c.i2c_scl_di
   sensor = Sensor(sda=sda, sda_o=OpenDrain(sda), scl=scl, scl_o=NoStretch(),
                   addr=int(dut.u_i2c.SLAVE_ADDR.value), size=0x10000)

   dut.areset.value = 1
   await Timer(5000, unit='ns')
   dut.areset.value = 0
   await RisingEdge(dut.u_i2c.areset_n)

   # the table ($readmemh of I2C_INIT_MEM_FILE): {address, data, pause}
   table = [val(e) for e in dut.u_i2c.i2c_data_init]
   assert -1 not in table and any(table), 'the I2C register table is not loaded'

   await with_timeout(FallingEdge(dut.u_i2c.i2c_enable), 20, 'ms')
   await Timer(100, unit='us')

   expect = {}
   for e in table:  # a later write to a register wins
      expect[e >> 16] = (e >> 8) & 0xFF
   bad = [f'{a:04x}: {sensor.mem[a]:02x}, table {d:02x}'
          for a, d in expect.items() if sensor.mem[a] != d]
   dut._log.info(f'I2C: {len(table)} writes, {len(expect)} registers, {len(bad)} wrong')
   assert not bad, f'I2C registers wrong: {bad[:5]}'


async def drive_diff_clock(signal, period_ns):
   """
   Coroutine to drive a differential clock.
   """
   while True:
      signal.value = 0b10
      await Timer(period_ns / 2, unit='ns')
      signal.value = 0b01
      await Timer(period_ns / 2, unit='ns')


#=========================================================================
# CSI to HDMI: drive CSI frames, watch the video pipeline, check it
#=========================================================================
# Probes (present in all versions of the design): top's CSI words and ISP
# output, the async FIFO (u_rgb2hdmi.u_afifo) and the HDMI timing. Checks:
#  - CSI-Rx: every received line is the injected byte pattern
#  - ISP:    the de-Bayer output of each line equals a model of raw2rgb_8
#  - FIFO:   HDMI pops the pixels the ISP pushed, in order
#  - HDMI:   HSCREEN visible pixels per line, video not constant
# A summary (counts, hashes, first-event times) is logged and appended to
# $CSI_SUMMARY (JSON lines), to compare two versions of the design.

HFRAME  = 1687  # hdmi_pkg: HDMI_720P60 + HDMI2VGA
HSCREEN = 1280

def val(sig):
   try:
      return int(sig.value)
   except ValueError:  # X or Z (Icarus)
      return -1

def now_ns():
   return get_sim_time(unit='ns')


class VideoMonitor:
   def __init__(self, dut):
      self.dut = dut
      self.fifo = dut.u_rgb2hdmi.u_afifo
      self.csi_lines = []       # received CSI words, per line
      self.csi_frames = 0       # rising edges of csi_in_frame (FS)
      self.isp_lines = []       # ISP pixels (rgb_reading), per line
      self.pushes = [[]]        # FIFO pushes, per FIFO reset epoch
      self.pops = [[]]          # FIFO pops, per FIFO reset epoch
      self.hdmi_lines = []      # (hsync count, visible pixels) per line
      self.hsync_cycles = []    # hdmi_clk count at each hsync rising edge
      self.vsync_cycles = []
      self.first = {}           # first time of each event, ns
      cocotb.start_soon(self.csi_side())
      cocotb.start_soon(self.hdmi_side())

   def mark(self, name):
      if name not in self.first:
         self.first[name] = now_ns()

   async def csi_side(self):
      d, f = self.dut, self.fifo
      line, isp, in_line_q, reading_q, arst_q, in_frame_q = [], [], 0, 0, 1, 0
      while True:
         await RisingEdge(d.csi_byte_clk)
         if val(d.csi_word_valid) == 1:
            line.append(val(d.csi_word_data))
            self.mark('csi_word')
         in_line = val(d.csi_in_line)
         if in_line == 0 and in_line_q == 1 and line:
            self.csi_lines.append(line)
            line = []
         in_line_q = in_line
         in_frame = val(d.csi_in_frame)
         if in_frame == 1 and in_frame_q == 0:
            self.csi_frames += 1
         in_frame_q = in_frame

         reading = val(d.rgb_reading)
         if reading == 1:
            isp.append(val(d.rgb_pix))
            self.mark('isp_pixel')
         elif reading_q == 1:
            self.isp_lines.append(isp)
            isp = []
         reading_q = reading

         arst = val(f.srst_n_sclk)  # the FIFO's reset in this clock
         if arst == 0 and arst_q == 1:
            self.pushes.append([])
         arst_q = arst
         if val(f.wr) == 1 and arst == 1:
            self.pushes[-1].append(val(f.s_axis_tdata))
            self.mark('fifo_push')

   async def hdmi_side(self):
      d, f = self.dut, self.fifo
      cycle, rd_q, rd_epoch, arst_q, hs_q, vs_q, blank_q = 0, 0, 0, 1, 0, 0, 1
      vis, cut = [], False
      while True:
         await RisingEdge(d.hdmi_clk)
         cycle += 1
         arst = val(f.srst_n_mclk)  # the FIFO's reset in this clock
         if arst == 0 and arst_q == 1:
            self.pops.append([])
         arst_q = arst
         if rd_q == 1:  # the BRAM gives the data one clock after rd
            self.pops[rd_epoch].append(val(f.m_axis_tdata))
            self.mark('fifo_pop')
         rd_q, rd_epoch = val(f.rd) & arst, len(self.pops) - 1

         hs, vs = val(d.hdmi_hsync), val(d.hdmi_vsync)
         if hs == 1 and hs_q == 0:
            self.hsync_cycles.append(cycle)
         if vs == 1 and vs_q == 0:
            self.vsync_cycles.append(cycle)
         hs_q, vs_q = hs, vs

         if val(d.hdmi_reset_n) != 1:  # the camera frame start restarts HDMI
            cut = True
         blank = val(d.hdmi_blank)
         if blank == 0:
            vis.append(val(d.hdmi_pix))
         elif blank_q == 0:
            self.hdmi_lines.append((len(self.hsync_cycles), cut, vis))
            vis, cut = [], False
         blank_q = blank


def debayer_model(raw, num_lines):
   """
   raw2rgb_8 (2 lanes, PUZHI) on identical lines of raw pairs raw[k] (lane 0 =
   lane 1 = v_k). The line buffer misses the first pair of a line (the cycle
   that sets 'writing' does not write), so it holds w_k = v_k+1 at k < L-1.
   Returns, per line read, the expected ISP pixels 2..2L-3: pixel 2j+1 is
   the even formula on (w_j-1, w_j), pixel 2j+2 the odd one on (w_j, w_j+1).
   Not modelled: pixels 0, 1 (the previous line's registers) and 2L-2, 2L-1
   (entries L-1 and L, not written). The first pairs of a line read the line
   buffer that is being written in the same clocks, so they hold the line
   of the previous frame: the model fits from the second frame on.
   """
   def rgb(case, odd, a, b):
      # all line buffers hold the same line: line*_x0 = a, line*_x1 = b
      q = lambda x: x >> 2
      if case in (3, 1):   # lines 0/1/2 and 0/2/3
         if not odd: r, g, bl = (a>>1)+(b>>1), 2*q(a)+2*q(b), 2*(a>>1)
         else:       r, g, bl = b, q(a)+3*q(b), 2*q(a)+2*q(b)
      else:                # lines 1/2/3 and 0/1/3
         if not odd: r, g, bl = 2*q(a)+2*q(b), 3*q(a)+q(b), a
         else:       r, g, bl = 2*(b>>1), 2*q(a)+2*q(b), (a>>1)+(b>>1)
      return ((bl & 0xFF) << 16) | ((g & 0xFF) << 8) | (r & 0xFF)  # {B,G,R}

   L = len(raw)
   v = raw[1:]
   lines, case = [], 3   # line_not_read starts at 3 in each frame
   for _ in range(num_lines):
      px = []
      for idx in range(2, 2 * L - 2):
         if idx % 2 == 0:
            j = (idx - 2) // 2
            px.append(rgb(case, True, v[j], v[j+1]))
         else:
            j = (idx - 1) // 2
            px.append(rgb(case, False, v[j-1], v[j]))
      lines.append(px)
      case = (case + 1) % 4
   return lines


def check_frames(mon, raw_line, lines_per_frame, frames, tag):
   """Checks the last 'frames' frames; returns the summary."""
   errors = []
   L = len(raw_line)
   exp_word = [(v << 8) | v for v in raw_line]

   # CSI-Rx
   n_csi = frames * lines_per_frame
   csi = mon.csi_lines[-n_csi:]
   if len(csi) < n_csi:
      errors.append(f'CSI: {len(csi)} lines received, {n_csi} sent')
   for i, ln in enumerate(csi):
      if ln != exp_word:
         bad = next((k for k in range(min(len(ln), L)) if ln[k] != exp_word[k]), None)
         errors.append(f'CSI line {i}: {len(ln)} words, first difference at {bad}')

   # ISP: lines 2.. of a frame are read (rgb_valid once the line count,
   # counted at each line start, reaches 3); not the first frame of the
   # simulation (see debayer_model)
   isp_per_frame = lines_per_frame - 2
   model = debayer_model(raw_line, isp_per_frame)
   n_isp = min(frames, mon.csi_frames - 1) * isp_per_frame
   isp = mon.isp_lines[-n_isp:] if n_isp > 0 else []
   if n_isp <= 0:
      errors.append('ISP: not checked, it needs two frames')
   for i, ln in enumerate(isp):
      exp = model[i % isp_per_frame]
      if len(ln) != 2 * L:
         errors.append(f'ISP line {i}: {len(ln)} pixels, {2*L} expected')
      elif ln[2:2*L-2] != exp:
         bad = next(k for k in range(len(exp)) if ln[2+k] != exp[k])
         errors.append(f'ISP line {i}: pixel {bad+2} = {ln[2+bad]:06x}, model {exp[bad]:06x}')

   # FIFO: in each reset epoch, HDMI pops a prefix of what the ISP pushed
   n_push = sum(len(p) for p in mon.pushes)
   n_pop = sum(len(p) for p in mon.pops)
   for e, (pu, po) in enumerate(zip(mon.pushes, mon.pops)):
      if po != pu[:len(po)]:
         bad = next(k for k in range(len(po)) if k >= len(pu) or po[k] != pu[k])
         errors.append(f'FIFO epoch {e}: pop {bad} of {len(po)} differs from push ({len(pu)})')
   if len(mon.pushes) != len(mon.pops):
      errors.append(f'FIFO: {len(mon.pushes)} reset epochs on the CSI side, {len(mon.pops)} on HDMI')
   if n_pop == 0:
      errors.append('FIFO: no pixel reached HDMI')

   # HDMI (a line cut by the HDMI reset at a camera frame start is short)
   periods = [b - a for a, b in zip(mon.hsync_cycles, mon.hsync_cycles[1:])]
   widths = sorted({len(p) for _, cut, p in mon.hdmi_lines if not cut})
   if widths and widths != [HSCREEN]:
      errors.append(f'HDMI: visible pixels per line {widths}, {HSCREEN} expected')
   distinct = len({p for _, _, ln in mon.hdmi_lines for p in ln})
   if distinct < 16:
      errors.append(f'HDMI: only {distinct} distinct pixel values')

   def h(x):
      return hashlib.sha1(json.dumps(x).encode()).hexdigest()[:12]

   return {
      'test': tag,
      'csi_frames': mon.csi_frames,
      'csi_lines': len(mon.csi_lines),
      'isp_lines': len(mon.isp_lines),
      'fifo_epochs': [len(mon.pushes), len(mon.pops)],
      'fifo_pushes': n_push,
      'fifo_pops': n_pop,
      'fifo_pops_per_epoch': [len(p) for p in mon.pops],
      'hdmi_lines': len(mon.hdmi_lines),
      'hdmi_lines_cut': sum(c for _, c, _ in mon.hdmi_lines),
      'hsync_periods': sorted(set(periods)),
      'hsync_not_hframe': sum(p != HFRAME for p in periods),
      'hsync_first_cycles': mon.hsync_cycles[:3],
      'vsyncs': len(mon.vsync_cycles),
      'distinct_pixels': distinct,
      'hash_csi': h(mon.csi_lines),
      'hash_isp': h(mon.isp_lines),
      'hash_pops': h(mon.pops),
      'hash_hdmi_lines': h(mon.hdmi_lines),
      'first_ns': mon.first,
      'startup_ns': dict(STARTUP),
      'errors': errors,
   }


def report(dut, summary):
   for k, v in summary.items():
      dut._log.info(f'{k}: {v}')
   path = os.environ.get('CSI_SUMMARY')
   if path:
      with open(path, 'a') as fh:
         fh.write(json.dumps(summary) + '\n')
   assert not summary['errors'], f"{len(summary['errors'])} errors: {summary['errors'][:5]}"


STARTUP = {}  # first times (ns) at power-up: HDMI out of reset vs camera clock

async def startup_watch(dut):
   async def byte_clk():
      await RisingEdge(dut.csi_byte_clk)
      STARTUP['byte_clk_first'] = now_ns()
   cocotb.start_soon(byte_clk())
   hsyncs, hs_q, seen = 0, 0, set()
   while 'hdmi_reset_n_high' not in STARTUP:
      await RisingEdge(dut.hdmi_clk)
      STARTUP.setdefault('hdmi_clk_first', now_ns())
      seen.add(str(dut.hdmi_reset_n.value))
      STARTUP['hdmi_reset_n_values'] = sorted(seen)
      hs = val(dut.hdmi_hsync)
      hsyncs += (hs == 1 and hs_q == 0)
      hs_q = hs
      if val(dut.hdmi_reset_n) == 1:
         STARTUP['hdmi_reset_n_high'] = now_ns()
         STARTUP['hsyncs_before'] = hsyncs

async def csi_setup(dut):
   """Clocks, reset, D-PHY clock; returns the CSI BFM after cam_en."""
   cocotb.start_soon(startup_watch(dut))
   pllt = fpga_pll.fpga_pll(dut, 'top')
   pllh = fpga_pll.fpga_pll(dut, 'hdmi')
   cocotb.start_soon(Clock(dut.clk_ext, 10, unit="ns").start())

   dut.areset.value = 1
   await Timer(4999, unit='ns')
   dut.areset.value = 0

   await RisingEdge(dut.cam_en)

   # the build's lane count (top_pkg): 2 bits per lane on cam_dphy_dat
   num_lane = len(dut.cam_dphy_dat) // 2
   if num_lane == 4:
      diff_clock_period_ns = 1.388
      raw = 12
      dinvert = [0, 0, 0, 1]
      resolution_width = 1920
      resolution_height = 1080
   elif num_lane == 2:
      diff_clock_period_ns = 2.190
      raw = 8
      dinvert = [0, 0]   # PUZHI: DINVERT = 2'b00
      resolution_width = 1280
      resolution_height = 720
   else:
      raise ValueError(f"Unsupported num_lane configuration: {num_lane}")

   cocotb.start_soon(drive_diff_clock(dut.cam_dphy_clk, period_ns=diff_clock_period_ns))
   # the receiver leaves reset a few byte clocks after the D-PHY clock
   # starts (csi_rx_clk_det): a frame start sent sooner is lost
   await Timer(1, unit='us')

   csi = CSI(
      dut,
      dut.cam_dphy_dat,
      period_ns=diff_clock_period_ns / 2,
      fps_Hz=60,
      line_length=resolution_width,
      frame_length=resolution_height,
      frame_blank=130,
      num_lane=num_lane,
      dinvert=dinvert,
      raw=raw,
      uniform_data=False,
      start_value=0x01
   )
   assert num_lane == 2 and raw == 8, 'the checks model the 2-lane RAW8 build'
   raw_line = [(0x01 + k) & 0xFF for k in range(resolution_width // num_lane)]
   return csi, raw_line


CSI_LINES  = int(os.environ.get('CSI_LINES', '12'))   # lines per frame
CSI_FRAMES = int(os.environ.get('CSI_FRAMES', '2'))
DRAIN_US   = 40  # two HDMI lines, to empty the FIFO


@cocotb.test() #CSI to HDMI
async def test_1(dut):
   csi, raw_line = await csi_setup(dut)
   mon = VideoMonitor(dut)
   await csi.run(CSI_FRAMES, CSI_LINES)
   await Timer(DRAIN_US, unit='us')
   if os.environ.get('CSI_DUMP'):
      with open(os.environ['CSI_DUMP'], 'w') as fh:
         json.dump({'isp': mon.isp_lines, 'pushes': mon.pushes, 'pops': mon.pops,
                    'hdmi': mon.hdmi_lines}, fh)
   report(dut, check_frames(mon, raw_line, CSI_LINES, CSI_FRAMES, 'test_1'))


@cocotb.test() #CSI to HDMI, camera disabled and reset in a frame
async def test_2(dut):
   """
   Frame 1 clean; frame 2 with cam_en low from line 2 for one line; frame 3
   with areset in line 2 (cam_en drops with it and comes back after
   clkrst_gen's delay); frame 4 must come through clean.
   """
   csi, raw_line = await csi_setup(dut)
   mon = VideoMonitor(dut)
   line_ns = (csi.line_length / csi.num_lane + csi.line_blank) * 8 * csi.period_ns
   cam_en = dut.u_clkrst_gen.cam_en
   log = {}

   await csi.run(1, CSI_LINES)

   async def disable_cam():
      await Timer(round(2.5 * line_ns), unit='ns')
      cam_en.value = 0
      log['cam_en_low_ns'] = now_ns()
      await Timer(round(line_ns), unit='ns')
      cam_en.value = 1
      log['cam_en_high_ns'] = now_ns()
   cocotb.start_soon(disable_cam())
   await csi.run(1, CSI_LINES)

   async def pulse_reset():
      await Timer(round(2.5 * line_ns), unit='ns')
      dut.areset.value = 1
      log['areset_ns'] = now_ns()
      await Timer(1, unit='us')
      dut.areset.value = 0
   cocotb.start_soon(pulse_reset())
   await csi.run(1, CSI_LINES)

   if val(dut.cam_en) == 0:
      await RisingEdge(dut.cam_en)
   log['cam_en_back_ns'] = now_ns()
   await Timer(round(2 * line_ns), unit='ns')
   await csi.run(1, CSI_LINES)
   await Timer(DRAIN_US, unit='us')
   summary = check_frames(mon, raw_line, CSI_LINES, 1, 'test_2')
   summary['events_ns'] = log
   report(dut, summary)
