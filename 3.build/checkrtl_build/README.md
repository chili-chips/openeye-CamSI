<!--
SPDX-FileCopyrightText: 2026 Chili.CHIPS

SPDX-License-Identifier: BSD-3-Clause
-->

# checkrtl: clock and reset crossings

[checkrtl](https://github.com/chipsalliance/uhdm2rtlil/tree/main/src/plugins/checkrtl), a Yosys plugin, checks `top` ([`top.filelist`](../../1.hw/top.filelist), the configuration of [`top_pkg.sv`](../../1.hw/top_pkg.sv)) for clock and reset domain crossings with no synchronizer, logic on asynchronous resets, gated clocks, control registers with no reset whose X is taken, and the clocks against [`top.COMMON.xdc`](../vivado/top.COMMON.xdc). The same phase as `run-lint.sh checkrtl` of [wireguard-fpga](https://github.com/chili-chips/wireguard-fpga) and [openPCIE](https://github.com/chili-chips/openPCIE).

```bash
bash 3.build/checkrtl_build/run-checkrtl.sh               # the findings; exit 1 if any is left
bash 3.build/checkrtl_build/checkrtl_models/run-tests.sh  # the models' tests
```

Needs Yosys with `read_slang` and the plugin built for that Yosys (`17fbba4a` or newer; `CHECKRTL=<checkrtl.so>`). Usage and options: the header of [`run-checkrtl.sh`](run-checkrtl.sh). Accepted findings: [`run-checkrtl-waivers.txt`](run-checkrtl-waivers.txt), each with its reason.

## Models

A vendor primitive is a black box to the checker: a clock through one is lost, and a crossing into one is not seen. [`checkrtl_models/`](checkrtl_models) gives such a primitive a small plain-RTL model, loaded by the plugin's `checkrtl_models` pass. They are for this check only, never for synthesis or simulation. The method: [wireguard-fpga's models](https://github.com/chili-chips/wireguard-fpga/tree/main/3.build/hw_build.openXC7/checkrtl_models#add-a-model).

| Block | Model | What it makes visible |
|---|---|---|
| `IBUFDS` | [`IBUFDS.sv`](checkrtl_models/IBUFDS.sv) | the CSI clock is the clock of its P pin (`cam_dphy_clk`), not a pair of clocks |
| `BUFR` | [`BUFR.sv`](checkrtl_models/BUFR.sv) | the byte clock is the bit clock divided (synchronous); `CE` and `CLR` |
| `ISERDESE2` | [`ISERDESE2.sv`](checkrtl_models/ISERDESE2.sv) | `CLKDIV` drives Q1-Q8 and samples the controls; `RST` |
| `OSERDESE2` | [`OSERDESE2.sv`](checkrtl_models/OSERDESE2.sv) | `CLKDIV` samples D1-D8, `CLK` shifts them out; `RST` |

Black boxes on purpose: `BUFG`, `BUFMR`, `BUFIO` (the checker follows them), `MMCME2_BASE` (it makes clocks), `IDELAYE2` (a data delay; its controls are constants here), `IDELAYCTRL` (its `RDY` is not used), `IOBUF`, `OBUFDS` (pads).

`NO_CHECKRTL_MODELS=1 bash run-checkrtl.sh` runs without them.

## A tool workaround

read_slang cannot pass a real-valued parameter to a black box (povik/sv-elab#282). The script works on a copy of the sources, where a real literal given to a primitive (`MMCME2_BASE` `CLKIN1_PERIOD (5.000)`, ...) becomes a string. The RTL keeps its values.
