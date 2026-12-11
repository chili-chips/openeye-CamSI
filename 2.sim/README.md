This is a brief description of our cocoTB sim setup, with instructions on how to run it, set it up in different configuration, and view the waveforms. Additionally, links to relevant resources, tools and issues are included.

---

## Sim Overview

### Verilog Sources
- The Makefile reads the source file list from `${HW_SRC}/top.filelist` to locate and compile all required Verilog source files.

### Testbench
- Python testbench file: `test_top.py`
  - Includes clocks, resets, transactors, BFMs (Bus Functional Models), and checkers.

### Key Makefile Variables

- **WAVES**:
  - `1` to enable waveform generation.
  - `0` to disable waveform generation (default: off).
    
- **SIM**:
  - Selects the simulator: `verilator` (default) or `icarus`.
    
- **TESTCASE**:
  - The test to run: `test_0` to `test_5` (default: `test_0`).

- **CSI_LINES**, **CSI_FRAMES**:
  - Lines per CSI frame (default: `12`) and frames (default: `2`) of `test_1`. `test_2` sends 4 frames of `CSI_LINES`.

- **CSI_SUMMARY**:
  - If set, `test_1` and `test_2` append their summary (counts, hashes of the captured data, first-event times) to this file as one JSON line, to compare two versions of the design.

---

## Running the Simulation

Requirements: cocotb 2.x, and Verilator 5 or Icarus Verilog 12 or newer. Both run `test_0` to `test_2`; `test_3` to `test_5` were run with Verilator.

Run from `2.sim/cocotb/top`:

```bash
make TESTCASE=test_1                  # Verilator (default)
make TESTCASE=test_1 SIM=icarus
make TESTCASE=test_2 WAVES=1          # with a waveform
```
- **Waveform Output**: `dump.fst` (Verilator), `sim_build/top.fst` (Icarus). Open them in [WaveCrux](https://wavecrux.app); [`wavecrux/`](cocotb/top/wavecrux) has ready-made sessions with short dumps of `test_0`, `test_1` and the CSI-2 fault tests, and their expected packets.
- With both simulators in one directory, give each its own build: `SIM_BUILD=sim_build.icarus`.
- The Makefile copies the I2C register tables (`1.hw/lib/ip/i2c_master/*.mem`) here: `$readmemh` in `i2c_top` opens `I2C_INIT_MEM_FILE` (`top_pkg.sv`) by name, from the directory the simulator runs in.

The Xilinx primitives come from `2.sim/verilator/models/xilinx.unisim.CHILI.v` (as for the Verilator bench in `2.sim/verilator`), plus `glbl` from `2.sim/models/no-change`. The Makefile defines `COCOTB_SIM` (cocotb 2 no longer does), which the RTL uses for the PLL clocks driven from cocotb (`fpga_pll.py`), and sets a 1 ps time unit and precision, as in the Xilinx models.

---

## Verilator bench (`2.sim/verilator`)

`top` in an SV testbench (`tb.sv`), on Verilator 5 with `--timing`. Run from `2.sim/verilator`:

```bash
make sim     # build into output/ and run; log in output/sim.log, wave in output/wave.fst
make wave    # open output/wave.fst in WaveCrux (sessions wave.TOP and wave.CSI)
```
- The bench drives the board clock, releases reset after 1 us, and drives the D-PHY clock lane (456 MHz); the data lanes stay idle (CSI packets: use the cocotb bench).
- An I2C sensor model ACKs every byte and records the writes.
- `MMCME2_BASE` in `models/xilinx.unisim.CHILI.v` is a behavioural model: clocks from its parameters, `LOCKED` after 64 input cycles.
- The Makefile copies the I2C register tables into `output/`, where `i2c_top` opens them by name.
- Checks: the I2C master writes the whole table (`I2C_INIT_MEM_FILE`, in order, at the sensor address), `cam_en` is high, HDMI lines run, the CSI byte clock runs. The run stops 50 us after the last I2C write (about 2.5 ms simulated, under a minute with the build), and prints `PASS`, or `FAIL` with exit code 1. `output/Vtb +run_sim_us=N` sets the time limit (default 15000).

## XSIM bench (`2.sim/xsim/ip_models`)

Checks the Xilinx `ISERDESE2` in `csi_rx_phy_dat` against the model in `tb.sv`, the 8:1 deserialiser that `ISERDES_SIM_MODEL` implements. Needs Vivado (tested with 2026.2):

```bash
source <Vivado>/settings64.sh   # sets XILINX_VIVADO; or make XILINX=<Vivado>
make                            # prints PASS or FAIL
make clean
```

---

## BFMs (Bus Functional Models)

### I2C BFM
- Repository: [cocotbext-i2c](https://github.com/alexforencich/cocotbext-i2c)
- Important Notes:
  - Only `test_0` needs it: without it, `test_0` is skipped.
  - Install: `pip install cocotbext-i2c` (0.1.2 on PyPI).
### Related Issues
- Discussions about I2C simulation can be found in the following GitHub issues:
  - [Issue #12](https://github.com/chili-chips-ba/openeye-CamSI/issues/12)
  - [Issue #14](https://github.com/chili-chips-ba/openeye-CamSI/issues/14)

---
## Testcases

### `test_0 - I2C`

- **Purpose**: The I2C master writes its register table to the sensor.

- **Description**:
  - The sensor is a cocotbext-i2c `I2cMemory` at the address of `top_pkg.sv`, with 16-bit register addresses. It pulls SDA low where the master reads it (forced; for Verilator, `i2c.vlt` makes that net forceable); it does not stretch SCL.
  - Checks that the table (`I2C_INIT_MEM_FILE`) is loaded and that, once the master is done, every register holds its last value in the table.

- **Waves**:
  - WaveCrux: [`wavecrux/i2c.i2c.wavecrux`](cocotb/top/wavecrux/i2c.i2c.wavecrux) (File > Open) shows the I2C master with its dump.

---

### `test_1 - CSI`

- **Purpose**: Sends CSI frames into `top` and checks the video path from the D-PHY lanes to the HDMI timing.

- **Description**:
  - Implements a CSI model defined in [`cocotbext_csi.py`](https://github.com/chili-chips/openeye-CamSI/blob/main/2.sim/cocotb/top/cocotbext_csi.py).
  - Dynamically generates a differential clock signal and feeds it into the simulation.
  - Frames are sent using the CSI class to replicate camera data streams, testing system behavior with realistic inputs.
  - Supports the following Key Parameters:
     - `num_lane`: Number of data lanes (e.g., 2 or 4).
     - `raw`: Bit depth of pixel data (e.g., 8, 12).
     - `line_length` and `frame_length`: Define the resolution of the simulated frames (e.g., 1280x720 or 1920x1080).
     - `fps_Hz`: Frames per second (e.g., 60 Hz).
  - The lane count, bit depth and resolution follow the build (`top_pkg.sv`). The checks model the default 2-lane RAW8 build.
  - Each line of each frame carries its own random bytes (`line_bytes`, the same in every run). Checks:
     - CSI-Rx: every received line equals the sent bytes.
     - ISP: every output line, all its pixels, equals `debayer_model`, written from the de-Bayer spec in the header of [`raw2rgb.sv`](../1.hw/isp/raw2rgb.sv): lines 1 to N-2 of every frame, the first frame too.
     - FIFO: HDMI reads the pixels the ISP wrote, in order.
     - HDMI: 1280 visible pixels per line (except a line cut by the restart at a camera frame start), video not constant.
     - CSI-2: the monitor (below) finds no error, and counts the FS, FE and line packets sent.
  - Further details and discussions about this test can be found in [Issue #19](https://github.com/chili-chips-ba/openeye-CamSI/issues/19).
    
- **Waves**:
  - WaveCrux sessions in [`wavecrux/`](cocotb/top/wavecrux): `lanes` (D-PHY lanes to aligned words), `packets` (headers, ECC, payload) and `video` (ISP, FIFO, HDMI), with a short dump of this test. The D-PHY lanes at a frame start:
    ![CSI-2 lanes in WaveCrux](cocotb/top/wavecrux/wavecrux-csi-lanes.png)

### `test_2 - CSI, camera disable and reset`

- Frame 1 clean; in frame 2, `cam_en` goes low for one line; in frame 3, `areset` pulses (the camera is disabled until `clkrst_gen` enables it again); frame 4 must pass the `test_1` checks.

### CSI-2 camera model and monitor

The camera model (`cocotbext_csi.py`) sends compliant CSI-2 ([issue #1](https://github.com/chili-chips/openeye-CamSI/issues/1)):
- Data type of the format: RAW8 0x2A (RAW6 0x28 to RAW14 0x2D), FS 0x00, FE 0x01 (with a frame number), embedded data 0x12.
- CRC-16 footer on long packets: x^16+x^12+x^5+1, seed 0xFFFF, bytes LSB first, sent LSB byte first. Checked against the two checksum examples of the CSI-2 specification (CRC 0x00F0 and 0xE569).
- One D-PHY HS burst per packet on every data lane: LP-11, LP-01, LP-00, HS-zero, sync 0xB8, packet, HS-trail, LP-11, with timings inside the D-PHY limits. P and N are single-ended 1-bit levels. A line lasts as long as before.

The receiver's ports are differential only (`IBUFDS`; its model is `O = I & ~IB`), with no LP input. It sees LP-11, LP-01 and LP-00 as 0, like the HS-zero. The clock lane stays continuous HS, which CSI-2 allows and the receiver needs for its byte clock.

The monitor (`csi_monitor.py`, no code shared with the model) decodes the lanes at `top`'s pins and checks: the LP/SoT sequence and its timings, the sync byte, HS-trail and EoT, header ECC, the data type of the build's format, the CRC footer, FS/FE order and frame numbers. It cannot tell LP-01 from HS-0 by level (both are P=0, N=1), only by the sequence. The receiver itself does not check the data type or the CRC.

### `test_3`, `test_4`, `test_5` - monitor negative tests

The model sends 1 frame of 2 lines with a fault in every line packet. Each test passes only if the monitor raises that error and no other:
- `test_3`: data type 0x28 (RAW6) for RAW8: `CsiDtError`.
- `test_4`: one bit flipped in the CRC footer: `CsiCrcError`.
- `test_5`: one bit flipped in the header ECC: `CsiEccError`.

### Performance
A frame of 12 lines is about 0.25 ms of simulated time. `test_0` (2.2 ms) takes about 10 s with Verilator and 40 s with Icarus. `test_1` takes about 20 s with Verilator and 40 s with Icarus, `test_2` about 30 s and 60 s; `test_3` to `test_5` about 1 s each with Verilator. A full 720-line frame is far longer: keep `CSI_LINES` small.

---

## Future Improvements
- Adding more test cases for comprehensive validation.
- Expanding waveform analysis to include automated signal checks.

---

For any issues or further inquiries, please consult the source code documentation or reach out to the development team.

