#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause
#
# checkrtl (https://github.com/chipsalliance/uhdm2rtlil/tree/main/src/plugins/checkrtl),
# a Yosys plugin, on the netlist of top: clock and reset domain crossings with
# no synchronizer, logic before one, a bus synchronized bit by bit that is not
# Gray coded, reconvergence, asynchronous resets computed from logic or with no
# reset synchronizer, gated clocks, a register with no reset whose X steers a
# reset one, and the clocks against the constraints (rule sdc,
# 3.build/vivado/top.COMMON.xdc). The same phase as run-lint.sh checkrtl of
# wireguard-fpga and openPCIE.
#
# What is checked: top, the files of 1.hw/top.filelist in one compilation
# unit (the `define lines of top_pkg.sv reach every file), as LintCrux lints
# it. The Xilinx primitives are black boxes from the Yosys techlib
# (../lintcrux_build/gen_xilinx_bb.py); those with a model in checkrtl_models
# (IBUFDS, BUFR, ISERDESE2, OSERDESE2) are that RTL here, read by the
# plugin's checkrtl_models pass (README.md here: what each makes visible).
#
#   -clock-buffers  the black boxes that pass a clock on: BUFG, and BUFMR and
#                   BUFIO of the CSI clock (not IBUFDS and BUFR: they have
#                   models)
#   -cdc-attr none  ASYNC_REG does not excuse a crossing: the plugin would
#                   accept a single marked flop with no second stage
#   -data           CHECKRTL_DATA, as design names: data registers the rule
#                   xctrl takes for control; or (* checkrtl_data *) in the RTL
# Rules: those on clocks and resets, sdc and xctrl; then rstglitch once more
# with -all, in a run of its own: any logic on an asynchronous reset, as
# Vivado's LUTAR-1.
#
# usage:  bash run-checkrtl.sh
#         NO_CHECKRTL_MODELS=1 bash run-checkrtl.sh    without the models, to compare
#
# Tools: YOSYS (+ YOSYS_ARGS), YOSYS_CONFIG, PYTHON, CHECKRTL (the plugin: a
# .so built for this Yosys, or a name in Yosys' plugins directory, default
# checkrtl; 17fbba4a or newer). read_slang is built into the openXC7 Yosys, a
# plugin in the OSS CAD Suite: when YOSYS_ARGS is not set, it is "" if the
# Yosys has read_slang, else "-m slang".
#
# Accepted findings: run-checkrtl-waivers.txt, one regex a line, each with its
# reason. The work directory (CHECKRTL_WORK, default mktemp -d) keeps
# checkrtl.log (the report), checkrtl.all (every finding) and
# checkrtl.findings (those not waived); a mktemp one is removed when the run
# passes.
# Exit status: 0 no finding left, 1 findings, 2 the run failed.

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
YOSYS=${YOSYS:-yosys}
YOSYS_CONFIG=${YOSYS_CONFIG:-yosys-config}
PYTHON=${PYTHON:-python3}
CHECKRTL=${CHECKRTL:-checkrtl}
case $CHECKRTL in */*) CHECKRTL=$(realpath -m "$CHECKRTL") ;; esac
if [ -z "${YOSYS_ARGS+set}" ]; then
  if "$YOSYS" -p 'help read_slang' 2>/dev/null | grep -q 'read_slang \['; then
    YOSYS_ARGS=""
  else
    YOSYS_ARGS="-m slang"
  fi
fi
WAIVERS=$HERE/run-checkrtl-waivers.txt
SDC=3.build/vivado/top.COMMON.xdc
# the Xilinx primitives the RTL instantiates (as run-lintcrux.sh)
XILINX_PRIMS="BUFG BUFIO BUFMR BUFR IBUFDS IDELAYCTRL IDELAYE2 IOBUF ISERDESE2
  MMCME2_BASE OBUFDS OSERDESE2"
CHECKRTL_RULES="cdc cdcbus cdcdup reconv rdc rstsync rstglitch rstclk clkdata clkgate clkedge looppath sdc xctrl"
CLOCK_BUFFERS=BUFG,BUFMR,BUFIO
CHECKRTL_DATA=(
  '*.curr_byte' '*.last_byte'  # csi_rx_align_byte: the received bytes, searched for the sync byte
  '*.u_afifo.ram.doutb'        # rgb2hdmi line buffer: the pixels read from the RAM
)

W=${CHECKRTL_WORK:-$(mktemp -d)}
mkdir -p "$W"
W=$(cd "$W" && pwd)
PASSED=0
leave() {
  if [ $PASSED = 0 ]; then echo "run-checkrtl: work directory kept: $W"
  elif [ -z "${CHECKRTL_WORK:-}" ]; then rm -rf "$W"; fi
}
trap leave EXIT
fail() { echo "run-checkrtl: $1"; exit 2; }

if ! "$YOSYS" -m "$CHECKRTL" -p 'help checkrtl' > "$W/checkrtl.log" 2>&1 ||
   ! grep -q '^ *-data <pattern>' "$W/checkrtl.log"; then
  fail "the checkrtl plugin ($CHECKRTL) does not load, or is older than 17fbba4a; see $W/checkrtl.log"
fi
"$PYTHON" "$HERE/../lintcrux_build/gen_xilinx_bb.py" "$("$YOSYS_CONFIG" --datdir)/xilinx" "$W/bb.sv" \
  $XILINX_PRIMS >/dev/null || fail "no primitive stubs"

# the files of top.filelist, relative to the repository (the findings name them
# so), in a work copy
SV=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e 's#^${HW_SRC}#1.hw#' "$REPO/1.hw/top.filelist" | grep . | tr '\n' ' ')
rm -rf "$W/1.hw" "$W/3.build"
(cd "$REPO" && cp --parents $SV $SDC "$W/") || fail "cannot copy the sources"
# the sensor's register table ($readmemh by its bare name, as in Vivado)
cp "$REPO"/1.hw/lib/ip/i2c_master/*.mem "$W/" || fail "cannot copy the I2C tables"
cd "$W" || exit 2   # from here on only the work copy: the rewrite below edits it
# FIXME: a tool workaround, drop it once read_slang passes a real-valued
# parameter to a black box (povik/sv-elab#282): in the work copy, a real
# literal given to a parameter of a primitive (MMCME2_BASE CLKIN1_PERIOD
# (5.000), ...) becomes a string, as the stubs' defaults are. The checker does
# not read these values; the lines stay where they are
"$PYTHON" - $XILINX_PRIMS -- $SV <<'EOF' || fail "cannot rewrite the real parameters"
import re, sys
args = sys.argv[1:]
prims, files = args[:args.index('--')], args[args.index('--') + 1:]
head = re.compile(r'\b(?:%s)\s*#\s*\(' % '|'.join(prims))
real = re.compile(r'(\.\w+\s*\(\s*)([-+]?[0-9]+\.[0-9]*(?:[eE][-+]?[0-9]+)?)(\s*\))')
for f in files:
    t = open(f).read()
    out, pos = [], 0
    for m in head.finditer(t):
        if m.start() < pos:
            continue
        depth, i = 1, m.end()
        while depth and i < len(t):  # the end of the parameter list
            depth += {'(': 1, ')': -1}.get(t[i], 0)
            i += 1
        out.append(t[pos:m.end()])
        out.append(real.sub(r'\1"\2"\3', t[m.end():i]))
        pos = i
    out.append(t[pos:])
    open(f, 'w').write(''.join(out))
EOF
models="checkrtl_models -dir $HERE/checkrtl_models -one-clock-file $HERE/checkrtl_models/one-clock.txt;"
[ -n "${NO_CHECKRTL_MODELS:-}" ] && models=""
data=""
for d in "${CHECKRTL_DATA[@]}"; do data+="-data $d "; done
# CHECKRTL_MODELS_PATH unset: only our models and the plugin's
env -u CHECKRTL_MODELS_PATH \
"$YOSYS" $YOSYS_ARGS -m "$CHECKRTL" -q -l "$W/checkrtl.log" -p "read_slang --single-unit --top top \
    $W/bb.sv $SV; $models hierarchy -check -top top; \
    proc; flatten; opt_expr; opt_clean; opt_dff; opt_clean; write_json $W/checkrtl.net.json; \
    checkrtl $(printf -- '-rule %s ' $CHECKRTL_RULES) $data \
    -clock-buffers $CLOCK_BUFFERS -cdc-attr none -sdc $SDC \
    -max-violations 0 -json $W/checkrtl.json; \
    checkrtl -rule rstglitch -all -clock-buffers $CLOCK_BUFFERS -cdc-attr none \
    -max-violations 0 -json $W/checkrtl.rstglitch.json" >/dev/null 2>&1
rc=$?
[ $rc -eq 0 ] && [ "$(grep -c '^==== end of checkrtl report' "$W/checkrtl.log")" -eq 2 ] ||
  fail "yosys exit $rc, no report; see $W/checkrtl.log"
"$PYTHON" "$HERE/run-checkrtl.py" "$W/checkrtl.json" "$W/checkrtl.net.json" "$W/checkrtl.rstglitch.json" \
  2>> "$W/checkrtl.log" | sed -E 's#^[^ :]*/3\.build/checkrtl_build/(checkrtl_models/)#\1#' |
  sort -u > "$W/checkrtl.all"
[ "${PIPESTATUS[0]}" -eq 0 ] || fail "report check failed; see $W/checkrtl.log"

# the waivers: one extended regex a line; '#' starts a comment line. A regex
# that never matches keeps grep -v -f from dropping every line when there is
# no waiver
grep -E -v -f <(echo '^$'; sed -e 's/\r$//' -e '/^#/d' -e '/^[[:space:]]*$/d' "$WAIVERS") \
  "$W/checkrtl.all" > "$W/checkrtl.findings"
n=$(wc -l < "$W/checkrtl.findings")
t=$(wc -l < "$W/checkrtl.all")
echo "checkrtl: $n finding(s), $((t - n)) waived"
cat "$W/checkrtl.findings"
[ "$n" -eq 0 ] || exit 1
PASSED=1
exit 0

# -----------------------------------------------------------------------------
# Project:     openEye-CamSI
# Ported from: wireguard-fpga, openPCIE (run-lint.sh checkrtl)
# -----------------------------------------------------------------------------
