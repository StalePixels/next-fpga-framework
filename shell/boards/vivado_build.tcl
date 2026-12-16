# StalePixels FPGA Framework
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Vivado build for one board, sourced by issue4/build.tcl and
# issue5/build.tcl after they set board, part, bit_name and board_files.
#
# Makes the project <core-dir>/build/<board>/<board>.xpr, runs it to a
# bitstream, and copies the bitstream to <core-dir>/build/out/<bit_name>.
# The project stays there and opens in the Vivado GUI.

set core_dir  [file normalize [lindex $argv 0]]
set shell_dir [file normalize [file join [file dirname [info script]] ..]]
source [file join $shell_dir boards shell_files.tcl]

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

add_files [concat $shell_files $shell_dir/upstream/serv/serv_rf_ram_if.v $board_files \
   [list $gen_dir/$board/shell_clocks.vhd] $core_files]
add_files -fileset constrs_1 [glob $shell_dir/boards/$board/*.xdc]
set_property top shell_top_$board [current_fileset]

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1

set impl_dir [get_property DIRECTORY [get_runs impl_1]]
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
   error "$board build failed: [get_property STATUS [get_runs impl_1]]"
}
file mkdir $core_dir/build/out
file copy -force $impl_dir/shell_top_$board.bit $core_dir/build/out/$bit_name
puts "bitstream: $core_dir/build/out/$bit_name"
close_project
