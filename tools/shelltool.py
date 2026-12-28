#!/usr/bin/env python3
# StalePixels FPGA Framework: preprocessing tool
# SPDX-License-Identifier: MPL-2.0
"""Preprocessing tool for StalePixels FPGA Framework cores.

    shelltool.py prepare <core-dir> [<overlay.ini> ...]
    shelltool.py ncr <game.ini> <out.ncr>

prepare reads <core-dir>/core.ini, then each overlay in <core-dir> over it (a key in
an overlay replaces the same key in core.ini), and writes into
<core-dir>/build/gen/:

    core_build_pkg.vhd      the core_build_pkg package: clocks and audio rate
    shell_video_pkg.vhd     HDMI timing and scaling for the core's video
    shell_audio_pkg.vhd     audio settings: HDMI audio, the sample rate converter
    shell_input_pkg.vhd     input settings: keyboard views, symbols, NMI, mouse port
    shell_parts_pkg.vhd     the parts in this build: VGA, HDMI, SRAM, SD card
    shell_store_pkg.vhd     the frame store's place in the SRAM
    shell_hud_pkg.vhd       the HUD's place in the core's picture, the core's
                            folder on the SD card
    issueN/shell_clocks.vhd one clock module per board, from the 50 MHz input,
                            and the board's constant HDMI packets
    issueN/shell_sram_pkg.vhd  the SRAM port's access times on this board
    issueN/constraints.txt  the core's constraint files for this board
    shell_core.vhd          connects the shell to the core_top ports that this
                            core has
    sources.txt             the core's HDL files, relative to <core-dir>
    data.txt                the core's memory files, relative to <core-dir>
    build.txt               the parts and settings the build scripts read
    clocks.txt              the clock and HDMI settings chosen for each board

and into <core-dir>/build/out/ shell.cfg, the shell's config file for the
core's folder on the SD card, core.cfg, the Next firmware's file for it,
NOTICES.TXT, the licence notices that go with the bitstream, and core.nxi, the
core's picture in the Next's core menu, when [core] card names one.

ncr reads a game description and writes the game file the shell's game list
loads:

    [game]
    name = Game name
    [load]
    blocks =
        <ioctl_index> <address> <file>
        ...
    [dips]
    default = <byte>,<byte>,...
    switches =
        <name>; <bits>; <choice>,<choice>,...[; <value>,<value>,...]
        ...

Each block is a file, relative to game.ini, sent through the download port
with that index from that address, in the order listed. Blocks that follow on
from each other, with the same index, are one load record. [dips] is optional:
default gives the DIP switch bytes, in hex, and each switch line its name,
its bits (one bit number, or the first and last, as "0,1") and its choices,
whose values count up from 0 unless the line gives them. "mra = <file.mra>" in [dips] takes the same
from a MiSTer MRA file's <switches> entry instead.
"""

import argparse
import configparser
import xml.etree.ElementTree as ElementTree
import math
import pathlib
import re
import struct
import sys
import zlib

import card

ROOT = pathlib.Path(__file__).resolve().parent.parent

# The files of others that the shell uses, from the framework's submodules.
SERV = ROOT / "shell" / "third_party" / "serv"
HDMI_OUT = (ROOT / "shell" / "third_party" / "zxnext" / "cores" / "zxnext" / "src" / "video"
            / "hdmi" / "xilinx")

INPUT_HZ = 50_000_000

# The shell's own clock: RESET button logic and the ICAP reboot. ICAP on the
# Spartan-6 runs at no more than 20 MHz.
SHELL_CLOCK_HZ = 12_500_000

# On Issue 5 the VGA DAC (ADV7125) latches colour on a copy of the video
# clock delayed by this much, to meet the DAC's hold time.
VGA_DAC_DELAY_NS = 3.0

# Largest accepted difference between a requested and a generated core or
# shell clock rate.
MAX_ERROR = 0.001

# The HDMI pixel clock is never below the rate that makes one HDMI frame
# last exactly one core frame, and at most this much above it. The HDMI
# frame waits for the core frame for the difference.
MAX_HDMI_ERROR = 0.0001

# On the Spartan-6 the HDMI or DVI pixel clock runs this far behind the serialiser
# clock, so the encoder-to-serialiser path has hold margin.
HDMI_PIXEL_DELAY_NS = 0.5

# Keyboard views a core can ask for in core.ini [input] views.
INPUT_VIEWS = ("matrix", "event", "pad")

# The HUD: 32 x 24 cells of 8 x 8 pixels.
HUD_W, HUD_H = 256, 192

# shell.cfg: magic, format version, then records of type, length and data,
# ending with type 0.
SHELL_CFG_MAGIC = b"SPSH"
SHELL_CFG_VERSION = 1
CFG_CORE_NAME = 1      # the core's name, tile codes
CFG_CORE_VERSION = 2   # the core's version, tile codes
CFG_GAMES = 3          # the HUD has the game list; no data
CFG_FILES = 4          # the HUD has the file picker; the extension, as in a FAT short name
CFG_RATES = 5          # the core has two timings; their rates in Hz, a byte each
CFG_SAVE = 6           # the size of the core's memory that is saved, 2 bytes, low byte first
SAVE_BYTES_MAX = 32768

# core.cfg: the information keys the Next firmware's core screen shows, from
# [core] keys of the same names. The lines of [core] firmware follow them.
CORE_CFG_KEYS = ("maker", "year", "copyright", "licence", "author")

# The Next firmware's loading lines, and which of their fields is the SRAM
# page of 16 KB. Pages above 15 do not keep their contents while the FPGA
# loads the core, because of a floating address line on the original board
# (hardware.h in the firmware).
FIRMWARE_PAGE_FIELD = dict(resource=1, userfile=2, config=0)
FIRMWARE_PAGE_MAX = 15

# Game files (.ncr): the header, one card sector, then the ROM data and a CRC.
#   0  "SPNC"
#   4  format version
#   5  name length N
#   6  load records L
#   7  DIP switch records D
#   8  the name, N tile codes
#      L load records of 12 bytes: ioctl_index, 3 bytes 0, address and
#      length (32 bits each, low byte first)
#      D DIP switch records: a length byte, then that many bytes
#      bytes 0 up to 512
# 512  the ROM data: each load record's bytes, in record order
#      the CRC-32 of every byte before it, high byte first. It is the CRC
#      that takes the high bit of each byte first (polynomial 0x04C11DB7,
#      from all ones, not inverted), so the CRC of the whole file is 0.
# DIP switch records: the first byte is the kind.
#   0  the defaults: the byte count, then the DIP switch bytes
#   1  a switch: its first bit, its bit count (1 to 8), its choice count,
#      its name's length, the name in tile codes, then for each choice its
#      value, its text's length and the text in tile codes
# The shell sends the DIP switch bytes through the download port with
# ioctl_index 254, from address 0.
DIP_DEFAULTS = 0
DIP_SWITCH = 1
DIP_BYTES_MAX = 8
NCR_MAGIC = b"SPNC"
NCR_VERSION = 1
NCR_HEADER = 512

# A line rate that a VGA monitor takes as it is, in Hz. A core below it gets the
# scan doubler.
VGA_LINE_HZ = 30e3

# HDMI audio sample rate, and the N that HDMI recommends for it
# (128 * fs / 1000).
HDMI_AUDIO_HZ = 48000
HDMI_AUDIO_N_REF = 128 * HDMI_AUDIO_HZ // 1000
HDMI_AUDIO_CTS_MAX = 2 ** 20 - 1

# How the picture reaches VGA and the HDMI pins, [video] timing:
#   adapted  VGA through the scan doubler when the core's lines are too slow for
#            a monitor, HDMI in a CEA-861 mode
#   direct   both with the core's own timing, DVI coding on the HDMI pins
#   stored   VGA with the core's own timing, HDMI in a CEA-861 mode from whole
#            frames in the SRAM
VIDEO_TIMINGS = ("adapted", "direct", "stored")

# The frame store (timing = stored): its HDMI mode, two buffers of 160 K words,
# and the granule of its place in the SRAM. The display takes at most this many
# words in a line, and shell_sram_share gives the store four accesses for
# each one of the core.
STORE_MODE = "640x480p"
STORE_PIXEL_HZ = 25_200_000
STORE_BYTES = 2 * 160 * 1024 * 2
STORE_ALIGN = 64 * 1024
STORE_LINE_WORDS = 341
STORE_FRAME_WORDS = 480 * 322
SRAM_BYTES_MAX = 4 * 1024 * 1024

# A DVI receiver locks to clocks from this rate up (DVI 1.0 section 3.3.1), and
# HDMI has the same limit (HDMI 1.4 section 6.4).
TMDS_MIN_HZ = 25_000_000

# HDMI line buffer: the lines it holds unless [video] buffer_lines says otherwise,
# the most it can hold, and the line widths it can have, in pixels. A core gets
# the smallest width that holds its visible line. A buffer with another number of
# lines has lines of exactly the visible width, in banks of 2048 pixels.
HDMI_BUFFER_LINES = 4
HDMI_BUFFER_LINES_MAX = 64
HDMI_BUFFER_WIDTHS = (512, 1024)

# SRAM port times, in ns, from the clock edge that changes the pins. The
# limits in each board's shell_sram constraint file and the chip's own times
# fit into them:
#   read    a new address to the edge that takes the data
#   enable  output enable to the edge that takes the data, for a read after
#           a write, which turns output enable on one clock late
#   write   the write enable pulse. The address is steady for one more clock
#           before it and one after it.
SRAM_NS = dict(read=30, enable=20, write=20)

# CEA-861 modes: (active, front porch, sync, back porch) for H and V, and
# the 4:3 video identification code. Both have negative syncs.
HDMI_MODES = {
    "640x480p": dict(h=(640, 16, 96, 48), v=(480, 10, 2, 33), vic=1),
    "480p": dict(h=(720, 16, 62, 60), v=(480, 9, 6, 30), vic=2),
    "576p": dict(h=(720, 12, 64, 68), v=(576, 5, 5, 39), vic=17),
}

# A core frame rate at or above this is 60 Hz-class (480p), below it
# 50 Hz-class (576p).
HDMI_60HZ_CLASS_HZ = 55.0

# A build with two core timings ([video2]) has one HDMI line counter for both.
# At this pixel it skips ahead, by what the line of each timing is short of the
# counter's range, so that the end of a line has the same numbers for both. The
# skip comes after HSync and the data island (shell_hdmi_island), and before the
# last pixels of the line, which are the video preamble and guard band.
HDMI_SKIP_PIXEL = 803
HDMI_LINE_END = 10

# Clock limits from the parts' data sheets, DS162 (Spartan-6, -2) and DS181
# (Artix-7, -1 and -2). bufg is the BUFG limit, which holds for every clock
# in a clock module: each one goes through a BUFG. On the Spartan-6 it is also
# the limit of a PLL_BASE input. dcm is the DCM_CLKGEN input and output limit.
BOARDS = {
    # Spartan-6 -2: PLL_BASE; HDMI through DCM_CLKGEN and a second PLL_BASE
    "issue2": dict(family="spartan6", prim="PLL_BASE",
                   vco=(400e6, 1000e6), pfd=(19e6, 375e6),
                   mult=(1, 64), div=(1, 52), odiv=(1, 128), bufg=375e6, dcm=333e6,
                   vga_dac=False, sram=SRAM_NS),
    # Artix-7 -1: PLLE2_BASE; HDMI through MMCME2_BASE
    "issue4": dict(family="artix7", prim="PLLE2_BASE",
                   vco=(800e6, 1600e6), pfd=(19e6, 450e6),
                   mult=(2, 64), div=(1, 56), odiv=(1, 128), bufg=464e6, vga_dac=False, sram=SRAM_NS,
                   mmcm_vco=(600e6, 1200e6)),
    # Artix-7 -2: PLLE2_BASE; HDMI through MMCME2_BASE
    "issue5": dict(family="artix7", prim="PLLE2_BASE",
                   vco=(800e6, 1866e6), pfd=(19e6, 450e6),
                   mult=(2, 64), div=(1, 56), odiv=(1, 128), bufg=628e6, vga_dac=True, sram=SRAM_NS,
                   mmcm_vco=(600e6, 1440e6)),
}

PLL_OUTPUTS = 6

HEADER = """\
-- SPDX-License-Identifier: MPL-2.0
--
-- Written by tools/shelltool.py from {src}. Do not edit: run
-- "shelltool.py prepare" again instead.
"""


class ToolError(Exception):
    pass


def ini_number(path, ini, section, key, kind=float):
    if key not in ini[section]:
        raise ToolError(f"{path}: [{section}] has no {key}")
    value = ini[section][key]
    try:
        n = kind(value)
    except ValueError:
        raise ToolError(f"{path}: [{section}] {key}: '{value}' is not a number")
    if n <= 0:
        raise ToolError(f"{path}: [{section}] {key} must be above 0")
    return n


def ini_choice(path, ini, section, key, default, choices=("yes", "no")):
    value = ini[section].get(key, default).strip().lower() if section in ini else default
    if value not in choices:
        raise ToolError(f"{path}: [{section}] {key} must be {' or '.join(choices)}")
    return value


def ini_files(path, ini, section, key, core_dir, what):
    files = ini[section].get(key, "").split() if section in ini else []
    for f in files:
        if not (core_dir / f).is_file():
            raise ToolError(f"{path}: {what} {f} not found")
    return files


def read_core(core_dir, overlays):
    path = core_dir / "core.ini"
    paths = [path] + [core_dir / o for o in overlays]
    for p in paths:
        if not p.is_file():
            raise ToolError(f"{p}: not found")
    ini = configparser.ConfigParser(interpolation=None)
    ini.optionxform = str
    ini.read(paths)
    for section in ("core", "clocks", "video", "audio", "input", "sources"):
        if section not in ini:
            raise ToolError(f"{path}: no [{section}] section")
    clocks = []
    for name in ini["clocks"]:
        mhz = ini_number(path, ini, "clocks", name)
        clocks.append((name, round(mhz * 1e6)))
    if not clocks:
        raise ToolError(f"{path}: [clocks] lists no clocks")
    video = dict(pixel_rate=ini_number(path, ini, "video", "pixel_rate") * 1e6)
    video["timing"] = ini_choice(path, ini, "video", "timing", "adapted", VIDEO_TIMINGS)
    video["direct"] = video["timing"] == "direct"
    video["stored"] = video["timing"] == "stored"
    video["index"] = ini_choice(path, ini, "video", "index", "no") == "yes"
    if video["timing"] == "adapted":
        for key in ("h_total", "v_total", "h_visible", "v_visible"):
            video[key] = ini_number(path, ini, "video", key, int)
        if video["h_visible"] > video["h_total"] or video["v_visible"] > video["v_total"]:
            raise ToolError(f"{path}: [video] visible size is larger than the total")
        modes = ("auto", "480p", "576p")
        video["hdmi_mode"] = ini_choice(path, ini, "video", "hdmi_mode", "auto", modes)
        for key, default, low, high in (
                ("buffer_lines", HDMI_BUFFER_LINES, HDMI_BUFFER_LINES, HDMI_BUFFER_LINES_MAX),
                ("colour_bits", 8, 3, 8)):
            video[key] = default
            if key in ini["video"]:
                video[key] = ini_number(path, ini, "video", key, int)
            if not low <= video[key] <= high:
                raise ToolError(f"{path}: [video] {key} must be {low} to {high}")
    video["v2"] = None
    if "video2" in ini:
        if video["timing"] != "adapted":
            raise ToolError(f"{path}: [video2] and [video] timing = {video['timing']}: only "
                            f"adapted fits a second timing to HDMI. The other kinds take "
                            f"any timing of the core as it is")
        v2 = dict(h_total=video["h_total"], v_total=ini_number(path, ini, "video2", "v_total", int))
        if "h_total" in ini["video2"]:
            v2["h_total"] = ini_number(path, ini, "video2", "h_total", int)
        v2["hdmi_mode"] = ini_choice(path, ini, "video2", "hdmi_mode", "auto", modes)
        if video["h_visible"] > v2["h_total"] or video["v_visible"] > v2["v_total"]:
            raise ToolError(f"{path}: [video2] the visible size in [video] is larger than "
                            f"the total")
        slow = [video["pixel_rate"] / t["h_total"] < VGA_LINE_HZ for t in (video, v2)]
        if slow[0] != slow[1]:
            raise ToolError(f"{path}: [video2] one timing needs the VGA scan doubler and the "
                            f"other does not: both must have lines below, or both above, "
                            f"{VGA_LINE_HZ / 1e3:g} kHz")
        for t in (video, v2):
            hz = video["pixel_rate"] / (t["h_total"] * t["v_total"])
            if not 1 <= round(hz) <= 255:
                raise ToolError(f"{path}: [video2] a frame rate of {hz:.6f} Hz does not fit "
                                f"shell.cfg, which takes 1 to 255 Hz")
        video["v2"] = v2
    for key in ("vga", "hdmi"):
        video[key] = ini_choice(path, ini, "video", key, "yes") == "yes"
    if not video["vga"] and not video["hdmi"]:
        raise ToolError(f"{path}: [video] vga and hdmi are both no: a core needs one")
    if video["direct"] and video["hdmi"] and video["pixel_rate"] < TMDS_MIN_HZ:
        raise ToolError(f"{path}: [video] timing = direct with pixel_rate = "
                        f"{video['pixel_rate'] / 1e6:g}: DVI needs {TMDS_MIN_HZ / 1e6:g} MHz "
                        f"or more. Set hdmi = no, or timing = adapted")
    audio = dict(rate=ini_number(path, ini, "audio", "sample_rate", int))
    audio["converter"] = ini_choice(path, ini, "audio", "converter", "no") == "yes"
    audio["hdmi"] = ini_choice(path, ini, "audio", "hdmi", "no") == "yes" and video["hdmi"]
    if video["stored"]:
        read_store(path, ini, video)
    if video["direct"] and audio["hdmi"]:
        raise ToolError(f"{path}: [video] timing = direct and [audio] hdmi = yes: direct "
                        f"sends DVI, which has no audio. Set [audio] hdmi = no, or "
                        f"timing = adapted")
    # Only HDMI audio needs samples at a rate: the shell then takes the
    # core's samples once every this many clk(0) clocks
    period = clocks[0][1] / audio["rate"]
    if audio["hdmi"]:
        if not audio["converter"] and audio["rate"] != HDMI_AUDIO_HZ:
            raise ToolError(f"{path}: [audio] without the converter, the core gives "
                            f"{HDMI_AUDIO_HZ} Hz samples: set sample_rate = "
                            f"{HDMI_AUDIO_HZ} or converter = yes")
        if abs(period - round(period)) > 1e-9:
            raise ToolError(f"{path}: [audio] sample_rate must divide the first "
                            f"clock by a whole number")
    audio["period"] = max(1, round(period))
    files = ini_files(path, ini, "sources", "files", core_dir, "source file")
    if not files:
        raise ToolError(f"{path}: [sources] lists no files")
    views = ini["input"].get("views", "").split()
    for v in views:
        if v not in INPUT_VIEWS:
            raise ToolError(f"{path}: [input] views: '{v}' is not one of "
                            + ", ".join(INPUT_VIEWS))
    inputs = dict(views=set(views),
                  nmi=ini_choice(path, ini, "input", "nmi", "shell", ("core", "shell")),
                  mouse=ini_choice(path, ini, "input", "mouse", "no") == "yes",
                  symbols=ini_choice(path, ini, "input", "symbols", "no") == "yes")
    if inputs["symbols"] and ("event" not in views or "matrix" in views):
        raise ToolError(f"{path}: [input] symbols = yes is for the event view, and "
                        f"cannot be used with the matrix view")
    parts = read_parts(path, ini, core_dir, clocks)
    core = {}
    for key in ("name", "version", "dir"):
        value = ini["core"].get(key, "").strip()
        if not value:
            raise ToolError(f"{path}: [core] has no {key}")
        core[key] = value
    if not (len(core["dir"]) <= 8 and all(c.isascii() and (c.isalnum() or c in "_-")
                                          for c in core["dir"])):
        raise ToolError(f"{path}: [core] dir must be 1 to 8 letters, digits, _ or -: "
                        f"the SD card folder /machines/<dir>/ is found by its short name")
    for key in ("name", "version"):
        core[key + "_tiles"] = tile_codes(f"{path}: [core] {key}", core[key])
    for key in CORE_CFG_KEYS:
        core[key] = ini["core"].get(key, "").strip()
        if "\n" in core[key]:
            raise ToolError(f"{path}: [core] {key} must be one line")
    core["games"] = ini_choice(path, ini, "core", "games", "no") == "yes"
    if core["games"] and parts["sd"]:
        raise ToolError(f"{path}: [core] games = yes and [sd] core = yes: the game list "
                        f"needs the SD card for the microcontroller, so a core can "
                        f"have one of the two")
    core["files"] = None
    if "files" in ini["core"]:
        value = ini["core"]["files"].strip()
        if not (1 <= len(value) <= 3 and value.isascii() and value.isalnum()):
            raise ToolError(f"{path}: [core] files must be one file name extension, 1 to 3 "
                            f"letters or digits with no dot")
        if core["games"]:
            raise ToolError(f"{path}: [core] files = {value} and games = yes: the "
                            f"microcontroller's RAM holds the file picker or the game list, "
                            f"so a core can have one of the two")
        if parts["sd"]:
            raise ToolError(f"{path}: [core] files = {value} and [sd] core = yes: the file "
                            f"picker needs the SD card for the microcontroller, so a core "
                            f"can have one of the two")
        core["files"] = value.upper()
    core["game"] = ini["core"].get("game", "").strip()
    if core["game"]:
        if not re.fullmatch(r"[A-Za-z0-9_~-]{1,8}\.[A-Za-z0-9_~-]{1,3}", core["game"]):
            raise ToolError(f"{path}: [core] game must be one short file name, 1 to 8 letters, "
                            f"digits, _, ~ or -, a dot and 1 to 3 more: the microcontroller "
                            f"finds the file by its short name")
        if not (core["games"] or core["files"]):
            raise ToolError(f"{path}: [core] game = {core['game']} needs games = yes or files: "
                            f"a core with no game list and no file picker loads no file")
    core["save"] = 0
    if "save" in ini["core"]:
        core["save"] = ini_number(path, ini, "core", "save", int)
        if core["save"] > SAVE_BYTES_MAX:
            raise ToolError(f"{path}: [core] save must be 1 to {SAVE_BYTES_MAX} bytes")
        if not (core["games"] or core["files"]):
            raise ToolError(f"{path}: [core] save = {core['save']} needs games = yes or files: "
                            f"the file that is saved has the name of the game's file")
    core["card"] = None
    if ini["core"].get("card", "").strip():
        core["card"] = core_dir / ini["core"]["card"].strip()
        if not core["card"].is_file():
            raise ToolError(f"{path}: [core] card: {core['card']} not found")
    core["firmware"] = [line for line in ini["core"].get("firmware", "").splitlines() if line]
    for line in core["firmware"]:
        key, _, value = line.partition("=")
        fields = value.split(",")
        i = FIRMWARE_PAGE_FIELD.get(key.strip())
        if i is not None and i < len(fields) and fields[i].strip().isdigit() \
                and int(fields[i]) > FIRMWARE_PAGE_MAX:
            raise ToolError(f"{path}: [core] firmware '{line}': the SRAM page must be 0 to "
                            f"{FIRMWARE_PAGE_MAX}, the ones above do not keep their "
                            f"contents while the core loads")
    if video["timing"] == "adapted" and (video["h_visible"] < HUD_W or video["v_visible"] < HUD_H):
        raise ToolError(f"{path}: [video] the visible picture is smaller than the "
                        f"{HUD_W} x {HUD_H} HUD")
    return clocks, video, audio, inputs, files, core, parts


def read_store(path, ini, video):
    """What timing = stored needs: HDMI, the colour numbers, the SRAM port, and
    the place of the frames in the SRAM, video["store"], a word address."""
    where = f"{path}: [video] timing = stored"
    if not video["hdmi"]:
        raise ToolError(f"{where} is a way to HDMI: with hdmi = no, set timing = direct")
    if not video["index"]:
        raise ToolError(f"{where} needs index = yes, and pix_index on core_top")
    if "sram" not in ini:
        raise ToolError(f"{where} keeps frames in the SRAM: it needs an [sram] section")
    text = ini["video"].get("frames", "").strip()
    try:
        at = int(text, 0)
    except ValueError:
        raise ToolError(f"{where} needs frames, the first byte address of "
                        f"{STORE_BYTES // 1024} KB of SRAM, for example 0x160000")
    if at < 0 or at % STORE_ALIGN or at + STORE_BYTES > SRAM_BYTES_MAX:
        raise ToolError(f"{path}: [video] frames = {text}: the address must be a multiple of "
                        f"0x{STORE_ALIGN:x}, with {STORE_BYTES // 1024} KB after it")
    video["store"] = at // 2


def read_parts(path, ini, core_dir, clocks):
    """The optional parts and build settings: the SRAM port's clock, the SD
    card, memory files, constraint files, and the build scripts' settings."""
    parts = dict(sram=None, sd=ini_choice(path, ini, "sd", "core", "no") == "yes")
    if "sram" in ini:
        name = ini["sram"].get("clock", "").strip()
        names = [n for n, _ in clocks]
        if name not in names:
            raise ToolError(f"{path}: [sram] clock must be one of the [clocks]: "
                            + ", ".join(names))
        parts["sram"] = names.index(name)
    parts["data"] = ini_files(path, ini, "sources", "data", core_dir, "memory file")
    names = [pathlib.PurePath(f).name for f in parts["data"]]
    for n in names:
        if names.count(n) > 1:
            raise ToolError(f"{path}: [sources] data has two files called {n}: the "
                            f"HDL finds a memory file by its name alone")
    parts["order"] = ini_choice(path, ini, "sources", "order", "auto", ("auto", "listed"))
    parts["constraints"] = {}
    if "constraints" in ini:
        for board in ini["constraints"]:
            if board not in BOARDS:
                raise ToolError(f"{path}: [constraints] {board} is not one of "
                                + ", ".join(BOARDS))
            parts["constraints"][board] = ini_files(path, ini, "constraints", board, core_dir,
                                                    "constraint file")
    parts["effort"] = ini_choice(path, ini, "build", "effort", "normal", ("normal", "high"))
    parts["goal"] = ini_choice(path, ini, "build", "goal", "speed", ("speed", "area"))
    parts["cost_table"] = None
    if "build" in ini and "cost_table" in ini["build"]:
        parts["cost_table"] = ini_number(path, ini, "build", "cost_table", int)
        if parts["cost_table"] > 100:
            raise ToolError(f"{path}: [build] cost_table must be 1 to 100")
    return parts


def tile_codes(where, text):
    """Text as HUD tile codes: the ZX Spectrum character set, in which
    0x5E is an up arrow, 0x60 the pound sign and 0x7F the copyright sign."""
    codes = []
    for c in text:
        if c == "\u00a3":
            codes.append(0x60)
        elif c == "\u00a9":
            codes.append(0x7F)
        elif 32 <= ord(c) <= 126 and c not in "^`":
            codes.append(ord(c))
        else:
            raise ToolError(f"{where}: '{c}' is not in the HUD's character set")
    if len(codes) > 255:
        raise ToolError(f"{where} is too long")
    return bytes(codes)


def leading_comment(path, mark, start=""):
    """The comment block at the top of a file, from the line that begins with
    start, with no comment marks."""
    lines = []
    for line in path.read_text().splitlines():
        if not line.startswith(mark):
            break
        lines.append(line[len(mark):].removeprefix(" ").rstrip())
    first = next(i for i, line in enumerate(lines) if line and line.startswith(start))
    return "\n".join(lines[first:]).strip()


def notices(core):
    """The notices that go with a bitstream: the shell's licence, and the text
    that the licences of the third-party parts ask for."""
    own = f"{core['name']}\n"
    if core["licence"]:
        own += f"The core's own licence: {core['licence']}\n"
    parts = [
        ("StalePixels FPGA Framework",
         "The shell in this bitstream is under the Mozilla Public License 2.0,\n"
         "https://mozilla.org/MPL/2.0/. Its source:\n"
         "https://github.com/StalePixels/next-fpga-framework"),
        ("HDMI serialiser",
         leading_comment(HDMI_OUT / "hdmi_out_xilinx_s6.vhd", "--", "Copyright")),
        ("SERV", (SERV / "LICENSE").read_text().strip()),
        ("Issue 2 pin assignments",
         leading_comment(ROOT / "shell" / "boards" / "issue2" / "shell_issue2.ucf", "#",
                         "ZX Spectrum Next Issue 2")),
        ("HUD font", "The ZX Spectrum ROM character set is copyright Amstrad, and is used with\n"
                     "Amstrad's permission."),
    ]
    return own + "".join(f"\n{'-' * 72}\n{title}\n\n{text}\n" for title, text in parts)


def shell_cfg(core, vp):
    data = bytearray(SHELL_CFG_MAGIC) + bytes([SHELL_CFG_VERSION])
    for kind, tiles in ((CFG_CORE_NAME, core["name_tiles"]),
                        (CFG_CORE_VERSION, core["version_tiles"])):
        data += bytes([kind, len(tiles)]) + tiles
    if core["games"]:
        data += bytes([CFG_GAMES, 0])
    if core["files"]:
        data += bytes([CFG_FILES, 3]) + core["files"].ljust(3).encode("ascii")
    if vp.get("second"):
        data += bytes([CFG_RATES, 2, round(vp["frame_hz"]), round(vp["second"]["frame_hz"])])
    if core["save"]:
        data += bytes([CFG_SAVE, 2]) + struct.pack("<H", core["save"])
    data += bytes([0])
    return bytes(data)


def core_cfg(core):
    lines = [f"name={core['name']}"]
    lines += [f"{key}={core[key]}" for key in CORE_CFG_KEYS if core[key]]
    lines += [f"game={core['game']}"] if core["game"] else []
    lines += core["firmware"]
    return "".join(line + "\n" for line in lines)


def ncr_crc(data):
    """The CRC of a game file. zlib's CRC-32 takes the low bit of each byte
    first and inverts the result, so the bits go in and come out turned."""
    turned = bytes(int(f"{b:08b}"[::-1], 2) for b in range(256))
    return int(f"{zlib.crc32(data.translate(turned)) ^ 0xFFFFFFFF:032b}"[::-1], 2)


def ncr_build(name_tiles, loads, dips=()):
    """A game file: name_tiles, loads as (ioctl_index, address, data),
    dips as byte strings."""
    if len(name_tiles) > 255 or len(loads) > 255 or len(dips) > 255:
        raise ToolError("ncr: too many name characters, load records or DIP records")
    head = bytearray(NCR_MAGIC) + bytes([NCR_VERSION, len(name_tiles), len(loads), len(dips)])
    head += name_tiles
    for index, address, data in loads:
        if not 0 <= index <= 255 or not 0 <= address < 2 ** 27:
            raise ToolError(f"ncr: load record index {index} or address {address:#x} "
                            f"is out of range")
        head += struct.pack("<B3xII", index, address, len(data))
    for d in dips:
        if len(d) > 255:
            raise ToolError("ncr: a DIP switch record is longer than 255 bytes")
        head += bytes([len(d)]) + d
    if len(head) > NCR_HEADER:
        raise ToolError(f"ncr: the header is {len(head)} bytes, over {NCR_HEADER}")
    data = bytes(head).ljust(NCR_HEADER, b"\0") + b"".join(d for _, _, d in loads)
    return data + struct.pack(">I", ncr_crc(data))


def dip_records(where, default, switches):
    """DIP switch records from the default bytes and switches as
    (name, first_bit, bit_count, [(value, text), ...])."""
    if not 1 <= len(default) <= DIP_BYTES_MAX:
        raise ToolError(f"{where}: the DIP switch default is 1 to {DIP_BYTES_MAX} bytes")
    recs = [bytes([DIP_DEFAULTS, len(default)]) + bytes(default)]
    for name, first, count, choices in switches:
        if not 1 <= count <= 8 or first + count > 8 * len(default):
            raise ToolError(f"{where}: DIP switch {name}: bits {first} to "
                            f"{first + count - 1} are outside the default bytes")
        if not choices or len(choices) > 255:
            raise ToolError(f"{where}: DIP switch {name} has no choices, or too many")
        tiles = tile_codes(f"{where}: DIP switch name", name)
        rec = bytearray([DIP_SWITCH, first, count, len(choices), len(tiles)]) + tiles
        for value, text in choices:
            if not 0 <= value < 2 ** count:
                raise ToolError(f"{where}: DIP switch {name}: value {value} does not "
                                f"fit {count} bits")
            t = tile_codes(f"{where}: DIP switch choice", text)
            rec += bytes([value, len(t)]) + t
        if len(rec) > 255:
            raise ToolError(f"{where}: DIP switch {name} is longer than 255 bytes")
        recs.append(bytes(rec))
    return recs


def bit_range(where, text):
    parts = [int(b) for b in text.split(",")]
    if len(parts) == 1:
        parts *= 2
    if len(parts) != 2 or parts[1] < parts[0]:
        raise ToolError(f"{where}: bits '{text}' is not one bit or first,last")
    return parts[0], parts[1] - parts[0] + 1


def dips_from_mra(path):
    try:
        root = ElementTree.parse(path).getroot()
    except (OSError, ElementTree.ParseError) as e:
        raise ToolError(f"{path}: {e}")
    sw = root.find("switches")
    if sw is None:
        raise ToolError(f"{path}: no <switches> entry")
    default = [int(b, 16) for b in sw.get("default", "").split(",") if b.strip()]
    switches = []
    for dip in sw.findall("dip"):
        name = dip.get("name", "")
        first, count = bit_range(f"{path}: dip {name}", dip.get("bits", ""))
        ids = [t.strip() for t in dip.get("ids", "").split(",")]
        values = dip.get("values")
        vals = [int(v, 0) for v in values.split(",")] if values else list(range(len(ids)))
        if len(vals) != len(ids):
            raise ToolError(f"{path}: dip {name}: ids and values differ in number")
        switches.append((name, first, count, list(zip(vals, ids))))
    return dip_records(str(path), default, switches)


def dips_from_ini(path, section):
    if "mra" in section:
        return dips_from_mra(path.parent / section["mra"].strip())
    try:
        default = [int(b, 16) for b in section.get("default", "").split(",") if b.strip()]
    except ValueError:
        raise ToolError(f"{path}: [dips] default must be hex bytes")
    switches = []
    for line in section.get("switches", "").strip().splitlines():
        parts = [p.strip() for p in line.split(";")]
        if len(parts) not in (3, 4):
            raise ToolError(f"{path}: [dips] '{line}' is not <name>; <bits>; <choices>, "
                            f"with or without ; <values>")
        first, count = bit_range(f"{path}: [dips] {parts[0]}", parts[1])
        texts = [t.strip() for t in parts[2].split(",")]
        values = list(range(len(texts)))
        if len(parts) == 4:
            try:
                values = [int(v, 0) for v in parts[3].split(",")]
            except ValueError:
                raise ToolError(f"{path}: [dips] {parts[0]}: the values must be numbers")
        if len(values) != len(texts):
            raise ToolError(f"{path}: [dips] {parts[0]}: choices and values differ in number")
        switches.append((parts[0], first, count, list(zip(values, texts))))
    return dip_records(str(path), default, switches)


def join_loads(loads):
    """One load in place of loads that follow on from each other: the same
    ioctl_index, each from the address where the one before it ends."""
    joined = []
    for index, address, data in loads:
        if joined:
            i, a, d = joined[-1]
            if i == index and a + len(d) == address:
                joined[-1] = (i, a, d + data)
                continue
        joined.append((index, address, data))
    return joined


def ncr_from_ini(path):
    if not path.is_file():
        raise ToolError(f"{path}: not found")
    ini = configparser.ConfigParser()
    ini.optionxform = str
    ini.read(path)
    for section in ("game", "load"):
        if section not in ini:
            raise ToolError(f"{path}: no [{section}] section")
    name = ini["game"].get("name", "").strip()
    if not name:
        raise ToolError(f"{path}: [game] has no name")
    loads = []
    for line in ini["load"].get("blocks", "").strip().splitlines():
        parts = line.split()
        if len(parts) != 3:
            raise ToolError(f"{path}: [load] '{line}' is not <index> <address> <file>")
        try:
            index, address = int(parts[0], 0), int(parts[1], 0)
        except ValueError:
            raise ToolError(f"{path}: [load] '{line}': index and address must be numbers")
        f = path.parent / parts[2]
        if not f.is_file():
            raise ToolError(f"{path}: [load] {parts[2]} not found")
        loads.append((index, address, f.read_bytes()))
    if not loads:
        raise ToolError(f"{path}: [load] lists no blocks")
    dips = dips_from_ini(path, ini["dips"]) if "dips" in ini else []
    return ncr_build(tile_codes(f"{path}: [game] name", name), join_loads(loads), dips)


def solve_audio_ncts(pix_hz):
    """HDMI audio clock regeneration values for a pixel clock: the
    recommended N for 48 kHz and the whole CTS nearest f_pix * N / (128 * fs).
    Audio samples go out at f_pix * N / (128 * CTS), the rate the display
    rebuilds from them."""
    n = HDMI_AUDIO_N_REF
    cts = round(pix_hz * n / (128 * HDMI_AUDIO_HZ))
    if not 1 <= cts <= HDMI_AUDIO_CTS_MAX:
        raise ToolError(f"HDMI audio CTS {cts} is out of range")
    return dict(n=n, cts=cts, fs=pix_hz * n / (128 * cts))


def plan_direct(video, ce_period):
    """The core's own timing: the shell needs its pixel rate and nothing else."""
    if abs(ce_period - round(ce_period)) > 1e-9 or round(ce_period) < 1:
        raise ToolError("[video] pixel_rate must divide the first clock by a whole "
                        "number: ce_pix pulses once every that many clocks")
    return dict(timing="direct", direct=True, stored=False, vga=video["vga"], hdmi=video["hdmi"], ce_period=round(ce_period),
                target_hz=video["pixel_rate"], vic=0)


def plan_stored(video, ce_period):
    """HDMI from whole frames: the mode is the same for every core timing."""
    if abs(ce_period - round(ce_period)) > 1e-9 or round(ce_period) < 2:
        raise ToolError("[video] pixel_rate must divide the first clock by a whole "
                        "number of 2 or more: ce_pix pulses once every that many clocks")
    mode = HDMI_MODES[STORE_MODE]
    return dict(timing="stored", direct=False, stored=True, vga=video["vga"], hdmi=True,
                ce_period=round(ce_period), target_hz=STORE_PIXEL_HZ, mode=STORE_MODE,
                h=mode["h"], v=mode["v"], vic=mode["vic"], h_total=sum(mode["h"]),
                v_total=sum(mode["v"]), store=video["store"])


def plan_video(video, clk0_hz):
    """HDMI mode, scaling and frame lock for the core's video timing."""
    ce_period = clk0_hz / video["pixel_rate"]
    if video["direct"]:
        return plan_direct(video, ce_period)
    if video["stored"]:
        return plan_stored(video, ce_period)
    if abs(ce_period - round(ce_period)) > 1e-9 or round(ce_period) < 2:
        raise ToolError("[video] pixel_rate must divide the first clock by a whole "
                        "number of 2 or more: ce_pix pulses once every that many "
                        "clocks")
    plan = plan_timing(video, round(ce_period))
    if video["v2"]:
        plan["second"] = plan_timing(dict(video, **video["v2"]), round(ce_period), plan)
    return plan


def plan_timing(video, ce_period, clock=None):
    """The HDMI mode, scaling and frame lock for one timing of the core. The
    second timing of a build uses the HDMI pixel clock of the first: its line is
    the whole number of pixels that fits, and `extra` lines have one more, so
    that the HDMI frame is less than a pixel shorter than the core's."""
    frame_hz = video["pixel_rate"] / (video["h_total"] * video["v_total"])
    mode = video["hdmi_mode"]
    if mode == "auto":
        mode = "480p" if frame_hz >= HDMI_60HZ_CLASS_HZ else "576p"
    h, v = HDMI_MODES[mode]["h"], HDMI_MODES[mode]["v"]
    h_total, v_total = sum(h), sum(v)
    extra = 0
    if clock and video["hdmi"]:
        frame = clock["target_hz"] / frame_hz
        h_total = int(frame + 1e-6) // v_total
        extra = int(frame + 1e-6) - h_total * v_total
        if h_total < HDMI_SKIP_PIXEL + 1 + HDMI_LINE_END:
            raise ToolError(f"[video2] at {frame_hz:.6f} Hz a line of HDMI {mode} is {h_total} "
                            f"pixels of the first timing's clock. It needs "
                            f"{HDMI_SKIP_PIXEL + 1 + HDMI_LINE_END}, for the picture, HSync, the "
                            f"data island and the video preamble")
    width, lines = video["h_visible"], video["v_visible"]
    plan = dict(timing="adapted", direct=False, stored=False, mode=mode, h=h, v=v, h_total=h_total, v_total=v_total,
                vic=HDMI_MODES[mode]["vic"], vga=video["vga"], hdmi=video["hdmi"],
                ce_period=ce_period, frame_hz=frame_hz, extra=extra,
                target_hz=h_total * v_total * frame_hz, width=width, lines=lines)
    if not video["hdmi"]:
        # no HDMI in this build: nothing uses these
        plan.update(buffer_lines=HDMI_BUFFER_LINES, colour_bits=8, x_bits=9, x_step=1, x_wrap=1, x_skip=0, scale=1, offset=0,
                    wait_line=v_total - 2, frame_line=0)
        return plan
    if width > HDMI_BUFFER_WIDTHS[-1]:
        raise ToolError(f"visible width {width} is over the HDMI line buffer's "
                        f"{HDMI_BUFFER_WIDTHS[-1]} pixels")
    buffer = min(w for w in HDMI_BUFFER_WIDTHS if width <= w)
    if lines > v[0]:
        raise ToolError(f"{lines} visible lines do not fit {mode}")
    scale = v[0] // lines
    offset = (v[0] - scale * lines) // 2

    # Times in HDMI lines from the core's frame flag, which is the start of
    # the core's first visible line, or comes `lead` lines before it.
    # The HDMI frame waits at the end of line WAIT_LINE for the flag, then
    # sends `delta` more lines of back porch before its first active line.
    # Core line k is complete at (k + 1) core lines; HDMI shows it from line
    # delta + offset + scale * k, at least half an HDMI line later.
    # Core line k + buffer_lines reuses the buffer line of core line k; HDMI
    # must have finished showing line k by then. A picture that starts well
    # down the HDMI frame would be shown too late for that, so its flag comes
    # `lead` lines early, at the start of a horizontal blanking.
    # The extra pixels are in the first `extra` lines from the first active one, so
    # those start later than lines of equal length would: late(n, delta) is that,
    # in lines, for the nth line after the flag.
    core_line = v_total / video["v_total"]
    late = lambda n, delta: (min(max(n - delta, 0), extra) - n * extra / v_total) / h_total
    blank = 1 - width / video["h_total"]
    for lead in range(video["v_total"] - lines):
        first = (lead + blank) * core_line if lead else 0.0
        need = max(first + (k + 1) * core_line - offset - scale * k for k in range(lines))
        delta = max(1, math.ceil(need + 0.5))
        if extra and any(first + (k + 1) * core_line + 0.5 >
                         delta + offset + scale * k + late(delta + offset + scale * k, delta)
                         for k in range(lines)):
            delta += 1
        if delta <= v[3] - 1 and all(
                first + (k + video["buffer_lines"]) * core_line >=
                delta + offset + scale * k + scale + 0.5 +
                late(delta + offset + scale * k + scale, delta) for k in range(lines)):
            break
    else:
        raise ToolError(f"{mode}: the {video['buffer_lines']}-line HDMI buffer cannot hold "
                        f"this video timing: HDMI would show a core line before it is "
                        f"complete, or after it is overwritten. See [video] buffer_lines and "
                        f"hdmi_mode")
    # HDMI pixel x shows source pixel x * width / 720. Below 720 that is
    # x_step / x_wrap; above, one more whole pixel a step (x_skip).
    skip = 1 if width > h[0] else 0
    step = math.gcd(width, h[0])
    plan.update(buffer_lines=video["buffer_lines"], colour_bits=video["colour_bits"],
                x_bits=buffer.bit_length() - 1, x_step=(width - skip * h[0]) // step,
                x_wrap=h[0] // step, x_skip=skip, scale=scale, offset=offset,
                wait_line=v_total - 1 - delta,
                frame_line=video["v_total"] - lead if lead else 0)
    return plan


def rate_pairs(vp):
    """The numbers of shell_hdmi's timing generator that depend on the timing, as
    pairs, and the ranges of its counters. Both timings share the counters: the
    last active line and the last line of the frame have the same numbers for
    both, and so has the end of a line. The line counter jumps over the
    numbers that a timing does not have when it leaves the wait line, and the
    pixel counter at HDMI_SKIP_PIXEL."""
    sets = [vp, vp.get("second") or vp]
    active = max(s["v"][0] for s in sets)
    total = active + max(sum(s["v"][1:]) for s in sets)
    h_total = max(s["h_total"] + (s["extra"] > 0) for s in sets)
    pairs = dict(H_SYNC_START=[], H_SYNC_END=[], H_SKIP=[], V_FIRST=[], V_SYNC_START=[], V_SYNC_END=[],
                 WAIT_LINE=[], NEXT_LINE=[], FRAME_LINE=[], V_PICTURE=[], V_SCALE=[])
    for s in sets:
        h, v = s["h"], s["v"]
        up = active - v[0]
        pairs["H_SYNC_START"].append(h[0] + h[1])
        pairs["H_SYNC_END"].append(h[0] + h[1] + h[2])
        pairs["H_SKIP"].append(h_total - s["h_total"])
        pairs["V_FIRST"].append(up)
        pairs["V_SYNC_START"].append(up + v[0] + v[1])
        pairs["V_SYNC_END"].append(up + v[0] + v[1] + v[2])
        pairs["WAIT_LINE"].append(up + s["wait_line"])
        pairs["NEXT_LINE"].append(total - (sum(v) - 1 - s["wait_line"]))
        pairs["FRAME_LINE"].append(s["frame_line"])
        pairs["V_PICTURE"].append(up + s["offset"])
        pairs["V_SCALE"].append(s["scale"])
    # the second timing's lines in the order they come: the long ones are below
    # the line number `long`
    second = sets[1]
    order = list(range(pairs["V_FIRST"][1], pairs["WAIT_LINE"][1] + 1))
    order += list(range(pairs["NEXT_LINE"][1], total))
    return dict(active=active, total=total, h_total=h_total, pairs=pairs,
                long=order[second["extra"]] if second["extra"] else 0)


def plan_sram(board, hz):
    """Clocks for a read and a write of the SRAM port at a clock rate."""
    ns = board["sram"]
    clocks = lambda t: math.ceil(t * 1e-9 * hz * (1 - MAX_ERROR))
    return dict(read=max(clocks(ns["read"]), 1 + clocks(ns["enable"])),
                write=2 + clocks(ns["write"]))


def check_store(name, hz, sram):
    """The display must get its words when the core and the coder want the SRAM
    all the time: four reads for each write of the core. Returns a line for the
    report, with what is there for reads and writes in equal parts."""
    got = 4 / ((4 * sram["read"] + sram["write"]) / hz)
    need = STORE_LINE_WORDS * STORE_PIXEL_HZ / sum(HDMI_MODES[STORE_MODE]["h"])
    if got < need:
        raise ToolError(f"{name}: [video] timing = stored: the SRAM port at {hz / 1e6:g} MHz can give "
                        f"the display {got / 1e6:.1f} million words a second, and it needs "
                        f"{need / 1e6:.1f}. Give [sram] a faster clock")
    both = 4 / ((2 * sram["read"] + 3 * sram["write"]) / hz)
    return (f"  store      {both / 1e6:.1f} million accesses a second beside a core that always "
            f"writes, {2 * STORE_FRAME_WORDS * 60 / 480 * 525 / 1e6:.1f} for the largest pictures")


def solve_pll(board, requests):
    """requests: list of (hz, delay_ns). Returns (mult, div, outputs) where
    outputs[i] = (odiv, actual_hz, phase_deg) for requests[i]."""
    best = None
    for div in range(board["div"][0], board["div"][1] + 1):
        pfd = INPUT_HZ / div
        if not board["pfd"][0] <= pfd <= board["pfd"][1]:
            continue
        for mult in range(board["mult"][0], board["mult"][1] + 1):
            vco = pfd * mult
            if not board["vco"][0] <= vco <= board["vco"][1]:
                continue
            outs, worst = [], 0.0
            for hz, delay_ns in requests:
                odiv = min(max(round(vco / hz), board["odiv"][0]), board["odiv"][1])
                actual = vco / odiv
                worst = max(worst, abs(actual - hz) / hz)
                phase = 0.0
                if delay_ns:
                    step = 45.0 / odiv
                    phase = round(delay_ns * 1e-9 * actual * 360.0 / step) * step
                outs.append((odiv, actual, phase))
            key = (worst, -vco)
            if best is None or key < best[0]:
                best = (key, mult, div, outs)
    if best is None or best[0][0] > MAX_ERROR:
        raise ToolError("no PLL setting makes these clocks within "
                        f"{MAX_ERROR:.1%}: "
                        + ", ".join(f"{hz / 1e6:g} MHz" for hz, _ in requests))
    return best[1], best[2], best[3]


def solve_hdmi_spartan6(board, vco, target):
    """Main PLL output VCO/feed_div -> DCM_CLKGEN M/D -> pixel clock, then a
    PLL_BASE makes the pixel clock and five times it (and that at 180 deg)."""
    best = None
    for feed_div in range(1, 129):
        f1 = vco / feed_div
        if not 1e6 <= f1 <= min(board["bufg"], board["dcm"]):
            continue
        for d in range(1, 257):
            m = math.ceil(target * d / f1 - 1e-9)
            if not 2 <= m <= 256:
                continue
            f = f1 * m / d
            if f > board["dcm"]:
                continue
            err = (f - target) / target
            if best is None or err < best[0]:
                best = (err, feed_div, m, d, f)
    if best is None:
        raise ToolError("no DCM_CLKGEN setting makes the HDMI pixel clock")
    err, feed_div, m, d, f = best
    # second PLL: CLKIN = pixel clock, VCO = pixel * mult, pixel = VCO / mult,
    # serialiser = VCO / (mult / 5)
    mult = max(x for x in range(5, 65, 5) if f * x <= 1000e6)
    if f * mult < 400e6 or not 19e6 <= f <= board["bufg"]:
        raise ToolError(f"HDMI pixel clock {f / 1e6:g} MHz is out of the PLL's range")
    # The pixel clock runs HDMI_PIXEL_DELAY_NS behind the serialiser clock,
    # in the PLL's phase steps of 1/8 VCO period, for hold margin on the
    # path from the TMDS encoders to the serialiser.
    step = 45.0 / mult
    phase = round(HDMI_PIXEL_DELAY_NS * 1e-9 * f * 360.0 / step) * step
    return dict(err=err, feed_div=feed_div, dcm_m=m, dcm_d=d, pix=f,
                pll_mult=mult, pll_vco=f * mult, tmds_div=mult // 5,
                pix_phase=phase)


def solve_hdmi_artix7(board, vco, target):
    """Main PLL output VCO/feed_div -> MMCME2_BASE: CLKOUT0 is five times the
    pixel clock (integer divide), CLKOUT1 is the pixel clock."""
    best = None
    lo, hi = board["mmcm_vco"]
    for feed_div in range(1, 129):
        f1 = vco / feed_div
        if not 10e6 <= f1 <= min(board["bufg"], 800e6):
            continue
        for d in range(1, 107):
            pfd = f1 / d
            if not 10e6 <= pfd <= 450e6:
                continue
            for tmds_div in range(1, 26):
                m8 = math.ceil(target * 5 * tmds_div / pfd * 8 - 1e-6)
                if not 16 <= m8 <= 512:
                    continue
                vco2 = pfd * m8 / 8
                if not lo <= vco2 <= hi:
                    continue
                f = vco2 / (5 * tmds_div)
                err = (f - target) / target
                if best is None or err < best[0]:
                    best = (err, feed_div, d, m8 / 8, tmds_div, f, vco2)
    if best is None:
        raise ToolError("no MMCM setting makes the HDMI pixel clock")
    err, feed_div, d, mult, tmds_div, f, vco2 = best
    return dict(err=err, feed_div=feed_div, mmcm_d=d, mmcm_mult=mult,
                tmds_div=tmds_div, pix=f, mmcm_vco=vco2)


def check_bufg(name, board, clocks):
    for label, hz in clocks:
        if hz > board["bufg"]:
            raise ToolError(f"{name}: the {label} clock is {hz / 1e6:g} MHz, over the "
                            f"{board['bufg'] / 1e6:g} MHz limit of a clock buffer on this board")


def plan_board(name, board, clocks, vplan):
    """Map core and shell clocks onto PLL outputs, sharing equal ones, and
    choose the HDMI clock chain fed from one more output, when the core has
    HDMI. The core's own timing needs no chain: its pixel clock and the
    serialiser's are outputs of this PLL too, in step with the core's clocks."""
    wanted = [(f"core {n}", hz, 0.0) for n, hz in clocks]
    wanted.append(("shell", SHELL_CLOCK_HZ, 0.0))
    if board["vga_dac"] and vplan["vga"]:
        wanted.append(("vga dac", clocks[0][1], VGA_DAC_DELAY_NS))
    feed = vplan["hdmi"] and not vplan["direct"]
    if vplan["direct"] and vplan["hdmi"]:
        pix = round(vplan["target_hz"])
        wanted.append(("dvi pixel", pix, 0.0))
        if board["family"] == "spartan6":
            # the pixel clock can be one of the core's, so the serialiser's
            # is the one that moves: HDMI_PIXEL_DELAY_NS early
            period = 1e9 / (5 * pix)
            early = HDMI_PIXEL_DELAY_NS % period
            wanted += [("tmds", 5 * pix, period - early),
                       ("tmds 180", 5 * pix, (1.5 * period - early) % period)]
        else:
            wanted.append(("tmds", 5 * pix, 0.0))
    requests, use = [], []
    for label, hz, delay in wanted:
        key = (hz, delay)
        if key not in requests:
            requests.append(key)
        use.append((label, requests.index(key)))
    if len(requests) + feed > PLL_OUTPUTS:
        raise ToolError(f"{name}: {len(requests)} different clocks"
                        f"{' and the HDMI feed' if feed else ''}, a PLL has "
                        f"{PLL_OUTPUTS} outputs")
    mult, div, outs = solve_pll(board, requests)
    vco = INPUT_HZ / div * mult
    check_bufg(name, board, [(label, outs[i][1]) for label, i in use])
    # an adapted picture's HDMI frame follows the core's frame, which has the
    # length that the PLL's rate for the first clock gives it, not the rate
    # asked for
    target = vplan["target_hz"]
    if vplan["timing"] == "adapted":
        target *= outs[use[0][1]][1] / clocks[0][1]
    if not feed:
        # the packages still need values for a design that uses none of them
        hdmi = dict(on=False, dvi=vplan["hdmi"], pix=vplan["target_hz"], **solve_audio_ncts(vplan["target_hz"]))
        return dict(mult=mult, div=div, vco=vco, outs=outs, use=use, hdmi=hdmi)
    if board["family"] == "spartan6":
        hdmi = solve_hdmi_spartan6(board, vco, target)
    else:
        hdmi = solve_hdmi_artix7(board, vco, target)
    if hdmi["err"] > MAX_HDMI_ERROR:
        raise ToolError(f"{name}: the HDMI pixel clock is {hdmi['err']:.4%} fast, "
                        f"over the {MAX_HDMI_ERROR:.2%} limit")
    hdmi.update(solve_audio_ncts(hdmi["pix"]))
    check_bufg(name, board, [("hdmi feed", vco / hdmi["feed_div"]), ("hdmi pixel", hdmi["pix"]),
                             ("hdmi serialiser", 5 * hdmi["pix"])])
    hdmi["on"] = True
    hdmi["feed_out"] = len(outs)
    hdmi["feed_hz"] = vco / hdmi["feed_div"]
    outs = outs + [(hdmi["feed_div"], hdmi["feed_hz"], 0.0)]
    return dict(mult=mult, div=div, vco=vco, outs=outs, use=use, hdmi=hdmi)


def fmt_real(x):
    return f"{x:.3f}"


# ISE carries the 50 MHz PERIOD constraint through the clock chain and warns
# (NgdBuild:1212, NgdBuild:1440) when a DCM or PLL CLKIN_PERIOD differs from
# its own figure, which no written value matches exactly for the HDMI chain.
# The unisim components give CLKIN_PERIOD a default that XST passes on, so
# the Spartan-6 module uses these declarations, which leave it out.
S6_DCM = """
   -- DCM_CLKGEN and PLL_BASE without CLKIN_PERIOD: ISE takes the input
   -- periods from the PERIOD constraint it carries through the clock chain.
   -- These hide the unisim declarations of the same names.
   component DCM_CLKGEN
      generic (
         CLKFX_MULTIPLY : integer;
         CLKFX_DIVIDE   : integer;
         CLKFX_MD_MAX   : real
      );
      port (
         CLKFX     : out std_logic;
         CLKFX180  : out std_logic;
         CLKFXDV   : out std_logic;
         LOCKED    : out std_logic;
         PROGDONE  : out std_logic;
         STATUS    : out std_logic_vector(2 downto 1);
         CLKIN     : in  std_logic;
         FREEZEDCM : in  std_logic;
         PROGCLK   : in  std_logic;
         PROGDATA  : in  std_logic;
         PROGEN    : in  std_logic;
         RST       : in  std_logic
      );
   end component;

"""
S6_PLL = """\
   component PLL_BASE
      generic (
         BANDWIDTH          : string;
         CLK_FEEDBACK       : string;
         COMPENSATION       : string;
         DIVCLK_DIVIDE      : integer;
         CLKFBOUT_MULT      : integer;
         CLKFBOUT_PHASE     : real;
         REF_JITTER         : real;
         CLKOUT0_DIVIDE     : integer;
         CLKOUT0_PHASE      : real;
         CLKOUT0_DUTY_CYCLE : real;
         CLKOUT1_DIVIDE     : integer;
         CLKOUT1_PHASE      : real;
         CLKOUT1_DUTY_CYCLE : real;
         CLKOUT2_DIVIDE     : integer;
         CLKOUT2_PHASE      : real;
         CLKOUT2_DUTY_CYCLE : real;
         CLKOUT3_DIVIDE     : integer;
         CLKOUT3_PHASE      : real;
         CLKOUT3_DUTY_CYCLE : real;
         CLKOUT4_DIVIDE     : integer;
         CLKOUT4_PHASE      : real;
         CLKOUT4_DUTY_CYCLE : real;
         CLKOUT5_DIVIDE     : integer;
         CLKOUT5_PHASE      : real;
         CLKOUT5_DUTY_CYCLE : real
      );
      port (
         CLKFBOUT : out std_logic;
         CLKOUT0  : out std_logic;
         CLKOUT1  : out std_logic;
         CLKOUT2  : out std_logic;
         CLKOUT3  : out std_logic;
         CLKOUT4  : out std_logic;
         CLKOUT5  : out std_logic;
         LOCKED   : out std_logic;
         CLKFBIN  : in  std_logic;
         CLKIN    : in  std_logic;
         RST      : in  std_logic
      );
   end component;

"""
S6_BOX_DCM = """\
   attribute box_type of DCM_CLKGEN : component is "PRIMITIVE";
"""
S6_BOX = """\
   attribute box_type : string;
   attribute box_type of PLL_BASE   : component is "PRIMITIVE";
"""
S6_COMPONENTS = S6_DCM + S6_PLL + S6_BOX + S6_BOX_DCM
S6_PLL_COMPONENT = """
   -- PLL_BASE without CLKIN_PERIOD: ISE takes the input period from the
   -- PERIOD constraint. This hides the unisim declaration of the same name.
""" + S6_PLL + S6_BOX


def ecc_bits(bits):
    """BCH parity of an HDMI packet header or subpacket, bits in send order."""
    e = 0
    for b in bits:
        x = (e & 1) ^ b
        e >>= 1
        if x:
            e ^= 0x83
    return e


def infoframe(t, ver, pb):
    """Header and subpacket bytes of an InfoFrame: PB0 is the checksum that
    makes the header and payload bytes sum to zero."""
    hdr = [t, ver, len(pb)]
    data = [(-(sum(hdr) + sum(pb))) % 256] + pb
    data += [0] * (28 - len(data))
    return hdr, [data[7 * i:7 * i + 7] for i in range(4)]


def packet_pixels(hdr, subs):
    """The 32 pixels of a packet, each (header bit, channel 1 bits, channel 2
    bits): header bit k on channel 0 bit 2, subpacket i bits 2k and 2k + 1 on
    bit i of channels 1 and 2, every part followed by its parity."""
    hbits = [hdr[k // 8] >> (k % 8) & 1 for k in range(24)]
    hbits += [ecc_bits(hbits) >> k & 1 for k in range(8)]
    sbits = []
    for sub in subs:
        b = [sub[k // 8] >> (k % 8) & 1 for k in range(56)]
        sbits.append(b + [ecc_bits(b) >> k & 1 for k in range(8)])
    return [(hbits[k],
             sum(sbits[i][2 * k] << i for i in range(4)),
             sum(sbits[i][2 * k + 1] << i for i in range(4))) for k in range(32)]


def silence_packet(number):
    """Audio sample packet `number` of the 48 that make one IEC 60958 block
    of 192 frames, each with four frames of zero samples. Channel status is
    the one that shell_hdmi_island sends: copyright not asserted (bit 2),
    channel number 1 or 2 (bits 20, 21), 48 kHz (bit 25), 16-bit word (bit
    33). A zero sample with channel status 1 has parity 1."""
    subs = []
    for frame in range(4 * number, 4 * number + 4):
        left = frame in (2, 20, 25, 33)
        right = frame in (2, 21, 25, 33)
        subs.append([0] * 6 + [0x0C * left + 0xC0 * right])
    return [0x02, 0x0F, 0x10 if number == 0 else 0], subs


def vhdl_packets(vic, vic2, hdmi):
    n, cts = hdmi["n"], hdmi["cts"]
    acr_sub = [0, cts >> 16, cts >> 8 & 255, cts & 255, n >> 16, n >> 8 & 255, n & 255]
    avi, avi2 = (infoframe(0x82, 2, [0x00, 0x18, 0x08, code] + [0] * 9) for code in (vic, vic2))
    aif = infoframe(0x84, 1, [0x01] + [0] * 9)
    packets = [("null packet", ([0, 0, 0], [[0] * 7] * 4)),
               (f"audio clock regeneration: N {n}, CTS {cts}", ([1, 0, 0], [acr_sub] * 4)),
               (f"AVI InfoFrame, version 2: RGB, 4:3 picture, full-range RGB, VIC {vic}", avi),
               ("audio InfoFrame, version 1: two channels, the rest from the stream", aif)]
    lines = ["""
-- The constant HDMI packets for this board, ready to send: each is 32
-- pixels of channel 0 bit 2 (the header bit) and channels 1 and 2 bits 3..0
-- (subpacket bits), parity included. Entry 32 * p + k is pixel k of packet
-- p: bit 8 the header bit, bits 7..4 channel 2, bits 3..0 channel 1.

library ieee;
use ieee.std_logic_1164.all;

package shell_packets_pkg is
   constant PACKET_NULL : natural := 0;
   constant PACKET_ACR  : natural := 1;
   constant PACKET_AVI  : natural := 2;
   constant PACKET_AIF  : natural := 3;
   type packet_rom_t is array (0 to 127) of std_logic_vector(8 downto 0);
   constant PACKET_ROM : packet_rom_t := ("""]
    for p, (title, (hdr, subs)) in enumerate(packets):
        lines.append(f"      -- {p}: {title}")
        lines.append("      --    header " + " ".join(f"{b:02x}" for b in hdr) +
                     ", subpackets " + " | ".join(" ".join(f"{b:02x}" for b in s) for s in subs))
        pix = packet_pixels(hdr, subs)
        for row in range(4):
            words = [f'"{h}{c2:04b}{c1:04b}"' for h, c1, c2 in pix[8 * row:8 * row + 8]]
            last = p == 3 and row == 3
            lines.append("      " + ", ".join(words) + ("" if last else ","))
    lines.append(f"""   );

   -- The AVI InfoFrame of the core's second timing, VIC {vic2}. In a build with one
   -- timing it is the same packet as the one above.
   type avi_rom_t is array (0 to 31) of std_logic_vector(8 downto 0);
   constant PACKET_AVI_2 : avi_rom_t := (""")
    pix = packet_pixels(*avi2)
    for row in range(4):
        words = [f'"{h}{c2:04b}{c1:04b}"' for h, c1, c2 in pix[8 * row:8 * row + 8]]
        lines.append("      " + ", ".join(words) + ("" if row == 3 else ","))
    lines.append("""   );

   -- The audio sample packets of silence, coded the same way, for a build
   -- without HDMI audio (shell_hdmi_video_out). A block of 192 frames is 48
   -- packets of four. Those with set channel status bits have entries of
   -- their own, and packets 6 and 8 are the same.
   constant SILENCE_PLAIN : natural := 0;
   constant SILENCE_0     : natural := 1;
   constant SILENCE_5     : natural := 2;
   constant SILENCE_6_8   : natural := 3;
   constant SILENCE_ROM : packet_rom_t := (""")
    assert silence_packet(6) == silence_packet(8)
    assert all(silence_packet(n) == silence_packet(1)
               for n in range(48) if n not in (0, 5, 6, 8))
    for p, number in enumerate((1, 0, 5, 6)):
        pix = packet_pixels(*silence_packet(number))
        for row in range(4):
            words = [f'"{h}{c2:04b}{c1:04b}"' for h, c1, c2 in pix[8 * row:8 * row + 8]]
            lines.append("      " + ", ".join(words) + ("" if p == 3 and row == 3 else ","))
    lines.append("""   );
end package;
""")
    return "\n".join(lines)


def vhdl_clocks(name, board, plan, ncore, src):
    prim = board["prim"]
    s6 = board["family"] == "spartan6"
    outs, use, hdmi = plan["outs"], plan["use"], plan["hdmi"]
    out_of = dict(use)
    lines = [HEADER.format(src=src)]
    lines.append(f"""\
-- Clock module for {name}: a {prim} from the 50 MHz board clock for the
{'-- core and shell clocks, and an HDMI clock chain fed from one of its outputs.' if hdmi["on"] else '-- core, shell and DVI clocks.' if hdmi["dvi"] else '-- core and shell clocks. No HDMI in this build.'}
--""")
    for label, idx in use:
        odiv, actual, phase = outs[idx]
        extra = f", phase {phase:g} deg" if phase else ""
        lines.append(f"--   {label:<10} CLKOUT{idx}  {actual / 1e6:.6f} MHz{extra}")
    if hdmi["on"]:
        lines.append(f"--   hdmi feed  CLKOUT{hdmi['feed_out']}  {hdmi['feed_hz'] / 1e6:.6f} MHz")
        lines.append(f"--   hdmi pixel {hdmi['pix'] / 1e6:.6f} MHz, serialiser {5 * hdmi['pix'] / 1e6:.6f} MHz")
    shell_hz = round(outs[out_of["shell"]][1])
    lines.append(f"""
library ieee;
use ieee.std_logic_1164.all;

package shell_clocks_pkg is
   constant SHELL_CLOCK_HZ : positive := {shell_hz};
   -- HDMI audio clock regeneration: audio samples go out at
   -- f_hdmi * N / (128 * CTS) = {hdmi['fs']:.4f} Hz
   constant HDMI_AUDIO_N   : positive := {hdmi['n']};
   constant HDMI_AUDIO_CTS : positive := {hdmi['cts']};
end package;

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

entity shell_clocks is
   port (
      clk50_i       : in  std_logic;
      clk_core_o    : out std_logic_vector({ncore - 1} downto 0);
      clk_shell_o   : out std_logic;""")
    if board["vga_dac"]:
        lines.append("      clk_vga_dac_o : out std_logic;")
    lines.append("""\
      clk_hdmi_o    : out std_logic;   -- HDMI pixel clock
      clk_tmds_o    : out std_logic;   -- five times clk_hdmi_o""")
    if s6:
        lines.append("      clk_tmds_n_o  : out std_logic;   -- clk_tmds_o at 180 deg")
    lines.append(f"""\
      locked_o      : out std_logic    -- core and shell clocks locked
   );
end entity;

architecture rtl of shell_clocks is

   signal clk50       : std_logic;
   signal clkfb       : std_logic;
   signal clkout      : std_logic_vector({PLL_OUTPUTS - 1} downto 0);
   signal clkbuf      : std_logic_vector({PLL_OUTPUTS - 1} downto 0);
   signal locked      : std_logic;""")
    if hdmi["on"]:
        lines.append("   signal hdmi_reset  : std_logic;")
    if s6:
        lines.append(S6_COMPONENTS if hdmi["on"] else S6_PLL_COMPONENT)
    if not hdmi["on"]:
        pass
    elif s6:
        lines.append("""\
   signal dcm_locked  : std_logic;
   signal dcm_status  : std_logic_vector(2 downto 1);
   signal dcm_clkfx   : std_logic;
   signal pll2_reset  : std_logic;
   signal pll2_fb     : std_logic;
   signal pll2_locked : std_logic;
   signal pll2_out    : std_logic_vector(5 downto 0);""")
    else:
        lines.append("""\
   signal mmcm_fb     : std_logic;
   signal mmcm_locked : std_logic;
   signal mmcm_out    : std_logic_vector(1 downto 0);
   signal mmcm_unused : std_logic_vector(10 downto 0);""")
    lines.append("""
begin

   clk50_buf : BUFG port map (I => clk50_i, O => clk50);
""")
    generics = []
    if prim == "PLL_BASE":
        generics += ['BANDWIDTH => "OPTIMIZED"', 'CLK_FEEDBACK => "CLKFBOUT"',
                     'COMPENSATION => "INTERNAL"',
                     f"DIVCLK_DIVIDE => {plan['div']}", f"CLKFBOUT_MULT => {plan['mult']}",
                     "CLKFBOUT_PHASE => 0.000", "REF_JITTER => 0.010"]
    else:
        generics += ['BANDWIDTH => "OPTIMIZED"',
                     f"DIVCLK_DIVIDE => {plan['div']}", f"CLKFBOUT_MULT => {plan['mult']}",
                     "CLKFBOUT_PHASE => 0.000", "CLKIN1_PERIOD => 20.000",
                     "REF_JITTER1 => 0.010", 'STARTUP_WAIT => "FALSE"']
    for i in range(PLL_OUTPUTS):
        odiv, phase = (outs[i][0], outs[i][2]) if i < len(outs) else (1, 0.0)
        generics += [f"CLKOUT{i}_DIVIDE => {odiv}",
                     f"CLKOUT{i}_PHASE => {fmt_real(phase)}",
                     f"CLKOUT{i}_DUTY_CYCLE => 0.500"]
    ports = [f"CLKOUT{i} => clkout({i})" for i in range(PLL_OUTPUTS)]
    ports += ["CLKFBOUT => clkfb", "CLKFBIN => clkfb", "LOCKED => locked",
              "RST => '0'"]
    if prim == "PLL_BASE":
        ports += ["CLKIN => clk50"]
    else:
        ports += ["CLKIN1 => clk50", "PWRDWN => '0'"]
    lines.append(f"   pll : {prim}\n   generic map (\n      "
                 + ",\n      ".join(generics) + "\n   )\n   port map (\n      "
                 + ",\n      ".join(ports) + "\n   );\n")
    for i in range(len(outs)):
        lines.append(f"   clkout{i}_buf : BUFG port map (I => clkout({i}), O => clkbuf({i}));")
    lines.append("")
    for n in range(ncore):
        lines.append(f"   clk_core_o({n}) <= clkbuf({use[n][1]});")
    lines.append(f"   clk_shell_o <= clkbuf({out_of['shell']});")
    if board["vga_dac"]:
        dac = f"clkbuf({out_of['vga dac']})" if "vga dac" in out_of else "'0'"
        lines.append(f"   clk_vga_dac_o <= {dac};")
    lines.append("   locked_o <= locked;")
    if not hdmi["on"] and hdmi["dvi"]:
        lines.append(f"""
   clk_hdmi_o <= clkbuf({out_of['dvi pixel']});
   clk_tmds_o <= clkbuf({out_of['tmds']});""")
        if s6:
            lines.append(f"   clk_tmds_n_o <= clkbuf({out_of['tmds 180']});")
        lines.append("\nend architecture;\n")
        return "\n".join(lines)
    if not hdmi["on"]:
        lines.append("""
   -- no HDMI in this build
   clk_hdmi_o <= '0';
   clk_tmds_o <= '0';""")
        if s6:
            lines.append("   clk_tmds_n_o <= '0';")
        lines.append("\nend architecture;\n")
        return "\n".join(lines)
    lines.append("""
   -- HDMI chain: held in reset until the main PLL locks
   hdmi_reset <= not locked;
""")
    feed = f"clkbuf({hdmi['feed_out']})"
    if s6:
        md_max = math.ceil(hdmi["dcm_m"] / hdmi["dcm_d"] * 1e6) / 1e6
        lines.append(f"""\
   dcm : DCM_CLKGEN
   generic map (
      CLKFX_MULTIPLY => {hdmi['dcm_m']},
      CLKFX_DIVIDE   => {hdmi['dcm_d']},
      CLKFX_MD_MAX   => {md_max:.6f}
   )
   port map (
      CLKIN     => {feed},
      RST       => hdmi_reset,
      CLKFX     => dcm_clkfx,
      CLKFX180  => open,
      CLKFXDV   => open,
      LOCKED    => dcm_locked,
      STATUS    => dcm_status,
      FREEZEDCM => '0',
      PROGCLK   => '0',
      PROGEN    => '0',
      PROGDATA  => '0',
      PROGDONE  => open
   );

   pll2_reset <= not dcm_locked;

   pll2 : PLL_BASE
   generic map (
      BANDWIDTH => "OPTIMIZED",
      CLK_FEEDBACK => "CLKFBOUT",
      COMPENSATION => "DCM2PLL",
      DIVCLK_DIVIDE => 1,
      CLKFBOUT_MULT => {hdmi['pll_mult']},
      CLKFBOUT_PHASE => 0.000,
      REF_JITTER => 0.100,
      CLKOUT0_DIVIDE => {hdmi['pll_mult']},
      CLKOUT0_PHASE => {hdmi['pix_phase']:.6f},
      CLKOUT0_DUTY_CYCLE => 0.500,
      CLKOUT1_DIVIDE => {hdmi['tmds_div']},
      CLKOUT1_PHASE => 0.000,
      CLKOUT1_DUTY_CYCLE => 0.500,
      CLKOUT2_DIVIDE => {hdmi['tmds_div']},
      CLKOUT2_PHASE => 180.000,
      CLKOUT2_DUTY_CYCLE => 0.500,
      CLKOUT3_DIVIDE => 1,
      CLKOUT3_PHASE => 0.000,
      CLKOUT3_DUTY_CYCLE => 0.500,
      CLKOUT4_DIVIDE => 1,
      CLKOUT4_PHASE => 0.000,
      CLKOUT4_DUTY_CYCLE => 0.500,
      CLKOUT5_DIVIDE => 1,
      CLKOUT5_PHASE => 0.000,
      CLKOUT5_DUTY_CYCLE => 0.500
   )
   port map (
      CLKOUT0 => pll2_out(0),
      CLKOUT1 => pll2_out(1),
      CLKOUT2 => pll2_out(2),
      CLKOUT3 => pll2_out(3),
      CLKOUT4 => pll2_out(4),
      CLKOUT5 => pll2_out(5),
      CLKFBOUT => pll2_fb,
      CLKFBIN => pll2_fb,
      LOCKED => pll2_locked,
      RST => pll2_reset,
      CLKIN => dcm_clkfx
   );

   hdmi_buf   : BUFG port map (I => pll2_out(0), O => clk_hdmi_o);
   tmds_buf   : BUFG port map (I => pll2_out(1), O => clk_tmds_o);
   tmds_n_buf : BUFG port map (I => pll2_out(2), O => clk_tmds_n_o);
""")
    else:
        lines.append(f"""\
   mmcm : MMCME2_BASE
   generic map (
      BANDWIDTH => "OPTIMIZED",
      DIVCLK_DIVIDE => {hdmi['mmcm_d']},
      CLKFBOUT_MULT_F => {fmt_real(hdmi['mmcm_mult'])},
      CLKFBOUT_PHASE => 0.000,
      CLKIN1_PERIOD => {fmt_real(1e9 / hdmi['feed_hz'])},
      REF_JITTER1 => 0.010,
      STARTUP_WAIT => FALSE,
      CLKOUT0_DIVIDE_F => {fmt_real(hdmi['tmds_div'])},
      CLKOUT0_PHASE => 0.000,
      CLKOUT0_DUTY_CYCLE => 0.500,
      CLKOUT1_DIVIDE => {5 * hdmi['tmds_div']},
      CLKOUT1_PHASE => 0.000,
      CLKOUT1_DUTY_CYCLE => 0.500
   )
   port map (
      CLKOUT0 => mmcm_out(0),
      CLKOUT0B => mmcm_unused(0),
      CLKOUT1 => mmcm_out(1),
      CLKOUT1B => mmcm_unused(1),
      CLKOUT2 => mmcm_unused(2),
      CLKOUT2B => mmcm_unused(3),
      CLKOUT3 => mmcm_unused(4),
      CLKOUT3B => mmcm_unused(5),
      CLKOUT4 => mmcm_unused(6),
      CLKOUT5 => mmcm_unused(7),
      CLKOUT6 => mmcm_unused(8),
      CLKFBOUT => mmcm_fb,
      CLKFBOUTB => mmcm_unused(9),
      CLKFBIN => mmcm_fb,
      LOCKED => mmcm_locked,
      CLKIN1 => {feed},
      PWRDWN => '0',
      RST => hdmi_reset
   );

   mmcm_unused(10) <= mmcm_locked;

   tmds_buf : BUFG port map (I => mmcm_out(0), O => clk_tmds_o);
   hdmi_buf : BUFG port map (I => mmcm_out(1), O => clk_hdmi_o);
""")
    lines.append("end architecture;\n")
    return "\n".join(lines)


def vhdl_pkg(clocks, audio, src):
    names = "\n".join(f"--   clk({i}) {n}: {hz / 1e6:g} MHz requested"
                      for i, (n, hz) in enumerate(clocks))
    rates = ", ".join(f"{i} => {hz}" for i, (n, hz) in enumerate(clocks))
    if len(clocks) == 1:
        rates = f"others => {clocks[0][1]}"
    return f"""{HEADER.format(src=src)}
library ieee;
use ieee.std_logic_1164.all;

-- Build values for the core.
{names}
package core_build_pkg is
   constant CORE_CLOCKS : positive := {len(clocks)};
   type core_clock_hz_t is array (0 to CORE_CLOCKS - 1) of positive;
   -- the requested rate of each clk bit, in Hz
   constant CORE_CLOCK_HZ : core_clock_hz_t := ({rates});
   -- the rate at which the core gives AUDIO_L and AUDIO_R samples, in Hz
   constant AUDIO_SAMPLE_RATE : positive := {audio['rate']};
end package;
"""


def vhdl_input_pkg(settings, src):
    flag = lambda b: "true" if b else "false"
    v = settings["views"]
    return f"""{HEADER.format(src=src)}
package shell_input_pkg is
   -- keyboard views the core uses; a view that is off is not built
   constant VIEW_MATRIX : boolean := {flag("matrix" in v)};
   constant VIEW_EVENT  : boolean := {flag("event" in v)};
   constant VIEW_PAD    : boolean := {flag("pad" in v)};
   -- NMI pressed and released alone: true, the core sees nmi_press; false,
   -- the shell keeps it
   constant NMI_TO_CORE : boolean := {flag(settings["nmi"] == "core")};
   -- the matrix keyboard gives a US PC layout what its keys have printed on them
   constant KEY_SYMBOLS : boolean := {flag(settings["symbols"])};
   -- the second PS/2 port goes to the core, for a mouse
   constant MOUSE_TO_CORE : boolean := {flag(settings["mouse"])};
end package;
"""


def vhdl_audio_pkg(audio, src):
    conv = "true" if audio["converter"] else "false"
    hdmi = "true" if audio["hdmi"] else "false"
    return f"""{HEADER.format(src=src)}
package shell_audio_pkg is
   -- true: HDMI carries the core's audio. false: HDMI carries silence, and
   -- nothing uses the two values below.
   -- The analogue outputs carry audio either way.
   constant HDMI_AUDIO        : boolean  := {hdmi};
   -- true: the shell's sample rate converter takes the core's samples at
   -- AUDIO_SAMPLE_RATE. false: the core gives 48 kHz samples itself.
   constant AUDIO_CONVERTER   : boolean  := {conv};
   -- clk(0) clocks per core sample: the shell takes AUDIO_L and AUDIO_R
   -- once every this many clocks
   constant AUDIO_CORE_PERIOD : positive := {audio['period']};
end package;
"""


def vhdl_video_pkg(vp, src):
    if vp["timing"] != "adapted":
        # shell_vga and the HDMI line buffers are not in the build, but the
        # synthesis tools read their files
        vp = dict(dict(h=HDMI_MODES["480p"]["h"], v=HDMI_MODES["480p"]["v"]), **vp)
        vp.update(width=1, lines=1, buffer_lines=HDMI_BUFFER_LINES, colour_bits=8, x_bits=9, x_step=1, x_wrap=1, x_skip=0, scale=1, offset=0,
                  wait_line=1, frame_line=0, vic=vp["vic"] or 1, extra=0, h_total=sum(vp["h"]))
    if vp["stored"]:
        title = """\
-- HDMI 640 x 480 at 60 Hz, from whole frames in the SRAM. HDMI counters start
-- at the first active pixel. This build uses nothing below HDMI_V_TOTAL."""
    elif vp["direct"]:
        title = """\
-- The outputs carry the core's own timing: this build uses nothing in this
-- package."""
    else:
        title = f"""\
-- HDMI {vp['mode']} for a core frame of {vp['frame_hz']:.6f} Hz: the core's
-- {vp['width']} x {vp['lines']} visible pixels, each line shown {vp['scale']} times from
-- HDMI line {vp['offset']}. HDMI counters start at the first active pixel."""
    h, v = vp["h"], vp["v"]
    rates = rate_pairs(vp)
    second = vp.get("second")
    if second:
        title += f"""
--
-- The core's second timing: HDMI {second['mode']} for a core frame of {second['frame_hz']:.6f} Hz,
-- in lines of {second['h_total']} pixels, {second['extra']} of them one longer, each core line shown {second['scale']}
-- times from HDMI line {second['offset']}. Both timings share the counters, so the constants
-- without RATE_ give the counters' ranges and the first timing's syncs."""
    comment = dict(H_SKIP="pixels that the pixel counter leaves out at HDMI_SKIP_PIXEL",
                   V_FIRST="the first active line",
                   WAIT_LINE="the wait line, and the line after it",
                   FRAME_LINE="as HDMI_FRAME_LINE",
                   V_PICTURE="the picture's first line")
    pairs = ""
    for name, pair in rates["pairs"].items():
        if name in comment:
            pairs += f"   -- {comment[name]}\n"
        pairs += f"   constant RATE_{name:<12} : rate_t := ({pair[0]}, {pair[1]});\n"
    return f"""{HEADER.format(src=src)}
{title}

package shell_video_pkg is
   constant HDMI_H_ACTIVE     : natural := {h[0]};
   constant HDMI_H_SYNC_START : natural := {h[0] + h[1]};
   constant HDMI_H_SYNC_END   : natural := {h[0] + h[1] + h[2]};
   constant HDMI_H_TOTAL      : natural := {rates['h_total']};
   constant HDMI_V_ACTIVE     : natural := {rates['active']};
   constant HDMI_V_SYNC_START : natural := {v[0] + v[1]};
   constant HDMI_V_SYNC_END   : natural := {v[0] + v[1] + v[2]};
   constant HDMI_V_TOTAL      : natural := {rates['total']};
   -- ce_pix pulses once every VIDEO_CE_PERIOD clocks of clk(0)
   constant VIDEO_CE_PERIOD   : positive := {vp['ce_period']};
   -- the HDMI frame waits at the end of this line for the core frame
   constant HDMI_WAIT_LINE    : natural := {vp['wait_line']};
   -- the core line, counted from the first visible one, that ends that
   -- wait; 0 is the first visible line itself
   constant HDMI_FRAME_LINE   : natural := {vp['frame_line']};
   constant HDMI_SRC_WIDTH    : natural := {vp['width']};
   -- address bits for one line of the HDMI line buffer
   constant HDMI_X_BITS       : positive := {vp['x_bits']};
   -- the lines the buffer holds, address bits to number them, and the bits it
   -- keeps of each colour
   constant HDMI_BUF_LINES    : positive := {vp['buffer_lines']};
   constant HDMI_LINE_BITS    : positive := {(vp['buffer_lines'] - 1).bit_length()};
   constant HDMI_COLOUR_BITS  : positive := {vp['colour_bits']};
   -- HDMI pixel x shows source pixel x * HDMI_SRC_WIDTH / HDMI_H_ACTIVE: that
   -- ratio is HDMI_X_SKIP + HDMI_X_STEP / HDMI_X_WRAP
   constant HDMI_X_SKIP       : natural := {vp['x_skip']};
   constant HDMI_X_STEP       : positive := {vp['x_step']};
   constant HDMI_X_WRAP       : positive := {vp['x_wrap']};
   constant HDMI_SRC_LINES    : natural := {vp['lines']};
   constant HDMI_V_SCALE      : natural := {vp['scale']};
   constant HDMI_V_OFFSET     : natural := {vp['offset']};
   -- CEA-861 video identification code, sent in the AVI InfoFrame
   constant HDMI_VIC          : positive := {vp['vic']};

   -- What depends on the core's timing, for the first and the second. With one
   -- timing (CORE_RATES in shell_parts_pkg) both are the same.
   type rate_t is array (0 to 1) of natural;
   constant HDMI_SKIP_PIXEL   : natural := {HDMI_SKIP_PIXEL};
{pairs}   -- the second timing's lines below this one have one more pixel
   constant RATE_LONG_LINES   : natural := {rates['long']};
end package;
"""


def vhdl_hud_pkg(video, core, src):
    name = core["dir"].upper().ljust(8)
    bits = "".join(f"{ord(c):08b}" for c in reversed(name))
    # unless the core has one timing, the HUD finds its place itself
    place = "" if video["timing"] != "adapted" else f"""\
   -- the HUD's top left pixel in the core's visible picture
   constant HUD_X0   : natural := {(video['h_visible'] - HUD_W) // 2};
   constant HUD_Y0   : natural := {(video['v_visible'] - HUD_H) // 2};
"""
    return f"""{HEADER.format(src=src)}
library ieee;
use ieee.std_logic_1164.all;

package shell_hud_pkg is
{place}   -- the core's folder /machines/<dir>/ on the SD card, as a FAT short name
   -- padded with spaces, character 0 in bits 7..0: "{name}"
   constant CORE_DIR : std_logic_vector(63 downto 0) := "{bits}";
end package;
"""


def scan_doubler(vp, video):
    """Whether VGA has the scan doubler: a core whose lines are too slow for a
    VGA monitor."""
    return (vp["vga"] and vp["timing"] == "adapted"
            and video["pixel_rate"] / video["h_total"] < VGA_LINE_HZ)


def vhdl_parts_pkg(vp, video, core, parts, src):
    flag = lambda b: "true" if b else "false"
    return f"""{HEADER.format(src=src)}
package shell_parts_pkg is
   -- the parts in this build; one that is off is not built
   constant VGA_OUT    : boolean := {flag(vp["vga"])};
   constant HDMI_OUT   : boolean := {flag(vp["hdmi"])};
   -- VGA has the scan doubler. Without it VGA carries the core's own timing
   constant VGA_DOUBLER : boolean := {flag(scan_doubler(vp, video))};
   -- true: both outputs carry the core's own timing. false: HDMI has the line
   -- buffers and a CEA-861 mode
   constant VIDEO_DIRECT : boolean := {flag(vp["direct"])};
   -- true: VGA carries the core's own timing, and HDMI shows whole frames from
   -- the SRAM
   constant FRAME_STORE : boolean := {flag(vp["stored"])};
   -- the SRAM port, on clk(SRAM_CLOCK)
   constant SRAM_PORT  : boolean := {flag(parts["sram"] is not None)};
   constant SRAM_CLOCK : natural := {parts["sram"] or 0};
   -- the core gets the SD card when the microcontroller has read its files
   constant SD_TO_CORE : boolean := {flag(parts["sd"])};
   -- the shell keeps a memory of the core in a file on the SD card
   constant SAVE_PORT  : boolean := {flag(core["save"])};
   -- the core's timings: 2 with [video2], which the core changes between
   constant CORE_RATES : natural := {2 if video["v2"] else 1};
end package;
"""


def vhdl_store_pkg(vp, src):
    return f"""{HEADER.format(src=src)}
package shell_store_pkg is
   -- the frame store's first word in the SRAM. It has {STORE_BYTES // 2048} K words.
   -- Without timing = stored nothing uses it.
   constant STORE_BASE : natural := {vp.get("store", 0)};
end package;
"""


def vhdl_sram_pkg(name, sram, src):
    return f"""{HEADER.format(src=src)}
package shell_sram_pkg is
   -- the SRAM port's access times on {name}, in clocks of its clock
   constant SRAM_READ_CLOCKS  : positive := {sram["read"]};
   constant SRAM_WRITE_CLOCKS : positive := {sram["write"]};
end package;
"""


# The ports of core_top: name, direction, type. A core has the first list, and
# the list of each part that its core.ini asks for.
CORE_PORTS = """
clk            in  std_logic_vector(CORE_CLOCKS - 1 downto 0)
reset          in  std_logic
ce_pix         out std_logic
R              out std_logic_vector(7 downto 0)
G              out std_logic_vector(7 downto 0)
B              out std_logic_vector(7 downto 0)
HSync          out std_logic
VSync          out std_logic
HBlank         out std_logic
VBlank         out std_logic
AUDIO_L        out std_logic_vector(15 downto 0)
AUDIO_R        out std_logic_vector(15 downto 0)
AUDIO_S        out std_logic
joystick_0     in  std_logic_vector(31 downto 0)
joystick_1     in  std_logic_vector(31 downto 0)
ps2_key        in  std_logic_vector(10 downto 0)
keyb_row       out std_logic_vector(7 downto 0)
keyb_col       in  std_logic_vector(6 downto 0)
nmi_press      in  std_logic
settings       in  std_logic_vector(4 downto 0)
ioctl_download in  std_logic
ioctl_index    in  std_logic_vector(7 downto 0)
ioctl_addr     in  std_logic_vector(26 downto 0)
ioctl_dout     in  std_logic_vector(7 downto 0)
ioctl_wr       in  std_logic
ioctl_wait     out std_logic
"""
INDEX_PORTS = """
pix_index      out std_logic_vector(7 downto 0)
"""
RATE_PORTS = """
video_2        out std_logic
rate_choice    in  std_logic_vector(1 downto 0)
"""
SRAM_PORTS = """
sram_ready     in  std_logic
sram_req       out std_logic
sram_we        out std_logic
sram_addr      out std_logic_vector(20 downto 0)
sram_be        out std_logic_vector(1 downto 0)
sram_din       out std_logic_vector(15 downto 0)
sram_done      in  std_logic
sram_dout      in  std_logic_vector(15 downto 0)
"""
SD_PORTS = """
sd_grant       in  std_logic
sd_cs_n        out std_logic
sd_sclk        out std_logic
sd_mosi        out std_logic
sd_miso        in  std_logic
"""
SAVE_PORTS = """
ioctl_upload   in  std_logic
ioctl_rd       in  std_logic
ioctl_din      out std_logic_vector(7 downto 0)
ioctl_upload_req out std_logic
"""
MOUSE_PORTS = """
ps2_b_clk_i    in  std_logic
ps2_b_dat_i    in  std_logic
ps2_b_clk_low  out std_logic
ps2_b_dat_low  out std_logic
"""


# What shell_core gives on the ports of a part that is off. The shell does not
# use the SRAM and SD card ones then. The mouse's are 0, which pulls no pin:
# without the mouse port the shell gives 1 on the inputs. Most follow one of
# the part's inputs, so the synthesis tools have no unread input to report.
IDLE_PORTS = dict(pix_index="(others => '0')", video_2="rate_choice(0) and rate_choice(1)",
                  ioctl_din="(others => ioctl_rd)", ioctl_upload_req="ioctl_upload",
                  sram_req="sram_ready", sram_we="sram_done", sram_addr="(others => '0')",
                  sram_be='"00"', sram_din="sram_dout", sd_cs_n="'1'", sd_sclk="sd_grant",
                  sd_mosi="sd_miso", ps2_b_clk_low="not ps2_b_clk_i",
                  ps2_b_dat_low="not ps2_b_dat_i")


def vhdl_core_wrapper(video, inputs, core, parts, src):
    """shell_core: every port the shell has for a core. It passes on the ones
    that core_top has."""
    ports, maps, rest = [], [], []
    for text, on in ((CORE_PORTS, True), (SAVE_PORTS, core["save"]), (INDEX_PORTS, video["index"]),
                     (RATE_PORTS, video["v2"] is not None), (SRAM_PORTS, parts["sram"] is not None),
                     (SD_PORTS, parts["sd"]), (MOUSE_PORTS, inputs["mouse"])):
        for line in text.split("\n")[1:-1]:
            name, mode, kind = line.split(None, 2)
            ports.append(f"      {name:<14} : {mode:<3} {kind}")
            if on:
                maps.append(f"      {name:<14} => {name}")
            elif mode == "out":
                rest.append(f"   {name:<14} <= {IDLE_PORTS[name]};")
    if rest:
        rest = ["", "   -- parts this core does not have", *rest]
    return "\n".join([HEADER.format(src=src), """\
library ieee;
use ieee.std_logic_1164.all;

use work.core_build_pkg.all;

entity shell_core is
   port (""", ";\n".join(ports), """\
   );
end entity;

architecture rtl of shell_core is
begin

   core : entity work.core_top
   port map (""", ",\n".join(maps), "   );", *rest, "", "end architecture;", ""])


def build_settings(vp, inputs, core, parts):
    """build.txt, for the board build scripts: one key and value a line."""
    on = [name for name, flag in (("vga", vp["vga"]), ("hdmi", vp["hdmi"]),
                                  ("direct", vp["direct"]), ("stored", vp["stored"]),
                                  ("sram", parts["sram"] is not None), ("sd", parts["sd"]),
                                  ("mouse", inputs["mouse"]), ("files", core["files"]),
                                  ("save", core["save"])) if flag]
    lines = [f"part {name}" for name in on]
    lines += [f"dir {core['dir']}", f"order {parts['order']}", f"effort {parts['effort']}"]
    if parts["goal"] != "speed":
        lines.append(f"goal {parts['goal']}")
    if parts["cost_table"]:
        lines.append(f"cost_table {parts['cost_table']}")
    return "".join(line + "\n" for line in lines)


def check_submodules():
    for path in (SERV / "ise", HDMI_OUT):
        if not path.is_dir():
            raise ToolError(f"{path} not found. Run: git submodule update --init --recursive")


def prepare(core_dir, overlays):
    check_submodules()
    clocks, video, audio, inputs, files, core, parts = read_core(core_dir, overlays)
    vplan = plan_video(video, clocks[0][1])
    gen = core_dir / "build" / "gen"
    gen.mkdir(parents=True, exist_ok=True)
    src = " + ".join(["core.ini"] + overlays)
    (gen / "core_build_pkg.vhd").write_text(vhdl_pkg(clocks, audio, src))
    (gen / "shell_video_pkg.vhd").write_text(vhdl_video_pkg(vplan, src))
    (gen / "shell_audio_pkg.vhd").write_text(vhdl_audio_pkg(audio, src))
    (gen / "shell_input_pkg.vhd").write_text(vhdl_input_pkg(inputs, src))
    (gen / "shell_parts_pkg.vhd").write_text(vhdl_parts_pkg(vplan, video, core, parts, src))
    (gen / "shell_core.vhd").write_text(vhdl_core_wrapper(video, inputs, core, parts, src))
    (gen / "shell_hud_pkg.vhd").write_text(vhdl_hud_pkg(video, core, src))
    (gen / "shell_store_pkg.vhd").write_text(vhdl_store_pkg(vplan, src))
    (gen / "sources.txt").write_text("".join(f + "\n" for f in files))
    (gen / "data.txt").write_text("".join(f + "\n" for f in parts["data"]))
    (gen / "build.txt").write_text(build_settings(vplan, inputs, core, parts))
    out = core_dir / "build" / "out"
    out.mkdir(parents=True, exist_ok=True)
    (out / "shell.cfg").write_bytes(shell_cfg(core, vplan))
    (out / "core.cfg").write_text(core_cfg(core))
    (out / "NOTICES.TXT").write_text(notices(core))
    if core["card"]:
        try:
            (out / "core.nxi").write_bytes(card.make(card.read_png(core["card"])))
        except card.CardError as error:
            raise ToolError(f"[core] card: {error}")
    else:
        (out / "core.nxi").unlink(missing_ok=True)
    report = [f"video: the core's own timing, pixel clock {vplan['target_hz'] / 1e6:g} MHz, "
              + ("DVI" if vplan["hdmi"] else "no DVI")
              if vplan["direct"] else
              f"video: HDMI {vplan['mode']} at 60 Hz from frames in the SRAM, bytes "
              f"0x{2 * vplan['store']:x} to 0x{2 * vplan['store'] + STORE_BYTES - 1:x}"
              if vplan["stored"] else
              f"video: core frame {vplan['frame_hz']:.6f} Hz, no HDMI"
              if not vplan["hdmi"] else
              f"video: core frame {vplan['frame_hz']:.6f} Hz, HDMI {vplan['mode']}, "
              f"{vplan['width']} x {vplan['lines']} shown {vplan['scale']}x from line "
              f"{vplan['offset']}, wait line {vplan['wait_line']}",
              f"audio: core samples at {audio['rate']} Hz, converter "
              f"{'on' if audio['converter'] else 'off'}, HDMI audio on"
              if audio["hdmi"] else "audio: analogue outputs only"]
    second = vplan.get("second")
    if second:
        report.insert(1, f"video2: core frame {second['frame_hz']:.6f} Hz, "
                      + ("no HDMI" if not vplan["hdmi"] else
                         f"HDMI {second['mode']}, {second['h_total']} pixels a line and one more on "
                         f"{second['extra']} lines, shown {second['scale']}x from line "
                         f"{second['offset']}, wait line {second['wait_line']}"))
    for name, board in BOARDS.items():
        plan = plan_board(name, board, clocks, vplan)
        hdmi = plan["hdmi"]
        report.append(f"{name}: {board['prim']}, divide {plan['div']}, multiply "
                      f"{plan['mult']}, VCO {plan['vco'] / 1e6:g} MHz")
        for label, idx in plan["use"]:
            odiv, actual, phase = plan["outs"][idx]
            extra = f", phase {phase:g} deg" if phase else ""
            report.append(f"  {label:<10} CLKOUT{idx} divide {odiv:<3} "
                          f"{actual / 1e6:.6f} MHz{extra}")
        if hdmi["on"]:
            report.append(f"  hdmi feed  CLKOUT{hdmi['feed_out']} divide {hdmi['feed_div']:<3} "
                          f"{hdmi['feed_hz'] / 1e6:.6f} MHz")
            if board["family"] == "spartan6":
                report.append(f"  DCM_CLKGEN M {hdmi['dcm_m']} D {hdmi['dcm_d']}, PLL_BASE "
                              f"multiply {hdmi['pll_mult']}, VCO {hdmi['pll_vco'] / 1e6:.3f} MHz, "
                              f"pixel clock phase {hdmi['pix_phase']:.3f} deg "
                              f"({hdmi['pix_phase'] / 360 * 1e9 / hdmi['pix']:.3f} ns)")
            else:
                report.append(f"  MMCME2_BASE divide {hdmi['mmcm_d']} multiply "
                              f"{hdmi['mmcm_mult']:g}, VCO {hdmi['mmcm_vco'] / 1e6:.3f} MHz, "
                              f"serialiser divide {hdmi['tmds_div']}")
            frame_pixels = vplan["h_total"] * vplan["v_total"]
            refresh = hdmi["pix"] / frame_pixels
            report.append(f"  hdmi pixel {hdmi['pix'] / 1e6:.6f} MHz, "
                          f"{hdmi['err'] * 1e6:.1f} ppm fast: {refresh:.6f} Hz free-running, "
                          f"waits {hdmi['err'] * frame_pixels:.1f} pixels per frame")
            if second:
                frame_pixels = second["h_total"] * second["v_total"] + second["extra"]
                core_pixels = vplan["target_hz"] * (1 + hdmi["err"]) / second["frame_hz"]
                report.append(f"  second     {hdmi['pix'] / frame_pixels:.6f} Hz free-running, "
                              f"waits {core_pixels - frame_pixels:.1f} pixels per frame")
                # shell_hdmi_video_out: an audio sample packet waits two lines at
                # most, and the next one must not be due by then
                if not audio["hdmi"] and 2 * second["h_total"] + 100 > hdmi["cts"] // 12:
                    raise ToolError(f"{name}: [video2] at {second['frame_hz']:.6f} Hz an HDMI line of "
                                    f"{second['h_total']} pixels is too long for the packets of "
                                    f"silence. Set [audio] hdmi = yes, or bring the two rates "
                                    f"closer together")
            report.append(f"  hdmi audio N {hdmi['n']} CTS {hdmi['cts']}: "
                          f"{hdmi['fs']:.4f} Hz")
        # the SRAM port's rate, from the clock the PLL gives
        sram = dict(read=2, write=3)
        if parts["sram"] is not None:
            hz = plan["outs"][plan["use"][parts["sram"]][1]][1]
            sram = plan_sram(board, hz)
            if vplan["stored"]:
                report.append(check_store(name, hz, sram))
            report.append(f"  sram       read {sram['read']} clocks, {sram['read'] / hz * 1e9:.1f} ns; "
                          f"write {sram['write']} clocks, {sram['write'] / hz * 1e9:.1f} ns")
        (gen / name).mkdir(exist_ok=True)
        (gen / name / "shell_sram_pkg.vhd").write_text(vhdl_sram_pkg(name, sram, src))
        (gen / name / "constraints.txt").write_text(
            "".join(f + "\n" for f in parts["constraints"].get(name, [])))
        (gen / name / "shell_clocks.vhd").write_text(
            vhdl_clocks(name, board, plan, len(clocks), src) +
            vhdl_packets(vplan["vic"], (vplan.get("second") or vplan)["vic"], hdmi))
    text = "\n".join(report) + "\n"
    (gen / "clocks.txt").write_text(text)
    sys.stdout.write(text)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("prepare", help="write the generated build files for a core")
    p.add_argument("core_dir", type=pathlib.Path)
    p.add_argument("overlays", nargs="*", metavar="overlay.ini",
                   help="build description files in core_dir read over core.ini")
    p = sub.add_parser("ncr", help="write a game file")
    p.add_argument("game_ini", type=pathlib.Path)
    p.add_argument("out", type=pathlib.Path)
    args = ap.parse_args()
    try:
        if args.cmd == "prepare":
            prepare(args.core_dir.resolve(), args.overlays)
        elif args.cmd == "ncr":
            args.out.write_bytes(ncr_from_ini(args.game_ini.resolve()))
    except ToolError as e:
        sys.exit(f"shelltool: {e}")


if __name__ == "__main__":
    main()
