#!/usr/bin/env python3
# StalePixels FPGA Framework: Kitchen Sink test game files
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes test game files for Kitchen Sink into cores/kitchensink/build/out/,
and prints what Kitchen Sink's panel lines LD and DIP show after each one
loads with its default DIP switches:

    KSTEST1.NCR  one block of 2048 bytes, index 0, at address 0
    KSTEST2.NCR  two blocks, index 1, at addresses 0 and 1000
    KSBAD.NCR    KSTEST1.NCR with one data byte changed: the bytes reach the
                 core, the HUD shows the CRC error, and the core stays in
                 reset

KSTEST1.NCR and KSTEST2.NCR have the same test DIP switches, two bytes.

    make_tests.py
"""

import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent.parent.parent / "tools"))
import shelltool  # noqa: E402

OUT = HERE.parent / "build" / "out"
RAM = 2048

# Lives, difficulty, bonus and demo sound in byte 0, coinage in byte 1
DIP_DEFAULT = [0x96, 0x00]
DIP_SWITCHES = [
    ("Lives", 0, 2, list(enumerate(["1", "2", "3", "5"]))),
    ("Difficulty", 2, 2, list(enumerate(["Easy", "Normal", "Hard", "Hardest"]))),
    ("Bonus", 4, 1, list(enumerate(["Off", "On"]))),
    ("Demo sound", 7, 1, list(enumerate(["Off", "On"]))),
    ("Coinage", 8, 3, list(enumerate(["1C 1P", "1C 2P", "1C 3P", "2C 1P",
                                      "2C 3P", "3C 1P", "4C 1P", "Free play"]))),
]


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
    dips = shelltool.dip_records("Kitchen Sink tests", DIP_DEFAULT, DIP_SWITCHES)
    files = {
        "KSTEST1.NCR": shelltool.ncr_build(shelltool.tile_codes("test 1", "Test pattern"), test1, dips),
        "KSTEST2.NCR": shelltool.ncr_build(shelltool.tile_codes("test 2", "Two blocks"), test2, dips),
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
    print("KSTEST1.NCR, KSTEST2.NCR: DIP " + bytes(DIP_DEFAULT).hex().upper())


if __name__ == "__main__":
    main()
