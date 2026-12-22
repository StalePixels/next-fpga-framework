# StalePixels FPGA Framework: Issue 5 (xc7a35tcsg324-2) pins, configuration and timing.
# SPDX-License-Identifier: MPL-2.0
#
# One line for each pin of shell_top_issue5, grouped by what it connects to:
# the pin, the I/O standard, then the drive in mA, slew, pull and termination
# where they are not the default.

# Configuration: the bitstream loads from the SPI flash over four data lines,
# with 32-bit addresses, and never falls back to another image.

set_property CONFIG_MODE SPIx4 [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property BITSTREAM.CONFIG.SPI_32BIT_ADDR YES [current_design]
set_property BITSTREAM.CONFIG.SPI_FALL_EDGE YES [current_design]
set_property BITSTREAM.CONFIG.CONFIGRATE 40 [current_design]
set_property BITSTREAM.CONFIG.CONFIGFALLBACK DISABLE [current_design]
set_property BITSTREAM.CONFIG.NEXT_CONFIG_REBOOT DISABLE [current_design]

# No internal pull on the configuration pins
set_property BITSTREAM.CONFIG.PROGPIN PULLNONE [current_design]
set_property BITSTREAM.CONFIG.INITPIN PULLNONE [current_design]
set_property BITSTREAM.CONFIG.M0PIN PULLNONE [current_design]
set_property BITSTREAM.CONFIG.M1PIN PULLNONE [current_design]
set_property BITSTREAM.CONFIG.M2PIN PULLNONE [current_design]

set_property BITSTREAM.GENERAL.XADCENHANCEDLINEARITY ON [current_design]

# Board clock, 50 MHz

set_property -dict {PACKAGE_PIN T5  IOSTANDARD LVCMOS33} [get_ports clock_50_i]

# Buttons, low while pressed

set_property -dict {PACKAGE_PIN V9  IOSTANDARD LVCMOS33 PULLUP true} [get_ports btn_reset_n_i]
set_property -dict {PACKAGE_PIN T9  IOSTANDARD LVCMOS33 PULLUP true} [get_ports btn_divmmc_n_i]
set_property -dict {PACKAGE_PIN T8  IOSTANDARD LVCMOS33 PULLUP true} [get_ports btn_multiface_n_i]

# Matrix keyboard: the FPGA pulls one row low and reads the columns

set_property -dict {PACKAGE_PIN J14 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[0]}]
set_property -dict {PACKAGE_PIN M16 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[1]}]
set_property -dict {PACKAGE_PIN M13 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[2]}]
set_property -dict {PACKAGE_PIN N16 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[3]}]
set_property -dict {PACKAGE_PIN K16 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[4]}]
set_property -dict {PACKAGE_PIN K15 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[5]}]
set_property -dict {PACKAGE_PIN K13 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[6]}]
set_property -dict {PACKAGE_PIN J15 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports {keyb_row_o[7]}]
set_property -dict {PACKAGE_PIN R8  IOSTANDARD LVTTL PULLUP true}         [get_ports {keyb_col_i[0]}]
set_property -dict {PACKAGE_PIN R7  IOSTANDARD LVTTL PULLUP true}         [get_ports {keyb_col_i[1]}]
set_property -dict {PACKAGE_PIN T6  IOSTANDARD LVTTL PULLUP true}         [get_ports {keyb_col_i[2]}]
set_property -dict {PACKAGE_PIN V7  IOSTANDARD LVTTL PULLUP true}         [get_ports {keyb_col_i[3]}]
set_property -dict {PACKAGE_PIN U6  IOSTANDARD LVTTL PULLUP true}         [get_ports {keyb_col_i[4]}]
set_property -dict {PACKAGE_PIN T18 IOSTANDARD LVTTL PULLUP true}         [get_ports {keyb_col_i[5]}]
set_property -dict {PACKAGE_PIN R17 IOSTANDARD LVTTL PULLUP true}         [get_ports {keyb_col_i[6]}]

# PS/2 socket: the first pair of pins, then the second

set_property -dict {PACKAGE_PIN N5  IOSTANDARD LVCMOS33 DRIVE 16 PULLUP true} [get_ports ps2_clk_io]
set_property -dict {PACKAGE_PIN N6  IOSTANDARD LVCMOS33 DRIVE 16 PULLUP true} [get_ports ps2_data_io]
set_property -dict {PACKAGE_PIN L6  IOSTANDARD LVCMOS33 DRIVE 16 PULLUP true} [get_ports ps2_pin6_io]
set_property -dict {PACKAGE_PIN M6  IOSTANDARD LVCMOS33 DRIVE 16 PULLUP true} [get_ports ps2_pin2_io]

# Pad sockets: the inputs of both come through one multiplexer

set_property -dict {PACKAGE_PIN U14 IOSTANDARD LVTTL DRIVE 4} [get_ports joysel_o]
set_property -dict {PACKAGE_PIN T13 IOSTANDARD LVTTL}         [get_ports joyp1_i]
set_property -dict {PACKAGE_PIN R12 IOSTANDARD LVTTL}         [get_ports joyp2_i]
set_property -dict {PACKAGE_PIN V16 IOSTANDARD LVTTL}         [get_ports joyp3_i]
set_property -dict {PACKAGE_PIN U17 IOSTANDARD LVTTL}         [get_ports joyp4_i]
set_property -dict {PACKAGE_PIN V15 IOSTANDARD LVTTL}         [get_ports joyp6_i]
set_property -dict {PACKAGE_PIN R13 IOSTANDARD LVTTL DRIVE 4} [get_ports joyp7_o]
set_property -dict {PACKAGE_PIN V17 IOSTANDARD LVTTL}         [get_ports joyp9_i]

# VGA: an ADV7125 DAC and the latch in front of it. A colour pin carries two
# bits in each video clock, and the last two pins are the DAC's clocks.

set_property -dict {PACKAGE_PIN A13 IOSTANDARD LVCMOS33 DRIVE 8}           [get_ports hsync_o]
set_property -dict {PACKAGE_PIN B13 IOSTANDARD LVCMOS33 DRIVE 8}           [get_ports vsync_o]
set_property -dict {PACKAGE_PIN K1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_r_o[0]}]
set_property -dict {PACKAGE_PIN L4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_r_o[1]}]
set_property -dict {PACKAGE_PIN L3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_r_o[2]}]
set_property -dict {PACKAGE_PIN L5  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_r_o[3]}]
set_property -dict {PACKAGE_PIN K3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_g_o[0]}]
set_property -dict {PACKAGE_PIN K5  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_g_o[1]}]
set_property -dict {PACKAGE_PIN K6  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_g_o[2]}]
set_property -dict {PACKAGE_PIN J5  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_g_o[3]}]
set_property -dict {PACKAGE_PIN J3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_b_o[0]}]
set_property -dict {PACKAGE_PIN J4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_b_o[1]}]
set_property -dict {PACKAGE_PIN H4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_b_o[2]}]
set_property -dict {PACKAGE_PIN G3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports {rgb_b_o[3]}]
set_property -dict {PACKAGE_PIN A3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports vgaclk_o]
set_property -dict {PACKAGE_PIN C2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST} [get_ports vgaclkn_o]

# HDMI: pairs 0 to 2 are data, pair 3 is the clock. The location of the
# positive pin gives that of the negative one.

set_property -dict {PACKAGE_PIN E6  IOSTANDARD TMDS_33} [get_ports {hdmi_p_o[0]}]
set_property -dict {PACKAGE_PIN H14 IOSTANDARD TMDS_33} [get_ports {hdmi_p_o[1]}]
set_property -dict {PACKAGE_PIN H6  IOSTANDARD TMDS_33} [get_ports {hdmi_p_o[2]}]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD TMDS_33} [get_ports {hdmi_p_o[3]}]
set_property -dict {IOSTANDARD TMDS_33}                 [get_ports {hdmi_n_o[0]}]
set_property -dict {IOSTANDARD TMDS_33}                 [get_ports {hdmi_n_o[1]}]
set_property -dict {IOSTANDARD TMDS_33}                 [get_ports {hdmi_n_o[2]}]

# Audio outputs, internal speaker, tape

set_property -dict {PACKAGE_PIN B4  IOSTANDARD LVCMOS33 DRIVE 16}          [get_ports audioext_l_o]
set_property -dict {PACKAGE_PIN A4  IOSTANDARD LVCMOS33 DRIVE 16}          [get_ports audioext_r_o]
set_property -dict {PACKAGE_PIN U16 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports audioint_o]
set_property -dict {PACKAGE_PIN B6  IOSTANDARD LVCMOS33}                   [get_ports ear_port_i]
set_property -dict {PACKAGE_PIN V5  IOSTANDARD LVCMOS33 DRIVE 4}           [get_ports mic_port_o]

# SRAM

set_property -dict {PACKAGE_PIN F1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports ram_cs_n_o]
set_property -dict {PACKAGE_PIN F4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports ram_oe_n_o]
set_property -dict {PACKAGE_PIN M4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports ram_we_n_o]
set_property -dict {PACKAGE_PIN F5  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports ram_lb_n_o]
set_property -dict {PACKAGE_PIN E3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports ram_ub_n_o]
set_property -dict {PACKAGE_PIN C1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[0]}]
set_property -dict {PACKAGE_PIN D2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[1]}]
set_property -dict {PACKAGE_PIN E1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[2]}]
set_property -dict {PACKAGE_PIN F3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[3]}]
set_property -dict {PACKAGE_PIN E2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[4]}]
set_property -dict {PACKAGE_PIN G4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[5]}]
set_property -dict {PACKAGE_PIN J2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[6]}]
set_property -dict {PACKAGE_PIN N2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[7]}]
set_property -dict {PACKAGE_PIN R5  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[8]}]
set_property -dict {PACKAGE_PIN P5  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[9]}]
set_property -dict {PACKAGE_PIN R3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[10]}]
set_property -dict {PACKAGE_PIN P3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[11]}]
set_property -dict {PACKAGE_PIN T3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[12]}]
set_property -dict {PACKAGE_PIN P4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[13]}]
set_property -dict {PACKAGE_PIN R1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[14]}]
set_property -dict {PACKAGE_PIN T1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[15]}]
set_property -dict {PACKAGE_PIN R2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[16]}]
set_property -dict {PACKAGE_PIN P2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[17]}]
set_property -dict {PACKAGE_PIN V2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[18]}]
set_property -dict {PACKAGE_PIN R6  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[19]}]
set_property -dict {PACKAGE_PIN N4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST}             [get_ports {ram_addr_o[20]}]
set_property -dict {PACKAGE_PIN G2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[0]}]
set_property -dict {PACKAGE_PIN G1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[1]}]
set_property -dict {PACKAGE_PIN H2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[2]}]
set_property -dict {PACKAGE_PIN H1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[3]}]
set_property -dict {PACKAGE_PIN U1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[4]}]
set_property -dict {PACKAGE_PIN V1  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[5]}]
set_property -dict {PACKAGE_PIN U2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[6]}]
set_property -dict {PACKAGE_PIN M3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[7]}]
set_property -dict {PACKAGE_PIN D3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[8]}]
set_property -dict {PACKAGE_PIN A5  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[9]}]
set_property -dict {PACKAGE_PIN D4  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[10]}]
set_property -dict {PACKAGE_PIN A6  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[11]}]
set_property -dict {PACKAGE_PIN U9  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[12]}]
set_property -dict {PACKAGE_PIN V6  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[13]}]
set_property -dict {PACKAGE_PIN U7  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[14]}]
set_property -dict {PACKAGE_PIN U3  IOSTANDARD LVCMOS33 DRIVE 8 SLEW FAST PULLUP true} [get_ports {ram_data_io[15]}]

# SD card

set_property -dict {PACKAGE_PIN N1  IOSTANDARD LVCMOS33 DRIVE 4} [get_ports sd_cs0_n_o]
set_property -dict {PACKAGE_PIN K2  IOSTANDARD LVCMOS33 DRIVE 4} [get_ports sd_cs1_n_o]
set_property -dict {PACKAGE_PIN M1  IOSTANDARD LVCMOS33 DRIVE 4} [get_ports sd_sclk_o]
set_property -dict {PACKAGE_PIN M2  IOSTANDARD LVCMOS33 DRIVE 4} [get_ports sd_mosi_o]
set_property -dict {PACKAGE_PIN L1  IOSTANDARD LVCMOS33}         [get_ports sd_miso_i]

# Configuration flash, as an SPI device for the design

set_property -dict {PACKAGE_PIN L13 IOSTANDARD LVCMOS33 DRIVE 4}           [get_ports flash_cs_n_o]
set_property -dict {PACKAGE_PIN D9  IOSTANDARD LVCMOS33 DRIVE 4}           [get_ports flash_sclk_o]
set_property -dict {PACKAGE_PIN K17 IOSTANDARD LVCMOS33 DRIVE 4 SLEW SLOW} [get_ports flash_mosi_o]
set_property -dict {PACKAGE_PIN K18 IOSTANDARD LVCMOS33 PULLUP true}       [get_ports flash_miso_i]
set_property -dict {PACKAGE_PIN L14 IOSTANDARD LVCMOS33 DRIVE 4}           [get_ports flash_wp_o]
set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33 DRIVE 4}           [get_ports flash_hold_o]

# I2C

set_property -dict {PACKAGE_PIN V10 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports i2c_scl_io]
set_property -dict {PACKAGE_PIN V11 IOSTANDARD LVTTL DRIVE 4 PULLUP true} [get_ports i2c_sda_io]

# ESP module

set_property -dict {PACKAGE_PIN V12 IOSTANDARD LVCMOS33 DRIVE 4}             [get_ports esp_tx_o]
set_property -dict {PACKAGE_PIN V14 IOSTANDARD LVCMOS33 PULLUP true}         [get_ports esp_rx_i]
set_property -dict {PACKAGE_PIN T11 IOSTANDARD LVCMOS33 DRIVE 4}             [get_ports esp_cts_n_o]
set_property -dict {PACKAGE_PIN R11 IOSTANDARD LVCMOS33}                     [get_ports esp_rtr_n_i]
set_property -dict {PACKAGE_PIN U12 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports esp_gpio0_io]
set_property -dict {PACKAGE_PIN U13 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports esp_gpio2_io]

# Pi accelerator header

set_property -dict {PACKAGE_PIN H15 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[0]}]
set_property -dict {PACKAGE_PIN G16 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[1]}]
set_property -dict {PACKAGE_PIN R18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[2]}]
set_property -dict {PACKAGE_PIN P17 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[3]}]
set_property -dict {PACKAGE_PIN P18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[4]}]
set_property -dict {PACKAGE_PIN F14 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[5]}]
set_property -dict {PACKAGE_PIN F16 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[6]}]
set_property -dict {PACKAGE_PIN G18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[7]}]
set_property -dict {PACKAGE_PIN H17 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[8]}]
set_property -dict {PACKAGE_PIN H16 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[9]}]
set_property -dict {PACKAGE_PIN N15 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[10]}]
set_property -dict {PACKAGE_PIN J17 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[11]}]
set_property -dict {PACKAGE_PIN F15 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[12]}]
set_property -dict {PACKAGE_PIN E16 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[13]}]
set_property -dict {PACKAGE_PIN N17 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[14]}]
set_property -dict {PACKAGE_PIN M17 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[15]}]
set_property -dict {PACKAGE_PIN G17 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[16]}]
set_property -dict {PACKAGE_PIN M18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[17]}]
set_property -dict {PACKAGE_PIN L18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[18]}]
set_property -dict {PACKAGE_PIN E15 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[19]}]
set_property -dict {PACKAGE_PIN E18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[20]}]
set_property -dict {PACKAGE_PIN B7  IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[21]}]
set_property -dict {PACKAGE_PIN T15 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[22]}]
set_property -dict {PACKAGE_PIN R15 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[23]}]
set_property -dict {PACKAGE_PIN R16 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[24]}]
set_property -dict {PACKAGE_PIN J18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[25]}]
set_property -dict {PACKAGE_PIN F18 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[26]}]
set_property -dict {PACKAGE_PIN T14 IOSTANDARD LVCMOS33 DRIVE 4} [get_ports {accel_io[27]}]

# Expansion bus: address and data

set_property -dict {PACKAGE_PIN A10 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[0]}]
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[1]}]
set_property -dict {PACKAGE_PIN D12 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[2]}]
set_property -dict {PACKAGE_PIN C12 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[3]}]
set_property -dict {PACKAGE_PIN A16 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[4]}]
set_property -dict {PACKAGE_PIN A15 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[5]}]
set_property -dict {PACKAGE_PIN B14 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[6]}]
set_property -dict {PACKAGE_PIN A14 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[7]}]
set_property -dict {PACKAGE_PIN B16 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[8]}]
set_property -dict {PACKAGE_PIN D15 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[9]}]
set_property -dict {PACKAGE_PIN D14 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[10]}]
set_property -dict {PACKAGE_PIN C15 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[11]}]
set_property -dict {PACKAGE_PIN A9  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[12]}]
set_property -dict {PACKAGE_PIN B9  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[13]}]
set_property -dict {PACKAGE_PIN B8  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[14]}]
set_property -dict {PACKAGE_PIN A8  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_addr_o[15]}]
set_property -dict {PACKAGE_PIN D5  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[0]}]
set_property -dict {PACKAGE_PIN C5  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[1]}]
set_property -dict {PACKAGE_PIN C6  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[2]}]
set_property -dict {PACKAGE_PIN D8  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[3]}]
set_property -dict {PACKAGE_PIN C9  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[4]}]
set_property -dict {PACKAGE_PIN C7  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[5]}]
set_property -dict {PACKAGE_PIN D7  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[6]}]
set_property -dict {PACKAGE_PIN C4  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports {bus_data_io[7]}]

# Expansion bus: Z80 control

set_property -dict {PACKAGE_PIN A18 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_clk35_o]
set_property -dict {PACKAGE_PIN U8  IOSTANDARD LVCMOS33 DRIVE 8 PULLUP true} [get_ports bus_rst_n_io]
set_property -dict {PACKAGE_PIN A11 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_m1_n_o]
set_property -dict {PACKAGE_PIN F13 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_mreq_n_o]
set_property -dict {PACKAGE_PIN D13 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_iorq_n_o]
set_property -dict {PACKAGE_PIN C14 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_rd_n_io]
set_property -dict {PACKAGE_PIN B11 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_wr_n_o]
set_property -dict {PACKAGE_PIN B12 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_rfsh_n_o]
set_property -dict {PACKAGE_PIN C17 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_halt_n_o]
set_property -dict {PACKAGE_PIN D17 IOSTANDARD LVCMOS33 PULLUP true}         [get_ports bus_wait_n_i]
set_property -dict {PACKAGE_PIN C16 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_int_n_o]
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33 PULLUP true}         [get_ports bus_int_in_i]
set_property -dict {PACKAGE_PIN B18 IOSTANDARD LVCMOS33}                     [get_ports bus_nmi_n_i]
set_property -dict {PACKAGE_PIN N14 IOSTANDARD LVCMOS33}                     [get_ports bus_busreq_n_i]
set_property -dict {PACKAGE_PIN P15 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports bus_busack_n_o]

# Expansion bus: Spectrum signals

set_property -dict {PACKAGE_PIN D18 IOSTANDARD LVCMOS33}                       [get_ports bus_romcs_i]
set_property -dict {PACKAGE_PIN E17 IOSTANDARD LVCMOS33 DRIVE 4 PULLDOWN true} [get_ports bus_ramcs_io]
set_property -dict {PACKAGE_PIN B17 IOSTANDARD LVCMOS33}                       [get_ports bus_iorqula_n_i]
set_property -dict {PACKAGE_PIN E7  IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true}   [get_ports bus_y_o]
set_property -dict {PACKAGE_PIN T16 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true}   [get_ports bus_p3_mtr_n_o]
set_property -dict {PACKAGE_PIN L16 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true}   [get_ports bus_p3_drd_n_o]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true}   [get_ports bus_p3_dwr_n_o]

# Analogue inputs of the XADC, and the spare pins

set_property -dict {PACKAGE_PIN B1  IOSTANDARD LVCMOS33}                     [get_ports XADC_7P]
set_property -dict {PACKAGE_PIN A1  IOSTANDARD LVCMOS33}                     [get_ports XADC_7N]
set_property -dict {PACKAGE_PIN B3  IOSTANDARD LVCMOS33}                     [get_ports XADC_15P]
set_property -dict {PACKAGE_PIN B2  IOSTANDARD LVCMOS33}                     [get_ports XADC_15N]
set_property -dict {PACKAGE_PIN J13 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports adc_control_o]
set_property -dict {PACKAGE_PIN U11 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports extras_o]
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports extras_2_io]
set_property -dict {PACKAGE_PIN R10 IOSTANDARD LVCMOS33 DRIVE 4 PULLUP true} [get_ports extras_3_io]

# Timing

create_clock -period 20.000 -name clk50 [get_ports clock_50_i]

# Registers named cdc_meta take a value from another clock domain: the
# first register of each two-register synchroniser (shell_sync, the audio
# sample in shell_audio, the download port's address, data and index in
# shell_ioctl).
set_false_path -to [get_cells -hierarchical -filter {NAME =~ *cdc_meta*}]

# Hold margin: the router meets every hold check with 0.1 ns to spare, so
# paths that cross a clock region with a short data path keep real margin.
set_clock_uncertainty -hold 0.100 [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ clocks/*/CLKOUT*}]]

# The key-state table is LUT RAM on purpose (ram_style "distributed" in
# shell_key_table.vhd); methodology check SYNTH-5 reports that choice.
create_waiver -type METHODOLOGY -user shell -id {SYNTH-5} \
   -objects [get_cells -hierarchical -filter {NAME =~ *main/table/*table_reg*}] \
   -description "shell_key_table: LUT RAM by ram_style"

# The microcontroller's register file is LUT RAM on purpose (ram_style
# "distributed" in shell_mcu.vhd); methodology check SYNTH-5 reports that
# choice.
create_waiver -type METHODOLOGY -user shell -id {SYNTH-5} \
   -objects [get_cells -hierarchical -filter {NAME =~ *mcu/rf_reg*}] \
   -description "shell_mcu: register file LUT RAM by ram_style"

# bus_rd_n_io is a bidirectional port. The shell drives it and does not read
# it, so it has an output buffer only: DRC RPBF-3 and methodology check HPDR-1
# report that, for this port alone.
create_waiver -type DRC -user shell -id {RPBF-3} -objects [get_ports bus_rd_n_io] \
   -description "bus_rd_n_io: driven, not read yet"
create_waiver -type METHODOLOGY -user shell -id {HPDR-1} -objects [get_ports bus_rd_n_io] \
   -description "bus_rd_n_io: driven, not read yet"
