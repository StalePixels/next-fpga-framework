#!/usr/bin/env python3
# StalePixels FPGA Framework: ISE copy of SERV
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes shell/serv_ise/: copies of the SERV files that use $clog2, with
each $clog2(...) replaced by its value for the shell's SERV build (W = 1,
register file width 2, no CSRs). ISE 14.7 does not accept $clog2 in
parameters (HDLCompiler:815). Nothing else in the files changes.

    serv_ise.py
"""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "shell" / "upstream" / "serv"
DST = ROOT / "shell" / "serv_ise"


def clog2(n):
    return (n - 1).bit_length()


W = 1
WIDTH = 2 * W
CSR_REGS = 0

VALUES = {
    "serv_rf_ram_if.v": {
        "$clog2(32+csr_regs)": clog2(32 + CSR_REGS),
        "$clog2(width)": clog2(WIDTH),
        "$clog2(W)": clog2(W),
        "$clog2(ratio)": clog2(WIDTH // W),
    },
}


def main():
    DST.mkdir(exist_ok=True)
    for name, table in VALUES.items():
        text = (SRC / name).read_text()
        for expr, value in table.items():
            if expr not in text:
                sys.exit(f"serv_ise: {expr} not found in {name}")
            text = text.replace(expr, str(value))
        if "$clog2" in text:
            sys.exit(f"serv_ise: {name} still has $clog2")
        (DST / name).write_text(text)
        print(f"wrote {DST / name}")


if __name__ == "__main__":
    main()
