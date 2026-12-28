# Build description

## The build description

`core.ini` has six sections that every core needs:

```
[core]
name = Kitchen Sink
version = 0.1
dir = kitchen
games = yes

[clocks]
sys = 24

[video]
pixel_rate = 6
h_total = 384
v_total = 262
h_visible = 320
v_visible = 240

[audio]
sample_rate = 48000
converter = no
hdmi = yes

[input]
views = matrix event pad
nmi = core

[sources]
files =
    rtl/kitchensink.vhd
    rtl/core_top.vhd
```

An option is read only from the section and key below. The tool ignores a key it does not know, so check the spelling of a new one. A value outside the ones listed, or a missing key with no default, stops the tool with an error that names the section and key.

`[core]`: what the core is called and where it lives.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `name` | text | none, required | The name in the HUD and in `core.cfg` |
| `version` | text | none, required | The version in the HUD |
| `dir` | 1 to 8 letters, digits, `_` or `-` | none, required | The core's folder on the SD card, `/machines/<dir>/`. The microcontroller finds it by its FAT short name. The build also puts it in the header of the bitstream, so give every core a `dir` of its own. |
| `games` | `yes`, `no` | `no` | The game list in the HUD menu |
| `files` | one file name extension, 1 to 3 letters or digits, no dot, any case | no picker | The file picker in the HUD menu, for files with that extension ([File picker](hud-files.md#file-picker)). Excludes `games` and `[sd] core`. |
| `game` | a short file name, such as `PACMAN.NCR`: 1 to 8 letters, digits, `_`, `~` or `-`, a dot and 1 to 3 more | not written | The file that loads at start ([The file that loads at start](hud-files.md#the-file-that-loads-at-start)). Goes to `core.cfg` as `game=`. Needs `games = yes` or `files`. |
| `save` | 1 to 32768 | no saved memory | The bytes of the core's memory that the shell keeps in a file for each game ([Saved memory](saved-memory.md)). Needs `games = yes` or `files`. |
| `maker`, `year`, `copyright`, `licence`, `author` | one line of text | not written | Information keys for `core.cfg` |
| `card` | a PNG file, relative to the core's directory | no picture | The core's picture in the Next's core menu. The tool makes `core.nxi` from it ([core.nxi](core-nxi.md#making-one)). |
| `firmware` | one entry a line | none | Lines for `core.cfg`, copied in order after the information keys |

The name and version use the HUD's character set: printable ASCII except `^` and `` ` ``, plus `£` and `©`. `firmware` holds the Next firmware's loading lines, for example:

```
[core]
firmware =
    resource=rom.bin,8
    config=15,0
```

The SRAM page in a `resource=`, `userfile=` or `config=` line is 0 to 15, and a file must end by page 15 ([Hardware and tool limits](reference.md#hardware-and-tool-limits)). A higher page number stops the tool with an error. The tool does not check where a file ends.

`[clocks]`: one line for each clock of the core, a name of the core's choice and a rate in MHz. Each becomes one bit of the core's `clk` port, in the order listed. The video signals run on the first. Clocks with the same rate share a PLL output, and one PLL makes them all, so they are in step with each other.

`[video]`: the core's video timing and the outputs in the build.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `timing` | `adapted`, `direct`, `stored` | `adapted` | How the picture goes out: fitted to a standard HDMI mode, with the core's own timing, or from whole frames in the SRAM ([The kinds of output](video-audio.md#the-kinds-of-output)) |
| `pixel_rate` | MHz | none, required | The rate of `ce_pix`. The first clock is a whole multiple of it, 2 or more. With `direct` it can also be equal to it, and is 25 or more in a build with HDMI. |
| `h_total`, `v_total` | pixels, lines | none, required with `adapted` | The whole line and the whole frame, blanking included |
| `h_visible`, `v_visible` | pixels, lines | none, required with `adapted` | The visible part. At least 256 × 192, the size of the HUD. With HDMI, at most 1024 pixels, and at most 480 lines for a core of 55 Hz or more or 576 for a slower one. |
| `hdmi_mode` | `auto`, `480p`, `576p` | `auto` | With `adapted`: the HDMI mode. `[video2]` takes this key too. `auto` is 480p for 55 Hz or more and 576p below that. |
| `buffer_lines` | 4 to 64 | 4 | With `adapted`: the core lines that the HDMI line buffer holds ([Adapted on HDMI](video-audio.md#adapted-on-hdmi)). |
| `colour_bits` | 3 to 8 | 8 | With `adapted`: the bits of each colour that the HDMI line buffer keeps. |
| `vga` | `yes`, `no` | `yes` | VGA in the build |
| `hdmi` | `yes`, `no` | `yes` | The HDMI connector in the build, with HDMI or, for `direct`, DVI. At least one of the two is `yes`. |
| `index` | `yes`, `no` | `no` | The core gives the colour number of each pixel on `pix_index` ([Stored](video-audio.md#stored)). Only `stored` uses it, and needs it. |
| `frames` | a byte address, such as `0x160000` | none, required with `stored` | Where the frames start in the SRAM, a multiple of 0x10000. They take 640 KB. |

With `direct` and `stored` the tool does not read the two totals and the two visible sizes, so a `core.ini` can keep them for its `adapted` build. The other kinds do not read `frames`.

`[video2]`: an optional section, for a core with a second timing ([Two refresh rates](video-audio.md#two-refresh-rates)). It needs `timing = adapted`. The pixel rate and the visible size are those of `[video]`.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `v_total` | lines | none, required in the section | The whole frame of the second timing |
| `h_total` | pixels | `h_total` of `[video]` | The whole line of the second timing |

`[audio]`: the core's audio.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `sample_rate` | Hz | none, required | The rate at which the core gives audio samples |
| `hdmi` | `yes`, `no` | `no` | HDMI carries the core's audio. Without it HDMI carries silence. In a build with no HDMI it does nothing. |
| `converter` | `yes`, `no` | `no` | The shell's sample rate converter takes the core's samples for HDMI audio. Without HDMI audio it does nothing. |

With HDMI audio, the first clock is a whole multiple of `sample_rate`, and without the converter `sample_rate` is 48000. Without HDMI audio, `sample_rate` can be any whole number: the shell uses it only for `AUDIO_SAMPLE_RATE`.

`[input]`: the keyboard, NMI and the mouse port.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `views` | any of `matrix`, `event`, `pad` | none | The keyboard views in the build ([Views](input.md#views)) |
| `symbols` | `yes`, `no` | `no` | The matrix keyboard gives a PC with a US layout what its keys have printed on them ([PC symbols](input.md#pc-symbols)). Needs the `event` view, and excludes the `matrix` view. |
| `nmi` | `core`, `shell` | `shell` | Where NMI pressed and released alone goes |
| `mouse` | `yes`, `no` | `no` | The PS/2 port that the keyboard does not use goes to the core ([Mouse port](input.md#mouse-port)) |

`[sources]`: the core's files, relative to the core's directory, separated by spaces or lines.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `files` | HDL files | none, required | VHDL and Verilog |
| `data` | memory files | none | The files that `$readmemh` and `$readmemb` load. The HDL names such a file with no folder, so two of them cannot have the same name. |
| `order` | `auto`, `listed` | `auto` | `listed`: Vivado compiles the files in the order given, so a file comes after the files it needs |

`` `default_nettype none `` in a Verilog file also holds for the files compiled after it, until another file changes it. Vivado's own order can then put such a file before one that needs the default, and that file fails. `order = listed` is the cure. ISE picks its own order and has no such setting.

On Issue 2, a small memory with start-up contents needs care ([Hardware and tool limits](reference.md#hardware-and-tool-limits)).

The other sections are optional. Each turns something on or changes the build:

```
[sram]
clock = mem

[sd]
core = yes

[constraints]
issue2 = pins2.ucf
issue4 = pins4.xdc
issue5 = pins5.xdc

[build]
effort = high
cost_table = 6
```

| Section and key | Values | Default | Meaning |
|---|---|---|---|
| `[sram] clock` | a name from `[clocks]` | none, required in the section | The SRAM port, on that clock ([SRAM](memory-sd.md#sram)). With no `[sram]` section there is no port. |
| `[sd] core` | `yes`, `no` | `no` | The SD card goes to the core ([SD card](memory-sd.md#sd-card)). Excludes `[core] games` and `[core] files`. |
| `[constraints] issue2`, `issue4`, `issue5` | constraint files | none | The core's own constraint files for that board, added after the shell's |
| `[build] effort` | `normal`, `high` | `normal` | `high` makes the tools work harder to meet timing, and the build takes longer. On Issue 2 it sets XST, MAP and PAR to High effort, and MAP and PAR to the extra effort "Continue on Impossible". On Issue 4 and 5 it selects the implementation strategy `Performance_ExplorePostRoutePhysOpt`. |
| `[build] goal` | `speed`, `area` | `speed` | Issue 2 only. What XST optimises the whole design for. `area` takes fewer LUTs, more so in a large core, and more block RAMs, because XST then puts small tables there ([Hardware and tool limits](reference.md#hardware-and-tool-limits)). With `effort = high` it works in the same way. |
| `[build] cost_table` | 1 to 100 | ISE's own | Issue 2 only. The placer's start point. Another value gives another placement, which can meet timing when one does not. |

These cannot go together, and the tool stops with an error:

- `[video] vga = no` and `hdmi = no`
- `[video] timing = direct` and `[audio] hdmi = yes`, unless `[video] hdmi = no`
- `[video] timing = direct` and `pixel_rate` below 25, unless `[video] hdmi = no`
- `[video] timing = stored` and `[video] hdmi = no`, or no `[sram]` section, or `index = no`
- `[video2]` and `[video] timing = direct` or `stored`
- `[core] games = yes` and `[sd] core = yes`
- `[core] files` and `[core] games = yes`
- `[core] files` and `[sd] core = yes`
- `[core] save` with neither `games = yes` nor `files`
- `[input] symbols = yes` and the `matrix` view, or `symbols = yes` with no `event` view

## The preprocessing tool

`shelltool.py prepare <core-dir> [<overlay.ini> ...]` reads `<core-dir>/core.ini`, then each overlay file in `<core-dir>` over it, and writes `<core-dir>/build/gen/`. A key in an overlay replaces the same key in `core.ini`.

- `core_build_pkg.vhd`: the `core_build_pkg` package, with `CORE_CLOCKS` (the number of core clocks), `CORE_CLOCK_HZ` (their rates) and `AUDIO_SAMPLE_RATE`.
- `shell_video_pkg.vhd`: the HDMI mode, the scaling and the frame lock for the core's video timing, or for both of them. A build with `timing = direct` uses none of it, and one with `stored` only the HDMI mode.
- `shell_audio_pkg.vhd`: whether HDMI audio and the sample rate converter are in, and the rate the shell takes the core's samples at.
- `shell_input_pkg.vhd`: the keyboard views, PC symbols, the NMI setting and the mouse port.
- `shell_parts_pkg.vhd`: the kind of video output, how many timings the core has, and whether VGA, HDMI, the SRAM port, the SD card for the core and the saved memory are in the build.
- `shell_store_pkg.vhd`: where the frames are in the SRAM, for `timing = stored`.
- `shell_hud_pkg.vhd`: where the HUD sits in the core's picture, for `timing = adapted`, and the core's folder name.
- `issue2/shell_clocks.vhd`, `issue4/shell_clocks.vhd`, `issue5/shell_clocks.vhd`: one clock module per board, described below, and the board's constant HDMI packets (`shell_packets_pkg`).
- `issue2/shell_sram_pkg.vhd` and the same for `issue4` and `issue5`: the SRAM port's access times on that board, in clocks.
- `issue2/constraints.txt` and the same for `issue4` and `issue5`: the core's constraint files for that board.
- `shell_core.vhd`: the `shell_core` entity, which the shell instantiates. It connects the shell to the ports this core's `core_top` has.
- `sources.txt` and `data.txt`: the core's HDL files and memory files, for the build scripts.
- `build.txt`: the parts in the build, the file picker and the saved memory among them, and the `[build]` settings, for the build scripts.
- `clocks.txt`: the PLL settings and the rate of every clock per board, the HDMI pixel clock with its refresh rate, the HDMI audio N and CTS, and the SRAM port's access times.

It also writes into `<core-dir>/build/out/`:

- `shell.cfg`, the shell's config file for the core's folder on the SD card (see [HUD](hud-files.md#hud));
- `NOTICES.TXT`, the licence notices that go with the bitstream (see [Licence](reference.md#licence));
- `core.nxi`, the picture in the Next's core menu, when `[core] card` is set;
- `core.cfg`, the Next firmware's file: `name=` and the information keys `maker=`, `year=`, `copyright=`, `licence=` and `author=` from `[core]`, each only when set, then `game=` when `[core] game` is set, then the lines of `[core] firmware`.

Each clock module has a PLL on the 50 MHz board clock (`PLL_BASE` on the Spartan-6, `PLLE2_BASE` on the Artix-7). It makes the core's clocks and the shell's own clocks, and clocks with the same rate share one PLL output. A rate the PLL cannot make within 0.1% stops the tool with an error. So does a clock above the limit of the board's clock buffers ([Hardware and tool limits](reference.md#hardware-and-tool-limits)).

The shell's clocks are a 12.5 MHz clock for the RESET button and the reboot logic, the HDMI pixel clock and five times it for the serialiser, and on Issue 5 a copy of the video clock delayed 3 ns for the VGA DAC. A build with no HDMI has no HDMI clocks, and one with no VGA has no DAC clock.

With `timing = direct`, the pixel clock and five times it are outputs of the same PLL as the core's clocks, and on the Spartan-6 the 180 degree copy of the second is too. There the second runs about 0.5 ns ahead of the pixel clock, for hold margin on the path to the serialiser. A core clock at the pixel rate shares the pixel clock's output. The PLL has 6 outputs, so with DVI the core can have 3 different rates on Issue 2, 4 on Issue 4 and 3 on Issue 5, the pixel rate included. One more stops the tool with an error.

With `adapted` and `stored`, one more PLL output feeds the HDMI clocks: on the Spartan-6 through a `DCM_CLKGEN` and a second `PLL_BASE`, on the Artix-7 through an `MMCME2_BASE`. On the Spartan-6 the HDMI pixel clock runs about 0.5 ns behind the serialiser clock, which gives the path from the TMDS encoders to the serialiser hold margin. For `adapted`, the tool picks the settings that bring the HDMI pixel clock closest to, and never below, the rate at which one HDMI frame lasts one core frame. The length of a core frame there is what the PLL's real rate for the first clock gives, on each board, and not what the rate in `core.ini` gives. More than 0.01% above that stops the tool with an error. For `stored` the pixel clock is 25.2 MHz.

For HDMI audio the tool uses N = 6144, the HDMI recommendation for 48 kHz, and the whole CTS nearest to f_pixel × N / (128 × 48000). Audio samples go out at f_pixel × N / (128 × CTS), which is the rate the display rebuilds from N and CTS. That rate is within a few parts per million of 48 kHz.
