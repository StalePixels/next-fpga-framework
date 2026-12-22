#!/usr/bin/env python3
# StalePixels FPGA Framework: regression build
# SPDX-License-Identifier: GPL-3.0-or-later
"""Builds a core for all three boards and writes a table of each board's
resources and timing to <core-dir>/build/regression.txt, to compare one
shell version against another.

    regress.py <core-dir> [<overlay.ini> ...]   prepare, build, and report
    regress.py --report <core-dir>              report the last builds only

The builds run the board build scripts with ISE's xtclsh and Vivado. ISE and
Vivado each need their environment: NFW_ISE and NFW_VIVADO, when set, are
commands that run the rest of the command line in it, for example a script
that sources the vendor's settings file first. Each board's build output
goes to <core-dir>/build/<board>.log.
"""

import os
import pathlib
import re
import shlex
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BOARDS = ("issue2", "issue4", "issue5")


def build(core, board):
    if board == "issue2":
        cmd = ["xtclsh", str(ROOT / "shell/boards/issue2/build.tcl"), str(core)]
        wrap = os.environ.get("NFW_ISE", "")
    else:
        cmd = ["vivado", "-mode", "batch", "-nojournal", "-log",
               str(core / "build" / f"{board}-vivado.log"),
               "-source", str(ROOT / f"shell/boards/{board}/build.tcl"), "-tclargs", str(core)]
        wrap = os.environ.get("NFW_VIVADO", "")
    log = core / "build" / f"{board}.log"
    with open(log, "w") as f:
        rc = subprocess.run(shlex.split(wrap) + cmd, cwd=core / "build", stdout=f,
                            stderr=subprocess.STDOUT).returncode
    return rc


def first(pattern, text, group=1):
    m = re.search(pattern, text, re.M)
    return m.group(group) if m else "?"


def report_ise(proj):
    mrp = next(proj.glob("*_map.mrp"), None)
    twr = next(proj.glob("*.twr"), None)
    if not mrp or not twr:
        return None
    m, t = mrp.read_text(errors="replace"), twr.read_text(errors="replace")
    num = lambda key: first(rf"Number of {key}:\s+([\d,]+)", m).replace(",", "")
    setup = [float(x) for x in re.findall(r"Slack \(setup path\):\s+(-?[\d.]+)ns", t)]
    hold = [float(x) for x in re.findall(r"Slack \(hold path\):\s+(-?[\d.]+)ns", t)]
    return dict(luts=num("Slice LUTs"), regs=num("Slice Registers"),
                bram=f"{num('RAMB16BWERs')} RAMB16, {num('RAMB8BWERs')} RAMB8",
                setup=f"{min(setup):.3f}" if setup else "?",
                hold=f"{min(hold):.3f}" if hold else "?",
                met="yes" if "All constraints were met" in t else "no")


def report_vivado(proj, board):
    impl = proj / f"{board}.runs" / "impl_1"
    util = next(impl.glob("*_utilization_placed.rpt"), None)
    tim = next(impl.glob("*_timing_summary_routed.rpt"), None)
    if not util or not tim:
        return None
    u, t = util.read_text(errors="replace"), tim.read_text(errors="replace")
    row = lambda key: first(rf"^\| {key}\s*\|\s*([\d.]+)", u)
    m = re.search(r"WNS\(ns\).*\n.*\n\s*(-?[\d.]+)\s+\S+\s+\S+\s+\S+\s+(-?[\d.]+)", t)
    return dict(luts=row(r"Slice LUTs\*?"), regs=row("Slice Registers"),
                bram=f"{row('Block RAM Tile')} tiles",
                setup=m.group(1) if m else "?", hold=m.group(2) if m else "?",
                met="yes" if "All user specified timing constraints are met" in t else "no")


def report(core):
    version = (ROOT / "VERSION").read_text().strip()
    lines = [f"{core.name} with shell {version}", "",
             f"{'board':<8} {'LUTs':>6} {'registers':>10} {'block RAM':<20} "
             f"{'setup slack':>12} {'hold slack':>11} {'timing met':>11}"]
    for board in BOARDS:
        proj = core / "build" / board
        r = report_ise(proj) if board == "issue2" else report_vivado(proj, board)
        if r is None:
            lines.append(f"{board:<8} no build reports")
            continue
        lines.append(f"{board:<8} {r['luts']:>6} {r['regs']:>10} {r['bram']:<20} "
                     f"{r['setup'] + ' ns':>12} {r['hold'] + ' ns':>11} {r['met']:>11}")
    lines += ["", "Issue 4 and 5 hold slack is after the 0.1 ns hold uncertainty of "
              "their constraint files."]
    text = "\n".join(lines) + "\n"
    (core / "build" / "regression.txt").write_text(text)
    sys.stdout.write(text)


def main():
    args = sys.argv[1:]
    if args[:1] == ["--report"] and len(args) == 2:
        report(pathlib.Path(args[1]).resolve())
        return
    if not args or args[0].startswith("-"):
        sys.exit(__doc__)
    core = pathlib.Path(args[0]).resolve()
    rc = subprocess.run([sys.executable, str(ROOT / "tools/shelltool.py"), "prepare",
                         str(core), *args[1:]]).returncode
    if rc:
        sys.exit(rc)
    failed = [b for b in BOARDS if build(core, b)]
    report(core)
    if failed:
        sys.exit("regress.py: build failed or timing not met for " + ", ".join(failed) +
                 f": see {core / 'build'}/<board>.log")


if __name__ == "__main__":
    main()
