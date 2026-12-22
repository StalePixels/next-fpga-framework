# StalePixels FPGA Framework: Issue 5 timing of the SD card's pins.
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Used in a build that gives the SD card to the core. The core's SPI clock
# can be up to 12.5 MHz, and the core takes MISO 30 ns or more after it
# lowers the clock:
#
#    9 ns   clock edge to a new level at the pin
#   14 ns   clock to data of a card at default speed
#    1 ns   board
#    6 ns   MISO at the pin to the edge that takes it

set_max_delay -datapath_only 9.000 \
   -from [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ clocks/*/CLKOUT*}]] \
   -to [get_ports {sd_cs0_n_o sd_sclk_o sd_mosi_o}]
set_max_delay -datapath_only 6.000 -from [get_ports sd_miso_i]

# The upstream pin file has no pull-up here on Issue 5. Without a card, the
# pin has no other source of a level.
set_property PULLUP true [get_ports sd_miso_i]
