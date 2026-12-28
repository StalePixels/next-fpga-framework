# StalePixels FPGA Framework
# SPDX-License-Identifier: MPL-2.0
#
# Sourced by the board build scripts. Sets:
#   gen_files    the packages and the clock module that the tool writes to
#                build/gen for this core and this board
#   core_files   the core's HDL files, listed in build/gen/sources.txt
#   shell_files  the shell's HDL files that every board uses. SERV's
#                serv_rf_ram_if.v is not in it: Vivado takes SERV's own
#                file, ISE the copy in ise/ of the same submodule
#                (tools/serv_ise.py).
#   data_files   the core's memory files, listed in build/gen/data.txt
#   constraint_files  the pin files of the shell's parts in this build, then
#                the core's own for this board
# gen_files, core_files, shell_files in that order is a compile order.
# Needs core_dir, shell_dir and board set first.

set shell_files [list \
   $shell_dir/common/shell_pins_pkg.vhd \
   $shell_dir/common/shell_keys_pkg.vhd \
   $shell_dir/common/shell_sync.vhd \
   $shell_dir/common/shell_debounce.vhd \
   $shell_dir/common/shell_reset_button.vhd \
   $shell_dir/common/shell_pads.vhd \
   $shell_dir/common/shell_vga.vhd \
   $shell_dir/common/shell_tmds_channel.vhd \
   $shell_dir/common/shell_hdmi_island.vhd \
   $shell_dir/common/shell_hdmi.vhd \
   $shell_dir/common/shell_hdmi_out.vhd \
   $shell_dir/common/shell_dvi.vhd \
   $shell_dir/common/shell_audio.vhd \
   $shell_dir/common/shell_audio_dac.vhd \
   $shell_dir/common/shell_ps2_ports.vhd \
   $shell_dir/common/shell_ps2_keys.vhd \
   $shell_dir/common/shell_matrix_keys.vhd \
   $shell_dir/common/shell_key_table.vhd \
   $shell_dir/common/shell_event_gate.vhd \
   $shell_dir/common/shell_hud_font_pkg.vhd \
   $shell_dir/common/shell_hud.vhd \
   $shell_dir/third_party/serv/rtl/serv_top.v \
   $shell_dir/third_party/serv/rtl/serv_state.v \
   $shell_dir/third_party/serv/rtl/serv_decode.v \
   $shell_dir/third_party/serv/rtl/serv_immdec.v \
   $shell_dir/third_party/serv/rtl/serv_bufreg.v \
   $shell_dir/third_party/serv/rtl/serv_bufreg2.v \
   $shell_dir/third_party/serv/rtl/serv_ctrl.v \
   $shell_dir/third_party/serv/rtl/serv_alu.v \
   $shell_dir/third_party/serv/rtl/serv_rf_if.v \
   $shell_dir/third_party/serv/rtl/serv_mem_if.v \
   $shell_dir/common/shell_mcu_program_pkg.vhd \
   $shell_dir/common/shell_mcu.vhd \
   $shell_dir/common/shell_ioctl.vhd \
   $shell_dir/common/shell_upload.vhd \
   $shell_dir/common/shell_sram.vhd \
   $shell_dir/common/shell_sd.vhd \
   $shell_dir/common/shell_fifo.vhd \
   $shell_dir/common/shell_sram_share.vhd \
   $shell_dir/common/shell_store_code.vhd \
   $shell_dir/common/shell_store_mem.vhd \
   $shell_dir/common/shell_store_show.vhd \
   $shell_dir/common/shell_store.vhd \
   $core_dir/build/gen/shell_core.vhd \
   $shell_dir/common/shell_main.vhd \
]

set gen_dir $core_dir/build/gen
if {![file exists $gen_dir/build.txt]} {
   error "$gen_dir/build.txt not found: run tools/shelltool.py prepare $core_dir first"
}

proc read_lines {path} {
   set out {}
   set f [open $path r]
   foreach line [split [read $f] "\n"] {
      set line [string trim $line]
      if {$line ne ""} { lappend out $line }
   }
   close $f
   return $out
}

# files listed one a line, relative to the core's directory
proc read_files {path} {
   global core_dir
   set out {}
   foreach line [read_lines $path] {
      lappend out [file normalize [file join $core_dir $line]]
   }
   return $out
}

# build.txt: "part <name>" for each part in this build, and one line for each
# build setting
set parts {}
array set settings {cost_table "" goal speed}
foreach line [read_lines $gen_dir/build.txt] {
   if {[lindex $line 0] eq "part"} {
      lappend parts [lindex $line 1]
   } else {
      set settings([lindex $line 0]) [lindex $line 1]
   }
}
proc has_part {name} {
   global parts
   return [expr {[lsearch -exact $parts $name] >= 0}]
}

# unless the core has one timing, the HUD that takes its place from the picture
if {[has_part direct] || [has_part stored]} {
   regsub {shell_hud\.vhd} $shell_files {shell_hud_live.vhd} shell_files
}

# The microcontroller program: with [core] files the one that has the file
# picker, and with [core] save the one of the two that also saves the core's
# memory. All the files hold the package shell_mcu_program_pkg, so a build has
# one of them.
if {[has_part files] || [has_part save]} {
   set program shell_mcu_program
   if {[has_part files]} { append program _files }
   if {[has_part save]} { append program _save }
   regsub {shell_mcu_program_pkg\.vhd} $shell_files ${program}_pkg.vhd shell_files
}

set gen_files [list $gen_dir/core_build_pkg.vhd $gen_dir/shell_video_pkg.vhd \
   $gen_dir/shell_audio_pkg.vhd $gen_dir/shell_input_pkg.vhd $gen_dir/shell_hud_pkg.vhd \
   $gen_dir/shell_parts_pkg.vhd $gen_dir/shell_store_pkg.vhd $gen_dir/$board/shell_sram_pkg.vhd \
   $gen_dir/$board/shell_clocks.vhd]
set core_files [read_files $gen_dir/sources.txt]
set data_files [read_files $gen_dir/data.txt]

# shell/boards/<board>/parts/<part>.ucf or .xdc
proc part_constraints {} {
   global shell_dir board parts
   set out {}
   foreach name $parts {
      foreach ext {ucf xdc} {
         set f $shell_dir/boards/$board/parts/$name.$ext
         if {[file exists $f]} { lappend out $f }
      }
   }
   return $out
}
set constraint_files [concat [part_constraints] [read_files $gen_dir/$board/constraints.txt]]

# The bitstream's file name: "-direct" or "-stored" before .bit in a build with
# that [video] timing, so that all kinds of build of a core can be in one
# folder.
proc bitstream_name {name} {
   foreach kind {direct stored} {
      if {[has_part $kind]} { return [file rootname $name]-$kind.bit }
   }
   return $name
}

# Copies a bitstream, with the core's name in its header. The Next firmware
# tells the cores in its flash apart by the design name there, and every core
# on the shell has the same board top. The FPGA does not read the header: 13
# bytes, "a", a length of two bytes, and the design name with a zero byte.
# ISE's Tcl is 8.4, which has no "rb" and "wb" for open.
proc copy_bitstream {from to} {
   global settings board
   set f [open $from r]
   fconfigure $f -translation binary
   set bits [read $f]
   close $f
   if {[string index $bits 13] ne "a"} { error "$from: not a bitstream with a header" }
   binary scan [string range $bits 14 15] S length
   set name [string range $bits 16 [expr {15 + $length}]]
   regsub {^[^.;]+(\.ncd)?} $name "$settings(dir)_$board" name
   set f [open $to w]
   fconfigure $f -translation binary
   puts -nonewline $f [string range $bits 0 13][binary format S [string length $name]]$name
   puts -nonewline $f [string range $bits [expr {16 + $length}] end]
   close $f
}
