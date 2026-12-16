# StalePixels FPGA Framework
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Sourced by the board build scripts. Sets:
#   shell_files  the shell's HDL files that every board uses. SERV's
#                serv_rf_ram_if.v is not in it: Vivado takes the upstream
#                file, ISE the copy in shell/serv_ise (tools/serv_ise.py).
#   core_files   the generated packages in build/gen (core_build_pkg,
#                shell_video_pkg, shell_audio_pkg, shell_input_pkg,
#                shell_hud_pkg) and the
#                core's HDL files
#                listed in build/gen/sources.txt
# Needs core_dir and shell_dir set first.

set shell_files [list \
   $shell_dir/upstream/debounce.vhd \
   $shell_dir/upstream/md6_joystick_connector_x2.vhd \
   $shell_dir/common/shell_pins_pkg.vhd \
   $shell_dir/common/shell_keys_pkg.vhd \
   $shell_dir/common/shell_sync.vhd \
   $shell_dir/common/shell_reset_button.vhd \
   $shell_dir/common/shell_vga.vhd \
   $shell_dir/common/shell_tmds_channel.vhd \
   $shell_dir/common/shell_hdmi_island.vhd \
   $shell_dir/common/shell_hdmi.vhd \
   $shell_dir/common/shell_hdmi_out.vhd \
   $shell_dir/common/shell_audio.vhd \
   $shell_dir/common/shell_audio_dac.vhd \
   $shell_dir/common/shell_ps2_keys.vhd \
   $shell_dir/common/shell_matrix_keys.vhd \
   $shell_dir/common/shell_key_table.vhd \
   $shell_dir/common/shell_hud.vhd \
   $shell_dir/upstream/serv/serv_top.v \
   $shell_dir/upstream/serv/serv_state.v \
   $shell_dir/upstream/serv/serv_decode.v \
   $shell_dir/upstream/serv/serv_immdec.v \
   $shell_dir/upstream/serv/serv_bufreg.v \
   $shell_dir/upstream/serv/serv_bufreg2.v \
   $shell_dir/upstream/serv/serv_ctrl.v \
   $shell_dir/upstream/serv/serv_alu.v \
   $shell_dir/upstream/serv/serv_rf_if.v \
   $shell_dir/upstream/serv/serv_mem_if.v \
   $shell_dir/common/shell_mcu_program_pkg.vhd \
   $shell_dir/common/shell_mcu.vhd \
   $shell_dir/common/shell_ioctl.vhd \
   $shell_dir/common/shell_main.vhd \
]

set gen_dir $core_dir/build/gen
if {![file exists $gen_dir/sources.txt]} {
   error "$gen_dir/sources.txt not found: run tools/shelltool.py prepare $core_dir first"
}
set core_files [list $gen_dir/core_build_pkg.vhd $gen_dir/shell_video_pkg.vhd \
   $gen_dir/shell_audio_pkg.vhd $gen_dir/shell_input_pkg.vhd $gen_dir/shell_hud_pkg.vhd]
set f [open $gen_dir/sources.txt r]
foreach line [split [read $f] "\n"] {
   set line [string trim $line]
   if {$line ne ""} { lappend core_files [file normalize [file join $core_dir $line]] }
}
close $f
