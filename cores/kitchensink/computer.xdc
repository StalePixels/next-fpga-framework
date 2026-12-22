# StalePixels FPGA Framework: Kitchen Sink 2, Issue 4 and 5 timing
# SPDX-License-Identifier: MPL-2.0
#
# An example of a core's own constraint file. The error count goes from the
# SRAM clock to the video clock, and only the panel shows it, so the path can
# take one 50 MHz clock. Without this line the tools give it 10 ns.

set_max_delay -datapath_only 20.000 \
   -from [get_cells -hierarchical -filter {NAME =~ *sram/errors_reg* && IS_SEQUENTIAL}] \
   -to [get_cells -hierarchical -filter {NAME =~ *shown_errors_reg* && IS_SEQUENTIAL}]
