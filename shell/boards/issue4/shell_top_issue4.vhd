-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- Board top for the ZX Spectrum Next KS2 (Issue 4), xc7a15t.
--
-- The port names are the names in the pin file, shell_issue4.xdc. Every pin
-- goes to the inner shell: inputs in a board_in_t, outputs from the
-- board_out_t it drives (shell_pins_pkg). Cores never see pins.
--
-- ps2_clk_io and ps2_data_io, the bidirectional pins whose input side the
-- shell reads, have an explicit IOBUF each: with the output held off, ISE
-- cannot find the pad net of an inferred IOBUF by name.
--
-- XADC_VP and XADC_VN are not ports: they are dedicated analogue pins that
-- only an XADC primitive can use.
--
-- shell_reboot_a7 loads flash slot 0, on the shell clock. The HDMI serialiser
-- is hdmi_out_xilinx_a7: ODDR on the serialiser clock.

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

use work.core_build_pkg.all;
use work.shell_clocks_pkg.all;
use work.shell_pins_pkg.all;
use work.shell_parts_pkg.all;

entity shell_top_issue4 is
   port (
      -- clock and buttons, low while pressed
      clock_50_i        : in    std_logic;
      btn_reset_n_i     : in    std_logic;
      btn_divmmc_n_i    : in    std_logic;
      btn_multiface_n_i : in    std_logic;

      -- matrix keyboard
      keyb_row_o        : out   std_logic_vector(7 downto 0);
      keyb_col_i        : in    std_logic_vector(6 downto 0);

      -- PS/2 socket
      ps2_clk_io        : inout std_logic;
      ps2_data_io       : inout std_logic;
      ps2_pin6_io       : inout std_logic;
      ps2_pin2_io       : inout std_logic;

      -- pad sockets
      joysel_o          : out   std_logic;
      joyp1_i           : in    std_logic;
      joyp2_i           : in    std_logic;
      joyp3_i           : in    std_logic;
      joyp4_i           : in    std_logic;
      joyp6_i           : in    std_logic;
      joyp7_o           : out   std_logic;
      joyp9_i           : in    std_logic;

      -- VGA
      hsync_o           : out   std_logic;
      vsync_o           : out   std_logic;
      rgb_r_o           : out   std_logic_vector(2 downto 0);
      rgb_g_o           : out   std_logic_vector(2 downto 0);
      rgb_b_o           : out   std_logic_vector(2 downto 0);

      -- HDMI
      hdmi_p_o          : out   std_logic_vector(3 downto 0);
      hdmi_n_o          : out   std_logic_vector(3 downto 0);

      -- audio and tape
      audioext_l_o      : out   std_logic;
      audioext_r_o      : out   std_logic;
      audioint_o        : out   std_logic;
      ear_port_i        : in    std_logic;
      mic_port_o        : out   std_logic;

      -- SRAM
      ram_addr_o        : out   std_logic_vector(19 downto 0);
      ram_data_io       : inout std_logic_vector(15 downto 0);
      ram_cs_n_o        : out   std_logic;
      ram_oe_n_o        : out   std_logic;
      ram_we_n_o        : out   std_logic;
      ram_lb_n_o        : out   std_logic;
      ram_ub_n_o        : out   std_logic;

      -- SD card
      sd_cs0_n_o        : out   std_logic;
      sd_cs1_n_o        : out   std_logic;
      sd_sclk_o         : out   std_logic;
      sd_mosi_o         : out   std_logic;
      sd_miso_i         : in    std_logic;

      -- configuration flash
      flash_cs_n_o      : out   std_logic;
      flash_sclk_o      : out   std_logic;
      flash_mosi_o      : out   std_logic;
      flash_miso_i      : in    std_logic;
      flash_wp_o        : out   std_logic;
      flash_hold_o      : out   std_logic;

      -- I2C
      i2c_scl_io        : inout std_logic;
      i2c_sda_io        : inout std_logic;

      -- ESP module
      esp_tx_o          : out   std_logic;
      esp_rx_i          : in    std_logic;
      esp_cts_n_o       : out   std_logic;
      esp_rtr_n_i       : in    std_logic;
      esp_gpio0_io      : inout std_logic;
      esp_gpio2_io      : inout std_logic;

      -- Pi accelerator header
      accel_io          : inout std_logic_vector(27 downto 0);

      -- expansion bus
      bus_addr_o        : out   std_logic_vector(15 downto 0);
      bus_data_io       : inout std_logic_vector(7 downto 0);
      bus_clk35_o       : out   std_logic;
      bus_rst_n_io      : inout std_logic;
      bus_m1_n_o        : out   std_logic;
      bus_mreq_n_o      : out   std_logic;
      bus_iorq_n_o      : out   std_logic;
      bus_rd_n_io       : inout std_logic;
      bus_wr_n_o        : out   std_logic;
      bus_rfsh_n_o      : out   std_logic;
      bus_halt_n_o      : out   std_logic;
      bus_wait_n_i      : in    std_logic;
      bus_int_n_o       : out   std_logic;
      bus_int_in_i      : in    std_logic;
      bus_nmi_n_i       : in    std_logic;
      bus_busreq_n_i    : in    std_logic;
      bus_busack_n_o    : out   std_logic;
      bus_romcs_i       : in    std_logic;
      bus_ramcs_io      : inout std_logic;
      bus_iorqula_n_i   : in    std_logic;
      bus_y_o           : out   std_logic;

      -- XADC inputs and spare pins
      XADC_7P           : in    std_logic;
      XADC_7N           : in    std_logic;
      XADC_15P          : in    std_logic;
      XADC_15N          : in    std_logic;
      adc_control_o     : out   std_logic;
      extras_o          : out   std_logic;
      extras_2_io       : inout std_logic;
      extras_3_io       : inout std_logic
   );
end entity;

architecture rtl of shell_top_issue4 is

   signal clk_core    : std_logic_vector(CORE_CLOCKS - 1 downto 0);
   signal clk_shell   : std_logic;
   signal clk_hdmi    : std_logic;
   signal clk_tmds    : std_logic;
   signal locked      : std_logic;
   signal shell_reset : std_logic;
   signal reboot      : std_logic;

   signal tmds_r      : std_logic_vector(9 downto 0);
   signal tmds_g      : std_logic_vector(9 downto 0);
   signal tmds_b      : std_logic_vector(9 downto 0);
   signal board_in    : board_in_t;
   signal ps2_clk_io_t : std_logic;
   signal ps2_clk_io_in : std_logic;
   signal ps2_data_io_t : std_logic;
   signal ps2_data_io_in : std_logic;
   signal board       : board_out_t;

begin

   clocks : entity work.shell_clocks
   port map (
      clk50_i       => clock_50_i,
      clk_core_o    => clk_core,
      clk_shell_o   => clk_shell,
      clk_hdmi_o    => clk_hdmi,
      clk_tmds_o    => clk_tmds,
      locked_o      => locked
   );

   main : entity work.shell_main
   generic map (SHELL_CLK_HZ => SHELL_CLOCK_HZ, BOARD => 4)
   port map (
      i_clk_core    => clk_core,
      i_clk_shell   => clk_shell,
      i_clk_hdmi    => clk_hdmi,
      i_locked      => locked,
      i_board       => board_in,
      o_shell_reset => shell_reset,
      o_reboot      => reboot,
      o_vga_r       => rgb_r_o,
      o_vga_g       => rgb_g_o,
      o_vga_b       => rgb_b_o,
      o_vga_hsync_n => hsync_o,
      o_vga_vsync_n => vsync_o,
      o_tmds_r      => tmds_r,
      o_tmds_g      => tmds_g,
      o_tmds_b      => tmds_b,
      o_board       => board
   );

   -- flash slot 0 is at address 0: the anti-brick core
   reboot_fpga : entity work.shell_reboot_a7
   port map (
      i_clk   => clk_shell,
      i_reset => shell_reset,
      i_start => reboot
   );

   -- HDMI serialiser
   gen_hdmi : if HDMI_OUT generate
      hdmi_out : entity work.hdmi_out_xilinx_a7
      port map (
         clock_pixel_i  => clk_hdmi,
         clock_tdms_i   => clk_tmds,
         clock_tdms_n_i => '0',
         red_i          => tmds_r,
         green_i        => tmds_g,
         blue_i         => tmds_b,
         tmds_out_p     => hdmi_p_o,
         tmds_out_n     => hdmi_n_o
      );
   end generate;

   -- no HDMI: the TMDS pins are released
   gen_no_hdmi : if not HDMI_OUT generate
      gen_pair : for i in 0 to 3 generate
         pair : OBUFTDS
         port map (I => '0', T => '1', O => hdmi_p_o(i), OB => hdmi_n_o(i));
      end generate;
   end generate;

   -- input pins
   board_in.ram_data_i      <= ram_data_io;
   board_in.ps2_clk_i       <= ps2_clk_io_in;
   board_in.ps2_data_i      <= ps2_data_io_in;
   board_in.ps2_pin6_i      <= ps2_pin6_io;
   board_in.ps2_pin2_i      <= ps2_pin2_io;
   board_in.sd_miso         <= sd_miso_i;
   board_in.flash_miso      <= flash_miso_i;
   board_in.joyp1           <= joyp1_i;
   board_in.joyp2           <= joyp2_i;
   board_in.joyp3           <= joyp3_i;
   board_in.joyp4           <= joyp4_i;
   board_in.joyp6           <= joyp6_i;
   board_in.joyp9           <= joyp9_i;
   board_in.ear_port        <= ear_port_i;
   board_in.btn_divmmc_n    <= btn_divmmc_n_i;
   board_in.btn_multiface_n <= btn_multiface_n_i;
   board_in.btn_reset_n     <= btn_reset_n_i;
   board_in.keyb_col        <= keyb_col_i;
   board_in.bus_rst_n_i     <= bus_rst_n_io;
   board_in.bus_data_i      <= bus_data_io;
   board_in.bus_int_in      <= bus_int_in_i;
   board_in.bus_nmi_n       <= bus_nmi_n_i;
   board_in.bus_ramcs_i     <= bus_ramcs_io;
   board_in.bus_romcs       <= bus_romcs_i;
   board_in.bus_wait_n      <= bus_wait_n_i;
   board_in.bus_rd_n_i      <= bus_rd_n_io;
   board_in.bus_busreq_n    <= bus_busreq_n_i;
   board_in.bus_iorqula_n   <= bus_iorqula_n_i;
   board_in.i2c_scl_i       <= i2c_scl_io;
   board_in.i2c_sda_i       <= i2c_sda_io;
   board_in.esp_gpio0_i     <= esp_gpio0_io;
   board_in.esp_gpio2_i     <= esp_gpio2_io;
   board_in.esp_rx          <= esp_rx_i;
   board_in.esp_rtr_n       <= esp_rtr_n_i;
   board_in.accel_i         <= accel_io;
   board_in.xadc_15p        <= XADC_15P;
   board_in.xadc_15n        <= XADC_15N;
   board_in.xadc_7p         <= XADC_7P;
   board_in.xadc_7n         <= XADC_7N;
   board_in.extras_2_i      <= extras_2_io;
   board_in.extras_3_i      <= extras_3_io;
   board_in.bus_int_n_i     <= '0';   -- not on this board

   -- output and bidirectional pins
   ram_addr_o     <= board.ram_addr(19 downto 0);
   ram_data_io    <= board.ram_data_o when board.ram_data_oe = '1' else (others => 'Z');
   ram_lb_n_o     <= board.ram_lb_n;
   ram_ub_n_o     <= board.ram_ub_n;
   ram_oe_n_o     <= board.ram_oe_n;
   ram_we_n_o     <= board.ram_we_n;
   ram_cs_n_o     <= board.ram_ce_n(0);
   ps2_clk_io_t <= not board.ps2_clk_oe;
   ps2_clk_io_buf : IOBUF port map (I => board.ps2_clk_o, T => ps2_clk_io_t, O => ps2_clk_io_in, IO => ps2_clk_io);
   ps2_data_io_t <= not board.ps2_data_oe;
   ps2_data_io_buf : IOBUF port map (I => board.ps2_data_o, T => ps2_data_io_t, O => ps2_data_io_in, IO => ps2_data_io);
   ps2_pin6_io    <= board.ps2_pin6_o when board.ps2_pin6_oe = '1' else 'Z';
   ps2_pin2_io    <= board.ps2_pin2_o when board.ps2_pin2_oe = '1' else 'Z';
   sd_cs0_n_o     <= board.sd_cs0_n;
   sd_cs1_n_o     <= board.sd_cs1_n;
   sd_sclk_o      <= board.sd_sclk;
   sd_mosi_o      <= board.sd_mosi;
   flash_cs_n_o   <= board.flash_cs_n;
   flash_sclk_o   <= board.flash_sclk;
   flash_mosi_o   <= board.flash_mosi;
   flash_wp_o     <= board.flash_wp;
   flash_hold_o   <= board.flash_hold;
   joyp7_o        <= board.joyp7;
   joysel_o       <= board.joysel;
   audioext_l_o   <= board.audioext_l;
   audioext_r_o   <= board.audioext_r;
   audioint_o     <= board.audioint;
   mic_port_o     <= board.mic_port;
   gen_keyb_row_o : for i in 0 to 7 generate
      keyb_row_o(i) <= board.keyb_row_o(i) when board.keyb_row_oe(i) = '1' else 'Z';
   end generate;
   bus_rst_n_io   <= board.bus_rst_n_o when board.bus_rst_n_oe = '1' else 'Z';
   bus_clk35_o    <= board.bus_clk35;
   bus_addr_o     <= board.bus_addr_o when board.bus_addr_oe = '1' else (others => 'Z');
   bus_data_io    <= board.bus_data_o when board.bus_data_oe = '1' else (others => 'Z');
   bus_int_n_o    <= board.bus_int_n_o when board.bus_int_n_oe = '1' else 'Z';
   bus_ramcs_io   <= board.bus_ramcs_o when board.bus_ramcs_oe = '1' else 'Z';
   bus_halt_n_o   <= board.bus_halt_n;
   bus_iorq_n_o   <= board.bus_iorq_n when board.bus_ctrl_oe = '1' else 'Z';
   bus_m1_n_o     <= board.bus_m1_n when board.bus_ctrl_oe = '1' else 'Z';
   bus_mreq_n_o   <= board.bus_mreq_n when board.bus_ctrl_oe = '1' else 'Z';
   bus_rd_n_io    <= board.bus_rd_n when board.bus_ctrl_oe = '1' else 'Z';
   bus_wr_n_o     <= board.bus_wr_n when board.bus_ctrl_oe = '1' else 'Z';
   bus_rfsh_n_o   <= board.bus_rfsh_n;
   bus_busack_n_o <= board.bus_busack_n;
   bus_y_o        <= board.bus_y;
   i2c_scl_io     <= board.i2c_scl_o when board.i2c_scl_oe = '1' else 'Z';
   i2c_sda_io     <= board.i2c_sda_o when board.i2c_sda_oe = '1' else 'Z';
   esp_gpio0_io   <= board.esp_gpio0_o when board.esp_gpio0_oe = '1' else 'Z';
   esp_gpio2_io   <= board.esp_gpio2_o when board.esp_gpio2_oe = '1' else 'Z';
   esp_tx_o       <= board.esp_tx;
   esp_cts_n_o    <= board.esp_cts_n;
   gen_accel_io : for i in 0 to 27 generate
      accel_io(i) <= board.accel_o(i) when board.accel_oe(i) = '1' else 'Z';
   end generate;
   adc_control_o  <= board.adc_control_o when board.adc_control_oe = '1' else 'Z';
   extras_o       <= board.extras_o when board.extras_oe = '1' else 'Z';
   extras_2_io    <= board.extras_2_o when board.extras_2_oe = '1' else 'Z';
   extras_3_io    <= board.extras_3_o when board.extras_3_oe = '1' else 'Z';

end architecture;
