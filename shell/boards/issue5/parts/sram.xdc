# StalePixels FPGA Framework: Issue 5 timing of the SRAM port's pins.
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Used in a build with the SRAM port. shell_sram takes read data 30 ns or
# more after the clock edge that changes the address:
#
#    5 ns   clock edge to a new level at an address or control pin
#   20 ns   address access time of the slowest chip this allows. The board has
#           an IS61WV204816BLL-10.
#    1 ns   board
#    3 ns   data at the pin to the edge that takes it
#    1 ns   clock uncertainty and skew
#
# A read after a write turns output enable on one clock late. It then has
# 20 ns or more, which allows a chip 10 ns from output enable to data.
#
# Write data and its drive enable go out as write enable falls, 20 ns or more
# before it rises.

set_max_delay -datapath_only 5.000 \
   -from [get_cells -hierarchical -filter {NAME =~ *gen_sram.sram/*pin_*_reg*}] \
   -to [get_ports {ram_addr_o[*] ram_cs_n_o ram_lb_n_o ram_ub_n_o ram_oe_n_o ram_we_n_o}]
set_max_delay -datapath_only 10.000 \
   -from [get_cells -hierarchical -filter {NAME =~ *gen_sram.sram/*pin_*_reg*}] \
   -to [get_ports {ram_data_io[*]}]
set_max_delay -datapath_only 3.000 -from [get_ports {ram_data_io[*]}]
