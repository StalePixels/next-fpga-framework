-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- HDMI from whole frames in the SRAM ([video] timing = stored). The core sends
-- frames with any timing, and HDMI has 640 x 480 at 60 Hz always:
--
--   shell_store_code   the core's pixels to words, on i_clk
--   shell_store_mem    frames into the SRAM and out of it, on i_clk_ram
--   shell_store_show   words to pixels, and the HDMI timing, on i_clk_hdmi
--
-- with a queue (shell_fifo) between each two. The HUD is on the HDMI picture
-- here, so it stays the same when the core changes its timing. The memory
-- side of the SRAM port is in shell_sram_share. The outputs are those of
-- shell_hdmi, for shell_hdmi_out or shell_hdmi_video_out to encode.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_video_pkg.all;

entity shell_store is
   port (
      -- the core's video
      i_clk      : in  std_logic;
      i_ce_pix   : in  std_logic;
      i_index    : in  std_logic_vector(7 downto 0);
      i_rgb      : in  std_logic_vector(23 downto 0);
      i_hblank   : in  std_logic;
      i_vblank   : in  std_logic;

      -- SRAM, to shell_sram_share
      i_clk_ram  : in  std_logic;
      o_req      : out std_logic;
      o_urgent   : out std_logic;
      o_we       : out std_logic;
      o_addr     : out std_logic_vector(20 downto 0);
      o_din      : out std_logic_vector(15 downto 0);
      i_start    : in  std_logic;
      i_read     : in  std_logic;
      i_dout     : in  std_logic_vector(15 downto 0);

      -- HUD
      i_hud_open : in  std_logic;                       -- a level from any clock
      i_mcu_clk  : in  std_logic;
      i_mcu_we   : in  std_logic;
      i_mcu_addr : in  std_logic_vector(11 downto 0);
      i_mcu_data : in  std_logic_vector(7 downto 0);

      i_clk_hdmi : in  std_logic;
      o_h        : out natural range 0 to HDMI_H_TOTAL - 1;
      o_v        : out natural range 0 to HDMI_V_TOTAL - 1;
      o_hs_0     : out std_logic;
      o_vs_0     : out std_logic;
      o_rgb_1    : out std_logic_vector(23 downto 0);
      o_de_1     : out std_logic;
      o_hs_1     : out std_logic;
      o_vs_1     : out std_logic
   );
end entity;

architecture rtl of shell_store is

   signal c_push   : std_logic;
   signal c_word   : std_logic_vector(17 downto 0);
   signal c_level  : unsigned(10 downto 0);
   signal w_word   : std_logic_vector(17 downto 0);
   signal w_valid  : std_logic;
   signal w_half   : std_logic;
   signal w_pop    : std_logic;
   signal r_push   : std_logic;
   signal r_word   : std_logic_vector(16 downto 0);
   signal r_level  : unsigned(10 downto 0);
   signal s_word   : std_logic_vector(16 downto 0);
   signal s_valid  : std_logic;
   signal s_pop    : std_logic;
   signal ended    : std_logic;
   signal go       : std_logic;

   signal pic      : std_logic_vector(23 downto 0);
   signal mix      : std_logic_vector(23 downto 0);
   signal hblank   : std_logic;
   signal vblank   : std_logic;
   signal hud_open : std_logic;

begin

   code : entity work.shell_store_code
   port map (
      i_clk    => i_clk,
      i_ce_pix => i_ce_pix,
      i_index  => i_index,
      i_rgb    => i_rgb,
      i_hblank => i_hblank,
      i_vblank => i_vblank,
      o_push   => c_push,
      o_word   => c_word,
      i_level  => c_level,
      o_ended  => ended
   );

   to_ram : entity work.shell_fifo
   generic map (WIDTH => 18, COUNTS => true)
   port map (
      i_wclk  => i_clk,
      i_push  => c_push,
      i_word  => c_word,
      o_level => c_level,
      i_rclk  => i_clk_ram,
      i_pop   => w_pop,
      o_word  => w_word,
      o_valid => w_valid,
      o_half  => w_half
   );

   mem : entity work.shell_store_mem
   port map (
      i_clk    => i_clk_ram,
      i_word   => w_word,
      i_valid  => w_valid,
      i_half   => w_half,
      i_ended  => ended,
      o_pop    => w_pop,
      i_go     => go,
      i_level  => r_level,
      o_push   => r_push,
      o_word   => r_word,
      o_req    => o_req,
      o_urgent => o_urgent,
      o_we     => o_we,
      o_addr   => o_addr,
      o_din    => o_din,
      i_start  => i_start,
      i_read   => i_read,
      i_dout   => i_dout
   );

   from_ram : entity work.shell_fifo
   generic map (WIDTH => 17, COUNTS => false)
   port map (
      i_wclk  => i_clk_ram,
      i_push  => r_push,
      i_word  => r_word,
      o_level => r_level,
      i_rclk  => i_clk_hdmi,
      i_pop   => s_pop,
      o_word  => s_word,
      o_valid => s_valid,
      o_half  => open
   );

   show : entity work.shell_store_show
   port map (
      i_clk    => i_clk_hdmi,
      o_go     => go,
      i_word   => s_word,
      i_valid  => s_valid,
      o_pop    => s_pop,
      o_rgb_h  => pic,
      o_hblank => hblank,
      o_vblank => vblank,
      i_rgb_h  => mix,
      o_h      => o_h,
      o_v      => o_v,
      o_hs_0   => o_hs_0,
      o_vs_0   => o_vs_0,
      o_rgb_1  => o_rgb_1,
      o_de_1   => o_de_1,
      o_hs_1   => o_hs_1,
      o_vs_1   => o_vs_1
   );

   hud_sync : entity work.shell_sync
   port map (i_clk => i_clk_hdmi, i_level => i_hud_open, o_level => hud_open);

   hud : entity work.shell_hud
   port map (
      i_clk      => i_clk_hdmi,
      i_ce_pix   => '1',
      i_r        => pic(23 downto 16),
      i_g        => pic(15 downto 8),
      i_b        => pic(7 downto 0),
      i_hblank   => hblank,
      i_vblank   => vblank,
      i_show     => hud_open,
      i_mcu_clk  => i_mcu_clk,
      i_mcu_we   => i_mcu_we,
      i_mcu_addr => i_mcu_addr,
      i_mcu_data => i_mcu_data,
      o_r        => mix(23 downto 16),
      o_g        => mix(15 downto 8),
      o_b        => mix(7 downto 0)
   );

end architecture;
