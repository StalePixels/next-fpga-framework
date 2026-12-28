# next-fpga-framework

StalePixels FPGA Framework: a common starting project for cores on the ZX Spectrum Next boards.

The shell wraps each board so a core never sees a pin. A core gives the shell MiSTer-style arcade video and audio, and the shell drives the board's VGA, HDMI and analogue audio outputs. It also gives the core pads, keyboards, a mouse, the SRAM, the SD card, and a HUD menu for game files and DIP switches. The same core source builds for every board.

| Board | FPGA | Toolchain | Bitstream |
|---|---|---|---|
| Next KS1 (Issue 2) | `xc6slx16` | Xilinx ISE 14.7 | `core.bit` |
| Next KS2 (Issue 4) | `xc7a15tcsg324-1` | Vivado 2022.2 | `core2.bit` |
| Next KS3 (Issue 5) | `xc7a35tcsg324-2` | Vivado 2022.2 | `core3.bit` |

## Quick start

You need git, Python 3.9 or later, and the toolchain for your board. This prepares Kitchen Sink, the test core and the template to start a new core from:

```
git clone --recurse-submodules https://github.com/StalePixels/next-fpga-framework.git
cd next-fpga-framework
python3 tools/shelltool.py prepare cores/kitchensink
```

Then build it for your board, with the vendor tool's environment loaded:

```
xtclsh shell/boards/issue2/build.tcl cores/kitchensink
vivado -mode batch -source shell/boards/issue4/build.tcl -tclargs cores/kitchensink
vivado -mode batch -source shell/boards/issue5/build.tcl -tclargs cores/kitchensink
```

Copy what is in `cores/kitchensink/build/out/` to `/machines/kitchen/` on the SD card. To make your own core, go on to [Starting a new core](docs/start.md#starting-a-new-core).

## Docs

- [Start](docs/start.md): what a core gets, how to start one and how to build it, and Kitchen Sink.
- [Build description](docs/build-description.md): every key of `core.ini`, and the tool that reads it.
- [Core interface](docs/core-interface.md): the ports of `core_top`, the board pins and RESET.
- [Video and audio](docs/video-audio.md): VGA, the three kinds of output, two refresh rates, and sound.
- [Input](docs/input.md): pads, the keyboard and its views, PC symbols, and the mouse port.
- [Memory and SD card](docs/memory-sd.md): the SRAM port, the SD card, and the Next's machine settings.
- [HUD and files](docs/hud-files.md): the menu over the picture, game files, DIP switches and the file picker.
- [Saved memory](docs/saved-memory.md): high scores, settings and saved games that stay on the SD card.
- [Limits and reference](docs/reference.md): hardware and tool limits, the files in the repo, build warnings, releases and licences.
- [core.nxi](docs/core-nxi.md): the picture for a core in the Next's core menu, byte by byte.

## Licence

The shell is under the Mozilla Public License 2.0, in `LICENSE`. A core that uses it can have any licence, also a closed one. Some parts have [notices of their own](docs/reference.md#licence).
