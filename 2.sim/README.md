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
  - The test to run: `test_0`, `test_1` or `test_2` (default: `test_0`).

- **CSI_LINES**, **CSI_FRAMES**:
  - Lines per CSI frame (default: `12`) and frames (default: `2`) of `test_1`. `test_2` sends 4 frames of `CSI_LINES`.

- **CSI_SUMMARY**:
  - If set, `test_1` and `test_2` append their summary (counts, hashes of the captured data, first-event times) to this file as one JSON line, to compare two versions of the design.

---

## Running the Simulation

Requirements: cocotb 2.x, and Verilator 5 or Icarus Verilog 12 or newer. Both run all three tests.

Run from `2.sim/cocotb/top`:

```bash
make TESTCASE=test_1                  # Verilator (default)
make TESTCASE=test_1 SIM=icarus
make TESTCASE=test_2 WAVES=1          # with a waveform
```
- **Waveform Output**: `dump.fst` (Verilator), `sim_build/top.fst` (Icarus)
- With both simulators in one directory, give each its own build: `SIM_BUILD=sim_build.icarus`.
- The Makefile copies the I2C register tables (`1.hw/lib/ip/i2c_master/*.mem`) here: `$readmemh` in `i2c_top` opens `I2C_INIT_MEM_FILE` (`top_pkg.sv`) by name, from the directory the simulator runs in.

The Xilinx primitives come from `2.sim/verilator/models/xilinx.unisim.CHILI.v` (as for the Verilator bench in `2.sim/verilator`), plus `glbl` from `2.sim/models/no-change`. The Makefile defines `COCOTB_SIM` (cocotb 2 no longer does), which the RTL uses for the PLL clocks driven from cocotb (`fpga_pll.py`), and sets a 1 ps time unit and precision, as in the Xilinx models.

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
  - A pre-saved setup file `i2c.gtkw` is available to load signals of interest for the I2C simulation.
  ![image](https://github.com/user-attachments/assets/0be99641-83e6-4fe7-81b0-b95b1fe30103)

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
  - Further details and discussions about this test can be found in [Issue #19](https://github.com/chili-chips-ba/openeye-CamSI/issues/19).
    
- **Waves**:
  - For displaying signals with GTKWave, several pre-saved setup files (`.gtkw`) are available.
  - Files start with `csi-2`, such as `csi-2-raw2rgb-fifo-hdmi.gtkw` and others, which are tailored for different aspects of the CSI simulation.
![image](https://github.com/user-attachments/assets/6c9a0550-f813-497e-a549-d8e029ce2905)
![image](https://github.com/user-attachments/assets/c0711eeb-5564-469e-994e-f13cfba606f8)

### `test_2 - CSI, camera disable and reset`

- Frame 1 clean; in frame 2, `cam_en` goes low for one line; in frame 3, `areset` pulses (the camera is disabled until `clkrst_gen` enables it again); frame 4 must pass the `test_1` checks.

### Performance
A frame of 12 lines is about 0.25 ms of simulated time. `test_0` (2.2 ms) takes about 10 s with Verilator and 40 s with Icarus. `test_1` takes about 20 s with Verilator and 40 s with Icarus, `test_2` about 30 s and 60 s. A full 720-line frame is far longer: keep `CSI_LINES` small.

---

## Future Improvements
- Adding more test cases for comprehensive validation.
- Expanding waveform analysis to include automated signal checks.

---

For any issues or further inquiries, please consult the source code documentation or reach out to the development team.

