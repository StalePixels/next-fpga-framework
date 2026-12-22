# StalePixels FPGA Framework: ZX Spectrum Next KS1 (Issue 2) build.
# SPDX-License-Identifier: MPL-2.0
#
#   xtclsh build.tcl <core-dir>
#
# Makes the project <core-dir>/build/issue2/issue2.xise, runs it to a
# bitstream, and copies the bitstream to <core-dir>/build/out/: core.bit with
# VGA and HDMI, core-vga.bit with VGA alone, core-hdmi.bit with HDMI alone.
# Each has "-direct" before ".bit" in a build with [video] timing = direct.
# The project stays there and opens in ISE Project Navigator.
#
# When timing is not met, or a clock is over a limit of the part, the bitstream is copied and the script ends with an
# error.

set core_dir  [file normalize [lindex $argv 0]]
set here      [file normalize [file dirname [info script]]]
set shell_dir [file normalize [file join $here .. ..]]
set board     issue2
source [file join $shell_dir boards shell_files.tcl]

if {![has_part hdmi]} {
   set bit_name core-vga.bit
} elseif {![has_part vga]} {
   set bit_name core-hdmi.bit
} else {
   set bit_name core.bit
}
set bit_name [bitstream_name $bit_name]

set proj_dir $core_dir/build/issue2
file delete -force $proj_dir
file mkdir $proj_dir

# what project.tcl leaves decides the result, not its exit code
if {[catch {exec [info nameofexecutable] $here/project.tcl $core_dir >@stdout 2>@stderr} message]} {
   puts "ISE process: $message"
}
if {![file exists $proj_dir/finished]} {
   puts "ERROR: issue2 build failed: no bitstream"
   exit 1
}
file mkdir $core_dir/build/out
copy_bitstream $proj_dir/shell_top_issue2.bit $core_dir/build/out/$bit_name
puts "bitstream: $core_dir/build/out/$bit_name"

set f [open $proj_dir/shell_top_issue2.par r]
set report [read $f]
close $f
if {![string match "*All constraints were met.*" $report]} {
   puts "ERROR: issue2 timing is not met: see $proj_dir/shell_top_issue2.twr"
   exit 1
}
exit 0
