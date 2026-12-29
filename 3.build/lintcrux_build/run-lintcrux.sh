#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause
#
# LintCrux (https://lintcrux.app) over the RTL: four engines in one run, their
# findings in one table, gated by a committed baseline.
#
#   verilator  Verilator --lint-only -Wall, with the waivers in lintcrux.vlt
#   verible    Verible with the rules of 4.lint/lint_run.sh (lintcrux.verible,
#              copied to 1.hw/.rules.verible_lint, which Verible finds)
#   slang      slang elaboration: strict IEEE 1800, and an empty input pin
#   svlint     the functional rules in .svlint.toml, no style rules
#
# Before them, this script checks that each empty pin, .PIN (), is tagged
# .PIN (  /*LINT:OK*/) (an open output, CONTRIBUTING.md): Verilator's
# PINCONNECTEMPTY is waived, as it cannot tell an output from an input.
#
# What is linted: the project openeye-CamSI.lintcrux at the repository root,
# the files of 1.hw/top.filelist (top, as Vivado and openXC7 build it), with
# the Xilinx primitives as black boxes made from the Yosys techlib. The
# configuration is the one of the `define lines at the top of 1.hw/top_pkg.sv.
# The baseline, .lintcrux-baseline.json (the root too), is empty, so with
# --fail-on-new-violations any finding fails the run (exit 2). Fix it, or
# waive it with its reason in lintcrux.vlt, lintcrux.slang.toml or
# .svlint.toml; do not baseline it. (Writing a baseline takes LintCrux Pro;
# the free lintcrux only reads one.)
#
# usage:  bash run-lintcrux.sh [lintcrux options]
#           (no options)                      the table, exit 0
#           --fail-on-new-violations          the CI gate
#           --sarif lint.sarif                SARIF 2.1.0 report
#           --engine slang                    one engine only (repeatable)
#
# Exit status is lintcrux's: 0 clean or no gate failed, 1 findings with
# --exit-code, 2 new findings with --fail-on-new-violations, 3 the run failed
# (an engine missing or broken, or the sourceFiles of openeye-CamSI.lintcrux
# not those of top.filelist: never a clean result), 4 an empty pin without
# the tag (this script's check, before lintcrux runs), 64 a usage error.
#
# Tools: LINTCRUX (default lintcrux, the free open-core CLI), VERILATOR,
# VERIBLE (verible-verilog-lint), SLANG, SVLINT, YOSYS_CONFIG (for the
# primitive stubs) and PYTHON. CI pins the versions
# (.github/workflows/lintcrux.yml): the baseline matches messages, so a
# different engine release can word a finding differently and make it new.
# Run with the same versions.
#
# Generated inputs go to 3.build/lintcrux_build/generated (not tracked).

set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
GEN=$HERE/generated
PROJECT=$REPO/openeye-CamSI.lintcrux

LINTCRUX=${LINTCRUX:-lintcrux}
VERILATOR=${VERILATOR:-verilator}
VERIBLE=${VERIBLE:-verible-verilog-lint}
SLANG=${SLANG:-slang}
SVLINT=${SVLINT:-svlint}
YOSYS_CONFIG=${YOSYS_CONFIG:-yosys-config}
PYTHON=${PYTHON:-python3}
# the Xilinx primitives the RTL instantiates
XILINX_PRIMS="BUFG BUFIO BUFMR BUFR IBUFDS IDELAYCTRL IDELAYE2 IOBUF ISERDESE2
  MMCME2_BASE OBUFDS OSERDESE2"

# LintCrux starts an engine by path: resolve each tool to an absolute one
abs() {
  local p
  p=$(command -v "$1" 2>/dev/null) || { echo "run-lintcrux.sh: $1 not found (set $2)" >&2; exit 3; }
  (cd "$(dirname "$p")" && echo "$(pwd -P)/$(basename "$p")")
}
LINTCRUX=$(abs "$LINTCRUX" LINTCRUX)
VERILATOR=$(abs "$VERILATOR" VERILATOR)
VERIBLE=$(abs "$VERIBLE" VERIBLE)
SLANG=$(abs "$SLANG" SLANG)
SVLINT=$(abs "$SVLINT" SVLINT)
YOSYS_CONFIG=$(abs "$YOSYS_CONFIG" YOSYS_CONFIG)

# ---- the project's sources are those of top.filelist ---------------------------
# openeye-CamSI.lintcrux lists the RTL files by hand: they must be those of
# 1.hw/top.filelist, in its order, or a new file would go unlinted
want=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e 's#^${HW_SRC}#1.hw#' \
  "$REPO/1.hw/top.filelist" | grep .)
have=$("$PYTHON" -c 'import json, sys
for f in json.load(open(sys.argv[1]))["sourceFiles"]:
    if not f.startswith("3.build/lintcrux_build/generated/"):
        print(f)' "$PROJECT")
if [ "$want" != "$have" ]; then
  echo "run-lintcrux.sh: the sourceFiles of openeye-CamSI.lintcrux differ from" \
    "1.hw/top.filelist (< missing or out of order, > extra):" >&2
  diff <(echo "$want") <(echo "$have") | grep '^[<>]' >&2
  exit 3
fi

# ---- open pins: each empty pin carries the /*LINT:OK*/ tag --------------------
# a pin with only blanks or one comment in its parentheses, other than the tag
untagged=$(cd "$REPO" && grep -nE '\.[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\([[:space:]]*(/\*[^*]*\*/[[:space:]]*)?\)' $want |
  grep -v '(  /\*LINT:OK\*/)') || true
if [ -n "$untagged" ]; then
  echo "run-lintcrux.sh: empty pins without the tag: an open output is" \
    ".PIN (  /*LINT:OK*/),  // why; tie an unused input off (CONTRIBUTING.md):" >&2
  echo "$untagged" >&2
  exit 4
fi

rm -rf "$GEN"
mkdir -p "$GEN/bin"
# Verible finds the .rules.verible_lint nearest to each file: the rules for
# 1.hw, copied rather than linked (a Windows checkout turns a link into a
# text file); not tracked
cp "$HERE/lintcrux.verible" "$REPO/1.hw/.rules.verible_lint"

# ---- black boxes: the Xilinx primitives, from the Yosys techlib --------------
"$PYTHON" "$HERE/gen_xilinx_bb.py" \
  "$("$YOSYS_CONFIG" --datdir)/xilinx" "$GEN/bb.sv" $XILINX_PRIMS >/dev/null
# generated stubs: Verible's style rules do not apply (it reads the
# .rules.verible_lint nearest to each file)
printf '%s\n' -explicit-parameter-storage-type -line-length -module-filename \
  -no-trailing-spaces > "$GEN/.rules.verible_lint"

# ---- engine options through wrappers, as LintCrux 1.2 needed them -----------
# (https://github.com/Ferrite-Engineering/lintcrux/issues/55 and
# https://github.com/Ferrite-Engineering/lintcrux/issues/56, both fixed in 2.0;
# the wrappers still work with it)
# slang: absolute paths in its findings: slang runs in the folder of the
# first source, and a finding it reports as ../<file> would be dropped; and
# its waivers (lintcrux.slang.toml), which the project file cannot name.
# --single-unit: all files in one compilation unit, as Vivado and Verilator
# read them, so the `define lines of top_pkg.sv reach every file (by default
# slang gives each file its own macros and lints another configuration).
# -Wempty-input-connection: an input pin left empty, which Verilator's waived
# PINCONNECTEMPTY no longer reports
cat > "$GEN/bin/slang" <<EOF
#!/bin/sh
[ "\$1" = --version ] && exec "$SLANG" "\$@"
exec "$SLANG" --single-unit --diag-abs-paths -Wempty-input-connection \
  --waiver-file "$HERE/lintcrux.slang.toml" "\$@"
EOF
chmod +x "$GEN/bin/slang"
# Verilator's waiver file by its absolute path: a relative one is looked up
# from the folder of the first source, not from the project's
"$PYTHON" - "$PROJECT" "$GEN/paths.lintcrux" <<'EOF'
import json, os, sys
project, dest = sys.argv[1:3]
opts = json.load(open(project))['perEngineOptions']
root = os.path.dirname(os.path.abspath(project))
vl = opts['verilator']
vl['waiverFiles'] = [os.path.join(root, f) for f in vl.get('waiverFiles', [])]
json.dump({'perEngineOptions': opts}, open(dest, 'w'), indent=2)
EOF

ENGINES="--verilator-path=$VERILATOR --verible-path=$VERIBLE --slang-path=$GEN/bin/slang
  --svlint-path=$SVLINT --config=$GEN/paths.lintcrux"

cd "$REPO"
if [ "${1:-}" = baseline ]; then
  shift
  exec "$LINTCRUX" baseline "$@" $ENGINES "$PROJECT"
fi
exec "$LINTCRUX" $ENGINES "$@" "$PROJECT"

# -----------------------------------------------------------------------------
# Project:     openEye-CamSI
# Ported from: wireguard-fpga, eduBOS5 (lintcrux_build)
# -----------------------------------------------------------------------------
