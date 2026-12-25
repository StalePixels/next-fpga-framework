# StalePixels FPGA Framework: ZX Spectrum Next KS2 (Issue 4) build.
# SPDX-License-Identifier: MPL-2.0
#
#   vivado -mode batch -source build.tcl -tclargs <core-dir>

set board    issue4
set part     xc7a15tcsg324-1
set bit_name core2.bit
set here     [file normalize [file dirname [info script]]]
set board_files [list \
   $here/../shell_reboot_a7.vhd \
   $here/../../third_party/zxnext/cores/zxnext/src/video/hdmi/xilinx/hdmi_out_xilinx_a7.vhd \
   $here/shell_top_issue4.vhd \
]
source [file join $here .. vivado_build.tcl]
