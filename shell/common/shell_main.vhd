-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The board-independent part of the shell: resets, the RESET button, the
-- core, the VGA, HDMI and audio paths, and the idle levels of the board
-- pins the shell does not use yet. VGA takes the top three bits of each of
-- the core's colour channels (RGB333). HDMI takes all 24 bits. Audio goes
-- through a delta-sigma DAC on the HDMI pixel clock to the analogue
-- outputs, and to HDMI when HDMI_AUDIO is set; without it, HDMI is DVI.
-- Each board top wraps this with its clock module, its ICAP reboot logic
-- and its pins.
--
-- i_board brings in every input pin. The shell reads only the RESET button
-- so far. ISE reports each field it does not read (Xst:647) and has no way
-- to silence one message; Vivado's report of the same (Synth 8-7129) is
-- lowered to a note in shell/boards/vivado_build.tcl for i_board only.
--
-- The core is held in reset until the clock module locks, and for
-- RESET_PULSE_MS after a short press of RESET. o_reboot rises after a long
-- press; the board top then reboots the FPGA from flash slot 0.

library ieee;
use ieee.std_logic_1164.all;

use work.core_build_pkg.all;
use work.shell_pins_pkg.all;
use work.shell_video_pkg.all;
use work.shell_audio_pkg.all;

entity shell_main is
   generic (
      SHELL_CLK_HZ  : positive
   );
   port (
      i_clk_core    : in  std_logic_vector(CORE_CLOCKS - 1 downto 0);
      i_clk_shell   : in  std_logic;
      i_clk_hdmi    : in  std_logic;
      i_locked      : in  std_logic;

      -- every input pin, and the input side of every bidirectional pin
      i_board       : in  board_in_t;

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
   signal core_reset_req : std_logic := '1';
   signal core_reset     : std_logic;

   signal ce_pix         : std_logic;
   signal r, g, b        : std_logic_vector(7 downto 0);
   signal audio_l        : std_logic_vector(15 downto 0);
   signal audio_r        : std_logic_vector(15 downto 0);
   signal audio_s        : std_logic;
   signal sample_valid   : std_logic;
   signal sample_l       : std_logic_vector(15 downto 0);
   signal sample_r       : std_logic_vector(15 downto 0);
   signal dac_l          : std_logic_vector(15 downto 0) := (others => '0');
   signal dac_r          : std_logic_vector(15 downto 0) := (others => '0');
   signal pin_l, pin_r   : std_logic;

   signal hdmi_h         : natural range 0 to HDMI_H_TOTAL - 1;
   signal hdmi_v         : natural range 0 to HDMI_V_TOTAL - 1;
   signal hdmi_hs_0      : std_logic;
   signal hdmi_vs_0      : std_logic;
   signal hdmi_rgb_1     : std_logic_vector(23 downto 0);
   signal hdmi_de_1      : std_logic;
   signal hdmi_hs_1      : std_logic;
   signal hdmi_vs_1      : std_logic;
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
      i_button_n   => i_board.btn_reset_n,
      o_core_reset => button_reset,
      o_reboot     => o_reboot
   );

   -- one register in the shell clock domain, so the synchroniser below
   -- takes a register output and nothing else
   process (i_clk_shell)
   begin
      if rising_edge(i_clk_shell) then
         core_reset_req <= shell_reset or button_reset;
      end if;
   end process;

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
      VBlank => vblank,
      AUDIO_L => audio_l,
      AUDIO_R => audio_r,
      AUDIO_S => audio_s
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
      o_h        => hdmi_h,
      o_v        => hdmi_v,
      o_hs_0     => hdmi_hs_0,
      o_vs_0     => hdmi_vs_0,
      o_rgb_1    => hdmi_rgb_1,
      o_de_1     => hdmi_de_1,
      o_hs_1     => hdmi_hs_1,
      o_vs_1     => hdmi_vs_1
   );

   gen_hdmi_audio : if HDMI_AUDIO generate
      hdmi_out : entity work.shell_hdmi_out
      port map (
         i_clk          => i_clk_hdmi,
         i_h            => hdmi_h,
         i_v            => hdmi_v,
         i_hs_0         => hdmi_hs_0,
         i_vs_0         => hdmi_vs_0,
         i_rgb_1        => hdmi_rgb_1,
         i_de_1         => hdmi_de_1,
         i_hs_1         => hdmi_hs_1,
         i_vs_1         => hdmi_vs_1,
         i_sample_valid => sample_valid,
         i_sample_l     => sample_l,
         i_sample_r     => sample_r,
         o_tmds_r       => o_tmds_r,
         o_tmds_g       => o_tmds_g,
         o_tmds_b       => o_tmds_b
      );
   end generate;

   gen_dvi : if not HDMI_AUDIO generate
      dvi_out : entity work.shell_dvi_out
      port map (
         i_clk    => i_clk_hdmi,
         i_rgb_1  => hdmi_rgb_1,
         i_de_1   => hdmi_de_1,
         i_hs_1   => hdmi_hs_1,
         i_vs_1   => hdmi_vs_1,
         o_tmds_r => o_tmds_r,
         o_tmds_g => o_tmds_g,
         o_tmds_b => o_tmds_b
      );
   end generate;

   audio : entity work.shell_audio
   port map (
      i_clk      => i_clk_core(0),
      i_audio_l  => audio_l,
      i_audio_r  => audio_r,
      i_audio_s  => audio_s,
      i_clk_hdmi => i_clk_hdmi,
      o_valid    => sample_valid,
      o_l        => sample_l,
      o_r        => sample_r
   );

   process (i_clk_hdmi)
   begin
      if rising_edge(i_clk_hdmi) then
         if sample_valid = '1' then
            dac_l <= sample_l;
            dac_r <= sample_r;
         end if;
      end if;
   end process;

   dac_left : entity work.shell_audio_dac
   port map (i_clk => i_clk_hdmi, i_sample => dac_l, o_pin => pin_l);

   dac_right : entity work.shell_audio_dac
   port map (i_clk => i_clk_hdmi, i_sample => dac_r, o_pin => pin_r);

   process (pin_l, pin_r)
   begin
      o_board            <= BOARD_OUT_IDLE;
      o_board.audioext_l <= pin_l;
      o_board.audioext_r <= pin_r;
   end process;

end architecture;
