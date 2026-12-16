#!/usr/bin/env python3
# StalePixels FPGA Framework: Kitchen Sink test game files
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes test game files for Kitchen Sink into cores/kitchensink/build/out/,
and prints what Kitchen Sink's panel line 11 shows after each one loads:

    KSTEST1.NCR  one block of 2048 bytes, index 0, at address 0
    KSTEST2.NCR  two blocks, index 1, at addresses 0 and 1000
    KSBAD.NCR    KSTEST1.NCR with one data byte changed: the bytes reach the
                 core, the HUD shows the CRC error, and the core stays in
                 reset

    make_tests.py
"""

import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent.parent.parent / "tools"))
import shelltool  # noqa: E402

OUT = HERE.parent / "build" / "out"
RAM = 2048


def pattern(n, step, start):
    return bytes((start + step * i) & 255 for i in range(n))


def expect(name, loads):
    ram = bytearray(RAM)
    rx = b"".join(d for _, _, d in loads)
    for _, address, data in loads:
        for i, b in enumerate(data):
            if address + i < RAM:
                ram[address + i] = b
    print(f"{name}: LD I{loads[-1][0]:02X} N{len(rx) & 0xFFFF:04X} "
          f"S{sum(rx) & 0xFFFF:04X} R{sum(ram) & 0xFFFF:04X} {ram[:6].hex().upper()}")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    test1 = [(0, 0, pattern(RAM, 7, 3))]
    test2 = [(1, 0, pattern(1000, 1, 0)), (1, 1000, pattern(1048, 255, 200))]
    files = {
        "KSTEST1.NCR": shelltool.ncr_build(shelltool.tile_codes("test 1", "Test pattern"), test1),
        "KSTEST2.NCR": shelltool.ncr_build(shelltool.tile_codes("test 2", "Two blocks"), test2),
    }
    bad = bytearray(shelltool.ncr_build(shelltool.tile_codes("bad", "Damaged file"), test1))
    bad[-100] ^= 0x01
    files["KSBAD.NCR"] = bytes(bad)
    damaged = bytearray(test1[0][2])
    damaged[-100] ^= 0x01
    for name, data in files.items():
        (OUT / name).write_bytes(data)
    expect("KSTEST1.NCR", test1)
    expect("KSTEST2.NCR", test2)
    expect("KSBAD.NCR", [(0, 0, bytes(damaged))])


if __name__ == "__main__":
    main()
