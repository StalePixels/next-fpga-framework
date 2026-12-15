# next-fpga-framework

StalePixels FPGA Framework: a common starting project for cores on the ZX Spectrum Next boards.

The shell wraps each board so a core never sees a pin. A core gives the shell MiSTer-style arcade video, and the shell drives the board's VGA port. Kitchen Sink is the test core that uses every part of the shell.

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
    shell_main.vhd        resets, RESET button, the core, the VGA path
    shell_reset_button.vhd
    shell_vga.vhd         scan doubler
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

The bitstreams land in `cores/kitchensink/build/out/`. Each build script makes a fresh project in `cores/kitchensink/build/<board>/` (`issue2.xise`, `issue4.xpr`, `issue5.xpr`), which opens in ISE Project Navigator or the Vivado GUI.

## The preprocessing tool

`shelltool.py prepare <core-dir>` reads `<core-dir>/core.ini` and writes `<core-dir>/build/gen/`:

- `core_build_pkg.vhd`: the `core_build_pkg` package, with `CORE_CLOCKS`, the number of core clocks.
- `issue2/shell_clocks.vhd`, `issue4/shell_clocks.vhd`, `issue5/shell_clocks.vhd`: one clock module per board, a single PLL from the 50 MHz board clock (`PLL_BASE` on the Spartan-6, `PLLE2_BASE` on the Artix-7). It makes the core's clocks and the shell's own clocks, and clocks with the same rate share one PLL output.
- `sources.txt`: the core's HDL files, for the build scripts.
- `clocks.txt`: the PLL settings and the rate of every clock, per board.

A rate the PLL cannot make within 0.1% stops the tool with an error.

The shell's clocks are a 12.5 MHz clock for the RESET button and the reboot logic, and on Issue 5 a copy of the video clock delayed 3 ns for the VGA DAC.

## The build description

`core.ini` has three sections:

```
[core]
name = Kitchen Sink

[clocks]
sys = 24

[sources]
files =
    rtl/kitchensink.vhd
```

`[clocks]` lists rates in MHz. Each becomes one bit of the core's `clk` port, in the order listed. The video signals run on the first clock. `[sources]` lists the core's HDL files relative to the core's directory.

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
      VBlank : out std_logic
   );
end entity;
```

- `reset` is high while the clocks start and after a short press of RESET. It is synchronous to `clk(0)`.
- The video signals follow MiSTer and are synchronous to `clk(0)`. HSync and VSync are active high. A core with fewer colour bits ties the low bits to zero.
- `ce_pix` must pulse at a constant period of at least two `clk(0)` cycles.

## Video

The VGA port is RGB333: the shell takes the top three bits of each channel and sends black during HBlank and VBlank. The scan doubler is always on. It stores each line and sends it twice at twice the pixel rate, so 15 kHz video leaves the VGA port at 31 kHz with the same frame rate. A line holds up to 1024 pixels, blanking included. VGA syncs are active low.

Issue 2 and Issue 4 drive three resistor-ladder bits per channel. Issue 5 drives an ADV7125 DAC: the shell widens each channel to 8 bits by repeating its three bits.

## RESET

- A press of under one second resets the core when the button is released.
- A hold of one second or more reboots the FPGA from flash slot 0, the anti-brick core, when the button is released.

The button passes the same debounce filter as on the ZX Spectrum Next core, so an action follows release by about 80 ms. The reboot uses the upstream `flashboot` logic, `ICAP_SPARTAN6` on Issue 2 and `ICAPE2` on Issue 4 and 5.

## Kitchen Sink

Kitchen Sink draws a test picture at 15 kHz arcade timing: a 6 MHz pixel clock, 384 × 262 pixels per frame with 320 × 240 visible, for 15.625 kHz lines and 59.64 Hz frames. On VGA it shows as 31.25 kHz.

- Eight colour bars across the top half: white, yellow, cyan, green, magenta, red, blue, black.
- Under the bars, a white block that starts at the left edge after a reset and moves one pixel per frame. It stops at the right edge, about 5 seconds after a reset.
- Four ramps along the bottom: red, green, blue and grey, each in eight steps, one for each RGB333 level.
- A white line on the outermost pixels, with a black line just inside it.

## Upstream files

The board logic comes from the ZX Spectrum Next core, <https://gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA>, at commit `19bd117856bb522e93f65d47bbe79677ff6488bd`. These files in `shell/upstream/` are unchanged copies from `cores/zxnext/src/misc/`:

- `debounce.vhd`
- `flashboot.vhd` (Issue 2 reboot, `ICAP_SPARTAN6`)
- `flashboot_256.vhd` (Issue 4 and 5 reboot, `ICAPE2`)

The pin and configuration settings in the board pin files are the upstream `zxnext_pins_issue2.ucf`, `zxnext_pins_issue4.xdc` and `zxnext_pins_issue5.xdc` lines for the pins the shell uses. The Issue 5 VGA output follows the upstream `zxnext_top_issue5.vhd`.

The upstream files give these build warnings, which stay as they are:

- ISE `HDLCompiler:946` and Vivado `Synth 8-9112`: `flashboot.vhd` and `flashboot_256.vhd` pass an expression, not a signal, to the ICAP select port.
- ISE `Xst:647`: `flashboot.vhd` does not use its `i_failid` input.

## Licence

GPL-3. The upstream board logic is GPL-3, so every core built into a bitstream with the shell must be GPL-3 compatible.
