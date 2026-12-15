# StalePixels FPGA Framework: ZX Spectrum Next KS3 (Issue 5) build.
# SPDX-License-Identifier: GPL-3.0-or-later
#
#   vivado -mode batch -source build.tcl -tclargs <core-dir>

set board    issue5
set part     xc7a35tcsg324-2
set bit_name core3.bit
set here     [file normalize [file dirname [info script]]]
set board_files [list \
   $here/../../upstream/flashboot_256.vhd \
   $here/../../upstream/hdmi_out_xilinx_a7.vhd \
   $here/shell_top_issue5.vhd \
]
source [file join $here .. vivado_build.tcl]
