# HUD and files

## HUD

The HUD is a ZX Spectrum-style overlay: 32 × 24 cells of 8 × 8 pixels in the middle of the core's visible picture, at the core's own resolution. It mixes into the core's colour before the VGA and HDMI paths, so it shows on HDMI, on 31 kHz VGA and on 15 kHz VGA.

With `timing = direct`, and on VGA with `stored`, the HUD measures the picture that the core sends, and takes the middle of it. A HUD pixel is two pixels wide in a picture of 512 pixels or more, and two lines high in one of 320 lines or more. In a picture of 320 to 383 lines the outer rows of cells are cut, which the menu does not use. When the timing changes, the HUD has its new place by the second whole frame. HBlank must come on each visible line, 8 clocks of `clk(0)` or longer. On HDMI with `stored` the HUD is on the 640 × 480 picture, twice its size, and the core's timing does not move it.

- 128 tiles of 1 bit per pixel, 8 bytes each.
- A tilemap and an attribute map, one byte per cell each. The attribute is the Spectrum's: ink, paper and bright. Bit 7, the Spectrum's flash bit, makes the cell transparent: the core's picture shows and the tile is not drawn.
- Its 4 KB memory is one block RAM port for the microcontroller, which writes it, and one for the video side, which reads each cell's tile row and attribute during the cell before it.

The bitstream loads the tiles into the HUD's memory, and nothing writes them after that: the ZX Spectrum character set from the ZX Spectrum 48K ROM (0x3D00 to 0x3FFF, Amstrad's copyright, used with Amstrad's permission), with an up arrow at 0x5E, `£` at 0x60 and `©` at 0x7F, as tile codes 32 to 127, plus two more: tile 1, the diagonal half cell that draws the menu's colour stripes, and tile 2, a down arrow.

The core's folder `/machines/<dir>/` holds `shell.cfg`, which the tool makes. At start the microcontroller looks for it, by the short name `dir` that the tool puts into the shell. With no `shell.cfg` there is no HUD: the core starts and DRIVE does nothing. The core starts at once in either case.

DRIVE opens and closes the menu. The arrow keys or pad directions move, and Enter or pad fire selects. Esc (BREAK on the Next's keyboard), Space or the pad's second button goes back, and back from the menu closes it. The menu is a box in the style of the ZX Spectrum 128K menu: a black title bar with the core's name and four colour stripes, the items on white and the chosen one on cyan.

- **Resume**: closes the menu. It is the first item and is chosen when the menu opens. DRIVE does the same, and the line says so.
- **Speed**: the present refresh rate, `60 Hz` or `50 Hz` for example, in the menu of a core with two ([Two refresh rates](video-audio.md#two-refresh-rates)). Select, left or right asks the core for the other one, without a reset. The text follows what the core sends.
- **Reset core**: the same as a short press of RESET.
- **Exit to Next**: reboots from flash slot 0, the same as a long hold of RESET.
- **About**: the version of this framework, the core's name and version, and the board.

While the HUD is open the core gets no input: `joystick_0` and `joystick_1` are 0, `keyb_col` reads all 1, and `ps2_key` gives no key that goes down. It still gives the keys that go up, so a key that was down when the menu opened does not stay down in the core.

`shell.cfg` is binary: the bytes `SPSH`, a format version (1), then records of a type byte, a length byte and that many bytes of data, ending with type 0. Type 1 is the core's name and type 2 its version, both in tile codes. Type 3, with no data, puts the game list in the menu. Type 4 puts the file picker there. Its data is the extension from `[core] files` in 3 bytes, in upper case and padded with spaces, as in a FAT short name. A file has type 3 or type 4, never both. Type 5 is two bytes, the rates of the first and the second timing in whole Hz, and puts Speed in the menu. Type 6 is `[core] save`, two bytes, low byte first. The microcontroller skips record types it does not know.

The HUD shows over the core's picture, so a core whose video stops while it is in reset shows no HUD while a game or a picked file loads.

### Long lists

Games, Files and DIP switches show 12 rows at a time. A list with more has a grey footer in the box's last row. A list that fits has none.

| | Rows above | Rows below |
|---|---|---|
| Yes | `↑ More` at the left | `More ↓` at the right |
| No | `Start` at the left | `End` at the right |

In Games and Files, right goes to the first row of the next page and left to the last row of the previous one. On the last page right goes to the last row, and on the first page left goes to the first.

## Game files

A game is one `.ncr` file in the core's folder. With the game list on, the menu has **Games** after Resume: the `.ncr` files in the folder, each by the name inside it. Choosing one loads it: the shell holds the core in reset, sends the file's ROM data through the download port, and releases the core when the file's CRC matches. The list shows 12 games at a time ([Long lists](#long-lists)). The errors are:

- `Read error`: the card gives no answer, an error, or no data for 200 ms. A core gives it too when it holds `ioctl_wait` for so long that 512 bytes take 500 ms.
- `Bad file`: the header is wrong, or the file's length is not what the header says.
- `CRC error`: a byte in the file is wrong, or the file is not contiguous on the card.

After an error the core stays in reset until a load works. Reset core and RESET do not let it go, because a core cannot tell a part of a file from a whole one.

A file must be contiguous on the card: the shell reads its sectors in order from its first cluster. The CRC catches a file that is not.

One read command (CMD18) covers the whole file. The microcontroller waits for each 512-byte block of the card and then starts a run of the SPI port, which takes the bytes from the card to the download port and through the CRC by itself. So a load gets about 0.6 MB a second, less the time that the card takes between its blocks. The SPI clock is 6.25 MHz, and stops while the core holds `ioctl_wait`.

The download port follows MiSTer:

- `ioctl_download` is high while a load record's data comes, and `ioctl_index` is that record's index.
- `ioctl_wr` is a one-clock pulse for each byte, with `ioctl_addr` and `ioctl_dout` valid.
- While the core holds `ioctl_wait` high, no `ioctl_wr` comes.
- No `ioctl_wr` comes with `ioctl_download` low. When a core holds `ioctl_wait` until the load ends with `Read error`, the byte that waited is dropped, and the next load starts with its own first byte.

The bytes come about 1.28 us apart at the least. A core that needs longer for one uses `ioctl_wait`.

The core decides where each byte goes. It is in reset during the whole load, so its download logic must not depend on `reset`.

`shelltool.py ncr <game.ini> <out.ncr>` makes a game file from a description:

```
[game]
name = Game name

[load]
blocks =
    0 0x0000 rom1.bin
    0 0x4000 rom2.bin
```

Each block line is an `ioctl_index`, a start address and a file relative to `game.ini`. The blocks load in the order listed. Blocks that follow on from each other, with the same index and each from the address where the one before it ends, become one load record in the game file. So a game in many files takes little of the header, and `ioctl_download` stays high from the first of them to the last.

An optional `[dips]` section gives the game's DIP switches:

```
[dips]
default = 96,00
switches =
    Lives; 0,1; 1,2,3,5
    Bonus; 4; Off,On
```

`default` is the DIP switch bytes, in hex: the game's defaults. Each switch line is a name, its bits (one bit, or the first and last) and its choices, whose values count up from 0. A fourth field gives the values when they do not: `Colour test; 0,1; Off,On; 0,3`. A switch is 1 to 8 bits, within at most 8 bytes. `mra = game.mra` in `[dips]` instead takes the defaults and switches from a MiSTer MRA file's `<switches>` entry, with each `<dip>`'s `name`, `bits`, `ids` and optional `values`.

The file holds, in order: the bytes `SPNC`, a format version (1), the name's length, the number of load records and the number of DIP switch records; the name in tile codes; the load records, 12 bytes each (index, three zero bytes, then the address and the length, 32 bits each, low byte first); the DIP switch records, each a length byte and that many bytes (below); bytes of 0 up to 512 bytes, one sector of the card, which is the most that all of this can take; the ROM data of each load record in turn; and a CRC-32 of every byte before it, high byte first.

The CRC-32 has the usual polynomial, 0x04C11DB7, and starts from all ones. It takes the high bit of each byte first, the order in which the bits come from the card, and is not inverted (CRC-32/MPEG-2). So the CRC of a whole file is 0. `ncr_crc` in `tools/shelltool.py` gets it from zlib's.

A DIP switch record starts with its kind. Kind 0 holds the defaults: the byte count, then the bytes. Kind 1 is a switch: its first bit, its bit count, its choice count, its name's length and the name in tile codes, then for each choice its value, its text's length and the text in tile codes.

## DIP switches

A loaded game with DIP switch records adds **DIP switches** to the HUD menu. It lists each switch with its choice; the left and right keys, or select, change the choice. The list ends with three choices:

- **Save**: apply the settings and write them to the game's settings file.
- **Exit**: apply them for this session only.
- **Cancel**: discard the changes.

The shell applies the settings by sending the DIP switch bytes through the download port with `ioctl_index` 254, from address 0, as MiSTer does. It does not reset the core: a core that needs a reset for new settings resets itself.

A game's settings file is in the core's folder, with the game file's short name and the extension `DIP`: `KSTEST1.NCR` has `KSTEST1.DIP`. It holds the DIP switch bytes. When a game loads, the shell sends the bytes from its settings file, or the game's defaults when there is no settings file of the right size. Save creates the file the first time and writes it after that. The `.ncr` is never written. Deleting the settings file returns the game to its defaults.

To create the file, the microcontroller takes a free entry in the folder's directory and the first free cluster from the FSInfo hint on, and marks it in every FAT copy. It then sets the FSInfo free cluster count to 0xFFFFFFFF, FAT32's value for unknown, and moves the hint past that cluster. A folder whose directory has no free entry cannot take a new settings file: Save then shows `Save error`.

## The file that loads at start

The line `game=` in the core's `core.cfg` on the SD card names a file in the core's folder:

```
game=PACMAN.NCR
```

The core loads it at start, with no key pressed. The build writes the line from `[core] game`, and a user can edit it, add it or delete it. The line starts with `game=` in lower case. The name is the file's short name, 8 characters, a dot and 3 more at the most, in any case. A file with a longer name has a short name too, such as `SONICT~1.SMS`. The Next's firmware skips the line. So does the microcontroller when it starts with anything else, such as `;`.

With the game list on, a game that is the only one in the folder loads when `core.cfg` names none, or one that is not there. With several games, or none, the menu opens at the list.

With the file picker, the picker opens when `core.cfg` names no file, or one that is not there.

A named file that does not load shows its error, and the core stays in reset until a load works.

## File picker

`[core] files = sms` gives the core a file picker, for a core that loads a plain file, such as a cartridge image. The user picks any file with that extension, in any folder of the card's FAT32 file system. The file needs no conversion.

The menu then has **Files** after Resume, where the game list would be. The picker opens in the core's folder:

- `..`, the folder above, comes first in every folder but the root. Folders come next, with a `/` after the name, then the files with the extension. Folders and files are each in order of name, and case makes no difference.
- Names are the long ones, or the short name when there is no long one. The HUD cuts a name that is wider than the row, and shows `?` for `^`, `` ` `` and any character outside ASCII.
- Hidden and system entries do not show. An empty folder has only `..`, and an empty root says `Empty`.
- The list shows 12 rows at a time ([Long lists](#long-lists)). Moving past the last row or the first one shows the next or the previous page. A folder can have any number of entries.
- Select opens a folder or loads a file. Back goes to the menu. The picker keeps its folder and row until the core is loaded again.

Choosing a file loads it. The shell holds the core in reset, sends the file through the download port, then releases the core and closes the menu.

- `ioctl_index` is 0, and `ioctl_addr` counts up from 0.
- `ioctl_download` is high from the first byte to the last.
- The core gets every byte of the file and nothing else. A header that a copier or a dumping tool put in front of the data comes too, and the core deals with it.
- The file does not have to be contiguous. The microcontroller follows its cluster chain and reads each contiguous piece with one read command (CMD18), with the runs of the SPI port that game files use.

A plain file has no CRC, so the shell cannot see a wrong byte in it. The errors are:

- `Read error`: as for a game file. A folder that the card does not give shows it too.
- `Bad file`: the file is empty, or its cluster chain ends early or is not valid.

After an error the core stays in reset until a load works. Reset core and RESET do not let it go, because a core cannot tell a part of a file from a whole one.

A build with the file picker has no game list and no DIP switches, and the core cannot have the SD card.
