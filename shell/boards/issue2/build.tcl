# StalePixels FPGA Framework: ZX Spectrum Next KS1 (Issue 2) build.
# SPDX-License-Identifier: GPL-3.0-or-later
#
#   xtclsh build.tcl <core-dir>
#
# Makes the project <core-dir>/build/issue2/issue2.xise, runs it to a
# bitstream, and copies the bitstream to <core-dir>/build/out/core.bit.
# The project stays there and opens in ISE Project Navigator.

set core_dir  [file normalize [lindex $argv 0]]
set here      [file normalize [file dirname [info script]]]
set shell_dir [file normalize [file join $here .. ..]]
source [file join $shell_dir boards shell_files.tcl]

set proj_dir $core_dir/build/issue2
file delete -force $proj_dir
file mkdir $proj_dir
cd $proj_dir

project new issue2.xise
project set family  Spartan6
project set device  xc6slx16
project set package ftg256
project set speed   -2
project set "Preferred Language" VHDL

foreach f [concat $shell_files \
      [list $shell_dir/serv_ise/serv_rf_ram_if.v \
            $shell_dir/upstream/flashboot.vhd \
            $shell_dir/upstream/hdmi_out_xilinx_s6.vhd $here/shell_top_issue2.vhd \
            $gen_dir/issue2/shell_clocks.vhd] \
      $core_files [list $here/shell_issue2.ucf]] {
   xfile add $f
}
project set top rtl shell_top_issue2

process run "Generate Programming File"
set status [process get "Generate Programming File" status]
project close
# "warnings" is a finished run that printed warnings; read the log for them.
if {$status ne "up_to_date" && $status ne "warnings"} {
   error "issue2 build failed: Generate Programming File is $status"
}
file mkdir $core_dir/build/out
file copy -force $proj_dir/shell_top_issue2.bit $core_dir/build/out/core.bit
puts "bitstream: $core_dir/build/out/core.bit"

# xtclsh can crash on its own way out after a long run; leave explicitly.
exit 0
