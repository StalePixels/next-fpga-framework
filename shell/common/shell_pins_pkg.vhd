-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The board's pins, as one set for all three boards. Each board top maps
-- its pins onto a board_in_t, which the inner shell (shell_main) reads, and
-- maps the board_out_t that shell_main drives onto its pins. A board top
-- drops outputs its board does not have, and gives '0' for inputs its
-- board does not have.
--
-- A pin the upstream top level can release has an _o (level) and an _oe
-- (drive enable) field; the board top drives _o when _oe is '1' and high-Z
-- otherwise. Group enables (bus_addr_oe, bus_ctrl_oe and so on) follow the
-- upstream top, which releases those pins together.
--
-- BOARD_OUT_IDLE is the level the upstream zxnext_top_issue2, _issue4 and
-- _issue5 declare for each pin, which is also what they drive while the
-- function behind the pin is inactive: chip selects and strobes high,
-- open-drain and shared lines released.
--
-- Board differences, handled in the board tops:
--   ram_addr      Issue 2 uses bits 18:0, Issue 4 bits 19:0, Issue 5 all
--   ram_ce_n      Issue 2: four chip selects. Issue 4 and 5: bit 0 is
--                 ram_cs_n.
--   ram_lb_n, ram_ub_n, esp_cts_n, adc_control, extras, extras_2, extras_3
--                 Issue 4 and 5 only
--   bus_p3_*      Issue 5 only
--   bus_int_n     Issue 2: bidirectional pin. Issue 4 and 5: output pin.
--   esp_rtr_n, xadc_*, extras_2_i, extras_3_i
--                 Issue 4 and 5 only
--
-- board_in_t has every input pin and the input side of every
-- bidirectional pin (the _i fields). The dedicated XADC analogue inputs
-- XADC_VP and XADC_VN are not in it: only an XADC primitive can use them.

library ieee;
use ieee.std_logic_1164.all;

package shell_pins_pkg is

   type board_out_t is record
      -- SRAM
      ram_addr       : std_logic_vector(20 downto 0);
      ram_data_o     : std_logic_vector(15 downto 0);
      ram_data_oe    : std_logic;
      ram_oe_n       : std_logic;
      ram_we_n       : std_logic;
      ram_ce_n       : std_logic_vector(3 downto 0);
      ram_lb_n       : std_logic;
      ram_ub_n       : std_logic;

      -- PS/2
      ps2_clk_o      : std_logic;
      ps2_clk_oe     : std_logic;
      ps2_data_o     : std_logic;
      ps2_data_oe    : std_logic;
      ps2_pin6_o     : std_logic;
      ps2_pin6_oe    : std_logic;
      ps2_pin2_o     : std_logic;
      ps2_pin2_oe    : std_logic;

      -- SD card
      sd_cs0_n       : std_logic;
      sd_cs1_n       : std_logic;
      sd_sclk        : std_logic;
      sd_mosi        : std_logic;

      -- flash
      flash_cs_n     : std_logic;
      flash_sclk     : std_logic;
      flash_mosi     : std_logic;
      flash_wp       : std_logic;
      flash_hold     : std_logic;

      -- joystick
      joyp7          : std_logic;
      joysel         : std_logic;

      -- audio, tape
      audioext_l     : std_logic;
      audioext_r     : std_logic;
      audioint       : std_logic;
      mic_port       : std_logic;

      -- matrix keyboard rows
      keyb_row_o     : std_logic_vector(7 downto 0);
      keyb_row_oe    : std_logic_vector(7 downto 0);

      -- expansion bus
      bus_rst_n_o    : std_logic;
      bus_rst_n_oe   : std_logic;
      bus_clk35      : std_logic;
      bus_addr_o     : std_logic_vector(15 downto 0);
      bus_addr_oe    : std_logic;
      bus_data_o     : std_logic_vector(7 downto 0);
      bus_data_oe    : std_logic;
      bus_int_n_o    : std_logic;
      bus_int_n_oe   : std_logic;
      bus_ramcs_o    : std_logic;
      bus_ramcs_oe   : std_logic;
      bus_halt_n     : std_logic;
      bus_iorq_n     : std_logic;
      bus_m1_n       : std_logic;
      bus_mreq_n     : std_logic;
      bus_rd_n       : std_logic;
      bus_wr_n       : std_logic;
      bus_ctrl_oe    : std_logic;   -- iorq, m1, mreq, rd, wr
      bus_rfsh_n     : std_logic;
      bus_busack_n   : std_logic;
      bus_y          : std_logic;
      bus_p3_mtr_n   : std_logic;
      bus_p3_drd_n   : std_logic;
      bus_p3_dwr_n   : std_logic;

      -- I2C (RTC and HDMI)
      i2c_scl_o      : std_logic;
      i2c_scl_oe     : std_logic;
      i2c_sda_o      : std_logic;
      i2c_sda_oe     : std_logic;

      -- ESP
      esp_gpio0_o    : std_logic;
      esp_gpio0_oe   : std_logic;
      esp_gpio2_o    : std_logic;
      esp_gpio2_oe   : std_logic;
      esp_tx         : std_logic;
      esp_cts_n      : std_logic;

      -- Pi accelerator GPIO
      accel_o        : std_logic_vector(27 downto 0);
      accel_oe       : std_logic_vector(27 downto 0);

      -- spare pins
      adc_control_o  : std_logic;
      adc_control_oe : std_logic;
      extras_o       : std_logic;
      extras_oe      : std_logic;
      extras_2_o     : std_logic;
      extras_2_oe    : std_logic;
      extras_3_o     : std_logic;
      extras_3_oe    : std_logic;
   end record;

   type board_in_t is record
      -- SRAM
      ram_data_i      : std_logic_vector(15 downto 0);

      -- PS/2
      ps2_clk_i       : std_logic;
      ps2_data_i      : std_logic;
      ps2_pin6_i      : std_logic;
      ps2_pin2_i      : std_logic;

      -- SD card, flash
      sd_miso         : std_logic;
      flash_miso      : std_logic;

      -- joystick
      joyp1           : std_logic;
      joyp2           : std_logic;
      joyp3           : std_logic;
      joyp4           : std_logic;
      joyp6           : std_logic;
      joyp9           : std_logic;

      -- tape
      ear_port        : std_logic;

      -- buttons
      btn_divmmc_n    : std_logic;
      btn_multiface_n : std_logic;
      btn_reset_n     : std_logic;

      -- matrix keyboard columns
      keyb_col        : std_logic_vector(6 downto 0);

      -- expansion bus
      bus_rst_n_i     : std_logic;
      bus_data_i      : std_logic_vector(7 downto 0);
      bus_int_n_i     : std_logic;
      bus_int_in      : std_logic;
      bus_nmi_n       : std_logic;
      bus_ramcs_i     : std_logic;
      bus_romcs       : std_logic;
      bus_wait_n      : std_logic;
      bus_rd_n_i      : std_logic;
      bus_busreq_n    : std_logic;
      bus_iorqula_n   : std_logic;

      -- I2C
      i2c_scl_i       : std_logic;
      i2c_sda_i       : std_logic;

      -- ESP
      esp_gpio0_i     : std_logic;
      esp_gpio2_i     : std_logic;
      esp_rx          : std_logic;
      esp_rtr_n       : std_logic;

      -- Pi accelerator GPIO
      accel_i         : std_logic_vector(27 downto 0);

      -- XADC auxiliary analogue inputs, spare pins
      xadc_15p        : std_logic;
      xadc_15n        : std_logic;
      xadc_7p         : std_logic;
      xadc_7n         : std_logic;
      extras_2_i      : std_logic;
      extras_3_i      : std_logic;
   end record;

   constant BOARD_OUT_IDLE : board_out_t := (
      ram_addr       => (others => '0'),
      ram_data_o     => (others => '0'),
      ram_data_oe    => '0',
      ram_oe_n       => '1',
      ram_we_n       => '1',
      ram_ce_n       => (others => '1'),
      ram_lb_n       => '1',
      ram_ub_n       => '1',

      ps2_clk_o      => '0',
      ps2_clk_oe     => '0',
      ps2_data_o     => '0',
      ps2_data_oe    => '0',
      ps2_pin6_o     => '0',
      ps2_pin6_oe    => '0',
      ps2_pin2_o     => '0',
      ps2_pin2_oe    => '0',

      sd_cs0_n       => '1',
      sd_cs1_n       => '1',
      sd_sclk        => '0',
      sd_mosi        => '0',

      flash_cs_n     => '1',
      flash_sclk     => '0',
      flash_mosi     => '0',
      flash_wp       => '0',
      flash_hold     => '1',

      joyp7          => '1',
      joysel         => '0',

      audioext_l     => '0',
      audioext_r     => '0',
      audioint       => '0',
      mic_port       => '0',

      keyb_row_o     => (others => '0'),
      keyb_row_oe    => (others => '0'),

      bus_rst_n_o    => '0',
      bus_rst_n_oe   => '0',
      bus_clk35      => '1',
      bus_addr_o     => (others => '0'),
      bus_addr_oe    => '0',
      bus_data_o     => (others => '0'),
      bus_data_oe    => '0',
      bus_int_n_o    => '0',
      bus_int_n_oe   => '0',
      bus_ramcs_o    => '0',
      bus_ramcs_oe   => '0',
      bus_halt_n     => '1',
      bus_iorq_n     => '1',
      bus_m1_n       => '1',
      bus_mreq_n     => '1',
      bus_rd_n       => '1',
      bus_wr_n       => '1',
      bus_ctrl_oe    => '1',
      bus_rfsh_n     => '1',
      bus_busack_n   => '1',
      bus_y          => '1',
      bus_p3_mtr_n   => '1',
      bus_p3_drd_n   => '1',
      bus_p3_dwr_n   => '1',

      i2c_scl_o      => '0',
      i2c_scl_oe     => '0',
      i2c_sda_o      => '0',
      i2c_sda_oe     => '0',

      esp_gpio0_o    => '0',
      esp_gpio0_oe   => '0',
      esp_gpio2_o    => '0',
      esp_gpio2_oe   => '0',
      esp_tx         => '1',
      esp_cts_n      => '1',

      accel_o        => (others => '0'),
      accel_oe       => (others => '0'),

      adc_control_o  => '0',
      adc_control_oe => '0',
      extras_o       => '0',
      extras_oe      => '0',
      extras_2_o     => '0',
      extras_2_oe    => '0',
      extras_3_o     => '0',
      extras_3_oe    => '0'
   );

end package;
