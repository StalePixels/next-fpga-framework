# Memory and SD card

## SRAM

`core.ini` `[sram]` gives the core one 16-bit SRAM port, the same on every board. The core arbitrates between its own users. With `[video] timing = stored` the shell uses the SRAM too, and the port can wait longer ([The core's SRAM port](video-audio.md#the-cores-sram-port)).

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

`core.ini` `[sd] core = yes` gives the core the SD card, to use with its own SPI controller. It gets the card that the shell found ([Which card](#which-card)), and does not see which one that is.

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

The shell's microcontroller reads the Next's machine settings from `/machines/next/config.ini` on the SD card at start ([Which card](#which-card)), and the shell uses them from then on. The core gets them on `settings`:

| Bit | Meaning |
|---|---|
| 0 | `scandoubler`: 1 turns the VGA scan doubler on. In a build with no scan doubler the shell only passes it on. |
| 1 | `50_60hz`: 0 for 50 Hz, 1 for 60 Hz. The shell only passes it on. |
| 2 | `hdmisound`: 0 mutes HDMI audio |
| 3 | 1 when an SD card answered |
| 4 | 1 when the card has a FAT32 file system |

Bits 0 to 2 are 1 until the settings are read, and stay 1 when there is no card, no file system, no file, or no line for the key. The shell reads one more key, `ps2`, for itself (see [PS/2 ports](input.md#ps2-ports)). A line in the file that starts with the key, then `=`, then `0` or `1`, sets the key. The rest of the file is ignored.

The microcontroller is SERV, a bit-serial RISC-V CPU (RV32I), built without CSRs: no interrupts, exceptions or counters of its own. It runs on the shell's 12.5 MHz clock, with its register file in LUT RAM and a 16 KB RAM in block RAM for its program and data. The bitstream loads the program. Its other hardware is an SPI port to the SD card on chip select 0 (390 kHz while the card starts, 6.25 MHz after), which can also take a run of bytes from the card to the download port by itself ([Game files](hud-files.md#game-files)), the bit that gives the card to the core (see [SD card](#sd-card)), a counter of its clock cycles for timeouts, the register that drives `settings`, and the HUD's input, control and memory (see [HUD](hud-files.md#hud)).

The program (`firmware/main.c`, with the HUD in `firmware/hud.c`) starts the card in SPI mode (SD version 1 and 2, standard and high capacity), finds the FAT32 file system in the first partition or at sector 0, and finds the file by its short names `MACHINES`, `NEXT` and `CONFIG.INI`. It follows the cluster chain of each directory. A file it reads must be contiguous on the card: it reads the file's sectors in order from its first cluster. Only the file picker follows the cluster chain of a file, and the program does for a file with a saved memory.

There are two programs from the same sources, because the RAM does not hold the game list and the file picker together, and each has a second build with the code for a saved memory:

- `shell/common/shell_mcu_program_pkg.vhd` has the game list and the DIP switches. Every build without `[core] files` uses it.
- `shell/common/shell_mcu_program_files_pkg.vhd` has the file picker, and no code for game files or DIP switches. A build with `[core] files` uses it.
- `shell/common/shell_mcu_program_save_pkg.vhd` and `shell/common/shell_mcu_program_files_save_pkg.vhd` are the same two with [Saved memory](saved-memory.md). A build with `[core] save` uses one of them.

All four files hold a package called `shell_mcu_program_pkg`, so a build must have only one of them. The build scripts choose it from `build.txt`.

`firmware/build.py` builds the four programs and writes the four files. It also writes `shell/common/shell_hud_font_pkg.vhd`, the HUD's tiles, from `firmware/font.txt`, and prints the size of each program and the bytes left for the stack. It needs clang with the RISC-V target, `ld.lld` and `llvm-objcopy`. The generated files are in the repository, so building a core needs none of them. The program, its data and its stack share the 16 KB RAM, so the code is compiled for size, and the link fails when less than 768 bytes are left for the stack. When the clock module loses its lock, the microcontroller starts again with the RAM as it was. So the program clears its variables first, and has none with a value from the bitstream: the link fails when there is one.
