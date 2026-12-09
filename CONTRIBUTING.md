[Back to **README**](README.md)

# Contributing to openEye-CamSI

## Found something?

Open an [Issue](https://github.com/chili-chips/openeye-CamSI/issues). For a bug, say how to reproduce it: the sensor and board, the `define` set in [`top_pkg.sv`](1.hw/top_pkg.sv), a waveform, or a log.

## Want to change something?

1. Bigger change? Open an Issue first, so we agree on the approach.
2. Fork, branch off `main`, make the change.
3. QA:
   - The [cocotb bench](2.sim/README.md) in `2.sim/cocotb/top` runs.
   - **[run-lintcrux](3.build/lintcrux_build/run-lintcrux.sh)** adds no findings. Fix them at the root; waive only a false positive, with its reason, in [lintcrux.vlt](3.build/lintcrux_build/lintcrux.vlt), [lintcrux.slang.toml](3.build/lintcrux_build/lintcrux.slang.toml) or [.svlint.toml](.svlint.toml).
   - **`reuse lint`** passes.
4. Open a Pull Request against `main`.
5. The maintainer ([@chili-chips](https://github.com/chili-chips), the code owner in [CODEOWNERS](.github/CODEOWNERS)) reviews it. Nothing merges without that approval.

## RTL coding rules

IEEE 1800-2009 SystemVerilog, the same rules as [openPCIE](https://github.com/chili-chips/openPCIE/blob/main/2.rtl/README.md#rtl-coding-rules), [wireguard-fpga](https://github.com/chili-chips/wireguard-fpga/blob/main/1.hw/README.md#rtl-coding-rules) and [eduBOS5](https://github.com/chili-chips/eduBOS5/blob/main/CONTRIBUTING.md#rtl-coding-rules). They apply to new and changed code; the existing RTL does not follow all of them yet. LintCrux checks some of them.

- **No `` `timescale ``, `timeunit` or `timeprecision`:** the simulator command line gives the timescale. RTL has no `#` delays.
- **Declare and size once:** widths, constants and types live in a `_pkg` (`top_pkg.sv`, `hdmi_pkg.sv`). Every parameter has a type (`int`, `bit`, `logic [N:0]`).
- **Packages:** `import p::*;` in the module header, right after its name; wildcard only; no `p::` prefix on a use; no import at file level.
- **Bitwise, not logical, outside conditions:** `&`, `|`, `~` on 1-bit operands in `assign` and assignments; `&&`, `||`, `!` only in `if`/`while`/`case` conditions and assertions. A vector under `!` is `~|v`.
- **No macros for code:** a `` `define`` with arguments or a body over several lines is code: write a function, loop or struct. Flags, include guards and value macros are fine.
- **Parameters, not macros:** a feature or a test knob is a parameter with the hardware default, set by the bench (`-G`). Only a few macros select a view: `SIM_ONLY`, `COCOTB_SIM`, `ICARUS`.
- **No synthesis directives:** no `(* ... *)` attributes or tool pragmas to steer mapping. Write RTL the tools infer from (the RAM templates); a vendor primitive only where inference cannot reach it (the I/O, clock and SERDES primitives in `csi_rx/csi_rx_phy_*.sv`, `misc/clkrst_gen.sv` and `lib/fpgatech/XILINX`). One exception: `(* ASYNC_REG = "TRUE" *)` on the flops of a synchronizer (as in `lib/ip/cdc/cdc_sync.sv`), and nowhere else.
- **Case:** signals and ports lower case; parameters, localparams, enum values and macros UPPER case. Vendor primitive pins keep vendor names.
- **Procedural blocks:** `always_ff` for flops, `always_comb` for logic, never plain `always`, except in a RAM: one plain `always` per port when two processes write the memory (two ports, or an `initial` with the contents), as IEEE 1800 allows only one `always_ff` to write a variable. Every `case` is `unique`, `unique0` or `priority`; a `unique` or `priority` case keeps a `default`, also when its items cover every value. No latches: every variable an `always_comb` assigns gets a default at its top.
- **`logic`, not `wire`:** every signal and port is `logic`, every port typed; a tri-state pin (`inout`) is a `wire`. Declare a signal before its first use.
- **Resets:** every control flop and flag has a reset; data and address flops need none. No initial values on registers.
- **`initial` blocks:** not in RTL, except a RAM's contents.
- **Variants in one file:** a parameter selects the variant, in named `generate` branches (`if (P) begin : g_x`). Never a copy of the module.
- **Open outputs:** `.PIN (  /*LINT:OK*/),  // why`. Never on an input; tie unused inputs off. Unused bits of a bus output go to `NC_` signals.
- **Assertions:** only under an `` `ifdef``; the RTL is never changed for them.
- **Lint:** fix findings at the root; waive only a false positive, with its reason, in the LintCrux waiver files.
- **Formatting:** Verible (`verible-verilog-format`) with all alignments, `begin`/`end` on every body, LF, at most 100 columns (the lint checks 120 for now, as `4.lint` does).

## License

BSD-3-Clause ([REUSE.toml](REUSE.toml)). Your contribution takes the license of the files it goes into. A new file needs an SPDX header; `reuse lint` must pass.

## GenAI

Allowed, if:

- you understand and take responsibility for every line,
- no third-party copyrighted content gets in,
- you say in the Pull Request which tool and model you used, and for what.

Purely AI-generated work is not accepted.

-----------
#### End-of-Document
