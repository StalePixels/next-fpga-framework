# core.nxi: the picture in the Next's core menu

The Select Core menu of the ZX Spectrum Next firmware shows one card for each core. `core.nxi` is the picture on that card. It goes in the core's folder on the SD card, next to the bitstream: `/machines/<dir>/core.nxi`. One file serves every board.

The file is optional. A core without one gets a plain card with its name on it. This page describes firmware 1.46.

`splash.nxi` is a different file. The firmware shows that one when it starts the core, and this page does not cover it.

## The file

The picture is 258 pixels wide and 108 high, with one byte a pixel and its own palette. The file is always 28,376 bytes.

| Offset | Bytes | Contents |
|---|---|---|
| `0x0000` | 512 | Palette: 256 colours, 2 bytes each |
| `0x0200` | 27,864 | Pixels: 258 columns of 108 bytes |

There is no signature, no size field and no compression. Other `.nxi` files on the Next are often full 256 x 192 Layer 2 screens of 49,664 bytes. The menu ignores a file of that size.

### Pixels

The pixels run down each column, then on to the next column to the right. The menu uses the Next's 320 x 256 Layer 2 mode, which stores its pixels in the same order. An image tool that writes rows produces a scrambled card.

```
offset of pixel (x, y) = 512 + x * 108 + y      x = 0 to 257, y = 0 to 107
```

Each byte is a palette index.

### Palette

Each colour has 9 bits, 3 each for red, green and blue. The first byte is `RRRGGGBB`. The second byte holds the lowest bit of blue in bit 0, and its other bits are 0. This is the order in which NextReg `0x44` takes a colour. Colour `n` is at offset `n * 2`.

To convert an 8-bit channel to 3 bits, use `round(value * 7 / 255)`.

| Index | Contents |
|---|---|
| 0 to 15 | The menu's own colours. These must be the exact bytes in the table below. The picture can use them. |
| 16 to 226 | Free for the picture |
| 227 | Must be `E3 01`, the Next's transparent colour. Do not use this index in the picture. |
| 228 to 255 | Free for the picture |

No other colour can have `E3` as its first byte. That rules out two bright magentas, `#FF00DA` and `#FF00FF`. The Next compares only the first byte when it looks for transparent pixels, so both would show as holes. Set unused colours to `00 00`.

### The menu's colours

| Index | Bytes | R G B, 0 to 7 | Colour | Where the card uses it |
|---|---|---|---|---|
| 0 | `00 00` | 0 0 0 | `#000000` |  |
| 1 | `01 00` | 0 0 2 | `#000048` | Screen background, and the floor of the plain card |
| 2 | `2A 01` | 1 2 5 | `#2448B6` |  |
| 3 | `FF 01` | 7 7 7 | `#FFFFFF` | The name on the card |
| 4 | `92 01` | 4 4 5 | `#9191B6` |  |
| 5 | `25 01` | 1 1 3 | `#24246D` | Wall of the plain card |
| 6 | `7B 01` | 3 6 7 | `#6DDAFF` |  |
| 7 | `E4 01` | 7 1 1 | `#FF2424` |  |
| 8 | `59 00` | 2 6 2 | `#48DA48` |  |
| 9 | `03 01` | 0 0 7 | `#0000FF` |  |
| 10 | `FD 00` | 7 7 2 | `#FFFF48` |  |
| 11 | `F0 00` | 7 4 0 | `#FF9100` |  |
| 12 | `FC 01` | 7 7 1 | `#FFFF24` |  |
| 13 | `B7 00` | 5 5 6 | `#B6B6DA` | Frame, and the line under the name |
| 14 | `55 00` | 2 5 2 | `#48B648` |  |
| 15 | `17 00` | 0 5 6 | `#00B6DA` |  |

## On the screen

![Diagram of the Select Core screen, 320 x 256 pixels, with coordinates as x, y from 0, 0 at the top left. The screen background is dark blue, #000048, menu colour 1. The picture from core.nxi is 258 x 108 pixels, from 32, 60 at its top left to 289, 167 at its bottom right. A frame 1 pixel wide in pale lilac, #B6B6DA, menu colour 13, is just outside the picture, from 31, 59 to 290, 168. The plain card's background is drawn inside the frame: a wall in picture rows 0 to 81, screen rows 60 to 141, in #24246D, menu colour 5, and a floor in picture rows 82 to 107, screen rows 142 to 167, in #000048, menu colour 1. A band across picture rows 97 to 106, screen rows 157 to 166, marks where the firmware draws the core's name, centred on the screen. Outside the frame, the heading is at the top of the screen, the manufacturer, year, copyright, licence and author are below the card, and the keys are at the bottom.](core-nxi.svg)

- The firmware draws a frame, 1 pixel wide, just outside the picture. Do not draw one.
- The firmware draws the core's name over the picture, centred, in rows 97 to 106. The picture shows through between the letters. Keep those rows plain and dark, and leave the name out of the picture.
- The name and the text under the card come from `core.cfg`, which the framework writes from `[core]` in `core.ini`.
- The plain card has a wall in index 5 and a floor in index 1. The pictures that come with the Next, for the Next itself and the QL, use the same two colours behind the machine. Their floors start at row 80 and row 81. Use the same background to match them.

## Making one

Draw the picture as a PNG file of 258 x 108 pixels, and name it in `core.ini`:

```
[core]
card = card.png
```

`shelltool.py prepare` then writes `core.nxi` into `build/out/`, with the bitstreams. The path is relative to the core's directory.

To see the card while you draw it, or for a core without the framework, run:

```
python3 tools/card.py card.png core.nxi preview.png
```

It makes `core.nxi` with the menu's colours and the transparent colour in place, and stops with an error when the picture does not fit the format. It needs Python 3.9 or later and nothing outside the standard library. `preview.png` is optional: it shows the card as the menu does, 3 times as large, with dotted lines at the first and the last row of the name.

For a picture that goes with the others in the menu:

- Show one large, clear subject. A TV across the room is the usual screen.
- Start from the plain card: the wall in `#24246D` in rows 0 to 81, and the floor in `#000048` below it. Stand the subject on the floor or hang it in front of the wall, with a soft shadow, and leave some wall at each side.
- Keep rows 95 to 107 plain and dark, for the name.
- Draw with the levels that the Next has for each channel: 0, 36, 72, 109, 145, 182, 218 and 255. The tool takes the nearest one, which can put bands or stray dots in a smooth picture.

## When the firmware rejects a file

The firmware checks the file before it draws anything. When a check fails, it shows the plain card, with no message. If your picture does not show, look for one of these:

- The file is missing, or has the wrong name.
- The file is not exactly 28,376 bytes.
- The first 32 bytes are not the menu's colours.
- Colour 227, at offset `0x1C6`, is not `E3 01`.
- Another colour has `E3` as its first byte.

The firmware does not check the pixels. A file with its pixels in rows passes, and shows scrambled.

## Sources

- The loader in `TBBLUE.FW` 1.46, from [tbblue](https://gitlab.com/thesmog358/tbblue). It is at `$7294` in block 9, the menu, which runs at `$6000`. The code that draws the frame, the plain card and the name is at `$788B` to `$79A7`. The menu's colours are at `$6027`. The firmware source in tbblue is version 1.44, which does not have this menu.
- `machines/next/core.nxi` and `machines/ql/core.nxi` in tbblue. `machines/ql1024` has the same picture as `ql`.
