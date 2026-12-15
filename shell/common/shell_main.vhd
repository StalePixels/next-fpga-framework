-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The board-independent part of the shell: resets, the RESET button, the
-- core, the VGA and HDMI paths, and the idle levels of the board pins the
-- shell does not use yet. VGA takes the top three bits of each of the
-- core's colour channels (RGB333). HDMI takes all 24 bits. Each board top wraps this with its clock module,
-- its ICAP reboot logic and its pins.
--
-- The core is held in reset until the clock module locks, and for
-- RESET_PULSE_MS after a short press of RESET. o_reboot rises after a long
-- press; the board top then reboots the FPGA from flash slot 0.

library ieee;
use ieee.std_logic_1164.all;

use work.core_build_pkg.all;
use work.shell_pins_pkg.all;

entity shell_main is
   generic (
      SHELL_CLK_HZ  : positive
   );
   port (
      i_clk_core    : in  std_logic_vector(CORE_CLOCKS - 1 downto 0);
      i_clk_shell   : in  std_logic;
      i_clk_hdmi    : in  std_logic;
      i_locked      : in  std_logic;
      i_btn_reset_n : in  std_logic;

      o_shell_reset : out std_logic;   -- on i_clk_shell
      o_reboot      : out std_logic;   -- on i_clk_shell

      -- VGA, on i_clk_core(0)
      o_vga_r       : out std_logic_vector(2 downto 0);
      o_vga_g       : out std_logic_vector(2 downto 0);
      o_vga_b       : out std_logic_vector(2 downto 0);
      o_vga_hsync_n : out std_logic;
      o_vga_vsync_n : out std_logic;

      -- HDMI TMDS symbols, on i_clk_hdmi, for the board's serialiser
      o_tmds_r      : out std_logic_vector(9 downto 0);
      o_tmds_g      : out std_logic_vector(9 downto 0);
      o_tmds_b      : out std_logic_vector(9 downto 0);

      -- every other output and bidirectional board pin
      o_board       : out board_out_t
   );
end entity;

architecture rtl of shell_main is

   signal not_locked     : std_logic;
   signal shell_reset    : std_logic;
   signal button_reset   : std_logic;
   signal core_reset_req : std_logic;
   signal core_reset     : std_logic;

   signal ce_pix         : std_logic;
   signal r, g, b        : std_logic_vector(7 downto 0);
   signal hsync, vsync   : std_logic;
   signal hblank, vblank : std_logic;

begin

   not_locked <= not i_locked;

   shell_reset_sync : entity work.shell_sync
   generic map (INIT => '1')
   port map (
      i_clk   => i_clk_shell,
      i_level => not_locked,
      o_level => shell_reset
   );

   o_shell_reset <= shell_reset;

   reset_button : entity work.shell_reset_button
   generic map (CLK_HZ => SHELL_CLK_HZ)
   port map (
      i_clk        => i_clk_shell,
      i_reset      => shell_reset,
      i_button_n   => i_btn_reset_n,
      o_core_reset => button_reset,
      o_reboot     => o_reboot
   );

   core_reset_req <= not_locked or button_reset;

   core_reset_sync : entity work.shell_sync
   generic map (INIT => '1')
   port map (
      i_clk   => i_clk_core(0),
      i_level => core_reset_req,
      o_level => core_reset
   );

   core : entity work.core_top
   port map (
      clk    => i_clk_core,
      reset  => core_reset,
      ce_pix => ce_pix,
      R      => r,
      G      => g,
      B      => b,
      HSync  => hsync,
      VSync  => vsync,
      HBlank => hblank,
      VBlank => vblank
   );

   vga : entity work.shell_vga
   port map (
      i_clk     => i_clk_core(0),
      i_ce_pix  => ce_pix,
      i_r       => r(7 downto 5),
      i_g       => g(7 downto 5),
      i_b       => b(7 downto 5),
      i_hsync   => hsync,
      i_vsync   => vsync,
      i_hblank  => hblank,
      i_vblank  => vblank,
      o_r       => o_vga_r,
      o_g       => o_vga_g,
      o_b       => o_vga_b,
      o_hsync_n => o_vga_hsync_n,
      o_vsync_n => o_vga_vsync_n
   );

   hdmi : entity work.shell_hdmi
   port map (
      i_clk      => i_clk_core(0),
      i_ce_pix   => ce_pix,
      i_r        => r,
      i_g        => g,
      i_b        => b,
      i_hblank   => hblank,
      i_vblank   => vblank,
      i_clk_hdmi => i_clk_hdmi,
      o_tmds_r   => o_tmds_r,
      o_tmds_g   => o_tmds_g,
      o_tmds_b   => o_tmds_b
   );

   o_board <= BOARD_OUT_IDLE;

end architecture;
