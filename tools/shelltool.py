#!/usr/bin/env python3
# StalePixels FPGA Framework: preprocessing tool
# SPDX-License-Identifier: GPL-3.0-or-later
"""Preprocessing tool for StalePixels FPGA Framework cores.

    shelltool.py prepare <core-dir>

reads <core-dir>/core.ini and writes into <core-dir>/build/gen/:

    core_build_pkg.vhd      the core_build_pkg package (CORE_CLOCKS)
    issueN/shell_clocks.vhd one clock module per board, from the 50 MHz input
    sources.txt             the core's HDL files, relative to <core-dir>
    clocks.txt              the clock settings chosen for each board
"""

import argparse
import configparser
import pathlib
import sys

INPUT_HZ = 50_000_000

# The shell's own clock: RESET button logic and the ICAP reboot. ICAP on the
# Spartan-6 runs at no more than 20 MHz.
SHELL_CLOCK_HZ = 12_500_000

# On Issue 5 the VGA DAC (ADV7125) latches colour on a copy of the video
# clock delayed by this much, to meet the DAC's hold time.
VGA_DAC_DELAY_NS = 3.0

# Largest accepted difference between a requested and a generated rate.
MAX_ERROR = 0.001

BOARDS = {
    # Spartan-6 -2, PLL_BASE
    "issue2": dict(prim="PLL_BASE", vco=(400e6, 1000e6), pfd=(19e6, 375e6),
                   mult=(1, 64), div=(1, 52), odiv=(1, 128), vga_dac=False),
    # Artix-7 -1, PLLE2_BASE
    "issue4": dict(prim="PLLE2_BASE", vco=(800e6, 1600e6), pfd=(19e6, 450e6),
                   mult=(2, 64), div=(1, 56), odiv=(1, 128), vga_dac=False),
    # Artix-7 -2, PLLE2_BASE
    "issue5": dict(prim="PLLE2_BASE", vco=(800e6, 1866e6), pfd=(19e6, 450e6),
                   mult=(2, 64), div=(1, 56), odiv=(1, 128), vga_dac=True),
}

PLL_OUTPUTS = 6

HEADER = """\
-- Written by tools/shelltool.py from {src}. Do not edit: run
-- "shelltool.py prepare" again instead.
"""


class ToolError(Exception):
    pass


def read_core(core_dir):
    path = core_dir / "core.ini"
    if not path.is_file():
        raise ToolError(f"{path}: not found")
    ini = configparser.ConfigParser()
    ini.optionxform = str
    ini.read(path)
    for section in ("core", "clocks", "sources"):
        if section not in ini:
            raise ToolError(f"{path}: no [{section}] section")
    clocks = []
    for name, value in ini["clocks"].items():
        try:
            mhz = float(value)
        except ValueError:
            raise ToolError(f"{path}: clock {name}: '{value}' is not a number")
        if mhz <= 0:
            raise ToolError(f"{path}: clock {name}: rate must be above 0")
        clocks.append((name, round(mhz * 1e6)))
    if not clocks:
        raise ToolError(f"{path}: [clocks] lists no clocks")
    files = ini["sources"].get("files", "").split()
    if not files:
        raise ToolError(f"{path}: [sources] lists no files")
    for f in files:
        if not (core_dir / f).is_file():
            raise ToolError(f"{path}: source file {f} not found")
    return clocks, files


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


def plan_board(name, board, clocks):
    """Map core and shell clocks onto PLL outputs, sharing equal ones."""
    wanted = [(f"core {n}", hz, 0.0) for n, hz in clocks]
    wanted.append(("shell", SHELL_CLOCK_HZ, 0.0))
    if board["vga_dac"]:
        wanted.append(("vga dac", clocks[0][1], VGA_DAC_DELAY_NS))
    requests, use = [], []
    for label, hz, delay in wanted:
        key = (hz, delay)
        if key not in requests:
            requests.append(key)
        use.append((label, requests.index(key)))
    if len(requests) > PLL_OUTPUTS:
        raise ToolError(f"{name}: {len(requests)} different clocks, "
                        f"a PLL has {PLL_OUTPUTS} outputs")
    mult, div, outs = solve_pll(board, requests)
    return mult, div, outs, use


def fmt_real(x):
    return f"{x:.3f}"


def vhdl_clocks(name, board, mult, div, outs, use, ncore, src):
    prim = board["prim"]
    out_of = dict(use)
    lines = [HEADER.format(src=src)]
    lines.append(f"""\
-- Clock module for {name}: one {prim} from the 50 MHz board clock.
--""")
    for label, idx in use:
        odiv, actual, phase = outs[idx]
        extra = f", phase {phase:g} deg" if phase else ""
        lines.append(f"--   {label:<10} CLKOUT{idx}  {actual / 1e6:.6f} MHz{extra}")
    shell_hz = round(outs[out_of["shell"]][1])
    lines.append(f"""
library ieee;
use ieee.std_logic_1164.all;

package shell_clocks_pkg is
   constant SHELL_CLOCK_HZ : positive := {shell_hz};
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
    lines.append(f"""\
      locked_o      : out std_logic
   );
end entity;

architecture rtl of shell_clocks is

   signal clk50   : std_logic;
   signal clkfb   : std_logic;
   signal clkout  : std_logic_vector({PLL_OUTPUTS - 1} downto 0);
   signal clkbuf  : std_logic_vector({PLL_OUTPUTS - 1} downto 0);

begin

   clk50_buf : BUFG port map (I => clk50_i, O => clk50);
""")
    generics = []
    if prim == "PLL_BASE":
        generics += ['BANDWIDTH => "OPTIMIZED"', 'CLK_FEEDBACK => "CLKFBOUT"',
                     'COMPENSATION => "INTERNAL"',
                     f"DIVCLK_DIVIDE => {div}", f"CLKFBOUT_MULT => {mult}",
                     "CLKFBOUT_PHASE => 0.000", "CLKIN_PERIOD => 20.000",
                     "REF_JITTER => 0.010"]
    else:
        generics += ['BANDWIDTH => "OPTIMIZED"',
                     f"DIVCLK_DIVIDE => {div}", f"CLKFBOUT_MULT => {mult}",
                     "CLKFBOUT_PHASE => 0.000", "CLKIN1_PERIOD => 20.000",
                     "REF_JITTER1 => 0.010", 'STARTUP_WAIT => "FALSE"']
    for i in range(PLL_OUTPUTS):
        odiv, phase = (outs[i][0], outs[i][2]) if i < len(outs) else (1, 0.0)
        generics += [f"CLKOUT{i}_DIVIDE => {odiv}",
                     f"CLKOUT{i}_PHASE => {fmt_real(phase)}",
                     f"CLKOUT{i}_DUTY_CYCLE => 0.500"]
    ports = [f"CLKOUT{i} => clkout({i})" for i in range(PLL_OUTPUTS)]
    ports += ["CLKFBOUT => clkfb", "CLKFBIN => clkfb", "LOCKED => locked_o",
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
        lines.append(f"   clk_vga_dac_o <= clkbuf({out_of['vga dac']});")
    lines.append("\nend architecture;\n")
    return "\n".join(lines)


def vhdl_pkg(clocks, src):
    names = "\n".join(f"--   clk({i}) {n}: {hz / 1e6:g} MHz requested"
                      for i, (n, hz) in enumerate(clocks))
    return f"""{HEADER.format(src=src)}
library ieee;
use ieee.std_logic_1164.all;

-- Build values for the core.
{names}
package core_build_pkg is
   constant CORE_CLOCKS : positive := {len(clocks)};
end package;
"""


def prepare(core_dir):
    clocks, files = read_core(core_dir)
    gen = core_dir / "build" / "gen"
    gen.mkdir(parents=True, exist_ok=True)
    src = "core.ini"
    (gen / "core_build_pkg.vhd").write_text(vhdl_pkg(clocks, src))
    (gen / "sources.txt").write_text("".join(f + "\n" for f in files))
    report = []
    for name, board in BOARDS.items():
        mult, div, outs, use = plan_board(name, board, clocks)
        vco = INPUT_HZ / div * mult
        report.append(f"{name}: {board['prim']}, divide {div}, multiply {mult}, "
                      f"VCO {vco / 1e6:g} MHz")
        for label, idx in use:
            odiv, actual, phase = outs[idx]
            extra = f", phase {phase:g} deg" if phase else ""
            report.append(f"  {label:<10} CLKOUT{idx} divide {odiv:<3} "
                          f"{actual / 1e6:.6f} MHz{extra}")
        (gen / name).mkdir(exist_ok=True)
        (gen / name / "shell_clocks.vhd").write_text(
            vhdl_clocks(name, board, mult, div, outs, use, len(clocks), src))
    text = "\n".join(report) + "\n"
    (gen / "clocks.txt").write_text(text)
    sys.stdout.write(text)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("prepare", help="write the generated build files for a core")
    p.add_argument("core_dir", type=pathlib.Path)
    args = ap.parse_args()
    try:
        if args.cmd == "prepare":
            prepare(args.core_dir.resolve())
    except ToolError as e:
        sys.exit(f"shelltool: {e}")


if __name__ == "__main__":
    main()
