-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Board top for the ZX Spectrum Next KS2 (Issue 4), xc7a15t.
--
-- Ports and pin names follow the upstream zxnext_top_issue4. Only the pins
-- the shell uses are ports here; the rest stay unused.
--
-- Reboot to flash slot 0 uses the upstream flashboot_256 (ICAPE2), on the
-- shell clock.

library ieee;
use ieee.std_logic_1164.all;

use work.core_build_pkg.all;
use work.shell_clocks_pkg.all;

entity shell_top_issue4 is
   port (
      clock_50_i    : in  std_logic;
      btn_reset_n_i : in  std_logic;

      rgb_r_o       : out std_logic_vector(2 downto 0);
      rgb_g_o       : out std_logic_vector(2 downto 0);
      rgb_b_o       : out std_logic_vector(2 downto 0);
      hsync_o       : out std_logic;
      vsync_o       : out std_logic
   );
end entity;

architecture rtl of shell_top_issue4 is

   signal clk_core    : std_logic_vector(CORE_CLOCKS - 1 downto 0);
   signal clk_shell   : std_logic;
   signal locked      : std_logic;
   signal shell_reset : std_logic;
   signal reboot      : std_logic;

begin

   clocks : entity work.shell_clocks
   port map (
      clk50_i     => clock_50_i,
      clk_core_o  => clk_core,
      clk_shell_o => clk_shell,
      locked_o    => locked
   );

   main : entity work.shell_main
   generic map (SHELL_CLK_HZ => SHELL_CLOCK_HZ)
   port map (
      i_clk_core    => clk_core,
      i_clk_shell   => clk_shell,
      i_locked      => locked,
      i_btn_reset_n => btn_reset_n_i,
      o_shell_reset => shell_reset,
      o_reboot      => reboot,
      o_vga_r       => rgb_r_o,
      o_vga_g       => rgb_g_o,
      o_vga_b       => rgb_b_o,
      o_vga_hsync_n => hsync_o,
      o_vga_vsync_n => vsync_o
   );

   fpga_config : entity work.flashboot_256
   port map (
      i_CLK    => clk_shell,
      i_reset  => shell_reset,
      i_start  => reboot,
      i_coreid => "0000"     -- slot 0, the anti-brick core
   );

end architecture;
