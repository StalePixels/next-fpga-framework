# StalePixels FPGA Framework
# SPDX-License-Identifier: MPL-2.0
#
# Vivado build for one board, sourced by issue4/build.tcl and
# issue5/build.tcl after they set board, part, bit_name and board_files.
#
# Makes the project <core-dir>/build/<board>/<board>.xpr, runs it to a
# bitstream, and copies the bitstream to <core-dir>/build/out/<bit_name>, with
# "-direct" or "-stored" before ".bit" with that [video] timing.
# The project stays there and opens in the Vivado GUI.
#
# When timing is not met, or a clock is over a limit of the part (a pulse
# width check), the bitstream is copied and the script ends with an
# error.

set core_dir  [file normalize [lindex $argv 0]]
set shell_dir [file normalize [file join [file dirname [info script]] ..]]
source [file join $shell_dir boards shell_files.tcl]
set bit_name [bitstream_name $bit_name]

set proj_dir $core_dir/build/$board
file delete -force $proj_dir
create_project $board $proj_dir -part $part
set_property target_language VHDL [current_project]

# Synth 8-7080 reports that the design is too small for parallel synthesis.
# It is about synthesis run time, not about the design.
set_msg_config -id {Synth 8-7080} -new_severity INFO

# Synth 8-7129 reports each input of shell_main's i_board record that the
# shell does not read yet. Every input pin reaches the inner shell; one that
# no feature reads is expected, so for i_board only it becomes a note.
set_msg_config -id {Synth 8-7129} -string {{i_board[}} -new_severity INFO

# Synth 8-7129 also reports each SERV input that the shell's SERV build (no
# CSRs, no multiply and divide unit) leaves unread inside SERV's own
# modules, which the shell does not change. For SERV's modules only it
# becomes a note.
set_msg_config -id {Synth 8-7129} -string {{in module serv_}} -new_severity INFO

# A build with no VGA holds the VGA pins at fixed levels, and one with no HDMI
# has no use for the HDMI clock. The reports of those (Synth 8-3917 and
# Synth 8-7129) become notes, in such a build and for those names only.
if {![has_part vga]} {
   foreach port {rgb_ hsync_o vsync_o} {
      set_msg_config -id {Synth 8-3917} -string "{has port $port}" -new_severity INFO
   }
}
if {![has_part hdmi]} {
   set_msg_config -id {Synth 8-7129} -string {{i_clk_hdmi in module shell_main}} -new_severity INFO
}

# [sources] order = listed: compile in this order, not in Vivado's own, which
# can put a Verilog file with `default_nettype none before a file that needs
# the default. SERV's files set the net type they need, so they can come after
# the core's.
if {$settings(order) eq "listed"} {
   set_property source_mgmt_mode None [current_project]
}

add_files [concat $gen_files $core_files $shell_files \
   $shell_dir/third_party/serv/rtl/serv_rf_ram_if.v $board_files]
foreach f $data_files {
   add_files -norecurse $f
   set_property file_type {Memory File} [get_files $f]
}
add_files -fileset constrs_1 [concat $shell_dir/boards/$board/shell_$board.xdc $constraint_files]
set_property top shell_top_$board [current_fileset]

# More placement and routing effort, for a core that asks for it
if {$settings(effort) eq "high"} {
   set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
}

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1

set impl_dir [get_property DIRECTORY [get_runs impl_1]]
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
   error "$board build failed: [get_property STATUS [get_runs impl_1]]"
}
file mkdir $core_dir/build/out
copy_bitstream $impl_dir/shell_top_$board.bit $core_dir/build/out/$bit_name
puts "bitstream: $core_dir/build/out/$bit_name"

set wns [get_property STATS.WNS [get_runs impl_1]]
set whs [get_property STATS.WHS [get_runs impl_1]]
set tpws [get_property STATS.TPWS [get_runs impl_1]]
close_project
if {$wns < 0 || $whs < 0 || $tpws < 0} {
   error "$board timing is not met: worst setup slack $wns ns, worst hold slack $whs ns,\
      total pulse width slack $tpws ns. See $impl_dir/shell_top_${board}_timing_summary_routed.rpt"
}
