#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: CERN-OHL-P-2.0
#
# Rebuilds the WaveCrux fixtures: five tests with WAVES=1 (Verilator), then
# fixtures.py trims the dumps and writes the sessions and expected packets.
# Run from 2.sim/cocotb/top: bash wavecrux/make-fixtures.sh   (about 2 min)
set -e
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
run() {  # dump-name testcase [VAR=value ...]
    local n=$1 tc=$2
    shift 2
    rm -f dump.fst
    env "$@" make TESTCASE="$tc" WAVES=1 > "$TMP/$n.log" 2>&1 || { tail -20 "$TMP/$n.log"; exit 1; }
    mv dump.fst "$TMP/$n.fst"
    echo "$n: $tc passed"
}
run csi-2lane-raw8 test_1 CSI_LINES=8 CSI_FRAMES=2  # fewer lines: no HDMI video yet
run csi-dt-error  test_3
run csi-crc-error test_4
run csi-ecc-error test_5
run i2c           test_0
python3 wavecrux/fixtures.py "$TMP"
rm -rf "$TMP"
