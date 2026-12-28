# next-fpga-framework

StalePixels FPGA Framework: a common starting project for cores on the ZX Spectrum Next boards.

The shell wraps each board so a core never sees a pin. A core gives the shell MiSTer-style arcade video and audio, and the shell drives the board's VGA, HDMI and analogue audio outputs. A core's picture goes out in one of three ways: fitted to a standard HDMI mode, with the core's own timing as DVI, or as standard HDMI from whole frames in the SRAM (The kinds of output). Kitchen Sink is the test core and the template to start a new core from. It uses every part of the shell except the SD card for the core and the `matrix` keyboard view.

| Board | FPGA | Toolchain | Bitstream |
|---|---|---|---|
| Next KS1 (Issue 2) | `xc6slx16` | Xilinx ISE 14.7 | `core.bit`, `core-vga.bit` or `core-hdmi.bit` |
| Next KS2 (Issue 4) | `xc7a15tcsg324-1` | Vivado 2022.2 | `core2.bit` |
| Next KS3 (Issue 5) | `xc7a35tcsg324-2` | Vivado 2022.2 | `core3.bit` |

On the KS1, a build with both VGA and HDMI is `core.bit`, one with VGA alone `core-vga.bit`, and one with HDMI alone `core-hdmi.bit`. On every board, a build with `[video] timing = direct` has `-direct` before `.bit`: `core-direct.bit`, `core2-direct.bit`, `core3-direct.bit`, and `core-vga-direct.bit` and `core-hdmi-direct.bit` on the KS1. One with `timing = stored` has `-stored` in the same place.

## Layout

```
LICENSE                 MPL-2.0
VERSION                 the shell's version
shell/
  common/               board-independent shell logic
    shell_main.vhd        resets, RESET button, the core, VGA, HDMI, audio, idle pins
    shell_pins_pkg.vhd    the board's pins as two records, and the outputs' idle levels
    shell_debounce.vhd    debounce filter for the buttons
    shell_reset_button.vhd
    shell_pads.vhd        reader for both pad sockets
    shell_vga.vhd         scan doubler
    shell_hdmi.vhd        frame-locked HDMI line buffers and timing
    shell_hdmi_out.vhd    HDMI coding, with the core's audio or with silence
    shell_hdmi_island.vhd HDMI data islands: audio packets and InfoFrames
    shell_dvi.vhd         DVI output with the core's own timing
    shell_store.vhd       HDMI from whole frames in the SRAM
    shell_store_code.vhd  its coder: the core's pixels to words
    shell_store_mem.vhd   its frames in the SRAM
    shell_store_show.vhd  its display side: words to pixels, HDMI timing
    shell_sram_share.vhd  the SRAM port, shared between the core and the frames
    shell_fifo.vhd        queue between two clocks
    shell_tmds_channel.vhd
    shell_audio.vhd       core audio to 48 kHz samples, sample rate converter
    shell_audio_dac.vhd   delta-sigma DAC for the analogue outputs
    shell_keys_pkg.vhd    key numbers, the matrix map, combos, the pad view map
    shell_ps2_ports.vhd   the Next's two PS/2 ports: keyboard and mouse
    shell_ps2_keys.vhd    PS/2 keyboard receiver
    shell_matrix_keys.vhd matrix scan and NMI combos
    shell_key_table.vhd   key-state table and the views
    shell_event_gate.vhd  the event view's way past the open HUD
    shell_sync.vhd        clock domain synchroniser
    shell_mcu.vhd         the microcontroller: SERV, RAM, SPI, counter, settings, HUD control
    shell_hud.vhd         the HUD overlay and its memory
    shell_hud_live.vhd    the same, in the middle of whatever picture the core sends
    shell_hud_font_pkg.vhd  the HUD's tiles (firmware/build.py writes it)
    shell_ioctl.vhd       the core side of the download port
    shell_sram.vhd        the core's SRAM port
    shell_sd.vhd          the SD card's handover to the core
    shell_mcu_program_pkg.vhd  the microcontroller program (firmware/build.py writes it)
    shell_mcu_program_files_pkg.vhd  the same package, with the program that has the
                          file picker
  third_party/          repos of others, as git submodules (Third-party files)
    serv/                 SERV, from a fork that adds ise/
    zxnext/               the ZX Spectrum Next core, for its HDMI serialisers
  boards/
    issue2/             board top, pin file (.ucf) and ISE build scripts
    issue4/             board top, pin file (.xdc) and Vivado build script
    issue5/             board top, pin file (.xdc) and Vivado build script
    issueN/parts/       pin timing for the SRAM port and the SD card, used only
                        in a build that has them
    shell_reboot_s6.vhd   reboot from flash slot 0 on the Spartan-6 (Issue 2)
    shell_reboot_a7.vhd   the same on the Artix-7 (Issue 4 and 5)
    shell_files.tcl     the file list the build scripts share
    vivado_build.tcl    the Vivado build, used by issue4 and issue5
tools/
  shelltool.py          the preprocessing tool
  serv_ise.py           writes ise/ in a checkout of the SERV fork
  regress.py            the regression build: all three boards and a table of results
  release.py            writes the release archive
firmware/               the microcontroller program in C, its font, and its build script
docs/
  core-nxi.md           the format of core.nxi, the picture in the Next's core menu
cores/
  kitchensink/
    core.ini            build description
    converter.ini       overlay: the sample rate converter on
    no-hdmi-audio.ini   overlay: HDMI audio off
    files.ini           overlay: the file picker in place of the game list
    two-rates.ini       overlay: two refresh rates, 60 and 50 Hz
    rtl/                the core's HDL, with an 8 x 8 font (public domain)
    tests/make_tests.py test game files for the game list
```

A build writes everything into the core's `build/` directory, which git ignores.

## What a core gets

A core is one `core_top` entity with MiSTer-style signals, a `core.ini` build description, and its HDL files. From those the shell gives it, on each board:

- its clocks, from the 50 MHz board clock (The preprocessing tool);
- VGA, with a scan doubler for a 15 kHz core, and frame-locked HDMI with audio, or one of the two other kinds of output (Video, Audio);
- the analogue audio outputs (Audio);
- two pads and the matrix and PS/2 keyboards, through the views it asks for (Input);
- the Next's machine settings (Machine settings);
- the HUD menu, game files loaded through the download port, and DIP switches (HUD, Game files, DIP switches), or a picker for plain files from anywhere on the card (File picker);
- RESET, and the reboot to the Next (RESET).

A core can ask for more in `core.ini`. Each part is in the bitstream, and has its ports on `core_top`, only when a core asks for it:

- the board's SRAM (SRAM);
- the SD card (SD card);
- the PS/2 port that the keyboard does not use, for a mouse (Mouse port);
- a second refresh rate, which the core changes to while it runs (Two refresh rates).

A core can also leave out VGA or HDMI (Video), and have the matrix keyboard type the symbols printed on its keys on a PC (PC symbols).

## Starting a new core

1. Copy `cores/kitchensink/` to a new folder under `cores/`, and delete its `tests/` folder.
2. In `core.ini`, set `[core]`: the name, version and SD card folder (`dir`), the information keys for `core.cfg`, and `games = yes` if the core loads game files or `files` if it loads plain ones, such as cartridge images. Set `[clocks]`, `[video]`, `[audio]` and `[input]` for the core, and list its HDL files in `[sources]`.
3. Replace `rtl/kitchensink.vhd` and `rtl/core_top.vhd` with the core's own `core_top`, with the ports in The core interface. A port the core does not use stays in the entity and is left unread, or driven to 0.
4. To turn a part on, add its section or key to `core.ini` and its ports to `core_top`. Do both: the build fails when `core.ini` asks for a part and `core_top` does not have its ports, or the other way round. For the SRAM port:

   ```
   [clocks]
   sys = 24
   mem = 100

   [sram]
   clock = mem
   ```

   `core_top` then has `sram_ready` to `sram_dout` from The core interface, and drives them on `clk(1)`, the second clock listed.
5. Prepare and build as in Building a core, with the new folder in place of `cores/kitchensink`.

The core's `build/out/` then holds what goes in its SD card folder: the bitstreams, `core.cfg`, `shell.cfg` and `NOTICES.TXT`. Game files come from `shelltool.py ncr`. To give the core a picture in the Next's core menu, add a [`core.nxi`](docs/core-nxi.md) to the folder.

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

To build a Kitchen Sink variant, name its overlay when preparing: `python3 tools/shelltool.py prepare cores/kitchensink converter.ini` for the sample rate converter, `no-hdmi-audio.ini` for HDMI without audio, `files.ini` for the file picker in place of the game list, `two-rates.ini` for two refresh rates. The build scripts then build that variant into the same places. An overlay can also give a core another kind of output (More than one kind in a release).

When timing is not met, or a clock is over a limit of the part, the script says so and ends with an error. The bitstream and the reports are there all the same. When there is no bitstream, that is an error too.

The Issue 2 build runs ISE in a second process, `project.tcl`, because `xtclsh` can crash as it exits after a good build. `build.tcl` goes by the files that ISE leaves.

The bitstreams land in `cores/kitchensink/build/out/`, beside the `core.cfg`, `shell.cfg` and `NOTICES.TXT` that the tool writes there. The folder's contents go in the core's folder on the SD card, `/machines/<dir>/`. Each build script makes a fresh project in `cores/kitchensink/build/<board>/` (`issue2.xise`, `issue4.xpr`, `issue5.xpr`), which opens in ISE Project Navigator or the Vivado GUI.

## The preprocessing tool

`shelltool.py prepare <core-dir> [<overlay.ini> ...]` reads `<core-dir>/core.ini`, then each overlay file in `<core-dir>` over it, and writes `<core-dir>/build/gen/`. A key in an overlay replaces the same key in `core.ini`.

- `core_build_pkg.vhd`: the `core_build_pkg` package, with `CORE_CLOCKS` (the number of core clocks), `CORE_CLOCK_HZ` (their rates) and `AUDIO_SAMPLE_RATE`.
- `shell_video_pkg.vhd`: the HDMI mode, the scaling and the frame lock for the core's video timing, or for both of them. A build with `timing = direct` uses none of it, and one with `stored` only the HDMI mode.
- `shell_audio_pkg.vhd`: whether HDMI audio and the sample rate converter are in, and the rate the shell takes the core's samples at.
- `shell_input_pkg.vhd`: the keyboard views, PC symbols, the NMI setting and the mouse port.
- `shell_parts_pkg.vhd`: the kind of video output, how many timings the core has, and whether VGA, HDMI, the SRAM port and the SD card for the core are in the build.
- `shell_store_pkg.vhd`: where the frames are in the SRAM, for `timing = stored`.
- `shell_hud_pkg.vhd`: where the HUD sits in the core's picture, for `timing = adapted`, and the core's folder name.
- `issue2/shell_clocks.vhd`, `issue4/shell_clocks.vhd`, `issue5/shell_clocks.vhd`: one clock module per board, described below, and the board's constant HDMI packets (`shell_packets_pkg`).
- `issue2/shell_sram_pkg.vhd` and the same for `issue4` and `issue5`: the SRAM port's access times on that board, in clocks.
- `issue2/constraints.txt` and the same for `issue4` and `issue5`: the core's constraint files for that board.
- `shell_core.vhd`: the `shell_core` entity, which the shell instantiates. It connects the shell to the ports this core's `core_top` has.
- `sources.txt` and `data.txt`: the core's HDL files and memory files, for the build scripts.
- `build.txt`: the parts in the build, the file picker among them, and the `[build]` settings, for the build scripts.
- `clocks.txt`: the PLL settings and the rate of every clock per board, the HDMI pixel clock with its refresh rate, the HDMI audio N and CTS, and the SRAM port's access times.

It also writes into `<core-dir>/build/out/`:

- `shell.cfg`, the shell's config file for the core's folder on the SD card (see HUD);
- `NOTICES.TXT`, the licence notices that go with the bitstream (see Licence);
- `core.cfg`, the Next firmware's file: `name=` and the information keys `maker=`, `year=`, `copyright=`, `licence=` and `author=` from `[core]`, each only when set, then `game=` when `[core] game` is set, then the lines of `[core] firmware`.

Each clock module has a PLL on the 50 MHz board clock (`PLL_BASE` on the Spartan-6, `PLLE2_BASE` on the Artix-7). It makes the core's clocks and the shell's own clocks, and clocks with the same rate share one PLL output. A rate the PLL cannot make within 0.1% stops the tool with an error. So does a clock above the limit of the board's clock buffers (Hardware and tool limits).

The shell's clocks are a 12.5 MHz clock for the RESET button and the reboot logic, the HDMI pixel clock and five times it for the serialiser, and on Issue 5 a copy of the video clock delayed 3 ns for the VGA DAC. A build with no HDMI has no HDMI clocks, and one with no VGA has no DAC clock.

With `timing = direct`, the pixel clock and five times it are outputs of the same PLL as the core's clocks, and on the Spartan-6 the 180 degree copy of the second is too. There the second runs about 0.5 ns ahead of the pixel clock, for hold margin on the path to the serialiser. A core clock at the pixel rate shares the pixel clock's output. The PLL has 6 outputs, so with DVI the core can have 3 different rates on Issue 2, 4 on Issue 4 and 3 on Issue 5, the pixel rate included. One more stops the tool with an error.

With `adapted` and `stored`, one more PLL output feeds the HDMI clocks: on the Spartan-6 through a `DCM_CLKGEN` and a second `PLL_BASE`, on the Artix-7 through an `MMCME2_BASE`. On the Spartan-6 the HDMI pixel clock runs about 0.5 ns behind the serialiser clock, which gives the path from the TMDS encoders to the serialiser hold margin. For `adapted`, the tool picks the settings that bring the HDMI pixel clock closest to, and never below, the rate at which one HDMI frame lasts one core frame. The length of a core frame there is what the PLL's real rate for the first clock gives, on each board, and not what the rate in `core.ini` gives. More than 0.01% above that stops the tool with an error. For `stored` the pixel clock is 25.2 MHz.

For HDMI audio the tool uses N = 6144, the HDMI recommendation for 48 kHz, and the whole CTS nearest to f_pixel × N / (128 × 48000). Audio samples go out at f_pixel × N / (128 × CTS), which is the rate the display rebuilds from N and CTS. That rate is within a few parts per million of 48 kHz.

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
| `files` | one file name extension, 1 to 3 letters or digits, no dot, any case | no picker | The file picker in the HUD menu, for files with that extension (File picker). Excludes `games` and `[sd] core`. |
| `game` | a short file name, such as `PACMAN.NCR`: 1 to 8 letters, digits, `_`, `~` or `-`, a dot and 1 to 3 more | not written | The file that loads at start (The file that loads at start). Goes to `core.cfg` as `game=`. Needs `games = yes` or `files`. |
| `maker`, `year`, `copyright`, `licence`, `author` | one line of text | not written | Information keys for `core.cfg` |
| `firmware` | one entry a line | none | Lines for `core.cfg`, copied in order after the information keys |

The name and version use the HUD's character set: printable ASCII except `^` and `` ` ``, plus `£` and `©`. `firmware` holds the Next firmware's loading lines, for example:

```
[core]
firmware =
    resource=rom.bin,8
    config=15,0
```

The SRAM page in a `resource=`, `userfile=` or `config=` line is 0 to 15, and a file must end by page 15 (Hardware and tool limits). A higher page number stops the tool with an error. The tool does not check where a file ends.

`[clocks]`: one line for each clock of the core, a name of the core's choice and a rate in MHz. Each becomes one bit of the core's `clk` port, in the order listed. The video signals run on the first. Clocks with the same rate share a PLL output, and one PLL makes them all, so they are in step with each other.

`[video]`: the core's video timing and the outputs in the build.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `timing` | `adapted`, `direct`, `stored` | `adapted` | How the picture goes out: fitted to a standard HDMI mode, with the core's own timing, or from whole frames in the SRAM (The kinds of output) |
| `pixel_rate` | MHz | none, required | The rate of `ce_pix`. The first clock is a whole multiple of it, 2 or more. With `direct` it can also be equal to it, and is 25 or more in a build with HDMI. |
| `h_total`, `v_total` | pixels, lines | none, required with `adapted` | The whole line and the whole frame, blanking included |
| `h_visible`, `v_visible` | pixels, lines | none, required with `adapted` | The visible part. At least 256 × 192, the size of the HUD. With HDMI, at most 1024 pixels, and at most 480 lines for a core of 55 Hz or more or 576 for a slower one. |
| `hdmi_mode` | `auto`, `480p`, `576p` | `auto` | With `adapted`: the HDMI mode. `[video2]` takes this key too. `auto` is 480p for 55 Hz or more and 576p below that. |
| `buffer_lines` | 4 to 64 | 4 | With `adapted`: the core lines that the HDMI line buffer holds (Adapted on HDMI). |
| `colour_bits` | 3 to 8 | 8 | With `adapted`: the bits of each colour that the HDMI line buffer keeps. |
| `vga` | `yes`, `no` | `yes` | VGA in the build |
| `hdmi` | `yes`, `no` | `yes` | The HDMI connector in the build, with HDMI or, for `direct`, DVI. At least one of the two is `yes`. |
| `index` | `yes`, `no` | `no` | The core gives the colour number of each pixel on `pix_index` (Stored). Only `stored` uses it, and needs it. |
| `frames` | a byte address, such as `0x160000` | none, required with `stored` | Where the frames start in the SRAM, a multiple of 0x10000. They take 640 KB. |

With `direct` and `stored` the tool does not read the two totals and the two visible sizes, so a `core.ini` can keep them for its `adapted` build. The other kinds do not read `frames`.

`[video2]`: an optional section, for a core with a second timing (Two refresh rates). It needs `timing = adapted`. The pixel rate and the visible size are those of `[video]`.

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
| `views` | any of `matrix`, `event`, `pad` | none | The keyboard views in the build (Views) |
| `symbols` | `yes`, `no` | `no` | The matrix keyboard gives a PC with a US layout what its keys have printed on them (PC symbols). Needs the `event` view, and excludes the `matrix` view. |
| `nmi` | `core`, `shell` | `shell` | Where NMI pressed and released alone goes |
| `mouse` | `yes`, `no` | `no` | The PS/2 port that the keyboard does not use goes to the core (Mouse port) |

`[sources]`: the core's files, relative to the core's directory, separated by spaces or lines.

| Key | Values | Default | Meaning |
|---|---|---|---|
| `files` | HDL files | none, required | VHDL and Verilog |
| `data` | memory files | none | The files that `$readmemh` and `$readmemb` load. The HDL names such a file with no folder, so two of them cannot have the same name. |
| `order` | `auto`, `listed` | `auto` | `listed`: Vivado compiles the files in the order given, so a file comes after the files it needs |

`` `default_nettype none `` in a Verilog file also holds for the files compiled after it, until another file changes it. Vivado's own order can then put such a file before one that needs the default, and that file fails. `order = listed` is the cure. ISE picks its own order and has no such setting.

On Issue 2, a small memory with start-up contents needs care (Hardware and tool limits).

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
| `[sram] clock` | a name from `[clocks]` | none, required in the section | The SRAM port, on that clock (SRAM). With no `[sram]` section there is no port. |
| `[sd] core` | `yes`, `no` | `no` | The SD card goes to the core (SD card). Excludes `[core] games` and `[core] files`. |
| `[constraints] issue2`, `issue4`, `issue5` | constraint files | none | The core's own constraint files for that board, added after the shell's |
| `[build] effort` | `normal`, `high` | `normal` | `high` makes the tools work harder to meet timing, and the build takes longer. On Issue 2 it sets XST, MAP and PAR to High effort, and MAP and PAR to the extra effort "Continue on Impossible". On Issue 4 and 5 it selects the implementation strategy `Performance_ExplorePostRoutePhysOpt`. |
| `[build] goal` | `speed`, `area` | `speed` | Issue 2 only. What XST optimises the whole design for. `area` takes fewer LUTs, more so in a large core, and more block RAMs, because XST then puts small tables there (Hardware and tool limits). With `effort = high` it works in the same way. |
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
- `[input] symbols = yes` and the `matrix` view, or `symbols = yes` with no `event` view

## The core interface

The shell instantiates an entity called `core_top`:

```vhdl
use work.core_build_pkg.all;

entity core_top is
   port (
      clk    : in  std_logic_vector(CORE_CLOCKS - 1 downto 0);
      reset  : in  std_logic;

      ce_pix : out std_logic;
      R      : out std_logic_vector(7 downto 0);
      G      : out std_logic_vector(7 downto 0);
      B      : out std_logic_vector(7 downto 0);
      HSync  : out std_logic;
      VSync  : out std_logic;
      HBlank : out std_logic;
      VBlank : out std_logic;

      AUDIO_L : out std_logic_vector(15 downto 0);
      AUDIO_R : out std_logic_vector(15 downto 0);
      AUDIO_S : out std_logic;

      joystick_0 : in  std_logic_vector(31 downto 0);
      joystick_1 : in  std_logic_vector(31 downto 0);
      ps2_key    : in  std_logic_vector(10 downto 0);
      keyb_row   : out std_logic_vector(7 downto 0);
      keyb_col   : in  std_logic_vector(6 downto 0);
      nmi_press  : in  std_logic;
      settings   : in  std_logic_vector(4 downto 0);

      ioctl_download : in  std_logic;
      ioctl_index    : in  std_logic_vector(7 downto 0);
      ioctl_addr     : in  std_logic_vector(26 downto 0);
      ioctl_dout     : in  std_logic_vector(7 downto 0);
      ioctl_wr       : in  std_logic;
      ioctl_wait     : out std_logic
   );
end entity;
```

Every core has these ports. All are synchronous to `clk(0)`, whatever other clocks the core has.

| Port | Meaning |
|---|---|
| `clk` | The clocks of `[clocks]`, in order. They run before `reset` goes low. |
| `reset` | 1 while the clocks start, for 2 ms after a short press of RESET, for 20 ms after the HUD's Reset core, while a game file or a picked file loads, and after a load that failed until one works |
| `ce_pix` | 1 for one clock in every (`clk(0)` rate / `pixel_rate`) |
| `R`, `G`, `B` | Colour. A core with fewer bits ties the low bits to 0. |
| `HSync`, `VSync` | Active high. With `timing = direct` or `stored`, the levels the display gets. |
| `HBlank`, `VBlank` | 1 outside the visible part, which `core.ini` gives for `adapted`. The first visible line after VBlank starts the core's frame for HDMI. |
| `AUDIO_L`, `AUDIO_R` | The audio, signed when `AUDIO_S` is 1 and unsigned when it is 0 |
| `joystick_0`, `joystick_1` | The left and right pad (Pads) |
| `ps2_key` | The `event` view |
| `keyb_row`, `keyb_col` | The `matrix` view |
| `nmi_press` | 1 for 20 ms after NMI alone, with `nmi = core` |
| `settings` | The Next's machine settings (Machine settings) |
| `ioctl_*` | The download port (Game files, File picker) |

The core does not wait for the SD card: `reset` goes low as soon as the clocks run, and the machine settings come later.

A core that asks for a part has the part's ports too. A core that does not ask for it leaves them out:

```vhdl
      -- [video] index = yes, on clk(0), with R, G and B
      pix_index  : out std_logic_vector(7 downto 0);

      -- [video2], on clk(0)
      video_2     : out std_logic;
      rate_choice : in  std_logic_vector(1 downto 0);

      -- [sram], on the clock it names
      sram_ready : in  std_logic;
      sram_req   : out std_logic;
      sram_we    : out std_logic;
      sram_addr  : out std_logic_vector(20 downto 0);
      sram_be    : out std_logic_vector(1 downto 0);
      sram_din   : out std_logic_vector(15 downto 0);
      sram_done  : in  std_logic;
      sram_dout  : in  std_logic_vector(15 downto 0);

      -- [sd] core = yes
      sd_grant : in  std_logic;
      sd_cs_n  : out std_logic;
      sd_sclk  : out std_logic;
      sd_mosi  : out std_logic;
      sd_miso  : in  std_logic;

      -- [input] mouse = yes
      ps2_b_clk_i   : in  std_logic;
      ps2_b_dat_i   : in  std_logic;
      ps2_b_clk_low : out std_logic;
      ps2_b_dat_low : out std_logic
```

`pix_index` is like `R`, `G` and `B` (Stored), and Two refresh rates has `video_2` and `rate_choice`. The ports of the other parts have their own clock and their own reset behaviour:

| Ports | Clock | On a core reset |
|---|---|---|
| `sram_*` | the clock `[sram]` names | An access that has started finishes |
| `sd_grant` | `clk(0)` | Does not change |
| `sd_cs_n`, `sd_sclk`, `sd_mosi` | the core's choice | The core's own |
| `sd_miso`, `ps2_b_clk_i`, `ps2_b_dat_i` | none: straight from the pins | |
| `ps2_b_clk_low`, `ps2_b_dat_low` | the core's choice | The core's own |

See SRAM, SD card and Mouse port.

## Video

`core.ini` `[video]` `vga` and `hdmi` choose the outputs. Without VGA there is no scan doubler, the colour pins are black and both syncs are high. Without HDMI there is no line buffer, encoder, serialiser or HDMI clock, and the board top releases the HDMI pins.

The VGA port is RGB333: the shell takes the top three bits of each channel and sends black during HBlank and VBlank. Issue 2 and Issue 4 drive three resistor-ladder bits per channel. Issue 5 drives an ADV7125 DAC: the shell widens each channel to 8 bits by repeating its three bits.

### The kinds of output

`[video] timing` chooses how the core's picture reaches the display:

| | `adapted` | `direct` | `stored` |
|---|---|---|---|
| For | cores with one fixed timing, such as arcade cores, or two, such as consoles for 60 and 50 Hz | cores with timings made for a monitor, also when they change while the core runs, such as a PC with a VGA card | the same cores, for a display that does not take their timings, or with sound over HDMI |
| On the HDMI connector | HDMI: 720 × 480 or 720 × 576, the CEA-861 modes, at the core's frame rate | DVI: the core's own pixels, lines, syncs and pixel clock | HDMI: 640 × 480 at 60 Hz, a CEA-861 mode, always |
| On VGA | the core's picture, through the scan doubler when its lines are too slow for a monitor | the same timing as on DVI | the core's own timing |
| Core timings | one or two, given in `core.ini`, that the line buffer can hold | any, from a 25 MHz pixel rate up. VGA alone takes slower ones too. | any |
| Colours | 24 bits | 24 bits | 24 bits, of 256 numbers |
| Sound over the HDMI connector | yes, with `[audio] hdmi` | no: DVI has none | yes, with `[audio] hdmi` |
| SRAM | none | none | 640 KB, and part of its time |
| Size on the KS1 | 1,860 LUTs, 17 block RAMs, 2 PLLs, 1 DCM. With HDMI audio 2,320 LUTs. | 1,470 LUTs, 10 block RAMs, 1 PLL, no DCM | 3,500 LUTs, 18 block RAMs, 2 PLLs, 1 DCM. With HDMI audio 4,000 LUTs. |

The sizes are whole builds of one small core with a 640 × 480 picture, on both VGA and the HDMI connector. For `stored` the core has the ports it needs too. An `adapted` core of 512 visible pixels or fewer needs 3 block RAMs less (Size on Issue 2).

`direct` changes nothing in the core's timing, so the display must take it. If it cannot, it shows no picture, and the shell does not step in.

#### More than one kind in a release

A core can come in more than one kind, and the user takes the one that suits their display. Build the core once for each kind, with an overlay in the core's folder. For a `core.ini` with `timing = adapted`, `direct.ini` is:

```
[video]
timing = direct

[audio]
hdmi = no
```

```
python3 tools/shelltool.py prepare cores/mycore
xtclsh shell/boards/issue2/build.tcl cores/mycore
python3 tools/shelltool.py prepare cores/mycore direct.ini
xtclsh shell/boards/issue2/build.tcl cores/mycore
```

The names differ, so `build/out/` then has both bitstreams, `core.bit` and `core-direct.bit`. Everything else in the folder serves both. A `stored` build works in the same way: with `index = yes`, `frames` and `[sram]` in `core.ini`, its overlay is `timing = stored` alone.

The Next's firmware loads one name for each board from `/machines/<dir>/`: `core.bit` on the KS1, `core2.bit` on the KS2 and `core3.bit` on the KS3. To use another kind, the user renames the one that is there, for example to `core-adapted.bit`, and then renames `core-direct.bit` to `core.bit`, or the KS2 or KS3 file in the same way. The other names can stay in the folder.

### Direct

- **Any timing.** The shell counts no pixels and no lines for the output. A new timing goes out from its first pixel, and the pixel clock stays the same.
- **The core gives the sync polarity.** `HSync` and `VSync` go to VGA and DVI at the levels the core drives. A VGA monitor tells 350, 400 and 480 lines apart by the polarity: positive HSync and negative VSync for 350, the reverse for 400, both negative for 480. Outside a pulse the core holds the opposite level.
- **The `scandoubler` setting does nothing.** There is no scan doubler in the build. The core still gets the setting on `settings`.
- **`ce_pix` has to come at the same interval always**, also when the core changes its timing or is in reset: each pixel lasts one pixel clock.
- **The pixel rate is 25 MHz or more.** A DVI receiver has to lock to clocks from 25 MHz up, and may take a clock under 22.5 MHz as a link that is off (DVI 1.0, sections 3.3.1 and 2.3.1). HDMI has the same 25 MHz limit (HDMI 1.4, section 6.4). VGA has none.
- **Blanking of more than 128 pixels** has to come at least every 50 ms, for the receiver to find the start of each symbol (DVI 1.0, section 3.3.2). A vertical blanking of one whole line does that.
- **The coding is DVI 1.0.** Colour goes out at 8 bits a channel while the core shows a pixel, and the two syncs while it blanks. There are no data islands, so no audio and no InfoFrame. HDMI is backward compatible with DVI 1.0 (CEA-861-D, section 6).
- **The signal is the core's.** When the core stops its video, in reset for example, both outputs stop.

### Stored

The shell keeps the core's last frames in the SRAM. HDMI shows them at a rate of its own, 60 Hz, so the display never sees a change of timing.

- **Every picture on HDMI is one whole frame of the core**, with every pixel and colour that the core sent. When the core is faster than 60 Hz, some of its frames are left out. When it is slower, some show twice. During a change of timing the last whole frame stays.
- **The picture is in the middle of 640 × 480.** One of 320 pixels or fewer shows twice as wide, and one of 240 lines or fewer twice as high. Of a line of more than 640 pixels, or a frame of more than 480 lines, evenly spaced ones are left out.
- **VGA has the core's own timing**, as with `direct`: the same rules for `HSync`, `VSync` and `ce_pix`, and no scan doubler.
- **`pix_index` is the number of the pixel's colour**, 0 to 255, beside `R`, `G` and `B`. The shell stores the numbers, and learns the colour of each one from the pixels, so the core has no palette to send. A core can number its colours as it likes: numbers below 16 for a picture of 16 colours take half the SRAM time of larger ones.
- **A number has one colour in each line.** It can have another in the next line, so changes of the palette on the way down the picture are exact. When it changes inside a line, that line has the last colour on HDMI. VGA shows the change as it is.
- **`HBlank` is on every line, and lasts 10 pixels or more. `VBlank` lasts two lines or more.** The first clock is 2 or more times `pixel_rate`.
- **The first frame after a change of the line's width is left out**, and so is one in which it changes.

#### SRAM space

`stored` is for boards with 2 MB of SRAM or more. The frames take 640 KB, from `[video] frames`, and the core leaves that range alone. The tool cannot see how much SRAM is fitted: with a `frames` range that a board does not have, the picture is wrong on that board. A KS1 can have 1 MB.

#### SRAM time

The shell packs each line before it writes it. Parts that are the same as in the line above, areas of one colour and text take almost nothing, and pixels that the core shows twice are stored once. Frames that are not needed are not written: while the picture stands still only every 32nd, and only every second one of a picture that takes 192 KB or more.

The share of the port's time, at 100 MHz, for frames of 69 Hz with 400 lines and 59 Hz with 480:

| Picture | Reads | Writes | Together | While it stands still |
|---|---|---|---|---|
| 80-column text, half of the cells filled | 2% | 3% | 5% | 2% |
| 80-column text, every cell, in 15 colours | 6% | 8% | 15% | 7% |
| 320 × 200 in 256 colours, games | 2 to 5% | 3 to 6% | 6 to 10% | 3 to 5% |
| 320 × 200 in 256 colours, the most | 6% | 8% | 14% | 6% |
| 640 × 480 in 16 colours, a desktop | 1 to 3% | 1 to 4% | 2 to 7% | 1 to 3% |
| 640 × 480 in 16 colours, the most | 14% | 18% | 32% | 15% |
| 640 × 480 in 256 colours, a desktop | 1% | 2% | 3% | 1% |
| 640 × 480 in 256 colours, a photo | 23% | 15%, every second frame | 38% | 24% |
| 640 × 480 in 256 colours, the most | 28% | 18%, every second frame | 46% | 29% |

"The most" is a picture of random pixels, new in each frame. A frame that is written takes twice the 18% for as long as the core sends it.

#### The core's SRAM port

The port works as in SRAM below, and waits longer:

- **A request waits for four accesses of the shell at most**, after the core's own that still runs. At 100 MHz that is 160 ns. Without a request of the core the shell uses the port as it needs it.
- HDMI gets its words first. It has them also when the core asks for the port in every clock.
- When there is not enough time to write a whole frame, the shell leaves that frame out, and HDMI shows the one before again. `clocks.txt` gives the accesses that the port has for the frames beside a core that always writes, and what the largest pictures need. At 100 MHz and 150 MHz new frames keep coming also beside such a core. When the port has fewer than the pictures need, as at 50 MHz, a large picture that keeps changing can stand still while the core uses the port all the time.
- The tool stops with an error when the `[sram]` clock is too slow for HDMI itself.

### Adapted on VGA

A core with a line rate, `pixel_rate` / `h_total`, of 30 kHz or more is ready for a VGA monitor, such as one that turns an upright game's picture. VGA carries it as it is, and there is no scan doubler in the build.

A slower core gets the scan doubler, which follows the Next's `scandoubler` setting (see Machine settings). When on, it stores each line and sends it twice at twice the pixel rate, so 15 kHz video leaves the VGA port at 31 kHz with the same frame rate. A line holds up to 1024 pixels, blanking included. When off, the VGA port carries the core's video at its own line rate. VGA syncs are active low.

### Adapted on HDMI

HDMI carries full 24-bit colour. It is in HDMI coding: each active line starts with a video preamble and guard band. With HDMI audio on, each line has a data island in its horizontal blanking. With HDMI audio off, each line has a shorter one, and the audio in it is silence. The output has the CEA-861 structure: 720 × 480 active in 858 × 525 total for cores of 55 Hz or more, and 720 × 576 in 864 × 625 for slower ones. Both modes have negative syncs.

- The core's visible pixels go into a line buffer in block RAM. It holds four lines of 512 pixels, or of 1024 for a core with a visible width above 512.
- **A core with a timing that four lines cannot hold** sets `[video] buffer_lines`. The tool refuses a number that is too small. An arcade board of 512 × 284 at 8 MHz, 55 Hz, with 256 visible lines, needs `hdmi_mode = 576p` and 26 lines: each of its lines lasts 2.2 HDMI lines and shows on two.
- With a `buffer_lines` other than 4, a line of the buffer has exactly `h_visible` pixels. The buffer comes in banks of 2048 pixels, and each bank takes one 18 Kbit block RAM for every 9 bits of a pixel. 26 lines of 384 pixels take 10 with `colour_bits = 5`, and 15 with 8.
- `colour_bits` drops the low bits of each colour on HDMI, and fills them again from the top ones, so black and full white stay. Set it to what the core's palette has. VGA does not change.
- Each core line shows on a whole number of HDMI lines, centred vertically.
- Across the 720 active pixels, each HDMI pixel shows the nearest core pixel to its left, so the picture fills the width. A core line of more than 720 pixels loses some of them.
- The HDMI frame waits in its back porch for each core frame. Its pixel clock runs a few parts per million fast, so the wait adds a few pixels to one blanking line, and each HDMI frame lasts exactly one core frame. The refresh rate is the core's frame rate.
- When the picture starts well down the HDMI frame, as 200 lines do in 480, the HDMI frame waits for a line before the core's first visible one. The shell counts HBlank to find it, so HBlank must come on every line, VBlank included. The tool picks the line, and `clocks.txt` and `shell_video_pkg.vhd` give the result.
- When a core frame starts away from the wait point, at power-on or after a core restarts its video, the next HDMI frame starts early and is then locked.
- When no core frame comes within 60 pixels of waiting, the HDMI frame carries on, so the display keeps a signal while a core is held in reset. The wait is short so that a core frame twice as long as it should be, which a CGA gives while a BIOS sets the mode, changes only the length of a blanking line. Each HDMI frame still has all its lines.

#### Two refresh rates

A core with a `[video2]` section in `core.ini` has two timings, and changes between them while it runs. A core of 342 × 262 and 342 × 313, for a console with 60 and 50 Hz games:

```
[video]
pixel_rate = 5.3572
h_total = 342
v_total = 262
h_visible = 288
v_visible = 240

[video2]
v_total = 313
```

`core_top` then has two more ports, on `clk(0)`:

- `video_2`: the core drives it to 1 while it sends the second timing. It changes at the start of VBlank. When it changes later in VBlank, the HDMI signal can take one more frame to follow.
- `rate_choice`: what the user asks for in the HUD menu. `00` leaves it to the core, `01` asks for the first timing and `10` for the second. A core that follows it changes when it can, and shows on `video_2` what it did.

What the core does at `00` is its own business. The Next's `50_60hz` setting (Machine settings) or a mark in a game file can decide it.

The menu gets the item **Speed**, with the present rate beside it. The tool writes the two rates to `shell.cfg` in whole Hz for it. Changing the rate there needs no reset. Loading a file or a game puts the choice back to `00`.

On HDMI, each timing has its own mode by its own frame rate, 480p from 55 Hz up and 576p below, with its own sync positions, picture place and AVI InfoFrame:

- The HDMI pixel clock is the one that the first timing needs, for both. It never changes, and neither does the rate of the HDMI audio. So give the timing that matters most as the first.
- The first timing has the standard line length. A line of the second has as many whole pixels as fit in the core's frame, and the first lines of the frame have one more pixel each until the frame is full. At 342 × 313 that is 861 pixels in place of 864, with 8 longer lines. `clocks.txt` gives the numbers.
- The display sees another mode after a change, and most need a moment for that. The first frame after it can be a short one. HDMI is locked to the core again by the second frame of the new timing.
- When a core frame comes at any other place than the end of the wait, the HDMI frame starts again after the data island or the preamble it is in. A line of the picture can be cut, but never a packet.

VGA and the scan doubler follow the core's timing by themselves, and the HUD stays where it is.

The tool stops with an error for a second timing that does not work:

- A line of the second timing needs 814 pixels or more of the HDMI clock, to have room for the picture, HSync, the data island and the video preamble. The error gives the number it would get.
- The line buffer has to hold each of the two timings. With four lines and a picture of 240 lines, each shown on two HDMI lines, that means 261 to 264 lines for a frame in 480p and 311 to 314 for one in 576p.
- With HDMI audio off, a long line leaves too little time for the packets of silence.
- Both timings have lines below 30 kHz, or both above. One scan doubler setting serves both.

### The packets of adapted HDMI

With HDMI audio on, each data island holds two packets. The first carries up to four audio samples, or is a null packet. The second carries audio clock regeneration (N and CTS) about once a millisecond, the AVI InfoFrame and the audio InfoFrame once a frame each, or a null packet. The AVI InfoFrame gives RGB, full range, 4:3 and the CEA video code (2 for 480p, 17 for 576p). The audio InfoFrame gives two channels.

With HDMI audio off, each data island holds one packet: an audio sample packet, audio clock regeneration, one of the two InfoFrames, or a null packet. A display then gets the same kinds of packet as with HDMI audio on. Every audio sample is zero, and nothing of the core's audio reaches HDMI. Each audio sample packet has four samples, and twelve of them go out every CTS pixel clocks, which is the 48 kHz that N and CTS describe.

Every packet in the second slot is constant for a build. The tool encodes each one, BCH parity included, into a 128-entry table in `shell_packets_pkg`, and the shell reads it out pixel by pixel. The four different audio sample packets of silence are in a second table. With HDMI audio on, the shell builds the audio sample packet itself, whose header, samples, channel status and parity depend on the samples.

## Audio

The analogue outputs carry the core's audio in every build. They come from a first-order delta-sigma DAC per channel, through the board's RC filter. The internal speaker pin stays at its idle level.

Without HDMI audio, the DACs take `AUDIO_L` and `AUDIO_R` on every `clk(0)`, at whatever rate the core changes them.

With HDMI audio, the shell sends the core's audio at 48 kHz to HDMI and to the DACs, which then run on the HDMI pixel clock.

- Each output sample is a request from the HDMI side to the core side, at the rate HDMI audio uses, f_pixel × N / (128 × CTS).
- Without the converter, the shell takes `AUDIO_L` and `AUDIO_R` once per core sample, at a fixed point in the core's own timing, into a four-sample queue kept two deep, and each request takes the next. This rate and a core's own 48 kHz differ by a few parts per million. When that difference adds up to a whole sample, one sample repeats (queue empty) or drops (queue full): for Kitchen Sink, about every 2 to 5 seconds.
- With the converter, the shell takes `AUDIO_L` and `AUDIO_R` at the core's sample rate and gives each request the straight line between the last two of those samples. The output runs one core sample behind.
- HDMI audio is 2-channel 16-bit PCM in IEC 60958 frames, with consumer channel status for 48 kHz.
- The Next's `hdmisound` setting 0 mutes HDMI audio: the samples sent are zero. The analogue outputs keep the audio.

## Input

### Pads

`shell_pads` reads both pad ports, into `joystick_0` (left port) and `joystick_1` (right port). It reads 3-button and 6-button Megadrive pads, and Atari-style joysticks with one or two buttons (Kempston and Sinclair type) as directions and fire. Each port is read once in about 6 ms. One bit per button, '1' = pressed:

| Bit | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Megadrive | right | left | down | up | B | C | A | Start | Y | Z | X | Mode |
| Atari | right | left | down | up | fire | second fire | | | | | | |

Bits 31 to 12 are 0.

### Keyboard

The matrix keyboard and a PS/2 keyboard feed one key-state table. A key is numbered by its PS/2 scan code set 2 code, plus 256 for codes after E0: bits 8 to 0 of MiSTer's `ps2_key`. A key is down while it is down on either keyboard. Each matrix position has the number of the PS/2 key the ZX Spectrum Next core pairs it with: CAPS SHIFT is left Shift, SYMBOL SHIFT left Ctrl, EXTEND left Alt, GRAPH right Alt (`symbols = yes` changes these three), TRUE VIDEO Tab, INV VIDEO `\`, BREAK Esc, EDIT `` ` ``, DELETE Backspace, and the cursor keys, CAPS LOCK and `;` `"` `,` `.` their PS/2 keys. `shell/common/shell_keys_pkg.vhd` has the full map.

Combos: with NMI held, the digits 1 to 9 and 0 on the matrix give F1 to F10. While NMI is held as the modifier, neither NMI nor the digit reaches the table; the function key goes up when either key is released, whichever is first.

`core.ini` `[input] nmi`: with `core`, NMI pressed and released alone gives `nmi_press`, high for 20 ms. With `shell`, the shell keeps it and `nmi_press` stays 0.

The matrix is scanned every 5 ms, and a key changes when two scans agree. The Next's `ps2` setting gives the PS/2 keyboard's pins (PS/2 ports).

The keyboard path is in every bitstream, whatever views the core uses: the HUD menu reads the arrow keys, Enter, Space and Esc from the table.

### Views

`core.ini` `[input] views` lists the views the core uses. A view that is not listed is not in the bitstream.

- `matrix`: the Next's 8 × 7 matrix, as the core reads a keyboard. The core drives `keyb_row` low for the rows it reads; `keyb_col` reads low for each column with a key down in a selected row. Columns 0 to 4 are the Spectrum keys, 5 and 6 the Next's extra keys. Without the view, `keyb_col` reads all 1.
- `event`: `ps2_key` in MiSTer's format: bit 10 changes at each event, bit 9 is 1 for down, bits 8 to 0 are the key number. Without the view, `ps2_key` is 0.
- `pad`: keyboard keys merged into `joystick_0`: the arrow keys (the Next's own and PS/2) on bits 0 to 3, Space on bit 4.

### PC symbols

With `core.ini` `[input] symbols = yes`, the matrix keyboard gives the `event` view the keys of a PC with a US layout, so that a PC core types what the Next's keys have printed on them. It changes the matrix alone: a PS/2 keyboard keeps its own layout. The pad view and the HUD menu work as without it.

SYMBOL SHIFT with a key gives:

| Keys | With SYMBOL SHIFT |
|---|---|
| `1` `2` `3` `4` `5` `6` `7` `8` `9` `0` | `!` `@` `#` `$` `%` `&` `'` `(` `)` `_` |
| `Q` `W` `E` `R` `T` `Y` `U` `I` `O` `P` | nothing, nothing, nothing, `<` `>` `[` `]`, nothing, `;` `"` |
| `A` `S` `D` `F` `G` `H` `J` `K` `L` | `~` `\|` `\` `{` `}` `^` `-` `+` `=` |
| `Z` `X` `C` `V` `B` `N` `M` | `:`, nothing, `?` `/` `*` `,` `.` |
| DELETE | the PC's Delete key |

`Q`, `W` and `E` have the two-character symbols `<=`, `<>` and `>=`, and `X` has the pound sign. A US layout has no key for them.

| Keys | PC key |
|---|---|
| CAPS SHIFT | left Shift |
| SYMBOL SHIFT alone | nothing |
| EXTEND | left Ctrl |
| GRAPH | left Alt |
| DELETE | Backspace |
| EXTEND + GRAPH + DELETE | Ctrl + Alt + Delete |
| NMI + `1` to `9`, `0` | F1 to F10 |
| NMI + SYMBOL SHIFT + `1`, `2` | F11, F12 |
| the other extra keys | as without the option. The `"` key gives the PC's `'` key, so CAPS SHIFT with it gives `"`. |

- A symbol has the Shift that it needs, whatever CAPS SHIFT does: the shell sends Shift down or up before the symbol's key. Shift stays that way while the key is down, because a held key repeats, and goes back when the key goes up or another key goes down.
- The key that goes up is the one that went down, in whatever order SYMBOL SHIFT and the key are released.
- The Shift events are left Shift, key 0x12.
- Two events are at least two clocks of `clk(0)` apart.

### PS/2 ports

The Next's PS/2 socket carries two ports, on two pairs of pins. The Next's `ps2` setting says which pair has the keyboard and which the mouse, as on the ZX Spectrum Next core:

| `ps2` | First pair (clock, data) | Second pair (pin 6, pin 2) |
|---|---|---|
| 0 | keyboard | mouse |
| 1 | mouse | keyboard |

The shell follows the setting in every build. A core never sees it, and never exchanges the ports itself.

- The setting is 1 until the shell has read the machine settings, and stays 1 when the file or the key is missing. 1 is also the default of the Next's firmware.
- The shell takes no PS/2 key before it has read the setting, and then waits for the keyboard's clock to rest for 16 ms. So a change of pair gives no false key. The matrix keyboard works from the start.
- The shell only listens to the keyboard.

### Mouse port

`core.ini` `[input] mouse = yes` gives the core the port that the keyboard does not use.

- `ps2_b_clk_i` and `ps2_b_dat_i` are the levels at the pins. They are asynchronous, so the core synchronises them.
- `ps2_b_clk_low` and `ps2_b_dat_low` at 1 pull their pin low, and at 0 release it. The board has pull-ups.
- The port can change pins once, a moment after the core starts, when the shell has read the setting. A mouse that the core set up before that has to be set up again. A core that has the SD card can wait for `sd_grant`, which comes later.

## SRAM

`core.ini` `[sram]` gives the core one 16-bit SRAM port, the same on every board. The core arbitrates between its own users. With `[video] timing = stored` the shell uses the SRAM too, and the port can wait longer (The core's SRAM port).

| Board | SRAM | Word address bits |
|---|---|---|
| Issue 2 | four sockets for 512 KB chips, 1 MB or 2 MB fitted | 18 to 0, or 19 to 0 with 2 MB |
| Issue 4 | IS61WV102416FBLL, 2 MB | 19 to 0 |
| Issue 5 | IS61WV204816BLL-10, 4 MB | 20 to 0 |

The shell ignores the address bits a board does not have.

One access, from its request to its answer:

1. The core sets `sram_we`, `sram_addr`, `sram_be` and `sram_din`, and raises `sram_req`. It holds them until a clock edge where `sram_ready` is 1. The access starts at that edge, and the port has taken all of them.
2. `sram_ready` is 0 while the access runs, and 1 again in its last clock. A request that waits then starts with no gap.
3. `sram_done` is 1 for one clock, R clocks after the start for a read and W clocks for a write. For a read, `sram_dout` has the word from that clock until the next read ends.

The `sram_done` of an access can come when the next access has already started: with no gap between them, it comes in the first clock of the next one. So a core must not take `sram_done` as the end of the access it has just started. A core with one user of the SRAM can wait for `sram_done` before its next request. A core with more keeps a note of whose access it started, and gives `sram_done` and `sram_dout` to the user of the access before.

- `sram_we` is 1 for a write. `sram_addr` counts 16-bit words.
- `sram_be` picks the bytes to write: bit 0 for bits 7 to 0, bit 1 for bits 15 to 8. A read gives both bytes.
- `sram_ready` comes from registers through a little logic, and `sram_req` can depend on it in the same clock. The request goes straight to the registers in the pads.
- The port has no reset. An access that has started finishes when the core is reset, so a write is never cut short. A core that makes no request while `reset` is 1 never sees the `sram_done` of an old access.

R and W are `SRAM_READ_CLOCKS` and `SRAM_WRITE_CLOCKS` in `shell_sram_pkg`. The tool works them out for each board from the clock's rate and the board's times, and writes them to `clocks.txt`. A core that waits for `sram_done` does not need them.

| Board | Read, address to data | Read after a write, output enable to data | Write pulse |
|---|---|---|---|
| Issue 2 | 30 ns or more | 20 ns or more | 20 ns or more |
| Issue 4 | 30 ns or more | 20 ns or more | 20 ns or more |
| Issue 5 | 30 ns or more | 20 ns or more | 20 ns or more |

The three boards have the same times, so they have the same rate:

| Clock | Read | Write | Reads a second, one after another |
|---|---|---|---|
| 25 MHz | 2 clocks, 80 ns | 3 clocks, 120 ns | 12.5 million |
| 50 MHz | 2 clocks, 40 ns | 3 clocks, 60 ns | 25 million |
| 100 MHz | 3 clocks, 30 ns | 4 clocks, 40 ns | 33.3 million |

A write has one more clock before the pulse and one after it, with the address steady. A read after a write turns the chip's output on one clock late, so the FPGA has let go of the data pins.

See Hardware and tool limits for what the memory holds when a core starts. The FPGA's pins and the board take part of each time. The build holds the pins to their share, with the files in `shell/boards/<board>/parts/`. What is left is the slowest chip each board allows:

| Board | Address access time | Output enable to data |
|---|---|---|
| Issue 2 | 18 ns | 8 ns |
| Issue 4 | 20 ns | 10 ns |
| Issue 5 | 20 ns | 10 ns |

A core's own constraint file must not constrain the SRAM or SD card pins again. When a request comes from another of the core's clocks, that file can name the address and chip select registers in the pads as `*sram/pin_a*` and `*sram/pin_ce_n*`. On Issue 2 the chips are in sockets, so fitting chips that are large and fast enough for the core is up to the user. A slower clock gives a chip more time: at 50 MHz a read has 40 ns.

## SD card

`core.ini` `[sd] core = yes` gives the core the SD card, to use with its own SPI controller. It gets the card that the shell found (Which card), and does not see which one that is.

The handover, once after each power-on or reboot:

1. The microcontroller has the card. The core holds `sd_cs_n` at 1 and `sd_sclk` at 0, and waits for `sd_grant`.
2. The microcontroller reads the machine settings and `shell.cfg`, deselects the card and gives it eight more clocks. It goes on when there is no card, or no FAT32 on it.
3. The bus goes to the core when `sd_cs_n` is 1, so the card sees no edge of its select. A core that holds `sd_cs_n` at 0 never gets it.
4. `sd_grant` goes to 1 and stays 1. A core reset does not change it.
5. The core starts the card again from CMD0. The card is in SPI mode, and may be past its start-up.

`sd_miso` comes straight from the pin, also before the grant.

The SPI clock can be up to 12.5 MHz. The build checks the pins for a controller that takes `sd_miso` 30 ns or more after it lowers `sd_sclk`.

The HUD works without the card, but the game list and the file picker need it. So a core with the card has neither: the tool stops with an error when `core.ini` asks for both, and the HUD leaves the game list out when the core has the card.

## Which card

A Next can have two SD cards, and start from either. The core cannot see which one the Next used, so the microcontroller looks for the Next's own `/machines/next/config.ini` at start: on chip select 0, then on 1. The card that has it is the one. When both have it, or neither does, chip select 0 is.

The settings, game files and `shell.cfg` all come from that card, and it is the one that a core with `[sd] core = yes` gets.

## Machine settings

The shell's microcontroller reads the Next's machine settings from `/machines/next/config.ini` on the SD card at start (Which card), and the shell uses them from then on. The core gets them on `settings`:

| Bit | Meaning |
|---|---|
| 0 | `scandoubler`: 1 turns the VGA scan doubler on. In a build with no scan doubler the shell only passes it on. |
| 1 | `50_60hz`: 0 for 50 Hz, 1 for 60 Hz. The shell only passes it on. |
| 2 | `hdmisound`: 0 mutes HDMI audio |
| 3 | 1 when an SD card answered |
| 4 | 1 when the card has a FAT32 file system |

Bits 0 to 2 are 1 until the settings are read, and stay 1 when there is no card, no file system, no file, or no line for the key. The shell reads one more key, `ps2`, for itself (see PS/2 ports). A line in the file that starts with the key, then `=`, then `0` or `1`, sets the key. The rest of the file is ignored.

The microcontroller is SERV, a bit-serial RISC-V CPU (RV32I), built without CSRs: no interrupts, exceptions or counters of its own. It runs on the shell's 12.5 MHz clock, with its register file in LUT RAM and a 16 KB RAM in block RAM for its program and data. The bitstream loads the program. Its other hardware is an SPI port to the SD card on chip select 0 (390 kHz while the card starts, 6.25 MHz after), which can also take a run of bytes from the card to the download port by itself (Game files), the bit that gives the card to the core (see SD card), a counter of its clock cycles for timeouts, the register that drives `settings`, and the HUD's input, control and memory (see HUD).

The program (`firmware/main.c`, with the HUD in `firmware/hud.c`) starts the card in SPI mode (SD version 1 and 2, standard and high capacity), finds the FAT32 file system in the first partition or at sector 0, and finds the file by its short names `MACHINES`, `NEXT` and `CONFIG.INI`. It follows the cluster chain of each directory. A file it reads must be contiguous on the card: it reads the file's sectors in order from its first cluster. Only the file picker follows the cluster chain of a file.

There are two programs from the same sources, because the RAM does not hold the game list and the file picker together:

- `shell/common/shell_mcu_program_pkg.vhd` has the game list and the DIP switches. Every build without `[core] files` uses it.
- `shell/common/shell_mcu_program_files_pkg.vhd` has the file picker, and no code for game files or DIP switches. A build with `[core] files` uses it.

Both files hold a package called `shell_mcu_program_pkg`, so a build must have only one of them. The build scripts choose it from `build.txt`.

`firmware/build.py` builds both programs and writes both files. It also writes `shell/common/shell_hud_font_pkg.vhd`, the HUD's tiles, from `firmware/font.txt`, and prints the size of each program and the bytes left for the stack. It needs clang with the RISC-V target, `ld.lld` and `llvm-objcopy`. The generated files are in the repository, so building a core needs none of them. The program, its data and its stack share the 16 KB RAM, so the code is compiled for size, and the link fails when less than 768 bytes are left for the stack. When the clock module loses its lock, the microcontroller starts again with the RAM as it was. So the program clears its variables first, and has none with a value from the bitstream: the link fails when there is one.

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
- **Speed**: the present refresh rate, `60 Hz` or `50 Hz` for example, in the menu of a core with two (Two refresh rates). Select, left or right asks the core for the other one, without a reset. The text follows what the core sends.
- **Reset core**: the same as a short press of RESET.
- **Exit to Next**: reboots from flash slot 0, the same as a long hold of RESET.
- **About**: the version of this framework, the core's name and version, and the board.

While the HUD is open the core gets no input: `joystick_0` and `joystick_1` are 0, `keyb_col` reads all 1, and `ps2_key` gives no key that goes down. It still gives the keys that go up, so a key that was down when the menu opened does not stay down in the core.

`shell.cfg` is binary: the bytes `SPSH`, a format version (1), then records of a type byte, a length byte and that many bytes of data, ending with type 0. Type 1 is the core's name and type 2 its version, both in tile codes. Type 3, with no data, puts the game list in the menu. Type 4 puts the file picker there. Its data is the extension from `[core] files` in 3 bytes, in upper case and padded with spaces, as in a FAT short name. A file has type 3 or type 4, never both. Type 5 is two bytes, the rates of the first and the second timing in whole Hz, and puts Speed in the menu. The microcontroller skips record types it does not know.

The HUD shows over the core's picture, so a core whose video stops while it is in reset shows no HUD while a game or a picked file loads.

### Long lists

Games, Files and DIP switches show 12 rows at a time. A list with more has a grey footer in the box's last row. A list that fits has none.

| | Rows above | Rows below |
|---|---|---|
| Yes | `↑ More` at the left | `More ↓` at the right |
| No | `Start` at the left | `End` at the right |

In Games and Files, right goes to the first row of the next page and left to the last row of the previous one. On the last page right goes to the last row, and on the first page left goes to the first.

## Game files

A game is one `.ncr` file in the core's folder. With the game list on, the menu has **Games** after Resume: the `.ncr` files in the folder, each by the name inside it. Choosing one loads it: the shell holds the core in reset, sends the file's ROM data through the download port, and releases the core when the file's CRC matches. The list shows 12 games at a time (Long lists). The errors are:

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
- The list shows 12 rows at a time (Long lists). Moving past the last row or the first one shows the next or the previous page. A folder can have any number of entries.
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

## Board pins

Every pin of each board is a port of its board top, with the name it has in the pin file, and reaches the inner shell. Inputs, and the input side of each bidirectional pin, go in through one record (`board_in_t`). Outputs come out through another (`board_out_t`), both in `shell_pins_pkg.vhd`. The board tops map the records onto each board's pins. An input a board does not have reads as 0. An output the shell does not use yet sits at the level it has when its function is inactive: chip selects and strobes high, shared and open-drain lines released to high-Z.

On Issue 4 and 5, `XADC_VP` and `XADC_VN` are not ports: they are dedicated analogue pins that only an XADC primitive can use.

`ps2_clk_io` and `ps2_data_io` have an explicit `IOBUF` each in the board tops, and on Issue 2 the second PS/2 pair has too. The shell reads them and may never drive them: with the output held off, ISE cannot find the pad net of an inferred buffer by name. The other bidirectional pins are inferred, so an input side nothing reads is trimmed.

## RESET

The HUD menu's Reset core and Exit to Next do the same as these.

- A press of under one second resets the core when the button is released.
- A hold of one second or more reboots the FPGA from flash slot 0, the anti-brick core, when the button is released.

The button passes a debounce filter, so an action follows release by about 80 ms. The reboot sends the FPGA's IPROG command with flash address 0, through `ICAP_SPARTAN6` on Issue 2 (`shell_reboot_s6`) and `ICAPE2` on Issue 4 and 5 (`shell_reboot_a7`).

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

`two_rates.vhd` is one more, for `[video2]`. It is the `core_top` of the build with `two-rates.ini`, in place of `core_top.vhd`. The frame has 262 lines or 312, for 59.64 or 50.08 Hz. The menu's Speed picks one, and until then the Next's `50_60hz` setting does.

The SRAM test overwrites the whole SRAM after every reset.

Kitchen Sink builds with the `event` and `pad` views, `symbols = yes` and `nmi = core`. It does not show the `matrix` view, which `symbols = yes` excludes, or use the SD card for the core, which the game list and the file picker exclude. Its folder on the SD card is `/machines/kitchen/`. A reset restarts only the moving block: the picture keeps running, so the HUD shows while a game loads.

Kitchen Sink keeps each downloaded byte with an address below 2048 in its 2 KB load RAM, except with index 254, whose bytes 0 to 7 are its DIP switch bytes. `python3 cores/kitchensink/tests/make_tests.py` writes test game files into `cores/kitchensink/build/out/` and prints what lines `LD` and `DIP` show after each one: two that load, with test DIP switches, and one with a changed byte, which shows `CRC error`. With `files.ini` the menu has the file picker, for files with the extension `.bin`, and no game list. Line `LD` then shows index 0 and the low 16 bits of the picked file's length and byte sum.

Kitchen Sink plays a sine tone on each channel: 440 Hz on the left, 880 Hz on the right, at half of full scale. Once a game's DIP switch bytes have arrived, bit 7 of byte 0 at 0 silences both channels, on HDMI and the analogue outputs, until it is 1 again: in the test games that is Demo sound Off. With `core.ini` it makes 48 kHz samples itself. With `converter.ini` it makes 31.25 kHz samples, and the shell's converter takes them to 48 kHz. With `no-hdmi-audio.ini` the tone plays on the analogue outputs only.

## Hardware and tool limits

These hold for every core on these boards. Each says why, and what to do.

### SRAM

- **Pages 16 to 31 do not keep their contents while the FPGA loads a core.** The original board has a floating address line, so only the even blocks of 256 KB are stable: 0x00000 to 0x3FFFF is, 0x40000 to 0x7FFFF is not, and so on upwards. Files and settings that the Next firmware loads for a core go in pages 0 to 15.
- **The memory is not empty when a core starts.** Nothing clears it, and the stable blocks still hold what the Next or another core left there. A core clears what it needs to be zero. A short press of RESET does not change the memory either.
- **The boards have different chips.** Issue 2 has four sockets for 8-bit chips of 512 KB, with a chip select each. Two chips make a 16-bit pair of 1 MB. Issue 4 has one 16-bit chip of 2 MB and Issue 5 one of 4 MB, each with byte lane pins. The SRAM port hides this, except for the size and, on Issue 2, the speed of the fitted chips (SRAM).
- **`sram_done` can come when the next access has already started.** A core matches each answer to its request (SRAM).

### SD card and other pins

- **The two SD card selects share the clock and both data lines.** The shell uses one of the two cards (Which card), and the select of the other one stays high. A card that never got `CMD0` in SPI mode takes commands whatever its select says, so the shell sends one to both cards first. The flash has pins of its own.
- **Every pin a board has needs a level, used or not.** Chip selects and strobes rest high, and shared lines are released. `BOARD_OUT_IDLE` in `shell_pins_pkg.vhd` has the level of each. A new shell part starts from it.
- **The PS/2 socket has two ports, and a setting exchanges them.** The shell deals with it (PS/2 ports).

### Clocks

- **A clock buffer has a highest rate:** 375 MHz on Issue 2, 464 MHz on Issue 4 and 628 MHz on Issue 5. On Issue 2 the `DCM_CLKGEN` of the HDMI clocks takes and gives at most 333 MHz. The tool keeps to these. A clock over a limit fails the pulse width check of the build, not setup or hold.
- **A core's clocks come from one PLL, so the build times every path between them.** When their rates have no simple ratio, two edges can be only a few ns apart: 28.571 MHz and 50 MHz have edges 5 ns apart. Give a signal that crosses a register in the new clock before any logic. For a path that has more time than that, say so in the core's constraint file.

### ISE, Issue 2

- **Start-up contents of a 9 Kbit block RAM (`RAMB8BWER`) can be wrong on the Spartan-6.** `[build] goal = area` makes ISE do so far more often, also for a table that the HDL writes as a constant. ISE gives the warning `PhysDesignRules:2410`, and Xilinx Answer Record 39999 describes it. ISE picks this block RAM for a small memory, such as a 256 × 8 ROM. Give a small memory with start-up contents the attribute `ram_style` or `rom_style` with the value `distributed`, which puts it in LUTs, or make it 2048 × 8 or larger, which needs an 18 Kbit block RAM. The map report lists the number of `RAMB8BWER`s. The shell's own memories follow this rule.
- **A nearly full design meets or misses timing with the placer's start point.** Try several `[build] cost_table` values before a change to the design.
- **ISE cannot find the pad of an inferred bidirectional buffer that is never driven.** Use an explicit `IOBUF` for a pin that is only read.
- **`xtclsh` can crash as it exits after a good build.** Judge a build by its files, as `build.tcl` does.
- **ISE takes a memory that is read without a clock only in a plain form:** the write in a clocked process of its own, and the read as an assignment outside it. A read inside a clocked process, into a variable, makes ISE build the memory from registers, `ram_style` or not. Only a note in the synthesis report says so (`Xst:3019`).
- **ISE loses a signal that only `character'pos(...)` reads.** It ties the signal to its initial value, so the build succeeds and the core is wrong. The warning is `Xst:2935`, "tied to its initial value". Read the signal once outside the `character'pos` as well, in a comparison for example.

### Vivado, Issue 4 and 5

- **Vivado compiles files in an order of its own.** A Verilog file that leaves `` `default_nettype none `` set can then break another. Use `[sources] order = listed`.
- **Vivado chooses between block RAM and LUTs for a ROM.** To fix the choice, give the ROM the attribute `ROM_STYLE` with the value `block` or `distributed`.

### Size on Issue 2

An `xc6slx16` has 9,112 LUTs, 32 block RAMs of 18 Kbit, 2 PLLs and 4 DCMs. What each option adds there, in round numbers:

| Option | LUTs | Registers | 18 Kbit block RAMs | Other |
|---|---|---|---|---|
| `[video] hdmi`, with no HDMI audio | 380 | 230 | 3 | 1 PLL, 1 DCM, 4 clock buffers |
| `[audio] hdmi` | 450 | 600 | 0 | |
| `[video] vga` | 50 | 90 | 1 | |
| `h_visible` above 512, with HDMI | 70 | 10 | 3 | |
| `[video2]`, with HDMI audio | 70, or 10 with `[build] goal = area` | 40 | 0 | |
| `[video] timing = stored` in place of `direct`, no HDMI audio | 2,020 | 1,540 | 8 | 1 PLL, 1 DCM, 1 clock buffer |
| `[video] timing = direct` in place of `adapted`, 640 pixels wide, no HDMI audio | 390 fewer | 110 fewer | 7 fewer | 1 PLL, 1 DCM and 1 clock buffer fewer |
| `[sram]`, with a small user in the core | 100 | 70 | 0 | |
| `[sd] core`, with a small user in the core | 80 | 70 | 0 | |
| `[input] mouse`, with a small user in the core | 80 | 20 | 0 | |
| `[input] symbols` | none | none | 0 | |

HDMI audio costs the most, so leave it out first when a core does not fit. The next is one of the two video outputs, and HDMI gives back far more than VGA. A core with timings that a display takes as they are can use `timing = direct`. `stored` takes more than a fifth of the LUTs, so it is for the KS2 and the KS3 first, and for a small core on the KS1.

### The Next's firmware

- **The firmware tells the cores in its flash apart by the design name in the bitstream's header.** Two cores with the same name get each other's folder, and so each other's `core.cfg` and files. The build scripts write `<dir>_<board>` there. Copy the bitstream from `build/out/`, not from the project folder.
- **The firmware loads a core's files only when the firmware starts the core,** from its core menu or with `.CORE`. A core that is started another way finds whatever was in the memory.
- **The firmware stops with an error on the screen when a file in `core.cfg` is missing, and the core does not start.** It does not check what is in a file. A core that needs its files checks them itself, and shows the user what is wrong.

## Regression build

`python3 tools/regress.py cores/kitchensink` prepares Kitchen Sink, builds it for all three boards, and writes a table of each board's LUTs, registers, block RAM and worst setup and hold slack to `cores/kitchensink/build/regression.txt`, to compare one shell version against another. Overlays go after the core, as for `prepare`: `files.ini` builds the shell with the file picker. It runs ISE's `xtclsh` and Vivado: `NFW_ISE` and `NFW_VIVADO`, when set, are commands that run the rest of the command line in each tool's environment. `--report` writes the table from the last builds only.

## Release

`python3 tools/release.py` writes `dist/next-fpga-framework-<VERSION>.tar.gz` from the last commit: the shell, the board build scripts (each makes its board's project), the microcontroller programs, the tools, the docs, and Kitchen Sink. The files that the shell uses from its submodules are in the archive too. The shell's version is in `VERSION`, and the HUD's About shows it.

## Third-party files

The folders in `shell/third_party/` are git submodules, each at a fixed commit:

- `zxnext/` is the ZX Spectrum Next core, <https://gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA>, at commit `b047011d82bf3086f2b7db76451c6254506f5fe8`. The shell uses two files from its `cores/zxnext/src/video/hdmi/xilinx/`, both by Davor Jadrijevic: `hdmi_out_xilinx_s6.vhd` (Issue 2 HDMI serialiser) and `hdmi_out_xilinx_a7.vhd` (Issue 4 and 5). The submodule is shallow, because that repo is large.
- `serv/` is the branch `specnext` of <https://github.com/StalePixels/serv-for-SpecNext>, a fork of <https://github.com/olofk/serv>. The branch is SERV at commit `f200eb2ed7b69ac1c6b8eddd47654522aeee5ce8` with the folder `ise/` added. `rtl/` is SERV's own, unchanged.

The shell uses `serv_top` and `serv_rf_ram_if` with its own register file RAM, in place of SERV's `serv_rf_top`. ISE does not accept `$clog2`, so the Issue 2 build takes `ise/serv_rf_ram_if.v` in place of `rtl/serv_rf_ram_if.v`, the one file of those the shell uses that has it. In the copy, each `$clog2` is replaced by its value for the shell's SERV build, and nothing else changes. `tools/serv_ise.py <serv-checkout>` writes the copy. A build does not run it: use it on a checkout of the fork when the fork moves to another version of SERV.

## Pin files

The Issue 2 pin assignments are the lines of the ZX Spectrum Next core's `zxnext_pins_issue2.ucf` for the board top's ports, with the notice of its authors. They leave out the pull-up on the ten expansion bus pins the shell always drives, and keep the pins with no pull resistor as tri-state pins while released.

The Issue 4 and 5 files have one line for each pin, grouped by what it connects to. They waive two checks on `bus_rd_n_io` alone (DRC RPBF-3 and methodology HPDR-1): the shell drives that pin and does not read it yet. They also waive methodology check SYNTH-5 for the key-state table and the microcontroller's register file, which are LUT RAM on purpose, and add 0.1 ns of hold uncertainty to the clocks from the PLL and MMCM, so the router leaves every hold check at least that much margin.

## Build warnings

These warnings come from the HDMI serialiser files and stay as they are:

- ISE `Xst:647`: `hdmi_out_xilinx_s6.vhd` does not use `clock_pixel_i`.
- ISE `Xst:1710` and `Xst:1895`: `hdmi_out_xilinx_s6.vhd` holds the constant HDMI clock pattern in registers, which ISE trims.
- Vivado `Synth 8-7129`: `hdmi_out_xilinx_a7.vhd` does not use `clock_pixel_i` or `clock_tdms_n_i`.

These come from SERV's files and stay as they are:

- ISE `HDLCompiler:413`: `serv_rf_ram_if.v` line 100 puts a 32-bit expression into a 5-bit signal.
- ISE `Xst:647`: inputs of SERV's modules that the shell's SERV build (no CSRs, no multiply and divide unit) does not read. Vivado's report of the same (`Synth 8-7129`, for SERV's modules only) becomes a note in `vivado_build.tcl`.
- ISE `Xst:1710` and `Xst:1895`: registers in `serv_rf_ram_if.v` that are constant with a 2-bit register file RAM, which ISE trims.
- ISE `Xst:2677`: registers `op21`, `op22` and `op26` in `serv_decode.v`, which nothing reads in this build, and bits 1 and 0 of the instruction that `shell_mcu` fetches, which SERV does not read. The fetch keeps all eight bits of each RAM lane: with fewer, ISE builds the lane from LUT RAM.
- Vivado `Synth 8-6014`: register `imm25` in `serv_decode.v`, removed as unused.

ISE also gives `Xst:647` for `i_clk_hdmi` in `shell_main` in a build with no HDMI: the clock module then holds that clock at 0, and nothing uses it. Vivado's report of the same becomes a note in `vivado_build.tcl`, and so do its reports (`Synth 8-3917`) of the VGA pins that a build with no VGA holds at a fixed level.

ISE also gives `Timing:3159` three times for the Issue 2 `DCM_CLKGEN`: the primitive has no phase relationship between its input and output clocks. No data path crosses between those two clocks.

Every input pin reaches the inner shell, which reads the buttons, pads, matrix keyboard, PS/2 keyboard and SD card pins, and in a build with the SRAM port the SRAM data pins. ISE reports each input nothing reads, in `shell_main` (`Xst:647`) and as an input buffer with no load (`Par:288`, with the `Par:283` total). ISE cannot silence single messages. Vivado's report of the same inputs (`Synth 8-7129`, for `i_board` only) becomes a note in `vivado_build.tcl`.

## Licence

The shell is under the Mozilla Public License 2.0, in `LICENSE`. A core that uses it can have any licence, also a closed one: the MPL covers the shell's files, not the files that a core adds. A shell file that you change and publish stays under MPL-2.0. With a bitstream, say where people can get the source of the shell files in it, your changes included.

These parts have other notices, and they do not limit the licence of a core either:

- the two HDMI serialiser files that the shell uses from `shell/third_party/zxnext/`: BSD 2-clause, in each file;
- SERV, in `shell/third_party/serv/`: ISC, in `shell/third_party/serv/LICENSE`;
- the pin assignments in `shell/boards/issue2/shell_issue2.ucf`: the BSD-type notice of their authors, in the file;
- the HUD font in `firmware/font.txt`, which is also in `shell_hud_font_pkg.vhd`: the ZX Spectrum ROM character set, Amstrad's copyright, used with Amstrad's permission.

The BSD and ISC notices go with every release of a bitstream. The tool writes them to `NOTICES.TXT` in `build/out/`, with the licence of the shell and the `licence` that `core.ini` gives. Keep that file beside the bitstream. A core that uses files of other people adds their notices itself.
