#!/usr/bin/env python3
# StalePixels FPGA Framework: release archive
# SPDX-License-Identifier: MPL-2.0
"""Writes the release archive dist/next-fpga-framework-<VERSION>.tar.gz from
the repository's last commit: the shell, the board build scripts, the
microcontroller programs, the preprocessing tool, and Kitchen Sink as the
template core. The files that the shell uses from its submodules are in it, at
their paths, so the archive builds with no git.

    release.py
"""

import io
import pathlib
import subprocess
import sys
import tarfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTENTS = ["LICENSE", "README.md", "VERSION", ".gitignore", "shell", "firmware",
            "tools", "docs", "cores/kitchensink"]
SUBMODULES = {
    "shell/third_party/serv": ["LICENSE", "rtl", "ise"],
    "shell/third_party/zxnext": ["cores/zxnext/src/video/hdmi/xilinx"],
}


def add_commit(archive, repo, prefix, paths):
    """Adds paths from the last commit of repo to archive, under prefix."""
    data = subprocess.run(["git", "archive", f"--prefix={prefix}/", "HEAD", "--", *paths],
                          cwd=repo, stdout=subprocess.PIPE, check=True).stdout
    with tarfile.open(fileobj=io.BytesIO(data)) as part:
        for member in part:
            archive.addfile(member, part.extractfile(member) if member.isfile() else None)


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
    for folder in SUBMODULES:
        if not (ROOT / folder / ".git").exists():
            sys.exit(f"release.py: {folder} is empty. "
                     "Run: git submodule update --init --recursive")
    with tarfile.open(out, "w:gz") as archive:
        add_commit(archive, ROOT, name, CONTENTS)
        for folder, paths in SUBMODULES.items():
            add_commit(archive, ROOT / folder, f"{name}/{folder}", paths)
    print(out)


if __name__ == "__main__":
    main()
