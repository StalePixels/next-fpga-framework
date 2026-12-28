# Start

## What a core gets

A core is one `core_top` entity with MiSTer-style signals, a `core.ini` build description, and its HDL files. From those the shell gives it, on each board:

- its clocks, from the 50 MHz board clock ([The preprocessing tool](build-description.md#the-preprocessing-tool));
- VGA, with a scan doubler for a 15 kHz core, and frame-locked HDMI with audio, or one of the two other kinds of output ([Video](video-audio.md#video), [Audio](video-audio.md#audio));
- the analogue audio outputs ([Audio](video-audio.md#audio));
- two pads and the matrix and PS/2 keyboards, through the views it asks for ([Input](input.md));
- the Next's machine settings ([Machine settings](memory-sd.md#machine-settings));
- the HUD menu, game files loaded through the download port, and DIP switches ([HUD](hud-files.md#hud), [Game files](hud-files.md#game-files), [DIP switches](hud-files.md#dip-switches)), or a picker for plain files from anywhere on the card ([File picker](hud-files.md#file-picker));
- RESET, and the reboot to the Next ([RESET](core-interface.md#reset)).

A core can ask for more in `core.ini`. Each part is in the bitstream, and has its ports on `core_top`, only when a core asks for it:

- the board's SRAM ([SRAM](memory-sd.md#sram));
- the SD card ([SD card](memory-sd.md#sd-card));
- the PS/2 port that the keyboard does not use, for a mouse ([Mouse port](input.md#mouse-port));
- a second refresh rate, which the core changes to while it runs ([Two refresh rates](video-audio.md#two-refresh-rates));
- a memory that the shell keeps in a file on the SD card for each game, for high scores, settings and saved games ([Saved memory](saved-memory.md)).

A core can also leave out VGA or HDMI ([Video](video-audio.md#video)), and have the matrix keyboard type the symbols printed on its keys on a PC ([PC symbols](input.md#pc-symbols)).

## Starting a new core

1. Copy `cores/kitchensink/` to a new folder under `cores/`, and delete its `tests/` folder.
2. In `core.ini`, set `[core]`: the name, version and SD card folder (`dir`), the information keys for `core.cfg`, and `games = yes` if the core loads game files or `files` if it loads plain ones, such as cartridge images. Set `[clocks]`, `[video]`, `[audio]` and `[input]` for the core, and list its HDL files in `[sources]`.
3. Replace `rtl/kitchensink.vhd` and `rtl/core_top.vhd` with the core's own `core_top`, with the ports in [The core interface](core-interface.md#the-core-interface). A port the core does not use stays in the entity and is left unread, or driven to 0.
4. To turn a part on, add its section or key to `core.ini` and its ports to `core_top`. Do both: the build fails when `core.ini` asks for a part and `core_top` does not have its ports, or the other way round. For the SRAM port:

   ```
   [clocks]
   sys = 24
   mem = 100

   [sram]
   clock = mem
   ```

   `core_top` then has `sram_ready` to `sram_dout` from [The core interface](core-interface.md#the-core-interface), and drives them on `clk(1)`, the second clock listed.
5. Prepare and build as in [Building a core](#building-a-core), with the new folder in place of `cores/kitchensink`.

The core's `build/out/` then holds what goes in its SD card folder: the bitstreams, `core.cfg`, `shell.cfg` and `NOTICES.TXT`. Game files come from `shelltool.py ncr`. With `card` set in `[core]`, it also holds [`core.nxi`](core-nxi.md), the core's picture in the Next's core menu.

## Building a core

Some of the shell's files come from git submodules. Clone this repo, or a core that has it as a submodule, with `--recurse-submodules`. In a clone made without that, run:

```
git submodule update --init --recursive
```

`prepare` stops with an error when a submodule is empty.

Run the preprocessing tool first. It needs Python 3.9 or later and nothing outside the standard library.

```
python3 tools/shelltool.py prepare cores/kitchensink
```

Then build for each board, with the vendor tool's environment loaded:

```
xtclsh shell/boards/issue2/build.tcl cores/kitchensink
vivado -mode batch -source shell/boards/issue4/build.tcl -tclargs cores/kitchensink
vivado -mode batch -source shell/boards/issue5/build.tcl -tclargs cores/kitchensink
```

To build a Kitchen Sink variant, name its overlay when preparing: `python3 tools/shelltool.py prepare cores/kitchensink converter.ini` for the sample rate converter, `no-hdmi-audio.ini` for HDMI without audio, `files.ini` for the file picker in place of the game list, `two-rates.ini` for two refresh rates, `save.ini` for a saved memory. The build scripts then build that variant into the same places. An overlay can also give a core another kind of output ([More than one kind in a release](video-audio.md#more-than-one-kind-in-a-release)).

When timing is not met, or a clock is over a limit of the part, the script says so and ends with an error. The bitstream and the reports are there all the same. When there is no bitstream, that is an error too.

The Issue 2 build runs ISE in a second process, `project.tcl`, because `xtclsh` can crash as it exits after a good build. `build.tcl` goes by the files that ISE leaves.

The bitstreams land in `cores/kitchensink/build/out/`, beside the `core.cfg`, `shell.cfg` and `NOTICES.TXT` that the tool writes there. The folder's contents go in the core's folder on the SD card, `/machines/<dir>/`. Each build script makes a fresh project in `cores/kitchensink/build/<board>/` (`issue2.xise`, `issue4.xpr`, `issue5.xpr`), which opens in ISE Project Navigator or the Vivado GUI.

### Names of the bitstreams

On the KS1, a build with both VGA and HDMI is `core.bit`, one with VGA alone `core-vga.bit`, and one with HDMI alone `core-hdmi.bit`. On every board, a build with `[video] timing = direct` has `-direct` before `.bit`: `core-direct.bit`, `core2-direct.bit`, `core3-direct.bit`, and `core-vga-direct.bit` and `core-hdmi-direct.bit` on the KS1. One with `timing = stored` has `-stored` in the same place.

## Kitchen Sink

Kitchen Sink draws a test picture at 15 kHz arcade timing: a 6 MHz pixel clock, 384 × 262 pixels per frame with 320 × 240 visible, for 15.625 kHz lines and 59.64 Hz frames. On VGA it shows at 31.25 kHz. On HDMI it shows as 720 × 480 at 59.64 Hz, each core line on two HDMI lines and each core pixel on two or three HDMI pixels.

- Eight colour bars across the top: white, yellow, cyan, green, magenta, red, blue, black.
- Under the bars, a white block, 8 pixels high, that starts at the left edge after a reset and moves one pixel per frame. It stops at the right edge, about 5 seconds after a reset.
- The input panel, with anything pressed in black on green:
  - `JOY0` and `JOY1`: one letter per bit of `joystick_0` and `joystick_1` (R L D U B C A S Y Z X M, S for Start and M for Mode), then the whole value in hex.
  - `SRAM`: the test of the SRAM port. `TESTING`, then the size found and `PASS`, or the size and `ERRORS` with the number of wrong words in hex. `NONE` when the sockets are empty.
  - `MOUSE`: the buttons, L M R, or `NONE` until a mouse answers.
  - `KEY`: the name of the last key pressed, when it has no character, such as `F1`, `CTRL` or `UP`.
  - Under it, the text typed on either keyboard, with a cursor. Backspace takes a character back and Enter empties the line.
  - Beside these, the last eight `ps2_key` events, newest at the top: E0 for an extended key, the code in hex, DN or UP.
  - `NMI PRESSES`: how many `nmi_press` pulses have arrived, green while one is high.
  - Beside it, `settings`: `SD` and `FAT` show whether the SD card and its FAT32 file system were found, and `DBL`, `60HZ` and `SND` the `scandoubler`, `50_60hz` and `hdmisound` values.
  - `LD`: the download port. `I` is the last `ioctl_index`, `N` the bytes received since the last reset and `S` their sum. `R` is the sum of the whole 2 KB load RAM and the six bytes after it are the RAM's first bytes, both read back from the RAM after each download. All in hex. Downloads with index 254 do not count here.
  - `DIP`: the DIP switch bytes 0 to 7, in hex, as the last index 254 download left them.
- Four ramps along the bottom: red, green, blue and grey, each in eight steps, one for each RGB333 level.
- A white line on the outermost pixels, with a black line just inside it.
- The mouse pointer on top of everything, when there is a mouse.

Three files in `cores/kitchensink/rtl/` are examples to copy, one for each part. Each works without the others, and its header says how to use it in another core and how to remove it from this one.

| File | `core.ini` | Shows how to |
|---|---|---|
| `sram_test.vhd` | `[sram] clock = sys` | make requests on the SRAM port with no gap, match each answer to its request, and use the byte enables |
| `mouse_pointer.vhd` | `[input] mouse = yes` | start a PS/2 mouse, also one that is plugged in later, and read its packets |
| `typed_text.vhd` | `[input] symbols = yes`, with the `event` view | turn key events into characters and key names |

`save_memory.vhd` is another, for `[core] save`: a memory of 2 KB that the shell keeps in a file. It is in the build with `save.ini` only, which has `saving.vhd` as its `core_top`, in place of `core_top.vhd`. The panel then has a line `SAVED` with the number of times that fire on the left pad, or Space, went down. The line goes off while the shell reads the memory. The count is in the memory's first and last byte, so it goes on from there after the power was off. Each game file has its own.

`two_rates.vhd` is one more, for `[video2]`. It is the `core_top` of the build with `two-rates.ini`, in place of `core_top.vhd`. The frame has 262 lines or 312, for 59.64 or 50.08 Hz. The menu's Speed picks one, and until then the Next's `50_60hz` setting does.

The SRAM test overwrites the whole SRAM after every reset.

Kitchen Sink builds with the `event` and `pad` views, `symbols = yes` and `nmi = core`. It does not show the `matrix` view, which `symbols = yes` excludes, or use the SD card for the core, which the game list and the file picker exclude. Its folder on the SD card is `/machines/kitchen/`. A reset restarts only the moving block: the picture keeps running, so the HUD shows while a game loads.

Kitchen Sink keeps each downloaded byte with an address below 2048 in its 2 KB load RAM, except with index 254, whose bytes 0 to 7 are its DIP switch bytes. `python3 cores/kitchensink/tests/make_tests.py` writes test game files into `cores/kitchensink/build/out/` and prints what lines `LD` and `DIP` show after each one: two that load, with test DIP switches, and one with a changed byte, which shows `CRC error`. With `files.ini` the menu has the file picker, for files with the extension `.bin`, and no game list. Line `LD` then shows index 0 and the low 16 bits of the picked file's length and byte sum.

Kitchen Sink plays a sine tone on each channel: 440 Hz on the left, 880 Hz on the right, at half of full scale. Once a game's DIP switch bytes have arrived, bit 7 of byte 0 at 0 silences both channels, on HDMI and the analogue outputs, until it is 1 again: in the test games that is Demo sound Off. With `core.ini` it makes 48 kHz samples itself. With `converter.ini` it makes 31.25 kHz samples, and the shell's converter takes them to 48 kHz. With `no-hdmi-audio.ini` the tone plays on the analogue outputs only.
