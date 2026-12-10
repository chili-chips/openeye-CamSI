<!--
SPDX-FileCopyrightText: 2026 Chili.CHIPS

SPDX-License-Identifier: CERN-OHL-P-2.0
-->

# WaveCrux views and CSI-2 fixtures

Short dumps of the cocotb bench, with [WaveCrux](https://wavecrux.app) sessions (File > Open) and the packets the camera model sent. They are a test ground for CSI-2 and D-PHY decoders: a clean link and three faults, each with its expected values.

| Dump | Test | What was sent | Sessions |
|---|---|---|---|
| `csi-2lane-raw8.fst` | `test_1`, `CSI_LINES=8 CSI_FRAMES=2` | 2 frames of 8 lines: FS, 8 line packets, FE each; checked from the lanes to HDMI | `lanes`, `packets`, `video` |
| `csi-dt-error.fst` | `test_3` | 1 frame of 2 lines, data type 0x28 (RAW6) for RAW8 (0x2A) | `lanes`, `packets` |
| `csi-crc-error.fst` | `test_4` | 1 frame of 2 lines, CRC footer with bit 0 flipped | `lanes`, `packets` |
| `csi-ecc-error.fst` | `test_5` | 1 frame of 2 lines, header ECC with bit 0 flipped | `lanes`, `packets` |
| `i2c.fst` | `test_0` | the sensor set-up over I2C | `i2c` |

The faults are in the line packets only; FS and FE are correct. Each test passes only if the CSI-2 monitor ([`csi_monitor.py`](../csi_monitor.py)) raises that one error.

## The link

- 2 data lanes, RAW8, 1280 pixels a line: every line packet has WC = 0x0500.
- D-PHY lanes: `cam_dphy_clk` and `cam_dphy_dat[0..1]` are 2-bit {P, N} pairs. LP-11 between bursts, then LP-01, LP-00 and HS. The model swaps P and N on the lanes `DINVERT` (`top_pkg.sv`) marks.
- Bytes are sent LSB first; byte 0 of a packet goes on lane 0, byte 1 on lane 1, and so on.
- Virtual channel 0. Frame numbers 1 and 2 in FS/FE. No line numbers.
- Time unit of the dumps: 1 ps.

## Expected values

`<dump>.expected.json` lists every packet in order, as [`cocotbext_csi.py`](../cocotbext_csi.py) built it: type, data type, word count or short-packet data, the ECC sent (`ecc`) and the right one (`ecc_ok`), the CRC sent (`crc`) and the right one (`crc_ok`), and the payload in hex. CRC: CSI-2 CRC-16 (x^16 + x^12 + x^5 + 1, seed 0xFFFF), sent low byte first.

Clean link, from the dump:

- First packet: FS, frame 1, at 70.85 us (lane sync found).
- First line packet: header `2A 00 05 15` (DT 0x2A, WC 0x0500, ECC 0x15) at 71.35 us; payload starts `af f6 c7 cb`.
- 20 packets: 2 FS, 16 lines, 2 FE (the monitor's count).

CRC fault, first line packet: payload ends `32 bb c2 ec` at 76.98 us, footer `89 00`: CRC 0x0089 sent, 0x0088 right.

## Rebuilding

```sh
cd 2.sim/cocotb/top
bash wavecrux/make-fixtures.sh    # five tests with WAVES=1 (Verilator), about 1 min
```

[`fixtures.py`](fixtures.py) keeps only the sessions' signals in each dump (1 MB instead of 9 to 12 MB), writes the sessions and the expected packets. Needs `fst2vcd` and `vcd2fst` (GTKWave).

The sessions store signals by their number in the dump, so a dump from another simulator or design needs the sessions rebuilt with it. WaveCrux 1.2 names an element of an unpacked array `top.cam_dphy_dat.cam_dphy_dat.[0]`, and the sessions use that name ([wavecrux#124](https://github.com/Ferrite-Engineering/wavecrux/issues/124)).

## Snapshots

Frame start on the lanes: LP states, HS, the byte aligners' sync and the first bytes (`csi-2lane-raw8.lanes`):

![CSI-2 lanes in WaveCrux](wavecrux-csi-lanes.png)

The first line packet's header in the depacketizer (`csi-2lane-raw8.packets`, cursor on the header):

![CSI-2 packet header in WaveCrux](wavecrux-csi-header.png)

The end of a line packet with a bad CRC (`csi-crc-error.packets`):

![CSI-2 CRC fault in WaveCrux](wavecrux-csi-crc-error.png)
