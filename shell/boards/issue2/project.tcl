# StalePixels FPGA Framework: the ISE project of the Issue 2 build.
# SPDX-License-Identifier: MPL-2.0
#
#   xtclsh project.tcl <core-dir>
#
# build.tcl runs this in a process of its own: xtclsh can crash on its way
# out after a long run. Makes and runs the project in <core-dir>/build/issue2/,
# and leaves the file finished there when ISE has made the bitstream.

set core_dir  [file normalize [lindex $argv 0]]
set here      [file normalize [file dirname [info script]]]
set shell_dir [file normalize [file join $here .. ..]]
set board     issue2
source [file join $shell_dir boards shell_files.tcl]

set proj_dir $core_dir/build/issue2
cd $proj_dir

project new issue2.xise
project set family  Spartan6
project set device  xc6slx16
project set package ftg256
project set speed   -2
project set "Preferred Language" VHDL

foreach f [concat $gen_files $core_files $shell_files \
      [list $shell_dir/third_party/serv/ise/serv_rf_ram_if.v \
            $shell_dir/boards/shell_reboot_s6.vhd \
            $shell_dir/third_party/zxnext/cores/zxnext/src/video/hdmi/xilinx/hdmi_out_xilinx_s6.vhd \
            $here/shell_top_issue2.vhd \
            $here/shell_issue2.ucf] $constraint_files] {
   xfile add $f
}

# XST looks for memory files in the project folder
foreach f $data_files { file copy -force $f $proj_dir }

project set top rtl shell_top_issue2

if {$settings(effort) eq "high"} {
   project set "Optimization Effort" High -process "Synthesize - XST"
   project set "Placer Effort Level" High -process "Map"
   project set "Placer Extra Effort" "Continue on Impossible" -process "Map"
   project set "Place & Route Effort Level (Overall)" High
   project set "Extra Effort (Highest PAR level only)" "Continue on Impossible"
}
if {$settings(goal) eq "area"} {
   project set "Optimization Goal" Area -process "Synthesize - XST"
}
if {$settings(cost_table) ne ""} {
   project set "Starting Placer Cost Table (1-100)" $settings(cost_table) -process "Map"
}

process run "Generate Programming File"
set status [process get "Generate Programming File" status]
project close
# "warnings" is a finished run that printed warnings; read the log for them.
if {$status ne "up_to_date" && $status ne "warnings"} {
   error "issue2 build failed: Generate Programming File is $status"
}
close [open $proj_dir/finished w]
exit 0
