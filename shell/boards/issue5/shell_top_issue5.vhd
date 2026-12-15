-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Board top for the ZX Spectrum Next KS3 (Issue 5), xc7a35t.
--
-- Ports and pin names follow the upstream zxnext_top_issue5. Only the pins
-- the shell uses are ports here; the rest stay unused.
--
-- Reboot to flash slot 0 uses the upstream flashboot_256 (ICAPE2), on the
-- shell clock.
--
-- VGA on Issue 5 goes through an ADV7125 DAC with 8 bits per channel. Each
-- rgb pin carries two bits per video clock: bit N on the rising edge and bit
-- N+4 on the falling edge. vgaclkn_o clocks the low four bits into a
-- 74ALVC574 latch, and vgaclk_o clocks the DAC. The colour ODDRs run on
-- clk_vga_dac, the video clock delayed 3 ns for the DAC's hold time. The DAC
-- delays colour by one clock, so the syncs pass one extra register. This is
-- the same scheme as the upstream zxnext_top_issue5.
--
-- RGB333 is widened to 8 bits by repeating the three bits: R2 R1 R0 R2 R1 R0
-- R2 R1.

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

use work.core_build_pkg.all;
use work.shell_clocks_pkg.all;

entity shell_top_issue5 is
   port (
      clock_50_i    : in  std_logic;
      btn_reset_n_i : in  std_logic;

      rgb_r_o       : out std_logic_vector(3 downto 0);
      rgb_g_o       : out std_logic_vector(3 downto 0);
      rgb_b_o       : out std_logic_vector(3 downto 0);
      hsync_o       : out std_logic;
      vsync_o       : out std_logic;
      vgaclk_o      : out std_logic;
      vgaclkn_o     : out std_logic
   );
end entity;

architecture rtl of shell_top_issue5 is

   signal clk_core    : std_logic_vector(CORE_CLOCKS - 1 downto 0);
   signal clk_video   : std_logic;
   signal clk_shell   : std_logic;
   signal clk_vga_dac : std_logic;
   signal locked      : std_logic;
   signal shell_reset : std_logic;
   signal reboot      : std_logic;

   signal vga_r       : std_logic_vector(2 downto 0);
   signal vga_g       : std_logic_vector(2 downto 0);
   signal vga_b       : std_logic_vector(2 downto 0);
   signal vga_hsync_n : std_logic;
   signal vga_vsync_n : std_logic;

   signal hsync_n     : std_logic := '1';
   signal vsync_n     : std_logic := '1';
   signal rgb_r8      : std_logic_vector(7 downto 0) := (others => '0');
   signal rgb_g8      : std_logic_vector(7 downto 0) := (others => '0');
   signal rgb_b8      : std_logic_vector(7 downto 0) := (others => '0');

begin

   clocks : entity work.shell_clocks
   port map (
      clk50_i       => clock_50_i,
      clk_core_o    => clk_core,
      clk_shell_o   => clk_shell,
      clk_vga_dac_o => clk_vga_dac,
      locked_o      => locked
   );

   clk_video <= clk_core(0);

   main : entity work.shell_main
   generic map (SHELL_CLK_HZ => SHELL_CLOCK_HZ)
   port map (
      i_clk_core    => clk_core,
      i_clk_shell   => clk_shell,
      i_locked      => locked,
      i_btn_reset_n => btn_reset_n_i,
      o_shell_reset => shell_reset,
      o_reboot      => reboot,
      o_vga_r       => vga_r,
      o_vga_g       => vga_g,
      o_vga_b       => vga_b,
      o_vga_hsync_n => vga_hsync_n,
      o_vga_vsync_n => vga_vsync_n
   );

   fpga_config : entity work.flashboot_256
   port map (
      i_CLK    => clk_shell,
      i_reset  => shell_reset,
      i_start  => reboot,
      i_coreid => "0000"     -- slot 0, the anti-brick core
   );

   -- syncs: one extra register for the DAC's pipeline delay

   process (clk_video)
   begin
      if rising_edge(clk_video) then
         hsync_n <= vga_hsync_n;
         vsync_n <= vga_vsync_n;
      end if;
   end process;

   -- colour: registered on the falling edge, half a clock before the ODDRs
   -- on clk_vga_dac sample it

   process (clk_video)
   begin
      if falling_edge(clk_video) then
         rgb_r8 <= vga_r & vga_r & vga_r(2 downto 1);
         rgb_g8 <= vga_g & vga_g & vga_g(2 downto 1);
         rgb_b8 <= vga_b & vga_b & vga_b(2 downto 1);
      end if;
   end process;

   oddr_vgaclk : ODDR
   generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
   port map (Q => vgaclk_o, C => clk_video, CE => '1', D1 => '1', D2 => '0', R => '0', S => '0');

   oddr_vgaclkn : ODDR
   generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
   port map (Q => vgaclkn_o, C => clk_video, CE => '1', D1 => '0', D2 => '1', R => '0', S => '0');

   oddr_hsync : ODDR
   generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
   port map (Q => hsync_o, C => clk_video, CE => '1', D1 => hsync_n, D2 => hsync_n, R => '0', S => '0');

   oddr_vsync : ODDR
   generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
   port map (Q => vsync_o, C => clk_video, CE => '1', D1 => vsync_n, D2 => vsync_n, R => '0', S => '0');

   gen_rgb : for i in 0 to 3 generate

      oddr_r : ODDR
      generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '0', SRTYPE => "SYNC")
      port map (Q => rgb_r_o(i), C => clk_vga_dac, CE => '1', D1 => rgb_r8(i), D2 => rgb_r8(i + 4), R => '0', S => '0');

      oddr_g : ODDR
      generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '0', SRTYPE => "SYNC")
      port map (Q => rgb_g_o(i), C => clk_vga_dac, CE => '1', D1 => rgb_g8(i), D2 => rgb_g8(i + 4), R => '0', S => '0');

      oddr_b : ODDR
      generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '0', SRTYPE => "SYNC")
      port map (Q => rgb_b_o(i), C => clk_vga_dac, CE => '1', D1 => rgb_b8(i), D2 => rgb_b8(i + 4), R => '0', S => '0');

   end generate;

end architecture;
