#!/usr/bin/env python3
# StalePixels FPGA Framework: ISE copy of SERV
# SPDX-License-Identifier: MPL-2.0
"""Writes ise/ in a checkout of the SERV fork
(https://github.com/StalePixels/serv-for-SpecNext, branch specnext): copies of the files in
its rtl/ that use $clog2 and that the shell compiles, with each $clog2(...)
replaced by its value for the shell's SERV build (W = 1, register file width
2, no CSRs). ISE 14.7 does not accept $clog2 in parameters (HDLCompiler:815).
Nothing else in the files changes.

The fork holds the result, so a build does not run this. It is for a change of
the fork to another version of SERV, or of the values below.

    serv_ise.py <serv-checkout>
"""

import pathlib
import sys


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
    if len(sys.argv) != 2:
        sys.exit("usage: serv_ise.py <serv-checkout>")
    serv = pathlib.Path(sys.argv[1])
    out = serv / "ise"
    out.mkdir(exist_ok=True)
    for name, table in VALUES.items():
        text = (serv / "rtl" / name).read_text()
        for expr, value in table.items():
            if expr not in text:
                sys.exit(f"serv_ise: {expr} not found in {name}")
            text = text.replace(expr, str(value))
        if "$clog2" in text:
            sys.exit(f"serv_ise: {name} still has $clog2")
        (out / name).write_text(text)
        print(f"wrote {out / name}")


if __name__ == "__main__":
    main()
