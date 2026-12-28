# Limits and reference

## Hardware and tool limits

These hold for every core on these boards. Each says why, and what to do.

### SRAM

- **Pages 16 to 31 do not keep their contents while the FPGA loads a core.** The original board has a floating address line, so only the even blocks of 256 KB are stable: 0x00000 to 0x3FFFF is, 0x40000 to 0x7FFFF is not, and so on upwards. Files and settings that the Next firmware loads for a core go in pages 0 to 15.
- **The memory is not empty when a core starts.** Nothing clears it, and the stable blocks still hold what the Next or another core left there. A core clears what it needs to be zero. A short press of RESET does not change the memory either.
- **The boards have different chips.** Issue 2 has four sockets for 8-bit chips of 512 KB, with a chip select each. Two chips make a 16-bit pair of 1 MB. Issue 4 has one 16-bit chip of 2 MB and Issue 5 one of 4 MB, each with byte lane pins. The SRAM port hides this, except for the size and, on Issue 2, the speed of the fitted chips ([SRAM](memory-sd.md#sram)).
- **`sram_done` can come when the next access has already started.** A core matches each answer to its request ([SRAM](memory-sd.md#sram)).

### SD card and other pins

- **The two SD card selects share the clock and both data lines.** The shell uses one of the two cards ([Which card](memory-sd.md#which-card)), and the select of the other one stays high. A card that never got `CMD0` in SPI mode takes commands whatever its select says, so the shell sends one to both cards first. The flash has pins of its own.
- **Every pin a board has needs a level, used or not.** Chip selects and strobes rest high, and shared lines are released. `BOARD_OUT_IDLE` in `shell_pins_pkg.vhd` has the level of each. A new shell part starts from it.
- **The PS/2 socket has two ports, and a setting exchanges them.** The shell deals with it ([PS/2 ports](input.md#ps2-ports)).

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
| `[core] save`, with no memory in the core | 10 | 30 | 0 | |
| `[input] mouse`, with a small user in the core | 80 | 20 | 0 | |
| `[input] symbols` | none | none | 0 | |

HDMI audio costs the most, so leave it out first when a core does not fit. The next is one of the two video outputs, and HDMI gives back far more than VGA. A core with timings that a display takes as they are can use `timing = direct`. `stored` takes more than a fifth of the LUTs, so it is for the KS2 and the KS3 first, and for a small core on the KS1.

### The Next's firmware

- **The firmware tells the cores in its flash apart by the design name in the bitstream's header.** Two cores with the same name get each other's folder, and so each other's `core.cfg` and files. The build scripts write `<dir>_<board>` there. Copy the bitstream from `build/out/`, not from the project folder.
- **The firmware loads a core's files only when the firmware starts the core,** from its core menu or with `.CORE`. A core that is started another way finds whatever was in the memory.
- **The firmware stops with an error on the screen when a file in `core.cfg` is missing, and the core does not start.** It does not check what is in a file. A core that needs its files checks them itself, and shows the user what is wrong.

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
    shell_upload.vhd      the same port the other way, for a memory that is saved
    shell_sram.vhd        the core's SRAM port
    shell_sd.vhd          the SD card's handover to the core
    shell_mcu_program_pkg.vhd  the microcontroller program (firmware/build.py writes it)
    shell_mcu_program_files_pkg.vhd  the same package, with the program that has the
                          file picker
    shell_mcu_program_save_pkg.vhd, shell_mcu_program_files_save_pkg.vhd
                          the two programs again, which also save a memory of the core
  third_party/          repos of others, as git submodules (Third-party files)
    serv/                 SERV, from a fork that adds ise/
    zxnext/               the ZX Spectrum Next core, for its HDMI serialisers
  boards/
    issue2/             board top, pin file (.ucf) and ISE build scripts
    issue4/             board top, pin file (.xdc) and Vivado build script
    issue5/             board top, pin file (.xdc) and Vivado build script
    issueN/parts/       timing for the SRAM port, the SD card and the saved
                        memory, used only in a build that has them
    shell_reboot_s6.vhd   reboot from flash slot 0 on the Spartan-6 (Issue 2)
    shell_reboot_a7.vhd   the same on the Artix-7 (Issue 4 and 5)
    shell_files.tcl     the file list the build scripts share
    vivado_build.tcl    the Vivado build, used by issue4 and issue5
tools/
  shelltool.py          the preprocessing tool
  serv_ise.py           writes ise/ in a checkout of the SERV fork
  card.py               makes core.nxi, the picture in the Next's core menu, from a PNG file
  regress.py            the regression build: all three boards and a table of results
  release.py            writes the release archive
firmware/               the microcontroller programs in C, its font, and its build script
docs/                   these docs, one file for each topic
cores/
  kitchensink/
    core.ini            build description
    converter.ini       overlay: the sample rate converter on
    no-hdmi-audio.ini   overlay: HDMI audio off
    files.ini           overlay: the file picker in place of the game list
    two-rates.ini       overlay: two refresh rates, 60 and 50 Hz
    save.ini            overlay: a memory that the shell keeps in a file
    rtl/                the core's HDL, with an 8 x 8 font (public domain)
    tests/make_tests.py test game files for the game list
```

A build writes everything into the core's `build/` directory, which git ignores.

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

## Licence

The shell is under the Mozilla Public License 2.0, in `LICENSE`. A core that uses it can have any licence, also a closed one: the MPL covers the shell's files, not the files that a core adds. A shell file that you change and publish stays under MPL-2.0. With a bitstream, say where people can get the source of the shell files in it, your changes included.

These parts have other notices, and they do not limit the licence of a core either:

- the two HDMI serialiser files that the shell uses from `shell/third_party/zxnext/`: BSD 2-clause, in each file;
- SERV, in `shell/third_party/serv/`: ISC, in `shell/third_party/serv/LICENSE`;
- the pin assignments in `shell/boards/issue2/shell_issue2.ucf`: the BSD-type notice of their authors, in the file;
- the HUD font in `firmware/font.txt`, which is also in `shell_hud_font_pkg.vhd`: the ZX Spectrum ROM character set, Amstrad's copyright, used with Amstrad's permission.

The BSD and ISC notices go with every release of a bitstream. The tool writes them to `NOTICES.TXT` in `build/out/`, with the licence of the shell and the `licence` that `core.ini` gives. Keep that file beside the bitstream. A core that uses files of other people adds their notices itself.
