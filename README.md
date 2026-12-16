# next-fpga-framework

StalePixels FPGA Framework: a common starting project for cores on the ZX Spectrum Next boards.

The shell wraps each board so a core never sees a pin. A core gives the shell MiSTer-style arcade video and audio, and the shell drives the board's VGA, HDMI and analogue audio outputs. Kitchen Sink is the test core that uses every part of the shell, and the template to start a new core from.

| Board | FPGA | Toolchain | Bitstream |
|---|---|---|---|
| Next KS1 (Issue 2) | `xc6slx16` | Xilinx ISE 14.7 | `core.bit` |
| Next KS2 (Issue 4) | `xc7a15tcsg324-1` | Vivado 2022.2 | `core2.bit` |
| Next KS3 (Issue 5) | `xc7a35tcsg324-2` | Vivado 2022.2 | `core3.bit` |

## Layout

```
LICENSE                 GPL-3
VERSION                 the shell's version
shell/
  common/               board-independent shell logic
    shell_main.vhd        resets, RESET button, the core, VGA, HDMI, audio, idle pins
    shell_pins_pkg.vhd    the board's pins as two records, and the outputs' idle levels
    shell_reset_button.vhd
    shell_vga.vhd         scan doubler
    shell_hdmi.vhd        frame-locked HDMI line buffers and timing
    shell_hdmi_out.vhd    HDMI coding with data islands, or DVI coding
    shell_hdmi_island.vhd HDMI data islands: audio packets and InfoFrames
    shell_tmds_channel.vhd
    shell_audio.vhd       core audio to 48 kHz samples, sample rate converter
    shell_audio_dac.vhd   delta-sigma DAC for the analogue outputs
    shell_keys_pkg.vhd    key numbers, the matrix map, combos, the pad view map
    shell_ps2_keys.vhd    PS/2 keyboard receiver
    shell_matrix_keys.vhd matrix scan and NMI combos
    shell_key_table.vhd   key-state table and the views
    shell_sync.vhd        clock domain synchroniser
    shell_mcu.vhd         the microcontroller: SERV, RAM, SPI, counter, settings, HUD control
    shell_hud.vhd         the HUD overlay and its memory
    shell_ioctl.vhd       the core side of the download port
    shell_mcu_program_pkg.vhd  the microcontroller program (firmware/build.py writes it)
  upstream/             files copied unchanged from the ZX Spectrum Next core
    serv/                 SERV, copied unchanged
  serv_ise/             ISE copy of the SERV file that uses $clog2 (tools/serv_ise.py)
  boards/
    issue2/             board top, pin file (.ucf) and ISE build script
    issue4/             board top, pin file (.xdc) and Vivado build script
    issue5/             board top, pin file (.xdc) and Vivado build script
    shell_files.tcl     the file list the build scripts share
    vivado_build.tcl    the Vivado build, used by issue4 and issue5
tools/
  shelltool.py          the preprocessing tool
  serv_ise.py           writes shell/serv_ise/
  regress.py            the regression build: all three boards and a table of results
  release.py            writes the release archive
firmware/               the microcontroller program in C, its font, and its build script
cores/
  kitchensink/
    core.ini            build description
    converter.ini       overlay: the sample rate converter on
    no-hdmi-audio.ini   overlay: HDMI audio off (DVI)
    rtl/                the core's HDL, with an 8 x 8 font (public domain)
    tests/make_tests.py test game files for the game list
```

A build writes everything into the core's `build/` directory, which git ignores.

## What a core gets

A core is one `core_top` entity with MiSTer-style signals, a `core.ini` build description, and its HDL files. From those the shell gives it, on each board:

- its clocks, from the 50 MHz board clock (The preprocessing tool);
- VGA, with the scan doubler, and frame-locked HDMI with audio (Video, Audio);
- the analogue audio outputs (Audio);
- two pads and the matrix and PS/2 keyboards, through the views it asks for (Input);
- the Next's machine settings (Machine settings);
- the HUD menu, game files loaded through the download port, and DIP switches (HUD, Game files, DIP switches);
- RESET, and the reboot to the Next (RESET).

## Starting a new core

1. Copy `cores/kitchensink/` to a new folder under `cores/`, and delete its `tests/` folder.
2. In `core.ini`, set `[core]`: the name, version and SD card folder (`dir`), the information keys for `core.cfg`, and `games = yes` if the core loads game files. Set `[clocks]`, `[video]`, `[audio]` and `[input]` for the core, and list its HDL files in `[sources]`.
3. Replace `rtl/kitchensink.vhd` with the core's own `core_top`, with the ports in The core interface. A port the core does not use stays in the entity and is left unread, or driven to 0.
4. Prepare and build as in Building a core, with the new folder in place of `cores/kitchensink`.

The core's `build/out/` then holds what goes in its SD card folder: the bitstreams, `core.cfg` and `shell.cfg`. Game files come from `shelltool.py ncr`.

## Building a core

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

To build a Kitchen Sink variant, name its overlay when preparing: `python3 tools/shelltool.py prepare cores/kitchensink converter.ini` for the sample rate converter, `no-hdmi-audio.ini` for HDMI without audio. The build scripts then build that variant into the same places.

The bitstreams land in `cores/kitchensink/build/out/`, beside the `core.cfg` and `shell.cfg` that the tool writes there. The folder's contents go in the core's folder on the SD card, `/machines/<dir>/`. Each build script makes a fresh project in `cores/kitchensink/build/<board>/` (`issue2.xise`, `issue4.xpr`, `issue5.xpr`), which opens in ISE Project Navigator or the Vivado GUI.

## The preprocessing tool

`shelltool.py prepare <core-dir> [<overlay.ini> ...]` reads `<core-dir>/core.ini`, then each overlay file in `<core-dir>` over it, and writes `<core-dir>/build/gen/`. A key in an overlay replaces the same key in `core.ini`.

- `core_build_pkg.vhd`: the `core_build_pkg` package, with `CORE_CLOCKS` (the number of core clocks), `CORE_CLOCK_HZ` (their rates) and `AUDIO_SAMPLE_RATE`.
- `shell_video_pkg.vhd`: the HDMI mode, the scaling and the frame lock for the core's video timing.
- `shell_audio_pkg.vhd`: whether HDMI audio and the sample rate converter are in, and the rate the shell takes the core's samples at.
- `shell_input_pkg.vhd`: the keyboard views and the NMI setting.
- `shell_hud_pkg.vhd`: where the HUD sits in the core's picture, and the core's folder name.
- `issue2/shell_clocks.vhd`, `issue4/shell_clocks.vhd`, `issue5/shell_clocks.vhd`: one clock module per board, described below, and the board's constant HDMI packets (`shell_packets_pkg`).
- `sources.txt`: the core's HDL files, for the build scripts.
- `clocks.txt`: the PLL settings and the rate of every clock per board, the HDMI pixel clock with its refresh rate, and the HDMI audio N and CTS.

It also writes into `<core-dir>/build/out/`:

- `shell.cfg`, the shell's config file for the core's folder on the SD card (see HUD);
- `core.cfg`, the Next firmware's file: `name=` and the information keys `maker=`, `year=`, `copyright=`, `licence=` and `author=` from `[core]`, each only when set.

Each clock module has a PLL on the 50 MHz board clock (`PLL_BASE` on the Spartan-6, `PLLE2_BASE` on the Artix-7). It makes the core's clocks and the shell's own clocks, and clocks with the same rate share one PLL output. A rate the PLL cannot make within 0.1% stops the tool with an error.

The shell's clocks are a 12.5 MHz clock for the RESET button and the reboot logic, the HDMI pixel clock and five times it for the serialiser, and on Issue 5 a copy of the video clock delayed 3 ns for the VGA DAC. One more PLL output feeds the HDMI clocks: on the Spartan-6 through a `DCM_CLKGEN` and a second `PLL_BASE`, on the Artix-7 through an `MMCME2_BASE`. On the Spartan-6 the HDMI pixel clock runs about 0.5 ns behind the serialiser clock, which gives the path from the TMDS encoders to the serialiser hold margin. The tool picks the settings that bring the HDMI pixel clock closest to, and never below, the rate at which one HDMI frame lasts one core frame. More than 0.01% above that stops the tool with an error.

For HDMI audio the tool uses N = 6144, the HDMI recommendation for 48 kHz, and the whole CTS nearest to f_pixel × N / (128 × 48000). Audio samples go out at f_pixel × N / (128 × CTS), which is the rate the display rebuilds from N and CTS. That rate is within a few parts per million of 48 kHz.

## The build description

`core.ini` has six sections:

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
```

`[core]` gives the core's name and version, which the HUD shows, the information keys for `core.cfg`, and `dir`, the core's folder on the SD card, `/machines/<dir>/`. `dir` is 1 to 8 letters, digits, `_` or `-`, because the microcontroller finds the folder by its FAT short name. The name and version use the HUD's character set: printable ASCII except `^` and `` ` ``, plus `£` and `©`. `games = yes` puts the game list in the HUD menu; without it there is none.

`[clocks]` lists rates in MHz. Each becomes one bit of the core's `clk` port, in the order listed. The video signals run on the first clock.

`[video]` is the core's video timing: the pixel rate in MHz (the rate of `ce_pix`), the total pixels per line and lines per frame, and the visible part of each. The first clock must be a whole multiple, 2 or more, of the pixel rate. The visible width can be up to 512 pixels. The visible picture must be at least 256 × 192 pixels, the size of the HUD.

`[audio]` gives the rate in Hz at which the core gives audio samples, whether the shell's sample rate converter takes them (`converter`), and whether HDMI carries audio (`hdmi`), each `yes` or `no`. Without the converter the rate is 48000. Either way, the first clock must be a whole multiple of the rate. Without HDMI audio, HDMI is video only in DVI coding, with no data islands, and the analogue outputs still carry the audio.

`[input]` lists the keyboard views the core uses (`views`, any of `matrix`, `event` and `pad`), and whether NMI pressed and released alone reaches the core (`nmi = core`) or stays with the shell (`nmi = shell`).

`[sources]` lists the core's HDL files relative to the core's directory.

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

- `reset` is high while the clocks start and after a short press of RESET. It is synchronous to `clk(0)`.
- The video signals follow MiSTer and are synchronous to `clk(0)`. HSync and VSync are active high. A core with fewer colour bits ties the low bits to zero.
- `ce_pix` pulses once every `clk(0)` rate / `pixel_rate` cycles, as `core.ini` gives.
- HBlank and VBlank mark the visible area that `core.ini` gives. The first visible line after VBlank is the start of the core's frame for the HDMI frame lock.
- `AUDIO_L` and `AUDIO_R` follow MiSTer: 16 bits each, signed when `AUDIO_S` is 1 and unsigned when it is 0. They are synchronous to `clk(0)`.
- The input signals are synchronous to `clk(0)`; see Input.
- `settings` is synchronous to `clk(0)`; see Machine settings.
- The `ioctl_*` signals are the download port, synchronous to `clk(0)`; see Game files.

## Video

The VGA port is RGB333: the shell takes the top three bits of each channel and sends black during HBlank and VBlank. The scan doubler follows the Next's `scandoubler` setting (see Machine settings). When on, it stores each line and sends it twice at twice the pixel rate, so 15 kHz video leaves the VGA port at 31 kHz with the same frame rate. A line holds up to 1024 pixels, blanking included. When off, the VGA port carries the core's video at its own line rate. VGA syncs are active low.

Issue 2 and Issue 4 drive three resistor-ladder bits per channel. Issue 5 drives an ADV7125 DAC: the shell widens each channel to 8 bits by repeating its three bits.

### HDMI

HDMI carries full 24-bit colour. With HDMI audio on it is in HDMI coding: each active line starts with a video preamble and guard band, and each line has a data island in its horizontal blanking. With HDMI audio off it is in DVI coding: video and syncs only. The output has the CEA-861 structure: 720 × 480 active in 858 × 525 total for cores of 55 Hz or more, and 720 × 576 in 864 × 625 for slower ones. Both modes have negative syncs.

- The core's visible pixels go into a four-line buffer in block RAM.
- Each core line shows on a whole number of HDMI lines, centred vertically.
- Across the 720 active pixels, each HDMI pixel shows the nearest core pixel to its left, so the picture fills the width.
- The HDMI frame waits in its back porch for each core frame. Its pixel clock runs a few parts per million fast, so the wait adds a few pixels to one blanking line, and each HDMI frame lasts exactly one core frame. The refresh rate is the core's frame rate.
- When a core frame starts away from the wait point, at power-on or after a core restarts its video, the next HDMI frame starts early and is then locked.
- When no core frame comes within one HDMI line of waiting, the HDMI frame carries on, so the display keeps a signal while a core is held in reset.

With HDMI audio on, each data island holds two packets. The first carries up to four audio samples, or is a null packet. The second carries audio clock regeneration (N and CTS) about once a millisecond, the AVI InfoFrame and the audio InfoFrame once a frame each, or a null packet. The AVI InfoFrame gives RGB, full range, 4:3 and the CEA video code (2 for 480p, 17 for 576p). The audio InfoFrame gives two channels.

Every packet in the second slot is constant for a build. The tool encodes each one, BCH parity included, into a 128-entry table in `shell_packets_pkg`, and the shell reads it out pixel by pixel. The shell builds only the audio sample packet, whose header, samples, channel status and parity depend on the samples.

## Audio

The shell sends the core's audio at 48 kHz to the left and right analogue outputs, and to HDMI when HDMI audio is on.

- Each output sample is a request from the HDMI side to the core side, at the rate HDMI audio uses, f_pixel × N / (128 × CTS).
- Without the converter, the shell takes `AUDIO_L` and `AUDIO_R` once per core sample, at a fixed point in the core's own timing, into a four-sample queue kept two deep, and each request takes the next. This rate and a core's own 48 kHz differ by a few parts per million. When that difference adds up to a whole sample, one sample repeats (queue empty) or drops (queue full): for Kitchen Sink, about every 2 to 5 seconds.
- With the converter, the shell takes `AUDIO_L` and `AUDIO_R` at the core's sample rate and gives each request the straight line between the last two of those samples. The output runs one core sample behind.
- HDMI audio is 2-channel 16-bit PCM in IEC 60958 frames, with consumer channel status for 48 kHz.
- The Next's `hdmisound` setting 0 mutes HDMI audio: the samples sent are zero. The analogue outputs keep the audio.
- The analogue outputs come from a first-order delta-sigma DAC per channel, clocked at the HDMI pixel clock, through the board's RC filter. The internal speaker pin stays at its idle level.

## Input

### Pads

Both pad ports read through the upstream `md6_joystick_connector_x2`, into `joystick_0` (left port) and `joystick_1` (right port). It reads 3-button and 6-button Megadrive pads, and one-button Atari-style joysticks (Kempston and Sinclair type) as directions and fire. One bit per button, '1' = pressed:

| Bit | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Megadrive | right | left | down | up | B | C | A | Start | Y | Z | X | Mode |
| Atari | right | left | down | up | fire | second fire | | | | | | |

Bits 31 to 12 are 0.

### Keyboard

The matrix keyboard and a PS/2 keyboard feed one key-state table. A key is numbered by its PS/2 scan code set 2 code, plus 256 for codes after E0: bits 8 to 0 of MiSTer's `ps2_key`. A key is down while it is down on either keyboard. Each matrix position has the number of the PS/2 key the ZX Spectrum Next core pairs it with: CAPS SHIFT is left Shift, SYMBOL SHIFT left Ctrl, EXTEND left Alt, GRAPH right Alt, TRUE VIDEO Tab, INV VIDEO `\`, BREAK Esc, EDIT `` ` ``, DELETE Backspace, and the cursor keys, CAPS LOCK and `;` `"` `,` `.` their PS/2 keys. `shell/common/shell_keys_pkg.vhd` has the full map.

Combos: with NMI held, the digits 1 to 9 and 0 on the matrix give F1 to F10. While NMI is held as the modifier, neither NMI nor the digit reaches the table; the function key goes up when either key is released, whichever is first.

`core.ini` `[input] nmi`: with `core`, NMI pressed and released alone gives `nmi_press`, high for 20 ms. With `shell`, the shell keeps it and `nmi_press` stays 0.

The matrix is scanned every 5 ms, and a key changes when two scans agree. PS/2 is receive only.

The keyboard path is in every bitstream, whatever views the core uses: the HUD menu reads the arrow keys, Enter and Space from the table.

### Views

`core.ini` `[input] views` lists the views the core uses. A view that is not listed is not in the bitstream.

- `matrix`: the Next's 8 × 7 matrix, as the core reads a keyboard. The core drives `keyb_row` low for the rows it reads; `keyb_col` reads low for each column with a key down in a selected row. Columns 0 to 4 are the Spectrum keys, 5 and 6 the Next's extra keys. Without the view, `keyb_col` reads all 1.
- `event`: `ps2_key` in MiSTer's format: bit 10 changes at each event, bit 9 is 1 for down, bits 8 to 0 are the key number. Without the view, `ps2_key` is 0.
- `pad`: keyboard keys merged into `joystick_0`: the arrow keys (the Next's own and PS/2) on bits 0 to 3, Space on bit 4.

## Machine settings

The shell's microcontroller reads the Next's machine settings from `/machines/next/config.ini` on the SD card at start, and the shell uses them from then on. The core gets them on `settings`:

| Bit | Meaning |
|---|---|
| 0 | `scandoubler`: 1 turns the VGA scan doubler on |
| 1 | `50_60hz`: 0 for 50 Hz, 1 for 60 Hz. The shell only passes it on. |
| 2 | `hdmisound`: 0 mutes HDMI audio |
| 3 | 1 when an SD card answered |
| 4 | 1 when the card has a FAT32 file system |

Bits 0 to 2 are 1 until the settings are read, and stay 1 when there is no card, no file system, no file, or no line for the key. A line in the file that starts with the key, then `=`, then `0` or `1`, sets the key. The rest of the file is ignored.

The microcontroller is SERV, a bit-serial RISC-V CPU (RV32I), built without CSRs: no interrupts, exceptions or counters of its own. It runs on the shell's 12.5 MHz clock, with its register file in LUT RAM and a 16 KB RAM in block RAM for its program and data. The bitstream loads the program. Its other hardware is an SPI port to the SD card on chip select 0 (390 kHz while the card starts, 6.25 MHz after), a counter of its clock cycles for timeouts, the register that drives `settings`, and the HUD's input, control and memory (see HUD).

The program (`firmware/main.c`, with the HUD in `firmware/hud.c`) starts the card in SPI mode (SD version 1 and 2, standard and high capacity), finds the FAT32 file system in the first partition or at sector 0, and finds the file by its short names `MACHINES`, `NEXT` and `CONFIG.INI`. It follows the cluster chain of each directory. A file it reads must be contiguous on the card: it reads the file's sectors in order from its first cluster.

`firmware/build.py` builds the program and writes `shell/common/shell_mcu_program_pkg.vhd`. It needs clang with the RISC-V target, `ld.lld` and `llvm-objcopy`. The generated file is in the repository, so building a core needs none of them. The program, its data and its stack share the 16 KB RAM, and the link fails when less than 768 bytes are left for the stack.

## HUD

The HUD is a ZX Spectrum-style overlay: 32 × 24 cells of 8 × 8 pixels in the middle of the core's visible picture, at the core's own resolution. It mixes into the core's colour before the VGA and HDMI paths, so it shows on HDMI, on 31 kHz VGA and on 15 kHz VGA.

- 128 tiles of 1 bit per pixel, 8 bytes each.
- A tilemap and an attribute map, one byte per cell each. The attribute is the Spectrum's: ink, paper and bright. Bit 7, the Spectrum's flash bit, makes the cell transparent: the core's picture shows and the tile is not drawn.
- Its 4 KB memory is one block RAM port for the microcontroller, which writes it, and one for the video side, which reads each cell's tile row and attribute during the cell before it.

The microcontroller carries the font: the ZX Spectrum character set from the ZX Spectrum 48K ROM (0x3D00 to 0x3FFF, Amstrad's copyright, used with Amstrad's permission), with an up arrow at 0x5E, `£` at 0x60 and `©` at 0x7F, as tile codes 32 to 127, plus tile 1, the diagonal half cell that draws the menu's colour stripes.

The core's folder `/machines/<dir>/` holds `shell.cfg`, which the tool makes. At start the microcontroller looks for it, by the short name `dir` that the tool puts into the shell. With no `shell.cfg` there is no HUD: the core starts and DRIVE does nothing. The core starts at once in either case.

DRIVE opens and closes the menu. The arrow keys or pad directions move, Enter or pad fire selects, Space or the pad's second button goes back, and back from the menu closes it. The menu is a box in the style of the ZX Spectrum 128K menu: a black title bar with the core's name and four colour stripes, the items on white and the chosen one on cyan.

- **Reset core**: the same as a short press of RESET.
- **Exit to Next**: reboots from flash slot 0, the same as a long hold of RESET.
- **About**: the shell version, the core's name and version, and the board.

While the HUD is open the core gets no input: `joystick_0` and `joystick_1` are 0, `keyb_col` reads all 1, and `ps2_key` does not change.

`shell.cfg` is binary: the bytes `SPSH`, a format version (1), then records of a type byte, a length byte and that many bytes of data, ending with type 0. Type 1 is the core's name and type 2 its version, both in tile codes. Type 3, with no data, puts the game list in the menu. The microcontroller skips record types it does not know.

The HUD shows over the core's picture, so a core whose video stops while it is in reset shows no HUD while a game loads.

## Game files

A game is one `.ncr` file in the core's folder. With the game list on, the menu starts with **Games**: the `.ncr` files in the folder, each by the name inside it. Choosing one loads it: the shell holds the core in reset, sends the file's ROM data through the download port, and releases the core when the file's CRC matches. A file that cannot be read, has a bad header, or fails its CRC shows `Read error`, `Bad file` or `CRC error`. The core then stays in reset until a load works or Reset core.

A file must be contiguous on the card: the microcontroller reads its sectors in order from its first cluster. The CRC catches a file that is not. Loading runs at the speed of SERV, a few kilobytes a second.

The download port follows MiSTer:

- `ioctl_download` is high while a load record's data comes, and `ioctl_index` is that record's index.
- `ioctl_wr` is a one-clock pulse for each byte, with `ioctl_addr` and `ioctl_dout` valid.
- While the core holds `ioctl_wait` high, no `ioctl_wr` comes.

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

Each block line is an `ioctl_index`, a start address and a file relative to `game.ini`. The blocks load in the order listed.

An optional `[dips]` section gives the game's DIP switches:

```
[dips]
default = 96,00
switches =
    Lives; 0,1; 1,2,3,5
    Bonus; 4; Off,On
```

`default` is the DIP switch bytes, in hex: the game's defaults. Each switch line is a name, its bits (one bit, or the first and last) and its choices, whose values count up from 0. A switch is 1 to 8 bits, within at most 8 bytes. `mra = game.mra` in `[dips]` instead takes the defaults and switches from a MiSTer MRA file's `<switches>` entry, with each `<dip>`'s `name`, `bits`, `ids` and optional `values`.

The file holds, in order: the bytes `SPNC`, a format version (1), the name's length, the number of load records and the number of DIP switch records; the name in tile codes; the load records, 12 bytes each (index, three zero bytes, then the address and the length, 32 bits each, low byte first); the DIP switch records, each a length byte and that many bytes (below); the CRC-32 (as zlib computes it, low byte first) of every byte of the file but these four; then the ROM data of each load record in turn. Everything before the ROM data fits in the first 512 bytes.

A DIP switch record starts with its kind. Kind 0 holds the defaults: the byte count, then the bytes. Kind 1 is a switch: its first bit, its bit count, its choice count, its name's length and the name in tile codes, then for each choice its value, its text's length and the text in tile codes.

## DIP switches

A loaded game with DIP switch records adds **DIP switches** to the HUD menu. It lists each switch with its choice; the left and right keys, or select, change the choice. The list ends with three choices:

- **Save**: apply the settings and write them to the game's settings file.
- **Exit**: apply them for this session only.
- **Cancel**: discard the changes.

The shell applies the settings by sending the DIP switch bytes through the download port with `ioctl_index` 254, from address 0, as MiSTer does. It does not reset the core: a core that needs a reset for new settings resets itself.

A game's settings file is in the core's folder, with the game file's short name and the extension `DIP`: `KSTEST1.NCR` has `KSTEST1.DIP`. It holds the DIP switch bytes. When a game loads, the shell sends the bytes from its settings file, or the game's defaults when there is no settings file of the right size. Save creates the file the first time and writes it after that. The `.ncr` is never written. Deleting the settings file returns the game to its defaults.

To create the file, the microcontroller takes a free entry in the folder's directory and the first free cluster from the FSInfo hint on, and marks it in every FAT copy. It then sets the FSInfo free cluster count to 0xFFFFFFFF, FAT32's value for unknown, and moves the hint past that cluster. A folder whose directory has no free entry cannot take a new settings file: Save then shows `Save error`.

## Board pins

Every pin of each board is a port of its board top, with the upstream top level's name and direction, and reaches the inner shell. Inputs, and the input side of each bidirectional pin, go in through one record (`board_in_t`). Outputs come out through another (`board_out_t`), both in `shell_pins_pkg.vhd`. The board tops map the records onto each board's pins. An input a board does not have reads as 0. An output the shell does not use yet sits at the level the upstream top level gives it when its function is inactive: chip selects and strobes high, shared and open-drain lines released to high-Z.

On Issue 4 and 5, `XADC_VP` and `XADC_VN` are not ports: they are dedicated analogue pins that only an XADC primitive can use.

`ps2_clk_io` and `ps2_data_io`, the bidirectional pins whose input side the shell reads, have an explicit `IOBUF` each in the board tops: with the output held off, ISE cannot find the pad net of an inferred one by name. The other bidirectional pins are inferred, so an input side nothing reads is trimmed.

## RESET

The HUD menu's Reset core and Exit to Next do the same as these.

- A press of under one second resets the core when the button is released.
- A hold of one second or more reboots the FPGA from flash slot 0, the anti-brick core, when the button is released.

The button passes the same debounce filter as on the ZX Spectrum Next core, so an action follows release by about 80 ms. The reboot uses the upstream `flashboot` logic, `ICAP_SPARTAN6` on Issue 2 and `ICAPE2` on Issue 4 and 5.

## Kitchen Sink

Kitchen Sink draws a test picture at 15 kHz arcade timing: a 6 MHz pixel clock, 384 × 262 pixels per frame with 320 × 240 visible, for 15.625 kHz lines and 59.64 Hz frames. On VGA it shows at 31.25 kHz. On HDMI it shows as 720 × 480 at 59.64 Hz, each core line on two HDMI lines and each core pixel on two or three HDMI pixels.

- Eight colour bars across the top: white, yellow, cyan, green, magenta, red, blue, black.
- Under the bars, a white block, 8 pixels high, that starts at the left edge after a reset and moves one pixel per frame. It stops at the right edge, about 5 seconds after a reset.
- The input panel, with anything pressed in black on green:
  - `JOY0` and `JOY1`: one letter per bit of `joystick_0` and `joystick_1` (R L D U B C A S Y Z X M, S for Start and M for Mode), then the whole value in hex.
  - The matrix view, the Next's rows and columns as the keys' names, and beside it the last eight `ps2_key` events, newest at the top: E0 for an extended key, the code in hex, DN or UP.
  - `NMI PRESSES`: how many `nmi_press` pulses have arrived, green while one is high.
  - Beside it, `settings`: `SD` and `FAT` show whether the SD card and its FAT32 file system were found, and `DBL`, `60HZ` and `SND` the `scandoubler`, `50_60hz` and `hdmisound` values.
  - `LD`: the download port. `I` is the last `ioctl_index`, `N` the bytes received since the last reset and `S` their sum. `R` is the sum of the whole 2 KB load RAM and the six bytes after it are the RAM's first bytes, both read back from the RAM after each download. All in hex. Downloads with index 254 do not count here.
  - `DIP`: the DIP switch bytes 0 to 7, in hex, as the last index 254 download left them.
- Four ramps along the bottom: red, green, blue and grey, each in eight steps, one for each RGB333 level.
- A white line on the outermost pixels, with a black line just inside it.

Kitchen Sink builds with all three keyboard views and `nmi = core`. Its folder on the SD card is `/machines/kitchen/`. A reset restarts only the moving block: the picture keeps running, so the HUD shows while a game loads.

Kitchen Sink keeps each downloaded byte with an address below 2048 in its 2 KB load RAM, except with index 254, whose bytes 0 to 7 are its DIP switch bytes. `python3 cores/kitchensink/tests/make_tests.py` writes test game files into `cores/kitchensink/build/out/` and prints what lines `LD` and `DIP` show after each one: two that load, with test DIP switches, and one with a changed byte, which shows `CRC error`.

Kitchen Sink plays a sine tone on each channel: 440 Hz on the left, 880 Hz on the right, at half of full scale. Once a game's DIP switch bytes have arrived, bit 7 of byte 0 at 0 silences both channels, on HDMI and the analogue outputs, until it is 1 again: in the test games that is Demo sound Off. With `core.ini` it makes 48 kHz samples itself. With `converter.ini` it makes 31.25 kHz samples, and the shell's converter takes them to 48 kHz. With `no-hdmi-audio.ini` the tone plays on the analogue outputs only.

## Regression build

`python3 tools/regress.py cores/kitchensink` prepares Kitchen Sink, builds it for all three boards, and writes a table of each board's LUTs, registers, block RAM and worst setup and hold slack to `cores/kitchensink/build/regression.txt`, to compare one shell version against another. It runs ISE's `xtclsh` and Vivado: `NFW_ISE` and `NFW_VIVADO`, when set, are commands that run the rest of the command line in each tool's environment. `--report` writes the table from the last builds only.

## Release

`python3 tools/release.py` writes `dist/next-fpga-framework-<VERSION>.tar.gz` from the last commit: the shell, the board build scripts (each makes its board's project), the microcontroller program, the tools, and Kitchen Sink. The shell's version is in `VERSION`, and the HUD's About shows it.

## Upstream files

The board logic comes from the ZX Spectrum Next core, <https://gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA>, at commit `19bd117856bb522e93f65d47bbe79677ff6488bd`. These files in `shell/upstream/` are unchanged copies:

- `debounce.vhd`, from `cores/zxnext/src/misc/`
- `flashboot.vhd` (Issue 2 reboot, `ICAP_SPARTAN6`), from `cores/zxnext/src/misc/`
- `flashboot_256.vhd` (Issue 4 and 5 reboot, `ICAPE2`), from `cores/zxnext/src/misc/`
- `hdmi_out_xilinx_s6.vhd` (Issue 2 HDMI serialiser), from `cores/zxnext/src/video/hdmi/xilinx/`
- `hdmi_out_xilinx_a7.vhd` (Issue 4 and 5 HDMI serialiser), from `cores/zxnext/src/video/hdmi/xilinx/`
- `md6_joystick_connector_x2.vhd` (both pad ports), from `cores/zxnext/src/input/`

The pin and configuration settings in the board pin files are the upstream `zxnext_pins_issue2.ucf`, `zxnext_pins_issue4.xdc` and `zxnext_pins_issue5.xdc` lines for the board tops' ports. The Issue 2 file leaves out the pull-up on the ten expansion bus pins the shell always drives, and keeps the pins with no pull resistor as tri-state pins while released. The Issue 4 and 5 files waive two checks on `bus_rd_n_io` alone (DRC RPBF-3 and methodology HPDR-1): the shell drives that pin and does not read it yet. They also waive methodology check SYNTH-5 for the key-state table and the microcontroller's register file, which are LUT RAM on purpose, and add 0.1 ns of hold uncertainty to the clocks from the PLL and MMCM, so the router leaves every hold check at least that much margin. The Issue 5 VGA output follows the upstream `zxnext_top_issue5.vhd`.

SERV comes from <https://github.com/olofk/serv> at commit `f200eb2ed7b69ac1c6b8eddd47654522aeee5ce8`. The files in `shell/upstream/serv/` are unchanged copies from its `rtl/` directory, with its ISC licence in `shell/upstream/serv/LICENSE`. The shell uses `serv_top` and `serv_rf_ram_if` with its own register file RAM, in place of SERV's `serv_rf_top`. ISE does not accept `$clog2`, so `tools/serv_ise.py` writes `shell/serv_ise/serv_rf_ram_if.v`, the one file that uses it, with each `$clog2` replaced by its value for the shell's SERV build. Nothing else in that copy changes.

## Build warnings

These warnings come from the upstream files and stay as they are:

- ISE `HDLCompiler:946` and Vivado `Synth 8-9112`: `flashboot.vhd` and `flashboot_256.vhd` pass an expression, not a signal, to the ICAP select port.
- ISE `Xst:647`: `flashboot.vhd` does not use its `i_failid` input, and `hdmi_out_xilinx_s6.vhd` does not use `clock_pixel_i`.
- ISE `Xst:1710` and `Xst:1895`: `hdmi_out_xilinx_s6.vhd` holds the constant HDMI clock pattern in registers, which ISE trims.
- Vivado `Synth 8-7129`: `hdmi_out_xilinx_a7.vhd` does not use `clock_pixel_i` or `clock_tdms_n_i`.

These come from SERV's files and stay as they are:

- ISE `HDLCompiler:413`: `serv_rf_ram_if.v` line 100 puts a 32-bit expression into a 5-bit signal.
- ISE `Xst:647`: inputs of SERV's modules that the shell's SERV build (no CSRs, no multiply and divide unit) does not read. Vivado's report of the same (`Synth 8-7129`, for SERV's modules only) becomes a note in `vivado_build.tcl`.
- ISE `Xst:1710` and `Xst:1895`: registers in `serv_rf_ram_if.v` that are constant with a 2-bit register file RAM, which ISE trims.
- ISE `Xst:2677`: registers `op21`, `op22` and `op26` in `serv_decode.v`, which nothing reads in this build, and bits 1 and 0 of the instruction that `shell_mcu` fetches, which SERV does not read. The fetch keeps all eight bits of each RAM lane: with fewer, ISE builds the lane from LUT RAM.
- Vivado `Synth 8-6014`: register `imm25` in `serv_decode.v`, removed as unused.

ISE also gives `Timing:3159` three times for the Issue 2 `DCM_CLKGEN`: the primitive has no phase relationship between its input and output clocks. No data path crosses between those two clocks.

Every input pin reaches the inner shell, which reads the buttons, pads, matrix keyboard, PS/2 keyboard and SD card pins so far. ISE reports each input nothing reads, in `shell_main` (`Xst:647`) and as an input buffer with no load (`Par:288`, with the `Par:283` total). ISE cannot silence single messages. Vivado's report of the same inputs (`Synth 8-7129`, for `i_board` only) becomes a note in `vivado_build.tcl`.

## Licence

GPL-3. The upstream board logic is GPL-3, so every core built into a bitstream with the shell must be GPL-3 compatible. The two HDMI serialiser files are under a BSD 2-clause licence, given in each file. SERV is under the ISC licence. The HUD font is the ZX Spectrum ROM character set, Amstrad's copyright, used with Amstrad's permission.
