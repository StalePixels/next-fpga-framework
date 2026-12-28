# StalePixels FPGA Framework: Issue 5, the saved memory's path to the microcontroller.
# SPDX-License-Identifier: MPL-2.0
#
# Used only in a build with [core] save. The register save_async in shell_main
# takes a byte of the core's memory from the core's clock. The microcontroller
# reads it when it has been still for microseconds, so paths into it need no
# timing.

set_false_path -to [get_cells -hierarchical -filter {NAME =~ *save_async* && IS_SEQUENTIAL}]
