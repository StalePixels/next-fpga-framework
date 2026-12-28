#!/usr/bin/env python3
# StalePixels FPGA Framework: core.nxi maker
# SPDX-License-Identifier: MPL-2.0
"""Makes core.nxi, the picture in the Next's core menu, from a PNG file.

    card.py <card.png> <core.nxi> [<preview.png>]

The PNG file is 258 x 108 pixels, with 8 bits for each channel or a palette, and
has no transparent pixels. Its colours go to the Next's 9 bits, 3 for each
channel, and at most 239 of them can be other than the menu's own.

The preview is what is in core.nxi, 3 times as large, on the menu's background and
in its frame. Dotted lines show the rows where the firmware writes the core's name.

docs/core-nxi.md describes the format.
"""

import pathlib
import struct
import sys
import zlib

WIDTH, HEIGHT = 258, 108
NAME_ROWS = (97, 106)
# Colours 0 to 15 are the menu's own, and the firmware compares them.
MENU = bytes.fromhex("000001002a01ff01920125017b01e40159000301fd00f000fc01b70055001700")
TRANSPARENT = 227
SIGNATURE = b"\x89PNG\r\n\x1a\n"


class CardError(Exception):
    pass


def read_png(path):
    """The rows of a PNG file, each a list of (red, green, blue)."""
    data = path.read_bytes()
    if data[:8] != SIGNATURE:
        raise CardError(f"{path} is not a PNG file")
    chunks, at = {}, 8
    while at + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[at:at + 8])
        chunks[kind] = chunks.get(kind, b"") + data[at + 8:at + 8 + length]
        at += length + 12
    width, height, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", chunks[b"IHDR"])
    if (width, height) != (WIDTH, HEIGHT):
        raise CardError(f"{path} is {width} x {height}, not {WIDTH} x {HEIGHT}")
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[colour]
    if interlace or not (depth == 8 or colour == 3 and depth < 8):
        raise CardError(f"{path} is interlaced or does not have 8 bits for each channel")
    raw = zlib.decompress(chunks[b"IDAT"])
    stride = (width * channels * depth + 7) // 8
    before, rows = bytearray(stride), []
    for y in range(height):
        start = y * (stride + 1)
        kind, line = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        for i in range(stride):
            a = line[i - channels] if i >= channels else 0
            b = before[i]
            c = before[i - channels] if i >= channels else 0
            if kind == 1:
                add = a
            elif kind == 2:
                add = b
            elif kind == 3:
                add = (a + b) // 2
            elif kind == 4:
                add = min((abs(b - c), 0, a), (abs(a - c), 1, b), (abs(a + b - 2 * c), 2, c))[2]
            else:
                add = 0
            line[i] = (line[i] + add) & 255
        rows.append(line)
        before = line
    palette, alpha = chunks.get(b"PLTE", b""), chunks.get(b"tRNS", b"")
    if alpha and colour != 3:
        raise CardError(f"{path} has a transparent colour")

    def pixel(line, x):
        if colour == 3:
            bit = x * depth
            n = line[bit // 8] >> (8 - depth - bit % 8) & (1 << depth) - 1
            if alpha[n:n + 1] not in (b"", b"\xff"):
                raise CardError(f"{path} has transparent pixels")
            return tuple(palette[3 * n:3 * n + 3])
        part = line[x * channels:(x + 1) * channels]
        if channels in (2, 4) and part[-1] != 255:
            raise CardError(f"{path} has transparent pixels")
        return tuple(part[:3]) if channels > 2 else (part[0],) * 3

    return [[pixel(line, x) for x in range(width)] for line in rows]


def write_png(path, rows):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    head = struct.pack(">IIBBBBB", len(rows[0]), len(rows), 8, 2, 0, 0, 0)
    raw = b"".join(b"\0" + bytes(v for p in row for v in p) for row in rows)
    path.write_bytes(SIGNATURE + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(raw, 9))
                     + chunk(b"IEND", b""))


def encode(colour):
    """Two bytes of the palette, from three channels of 0 to 7."""
    r, g, b = colour
    return bytes([r << 5 | g << 2 | b >> 1, b & 1])


def decode(pair):
    return pair[0] >> 5, pair[0] >> 2 & 7, (pair[0] & 3) << 1 | pair[1] & 1


def make(rows):
    """The bytes of core.nxi."""
    pixels = [tuple((v * 14 + 255) // 510 for v in rows[y][x])
              for x in range(WIDTH) for y in range(HEIGHT)]
    # Two magentas would be transparent. The nearest one that is not takes their place.
    pixels = [(7, 0, 5) if encode(p)[0] == 0xE3 else p for p in pixels]
    index = {}
    for i in range(16):
        index.setdefault(decode(MENU[2 * i:2 * i + 2]), i)
    free = [i for i in range(16, 256) if i != TRANSPARENT]
    new = sorted(set(pixels) - set(index))
    if len(new) > len(free):
        raise CardError(f"the picture has {len(new)} colours besides the menu's own, "
                        f"and there is room for {len(free)}")
    index.update(zip(new, free))
    palette = bytearray(512)
    for colour, i in index.items():
        palette[2 * i:2 * i + 2] = encode(colour)
    palette[:32] = MENU
    palette[2 * TRANSPARENT:2 * TRANSPARENT + 2] = b"\xe3\x01"
    return bytes(palette) + bytes(index[p] for p in pixels)


def preview(data, margin=12, scale=3):
    """The rows of the preview, from the bytes of core.nxi."""
    def colour(i):
        return tuple(v * 255 // 7 for v in decode(data[2 * i:2 * i + 2]))
    wide, high = WIDTH + 2 * margin, HEIGHT + 2 * margin
    rows = [[colour(1)] * wide for _ in range(high)]
    for x in range(-1, WIDTH + 1):
        for y in range(-1, HEIGHT + 1):
            inside = 0 <= x < WIDTH and 0 <= y < HEIGHT
            rows[margin + y][margin + x] = colour(data[512 + x * HEIGHT + y] if inside else 13)
    for y in NAME_ROWS:
        for x in range(0, WIDTH, 4):
            rows[margin + y][margin + x] = colour(3)
    return [[p for p in row for _ in range(scale)] for row in rows for _ in range(scale)]


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    source, target, *view = map(pathlib.Path, sys.argv[1:])
    try:
        data = make(read_png(source))
        target.write_bytes(data)
        if view:
            write_png(view[0], preview(data))
    except (CardError, OSError) as error:
        sys.exit(f"card.py: {error}")
    print(f"{target}: {len(set(data[512:]))} colours")


if __name__ == "__main__":
    main()
