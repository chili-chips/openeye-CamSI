# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: CERN-OHL-P-2.0
"""WaveCrux fixtures of the cocotb bench: trims each dump to the signals of
its sessions, writes the .wavecrux sessions and the expected CSI-2 packets.

usage (from 2.sim/cocotb/top, after make-fixtures.sh ran the tests):
    python3 wavecrux/fixtures.py <dir with the full dumps>
needs fst2vcd and vcd2fst (GTKWave) on PATH."""
import json
import os
import re
import subprocess
import sys

OUT = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(OUT))  # the bench: cocotbext_csi, test_top

from cocotbext_csi import CSI, DT_FE, DT_FS, DT_RAW, csi2_crc16
import test_top

R ="top.u_csi_rx_top."
LANES = ["top.areset", "top.cam_en", "top.cam_dphy_clk", "top.cam_dphy_dat[0]", "top.cam_dphy_dat[1]",
         R + "bit_clock", "top.csi_byte_clk"] + \
        [R + f"u_align_byte[{i}].{s}" for i in (0, 1) for s in ("found", "offset", "data_out", "data_vld")] + \
        [R + "u_align_word.word_out[0]", R + "u_align_word.word_out[1]", R + "u_align_word.valid_out"]
PACKETS = ["top.csi_byte_clk"] + [R + "u_depacket." + s for s in
           ("data[0]", "data[1]", "data_valid", "state", "is_hdr", "packet_data", "packet_type", "packet_len",
            "expected_ecc", "valid_packet", "long_packet", "bytes_read", "in_frame", "in_line")] + \
          ["top.csi_word_data", "top.csi_word_valid", "top.csi_in_frame", "top.csi_in_line"]
VIDEO = ["top.areset", "top.clk_ext", "top.cam_en", "top.cam_dphy_clk", R + "bit_clock", R + "csi_byte_clk",
         "top.cam_dphy_dat[0]", "top.cam_dphy_dat[1]", "top.csi_in_frame", "top.csi_in_line", "top.csi_word_valid"] + \
        ["top.u_isp.u_raw2rgb." + s for s in ("data_valid", "rgb_out", "reading")] + \
        ["top.u_rgb2hdmi." + s for s in ("hdmi_pix.B", "hdmi_pix.G", "hdmi_pix.R", "hdmi_frame", "hdmi_blank",
                                          "hdmi_reset_n", "rgb_valid")] + \
        ["top.u_rgb2hdmi.u_afifo." + s for s in ("DEPTH", "raddr", "waddr", "empty", "full", "rd", "wr")] + \
        ["top.u_hdmi_top." + s for s in ("hdmi_clk_n", "hdmi_clk_p", "hdmi_dat_n", "hdmi_dat_p", "hsync", "vsync", "y")]
I2C = ["top.u_i2c." + s for s in ("areset_n", "strobe_400kHz", "SLAVE_ADDR", "i2c_data_in", "i2c_reg_addr",
                                  "i2c_scl", "i2c_scl_di", "i2c_sda", "i2c_sda_di", "i2c_enable", "i2c_pause")] + \
      ["top.u_i2c.u_ctrl." + s for s in ("acknowledge_bit", "bit_cnt", "bit_cnt_dec", "process_cnt",
                                         "slave_address", "slave_address_plus_rw", "state")]

# dump -> (its sessions, the packets sent: frames, lines, fault)
PLAN = {
    "csi-2lane-raw8": ({"lanes": LANES, "packets": PACKETS, "video": VIDEO}, (2, 8, None)),
    "csi-dt-error": ({"lanes": LANES, "packets": PACKETS}, (1, 2, "dt")),
    "csi-crc-error": ({"lanes": LANES, "packets": PACKETS}, (1, 2, "crc")),
    "csi-ecc-error": ({"lanes": LANES, "packets": PACKETS}, (1, 2, "ecc")),
    "i2c": ({"i2c": I2C}, None),
}
COLORS = [4283215696, 4280731354, 4294962776, 4293673082, 4294944550, 4288423856, 4278238420]


def header(lines):
    """[(id, path, key)]: key folds an array element's scope, X.X[i] -> X[i]."""
    vs, scope = [], []
    for l in lines:
        t = l.split()
        if not t:
            continue
        if t[0] == "$scope":
            scope.append(t[2])
        elif t[0] == "$upscope":
            scope.pop()
        elif t[0] == "$var":
            sc = [s for s in scope if s != "$rootio"]
            path = ".".join(sc + [t[4]])
            key = ".".join(sc[:-1] + [t[4]]) if sc and t[4].startswith(sc[-1] + "[") else path
            vs.append((t[3], path, key))
        elif t[0] == "$enddefinitions":
            break
    return vs


def resolve(vs, name):
    for vid, path, key in vs:
        if name in (key, path):
            return vid, path
    m = re.match(r"(.*)\[\d+\]$", name)  # an element of a packed vector: the vector
    return resolve(vs, m.group(1)) if m else None


def wcx_path(p):
    """WaveCrux 1.2 names an array element X.X[0] as X.X.[0] (reported upstream)."""
    m = re.search(r"\.(\w+)\.(\w+)(\[\d+\])$", p)
    return p[:m.start()] + f".{m.group(1)}.{m.group(2)}.{m.group(3)}" if m and m.group(1) == m.group(2) else p


def label(p):
    parts = p.split(".")
    m = re.match(r"u_align_byte\[(\d+)\]$", parts[-2])
    if m:
        return f"lane{m.group(1)} {parts[-1]}"
    m = re.match(r"cam_dphy_dat\[(\d+)\]$", parts[-1])
    return f"cam_dphy_dat lane{m.group(1)}" if m else parts[-1]


def trim(src, dst, sessions):
    """Copies the dump with only the sessions' signals, and no empty time steps."""
    vcd = dst + ".vcd"
    subprocess.run(f"fst2vcd {src} > {vcd}", shell=True, check=True, stderr=subprocess.DEVNULL)
    with open(vcd) as f:
        vs = header(f)
    keep = {r[0] for rows in sessions.values() for n in rows if (r := resolve(vs, n))}
    with open(vcd) as f, open(vcd + ".trim", "w") as o:
        body, stamp = False, None
        for l in f:
            if not body:
                t = l.split()
                if not (t and t[0] == "$var" and t[3] not in keep):
                    o.write(l)
                body = bool(t) and t[0] == "$enddefinitions"
                continue
            if l[0] == "#":
                stamp = l
                continue
            if l[0] == "$":
                o.write(l)
                continue
            if (l.split()[-1] if l[0] in "bBrR" else l.rstrip()[1:]) in keep:
                if stamp:
                    o.write(stamp)
                    stamp = None
                o.write(l)
    subprocess.run(["vcd2fst", vcd + ".trim", dst], check=True, stdout=subprocess.DEVNULL)
    os.remove(vcd)
    os.remove(vcd + ".trim")


def write_sessions(name, sessions):
    hdr = subprocess.run(f"fst2vcd {OUT}/{name}.fst 2>/dev/null | sed -n '1,/enddefinitions/p'",
                         shell=True, capture_output=True, text=True).stdout.splitlines()
    vs = header(hdr)
    hnd = {}
    for vid, _, _ in vs:
        hnd.setdefault(vid, len(hnd))  # the session's ref: the FST handle
    for sname, rows in sessions.items():
        sig, seen = [], set()
        for n in rows:
            r = resolve(vs, n)
            if r and r[1] not in seen:
                seen.add(r[1])
                sig.append({"kind": "signal", "id": f"row-{len(sig)}", "ref": str(hnd[r[0]]),
                            "path": wcx_path(r[1]), "name": label(r[1]),
                            "color": COLORS[len(sig) % len(COLORS)], "format": "hexadecimal", "height": 30.0})
        with open(f"{OUT}/{name}.{sname}.wavecrux", "w") as f:
            json.dump({"version": 4, "sourceFilePath": f"{name}.fst", "signals": sig,
                       "cursor": {"primary": None, "secondary": None}, "markers": {}}, f, indent=2)


def ecc(h):
    return CSI.calculate_ecc(None, h[2], h[1], h[0])


def expected(frames, lines, fault):
    """The packets the model sends, as cocotbext_csi builds them."""
    out = []
    for f in range(frames):
        fn = f % 0xFFFF + 1
        out.append({"packet": "FS", "dt": DT_FS, "data": fn, "ecc": ecc([DT_FS, fn & 0xFF, fn >> 8])})
        for y in range(lines):
            p = test_top.line_bytes(f, y, 1280)
            dt = DT_RAW[6] if fault == "dt" else DT_RAW[8]
            h = [dt, 1280 & 0xFF, 1280 >> 8]
            crc = csi2_crc16(p)
            out.append({"packet": "line", "frame": f, "line": y, "dt": dt, "wc": 1280,
                        "ecc": ecc(h) ^ (fault == "ecc"), "ecc_ok": ecc(h),
                        "crc": crc ^ (fault == "crc"), "crc_ok": crc, "payload": bytes(p).hex()})
        out.append({"packet": "FE", "dt": DT_FE, "data": fn, "ecc": ecc([DT_FE, fn & 0xFF, fn >> 8])})
    return out


for name, (sessions, sent) in PLAN.items():
    trim(f"{sys.argv[1]}/{name}.fst", f"{OUT}/{name}.fst", sessions)
    write_sessions(name, sessions)
    if sent:
        with open(f"{OUT}/{name}.expected.json", "w") as f:
            json.dump(expected(*sent), f, indent=1)
    print(f"{name}.fst: {os.path.getsize(f'{OUT}/{name}.fst')} bytes, sessions {', '.join(sessions)}")
