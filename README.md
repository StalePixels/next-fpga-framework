# next-fpga-framework

StalePixels FPGA Framework: a common starting project for cores on the ZX Spectrum Next boards.

The shell wraps each board so a core never sees a pin. A core gives the shell MiSTer-style arcade video and audio, and the shell drives the board's VGA, HDMI and analogue audio outputs. Kitchen Sink is the test core that uses every part of the shell.

| Board | FPGA | Toolchain | Bitstream |
|---|---|---|---|
| Next KS1 (Issue 2) | `xc6slx16` | Xilinx ISE 14.7 | `core.bit` |
| Next KS2 (Issue 4) | `xc7a15tcsg324-1` | Vivado 2022.2 | `core2.bit` |
| Next KS3 (Issue 5) | `xc7a35tcsg324-2` | Vivado 2022.2 | `core3.bit` |

## Layout

```
LICENSE                 GPL-3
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
    shell_sync.vhd        clock domain synchroniser
  upstream/             files copied unchanged from the ZX Spectrum Next core
  boards/
    issue2/             board top, pin file (.ucf) and ISE build script
    issue4/             board top, pin file (.xdc) and Vivado build script
    issue5/             board top, pin file (.xdc) and Vivado build script
    shell_files.tcl     the file list the build scripts share
    vivado_build.tcl    the Vivado build, used by issue4 and issue5
tools/
  shelltool.py          the preprocessing tool
cores/
  kitchensink/
    core.ini            build description
    converter.ini       overlay: the sample rate converter on
    no-hdmi-audio.ini   overlay: HDMI audio off (DVI)
    rtl/                the core's HDL
```

A build writes everything into the core's `build/` directory, which git ignores.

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

The bitstreams land in `cores/kitchensink/build/out/`. Each build script makes a fresh project in `cores/kitchensink/build/<board>/` (`issue2.xise`, `issue4.xpr`, `issue5.xpr`), which opens in ISE Project Navigator or the Vivado GUI.

## The preprocessing tool

`shelltool.py prepare <core-dir> [<overlay.ini> ...]` reads `<core-dir>/core.ini`, then each overlay file in `<core-dir>` over it, and writes `<core-dir>/build/gen/`. A key in an overlay replaces the same key in `core.ini`.

- `core_build_pkg.vhd`: the `core_build_pkg` package, with `CORE_CLOCKS` (the number of core clocks), `CORE_CLOCK_HZ` (their rates) and `AUDIO_SAMPLE_RATE`.
- `shell_video_pkg.vhd`: the HDMI mode, the scaling and the frame lock for the core's video timing.
- `shell_audio_pkg.vhd`: whether the sample rate converter is in, and its input rate.
- `issue2/shell_clocks.vhd`, `issue4/shell_clocks.vhd`, `issue5/shell_clocks.vhd`: one clock module per board, described below.
- `sources.txt`: the core's HDL files, for the build scripts.
- `clocks.txt`: the PLL settings and the rate of every clock per board, the HDMI pixel clock with its refresh rate, and the HDMI audio N and CTS.

Each clock module has a PLL on the 50 MHz board clock (`PLL_BASE` on the Spartan-6, `PLLE2_BASE` on the Artix-7). It makes the core's clocks and the shell's own clocks, and clocks with the same rate share one PLL output. A rate the PLL cannot make within 0.1% stops the tool with an error.

The shell's clocks are a 12.5 MHz clock for the RESET button and the reboot logic, the HDMI pixel clock and five times it for the serialiser, and on Issue 5 a copy of the video clock delayed 3 ns for the VGA DAC. One more PLL output feeds the HDMI clocks: on the Spartan-6 through a `DCM_CLKGEN` and a second `PLL_BASE`, on the Artix-7 through an `MMCME2_BASE`. On the Spartan-6 the HDMI pixel clock runs about 0.5 ns behind the serialiser clock, which gives the path from the TMDS encoders to the serialiser hold margin. The tool picks the settings that bring the HDMI pixel clock closest to, and never below, the rate at which one HDMI frame lasts one core frame. More than 0.01% above that stops the tool with an error.

For HDMI audio the tool uses N = 6144, the HDMI recommendation for 48 kHz, and the whole CTS nearest to f_pixel × N / (128 × 48000). Audio samples go out at f_pixel × N / (128 × CTS), which is the rate the display rebuilds from N and CTS. That rate is within a few parts per million of 48 kHz.

## The build description

`core.ini` has five sections:

```
[core]
name = Kitchen Sink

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

[sources]
files =
    rtl/kitchensink.vhd
```

`[clocks]` lists rates in MHz. Each becomes one bit of the core's `clk` port, in the order listed. The video signals run on the first clock.

`[video]` is the core's video timing: the pixel rate in MHz (the rate of `ce_pix`), the total pixels per line and lines per frame, and the visible part of each. The first clock must be a whole multiple, 2 or more, of the pixel rate. The visible width can be up to 512 pixels.

`[audio]` gives the rate in Hz at which the core gives audio samples, whether the shell's sample rate converter takes them (`converter`), and whether HDMI carries audio (`hdmi`), each `yes` or `no`. Without the converter the rate is 48000. Either way, the first clock must be a whole multiple of the rate. Without HDMI audio, HDMI is video only in DVI coding, with no data islands, and the analogue outputs still carry the audio.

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
      AUDIO_S : out std_logic
   );
end entity;
```

- `reset` is high while the clocks start and after a short press of RESET. It is synchronous to `clk(0)`.
- The video signals follow MiSTer and are synchronous to `clk(0)`. HSync and VSync are active high. A core with fewer colour bits ties the low bits to zero.
- `ce_pix` pulses once every `clk(0)` rate / `pixel_rate` cycles, as `core.ini` gives.
- HBlank and VBlank mark the visible area that `core.ini` gives. The first visible line after VBlank is the start of the core's frame for the HDMI frame lock.
- `AUDIO_L` and `AUDIO_R` follow MiSTer: 16 bits each, signed when `AUDIO_S` is 1 and unsigned when it is 0. They are synchronous to `clk(0)`.

## Video

The VGA port is RGB333: the shell takes the top three bits of each channel and sends black during HBlank and VBlank. The scan doubler is always on. It stores each line and sends it twice at twice the pixel rate, so 15 kHz video leaves the VGA port at 31 kHz with the same frame rate. A line holds up to 1024 pixels, blanking included. VGA syncs are active low.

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

## Audio

The shell sends the core's audio at 48 kHz to the left and right analogue outputs, and to HDMI when HDMI audio is on.

- Each output sample is a request from the HDMI side to the core side, at the rate HDMI audio uses, f_pixel × N / (128 × CTS).
- Without the converter, the shell takes `AUDIO_L` and `AUDIO_R` once per core sample, at a fixed point in the core's own timing, into a four-sample queue kept two deep, and each request takes the next. This rate and a core's own 48 kHz differ by a few parts per million. When that difference adds up to a whole sample, one sample repeats (queue empty) or drops (queue full): for Kitchen Sink, about every 2 to 5 seconds.
- With the converter, the shell takes `AUDIO_L` and `AUDIO_R` at the core's sample rate and gives each request the straight line between the last two of those samples. The output runs one core sample behind.
- HDMI audio is 2-channel 16-bit PCM in IEC 60958 frames, with consumer channel status for 48 kHz.
- The analogue outputs come from a first-order delta-sigma DAC per channel, clocked at the HDMI pixel clock, through the board's RC filter. The internal speaker pin stays at its idle level.

## Board pins

Every pin of each board is a port of its board top, with the upstream top level's name and direction, and reaches the inner shell. Inputs, and the input side of each bidirectional pin, go in through one record (`board_in_t`). Outputs come out through another (`board_out_t`), both in `shell_pins_pkg.vhd`. The board tops map the records onto each board's pins. An input a board does not have reads as 0. An output the shell does not use yet sits at the level the upstream top level gives it when its function is inactive: chip selects and strobes high, shared and open-drain lines released to high-Z.

On Issue 4 and 5, `XADC_VP` and `XADC_VN` are not ports: they are dedicated analogue pins that only an XADC primitive can use.

## RESET

- A press of under one second resets the core when the button is released.
- A hold of one second or more reboots the FPGA from flash slot 0, the anti-brick core, when the button is released.

The button passes the same debounce filter as on the ZX Spectrum Next core, so an action follows release by about 80 ms. The reboot uses the upstream `flashboot` logic, `ICAP_SPARTAN6` on Issue 2 and `ICAPE2` on Issue 4 and 5.

## Kitchen Sink

Kitchen Sink draws a test picture at 15 kHz arcade timing: a 6 MHz pixel clock, 384 × 262 pixels per frame with 320 × 240 visible, for 15.625 kHz lines and 59.64 Hz frames. On VGA it shows at 31.25 kHz. On HDMI it shows as 720 × 480 at 59.64 Hz, each core line on two HDMI lines and each core pixel on two or three HDMI pixels.

- Eight colour bars across the top half: white, yellow, cyan, green, magenta, red, blue, black.
- Under the bars, a white block that starts at the left edge after a reset and moves one pixel per frame. It stops at the right edge, about 5 seconds after a reset.
- Four ramps along the bottom: red, green, blue and grey, each in eight steps, one for each RGB333 level.
- A white line on the outermost pixels, with a black line just inside it.

Kitchen Sink plays a sine tone on each channel: 440 Hz on the left, 880 Hz on the right, at half of full scale. With `core.ini` it makes 48 kHz samples itself. With `converter.ini` it makes 31.25 kHz samples, and the shell's converter takes them to 48 kHz. With `no-hdmi-audio.ini` the tone plays on the analogue outputs only.

## Upstream files

The board logic comes from the ZX Spectrum Next core, <https://gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA>, at commit `19bd117856bb522e93f65d47bbe79677ff6488bd`. These files in `shell/upstream/` are unchanged copies:

- `debounce.vhd`, from `cores/zxnext/src/misc/`
- `flashboot.vhd` (Issue 2 reboot, `ICAP_SPARTAN6`), from `cores/zxnext/src/misc/`
- `flashboot_256.vhd` (Issue 4 and 5 reboot, `ICAPE2`), from `cores/zxnext/src/misc/`
- `hdmi_out_xilinx_s6.vhd` (Issue 2 HDMI serialiser), from `cores/zxnext/src/video/hdmi/xilinx/`
- `hdmi_out_xilinx_a7.vhd` (Issue 4 and 5 HDMI serialiser), from `cores/zxnext/src/video/hdmi/xilinx/`

The pin and configuration settings in the board pin files are the upstream `zxnext_pins_issue2.ucf`, `zxnext_pins_issue4.xdc` and `zxnext_pins_issue5.xdc` lines for the board tops' ports. The Issue 2 file leaves out the pull-up on the ten expansion bus pins the shell always drives, and keeps the pins with no pull resistor as tri-state pins while released. The Issue 4 and 5 files waive two checks on `bus_rd_n_io` alone (DRC RPBF-3 and methodology HPDR-1): the shell drives that pin and does not read it yet. The Issue 5 VGA output follows the upstream `zxnext_top_issue5.vhd`.

## Build warnings

These warnings come from the upstream files and stay as they are:

- ISE `HDLCompiler:946` and Vivado `Synth 8-9112`: `flashboot.vhd` and `flashboot_256.vhd` pass an expression, not a signal, to the ICAP select port.
- ISE `Xst:647`: `flashboot.vhd` does not use its `i_failid` input, and `hdmi_out_xilinx_s6.vhd` does not use `clock_pixel_i`.
- ISE `Xst:1710` and `Xst:1895`: `hdmi_out_xilinx_s6.vhd` holds the constant HDMI clock pattern in registers, which ISE trims.
- Vivado `Synth 8-7129`: `hdmi_out_xilinx_a7.vhd` does not use `clock_pixel_i` or `clock_tdms_n_i`.

ISE also gives `Timing:3159` three times for the Issue 2 `DCM_CLKGEN`: the primitive has no phase relationship between its input and output clocks. No data path crosses between those two clocks.

Every input pin reaches the inner shell, which reads only the RESET button so far. ISE reports each input nothing reads, in `shell_main` (`Xst:647`) and as an input buffer with no load (`Par:288`, with the `Par:283` total). ISE cannot silence single messages. Vivado's report of the same inputs (`Synth 8-7129`, for `i_board` only) becomes a note in `vivado_build.tcl`.

## Licence

GPL-3. The upstream board logic is GPL-3, so every core built into a bitstream with the shell must be GPL-3 compatible. The two HDMI serialiser files are under a BSD 2-clause licence, given in each file.
