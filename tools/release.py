#!/usr/bin/env python3
# StalePixels FPGA Framework: release archive
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes the release archive dist/next-fpga-framework-<VERSION>.tar.gz from
the repository's last commit: the shell, the board build scripts, the
microcontroller program, the preprocessing tool, and Kitchen Sink as the
template core.

    release.py
"""

import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTENTS = ["LICENSE", "README.md", "VERSION", ".gitignore", "shell", "firmware",
            "tools", "cores/kitchensink"]


def main():
    version = (ROOT / "VERSION").read_text().strip()
    name = f"next-fpga-framework-{version}"
    out = ROOT / "dist" / f"{name}.tar.gz"
    out.parent.mkdir(exist_ok=True)
    dirty = subprocess.run(["git", "status", "--porcelain", "--", *CONTENTS], cwd=ROOT,
                           capture_output=True, text=True, check=True).stdout
    if dirty:
        sys.exit("release.py: the archive is made from the last commit, and these "
                 "files differ from it:\n" + dirty)
    subprocess.run(["git", "archive", "--format=tar.gz", f"--prefix={name}/",
                    "-o", str(out), "HEAD", "--", *CONTENTS], cwd=ROOT, check=True)
    print(out)


if __name__ == "__main__":
    main()
