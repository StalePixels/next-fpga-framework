#!/usr/bin/env python3
# StalePixels FPGA Framework: Kitchen Sink 2 files
# SPDX-License-Identifier: MPL-2.0
"""Writes the two data files of Kitchen Sink 2 (computer.ini):

    build/out/test.bin        the file that the Next firmware loads into the
                              SRAM for the core to check. It goes in the
                              core's folder on the SD card.
    rtl/computer_panel.mem    the panel's text, for $readmemh. It is in the
                              repository. Run this again after a change below.

    make_computer.py [--bad]    --bad: test.bin with one byte changed
"""

import pathlib
import struct
import sys

CORE = pathlib.Path(__file__).resolve().parent.parent

FILE_WORDS = 1024          # FILE_WORDS in rtl/computer.vhd
FILE_START = b"KITCHEN2"   # START in rtl/sram_preload.vhd

LINES, COLUMNS = 16, 128

MATRIX = """
CAP Z   X   C   V   EXT UP
A   S   D   F   G   CL  GRP
Q   W   E   R   T   TRU INV
1   2   3   4   5   BRK EDT
0   9   8   7   6   ;   "
P   O   I   U   Y   ,   .
ENT L   K   J   H   DEL RGT
SPC SYM M   N   B   LFT DWN
""".split("\n")[1:9]


def test_file():
    """FILE_START, a pattern, and a last word that makes the sum of the
    16-bit words 0."""
    data = FILE_START + bytes((i * 7 + i // 256) & 255 for i in range(8, 2 * FILE_WORDS - 2))
    total = sum(struct.unpack(f"<{FILE_WORDS - 1}H", data))
    return data + struct.pack("<H", -total & 0xFFFF)


class Panel:
    """Cells as computer.vhd reads them: text with a lamp, or hex digits."""

    def __init__(self):
        self.cells = [[ord(" ")] * COLUMNS for _ in range(LINES)]

    def text(self, line, column, text, lamp=0):
        for i, c in enumerate(text):
            self.cells[line][column + i] = lamp << 8 | ord(c)

    def digits(self, line, column, first, count):
        for i in range(count):
            self.cells[line][column + i] = 128 + first + i

    def words(self, line, column, *words):
        """Words with a space between, each a (text, lamp)."""
        for text, lamp in words:
            self.text(line, column, text, lamp)
            column += len(text) + 1


def panel():
    p = Panel()
    for n in range(2):
        p.text(n, 1, f"JOY{n}")
        for i, c in enumerate("RLDUBCASYZXM"):
            p.text(n, 6 + 2 * i, c, 1 + 12 * n + i)
        p.digits(n, 30, 8 * n, 8)
    for row, names in enumerate(MATRIX):
        for col in range(7):
            p.text(2 + row, 1 + 4 * col, names[4 * col:4 * col + 3].rstrip(), 25 + 7 * row + col)
    for i in range(8):
        p.text(2 + i, 30, "E0", 81 + i)
        p.digits(2 + i, 33, 16 + 2 * i, 2)
        p.words(2 + i, 36, ("DN", 89 + i), ("UP", 97 + i))
    p.words(0, 44, ("FILE IN SRAM", 0), ("OK", 113), ("BAD", 114), ("NOT LOADED", 115))
    p.words(2, 44, ("SRAM", 0), ("TESTING", 106), ("NONE", 110), ("1", 107), ("2", 108), ("4", 109), ("MB", 0))
    p.words(3, 49, ("PASS", 111), ("ERRORS", 112))
    p.digits(3, 61, 32, 4)
    p.words(5, 44, ("SD CARD", 0), ("WAIT", 116), ("NO CARD", 117), ("FAILED", 118))
    p.words(6, 52, ("V1", 119), ("V2", 120), ("HIGH CAPACITY", 121))
    p.words(7, 44, ("SECTOR 0  SIGNATURE", 0), ("55AA", 122))
    p.text(7, 69, "READ")
    p.digits(7, 74, 36, 4)
    p.text(8, 44, "PARTITION 1  TYPE")
    p.digits(8, 62, 40, 2)
    p.text(8, 65, "START")
    p.digits(8, 71, 42, 8)
    p.text(10, 1, "NMI", 105)
    for i, (name, bit) in enumerate((("SD", 3), ("FAT", 4), ("DBL", 0), ("60HZ", 1), ("SND", 2))):
        column = 16 + [0, 4, 9, 14, 20][i]
        p.text(10, column, name)
        p.digits(10, column + len(name), 63 + bit, 1)
    p.text(11, 1, "DOWNLOAD", 123)
    p.text(11, 10, "I")
    p.digits(11, 11, 52, 2)
    p.text(11, 14, "A")
    p.digits(11, 15, 54, 7)
    p.text(11, 23, "D")
    p.digits(11, 24, 61, 2)
    return p


def mem_file(cells):
    out = ["// The panel of Kitchen Sink 2, written by tests/make_computer.py. Do not edit.",
           "// computer.vhd says what a cell holds. In the comments, # is a hex digit."]
    for n, line in enumerate(cells):
        text = "".join("#" if c & 128 else chr(c & 127) for c in line).rstrip()
        out.append(f"// {n:2}: {text}".rstrip())
        out += [" ".join(f"{c:04X}" for c in line[i:i + 16]) for i in range(0, COLUMNS, 16)]
    return "\n".join(out) + "\n"


def main():
    data = bytearray(test_file())
    if sys.argv[1:] == ["--bad"]:
        data[1000] ^= 1
    elif sys.argv[1:]:
        sys.exit(__doc__)
    out = CORE / "build" / "out"
    out.mkdir(parents=True, exist_ok=True)
    (out / "test.bin").write_bytes(data)
    (CORE / "rtl" / "computer_panel.mem").write_text(mem_file(panel().cells))


if __name__ == "__main__":
    main()
