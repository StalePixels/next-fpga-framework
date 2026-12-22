-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- HDMI output encoding, after shell_hdmi's timing generator and line
-- buffers. A build has one of the two (shell_audio_pkg HDMI_AUDIO):
--
--   shell_hdmi_out        each line has a data island with audio and
--                         InfoFrames (shell_hdmi_island)
--   shell_hdmi_video_out  no audio: each frame has one data island, with the
--                         AVI InfoFrame
--
-- Both are HDMI coding: each active line has its video preamble and guard
-- band.
--
-- Inputs: the generator's position and syncs (i_h, i_v, i_hs_0, i_vs_0),
-- and one clock later the picture and syncs (i_rgb_1, i_de_1, i_hs_1,
-- i_vs_1). Output: TMDS symbols for the board's serialiser.

library ieee;
use ieee.std_logic_1164.all;

use work.shell_video_pkg.all;
use work.shell_tmds_pkg.all;

entity shell_hdmi_out is
   port (
      i_clk          : in  std_logic;
      i_h            : in  natural range 0 to HDMI_H_TOTAL - 1;
      i_v            : in  natural range 0 to HDMI_V_TOTAL - 1;
      i_hs_0         : in  std_logic;
      i_vs_0         : in  std_logic;
      i_rgb_1        : in  std_logic_vector(23 downto 0);
      i_de_1         : in  std_logic;
      i_hs_1         : in  std_logic;
      i_vs_1         : in  std_logic;

      i_sample_valid : in  std_logic;   -- 48 kHz audio
      i_sample_l     : in  std_logic_vector(15 downto 0);
      i_sample_r     : in  std_logic_vector(15 downto 0);

      o_tmds_r       : out std_logic_vector(9 downto 0);
      o_tmds_g       : out std_logic_vector(9 downto 0);
      o_tmds_b       : out std_logic_vector(9 downto 0)
   );
end entity;

architecture rtl of shell_hdmi_out is

   signal vpre_0, vguard_0, frame_0 : std_logic;
   signal vpre_1   : std_logic := '0';
   signal vguard_1 : std_logic := '0';
   signal ipre_1   : std_logic;
   signal iguard_1 : std_logic;
   signal idata_1  : std_logic;
   signal aux0_1   : std_logic_vector(3 downto 0);
   signal aux1_1   : std_logic_vector(3 downto 0);
   signal aux2_1   : std_logic_vector(3 downto 0);
   signal mode_1   : tmds_mode_t;
   signal ctl0_1   : std_logic_vector(1 downto 0);
   signal ctl1_1   : std_logic_vector(1 downto 0);
   signal ctl2_1   : std_logic_vector(1 downto 0);

begin

   -- the video preamble and guard band end the line before each active line
   vpre_0   <= '1' when (i_v = HDMI_V_TOTAL - 1 or i_v < HDMI_V_ACTIVE - 1) and
                        i_h >= HDMI_H_TOTAL - 10 and i_h < HDMI_H_TOTAL - 2 else '0';
   vguard_0 <= '1' when (i_v = HDMI_V_TOTAL - 1 or i_v < HDMI_V_ACTIVE - 1) and
                        i_h >= HDMI_H_TOTAL - 2 else '0';
   frame_0  <= '1' when i_v = HDMI_V_ACTIVE and i_h = 0 else '0';

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         vpre_1   <= vpre_0;
         vguard_1 <= vguard_0;
      end if;
   end process;

   island : entity work.shell_hdmi_island
   port map (
      i_clk          => i_clk,
      i_h            => i_h,
      i_hs           => i_hs_0,
      i_vs           => i_vs_0,
      i_frame        => frame_0,
      i_sample_valid => i_sample_valid,
      i_sample_l     => i_sample_l,
      i_sample_r     => i_sample_r,
      o_preamble     => ipre_1,
      o_guard        => iguard_1,
      o_data         => idata_1,
      o_aux0         => aux0_1,
      o_aux1         => aux1_1,
      o_aux2         => aux2_1
   );

   mode_1 <= TMDS_VIDEO  when i_de_1 = '1' else
             TMDS_VGUARD when vguard_1 = '1' else
             TMDS_ISLAND when idata_1 = '1' else
             TMDS_IGUARD when iguard_1 = '1' else
             TMDS_CONTROL;

   -- control bits: channel 0 VSync and HSync; channel 1 CTL1 and CTL0;
   -- channel 2 CTL3 and CTL2. Video preamble CTL3..0 = 0001, data island
   -- preamble 0101.
   ctl0_1 <= i_vs_1 & i_hs_1;
   ctl1_1 <= '0' & (vpre_1 or ipre_1);
   ctl2_1 <= '0' & ipre_1;

   enc_b : entity work.shell_tmds_channel
   generic map (CHANNEL => 0)
   port map (i_clk => i_clk, i_mode => mode_1, i_data => i_rgb_1(7 downto 0),
             i_ctl => ctl0_1, i_aux => aux0_1, o_q => o_tmds_b);

   enc_g : entity work.shell_tmds_channel
   generic map (CHANNEL => 1)
   port map (i_clk => i_clk, i_mode => mode_1, i_data => i_rgb_1(15 downto 8),
             i_ctl => ctl1_1, i_aux => aux1_1, o_q => o_tmds_g);

   enc_r : entity work.shell_tmds_channel
   generic map (CHANNEL => 2)
   port map (i_clk => i_clk, i_mode => mode_1, i_data => i_rgb_1(23 downto 16),
             i_ctl => ctl2_1, i_aux => aux2_1, o_q => o_tmds_r);

end architecture;

-------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

use work.shell_video_pkg.all;
use work.shell_packets_pkg.all;
use work.shell_tmds_pkg.all;

entity shell_hdmi_video_out is
   port (
      i_clk    : in  std_logic;
      i_h      : in  natural range 0 to HDMI_H_TOTAL - 1;
      i_v      : in  natural range 0 to HDMI_V_TOTAL - 1;
      i_rgb_1  : in  std_logic_vector(23 downto 0);
      i_de_1   : in  std_logic;
      i_hs_1   : in  std_logic;
      i_vs_1   : in  std_logic;
      o_tmds_r : out std_logic_vector(9 downto 0);
      o_tmds_g : out std_logic_vector(9 downto 0);
      o_tmds_b : out std_logic_vector(9 downto 0)
   );
end entity;

architecture rtl of shell_hdmi_video_out is

   -- The island is at the start of the first line after the picture, where
   -- both syncs are high, so all its symbols are constant:
   --
   --   0  .. 7    island preamble
   --   8  .. 9    leading guard band
   --   10 .. 41   the AVI InfoFrame, from PACKET_ROM
   --   42 .. 43   trailing guard band
   --
   -- The rest of the table is control tokens.
   type codes_t is array (0 to 63) of std_logic_vector(8 downto 0);   -- channels 2, 1, 0

   function island return codes_t is
      variable t : codes_t := (others => "000" & "000" & "011");
      variable p : std_logic_vector(8 downto 0);
   begin
      for i in 0 to 7 loop
         t(i) := "001" & "001" & "011";
      end loop;
      for i in 8 to 9 loop
         t(i)      := CODE_C & CODE_C & CODE_C;
         t(i + 34) := CODE_C & CODE_C & CODE_C;
      end loop;
      for i in 0 to 31 loop
         -- header bit, channel 2, channel 1. Only the first subpacket is
         -- not zero, so of each channel's four bits only bit 0 is used.
         p := PACKET_ROM(32 * PACKET_AVI + i);
         assert p(7 downto 5) = "000" and p(3 downto 1) = "000"
            report "the AVI InfoFrame has more than one subpacket" severity failure;
         t(10 + i) := CODE_A & CODE_A & CODE_B;
         if p(4) = '1' then
            t(10 + i)(8 downto 6) := CODE_B;
         end if;
         if p(0) = '1' then
            t(10 + i)(5 downto 3) := CODE_B;
         end if;
         if p(8) = '1' then
            t(10 + i)(2 downto 0) := CODE_C;
         elsif i = 0 then
            t(10 + i)(2 downto 0) := CODE_A;
         end if;
      end loop;
      return t;
   end function;

   constant CODES  : codes_t := island;

   signal rom_q    : std_logic_vector(8 downto 0);
   attribute rom_style : string;
   attribute rom_style of rom_q : signal is "distributed";

   signal island_1 : std_logic := '0';
   signal codes_1  : std_logic_vector(8 downto 0) := (others => '0');
   signal vpre_1   : std_logic := '0';
   signal vguard_1 : std_logic := '0';

   -- shell_tmds_video takes the codes one clock after the data
   signal codes_2  : std_logic_vector(8 downto 0) := "000" & "000" & "011";

begin

   rom_q <= CODES(i_h mod 64);

   process (i_clk)
      variable before_line : boolean;
   begin
      if rising_edge(i_clk) then
         codes_1  <= rom_q;
         island_1 <= '0';
         if i_v = HDMI_V_ACTIVE and i_h < 64 then
            island_1 <= '1';
         end if;

         -- the video preamble and guard band end the line before each active line
         before_line := i_v = HDMI_V_TOTAL - 1 or i_v < HDMI_V_ACTIVE - 1;
         vpre_1   <= '0';
         vguard_1 <= '0';
         if before_line and i_h >= HDMI_H_TOTAL - 10 and i_h < HDMI_H_TOTAL - 2 then
            vpre_1 <= '1';
         end if;
         if before_line and i_h >= HDMI_H_TOTAL - 2 then
            vguard_1 <= '1';
         end if;

         if island_1 = '1' then
            codes_2 <= codes_1;
         elsif vguard_1 = '1' then
            codes_2 <= CODE_VGUARD & CODE_VGUARD & CODE_VGUARD;
         else
            codes_2 <= "000" & "00" & vpre_1 & '0' & i_vs_1 & i_hs_1;
         end if;
      end if;
   end process;

   enc_b : entity work.shell_tmds_video
   generic map (CHANNEL => 0)
   port map (i_clk => i_clk, i_data => i_rgb_1(7 downto 0), i_de => i_de_1,
             i_code => codes_2(2 downto 0), o_q => o_tmds_b);

   enc_g : entity work.shell_tmds_video
   generic map (CHANNEL => 1)
   port map (i_clk => i_clk, i_data => i_rgb_1(15 downto 8), i_de => i_de_1,
             i_code => codes_2(5 downto 3), o_q => o_tmds_g);

   enc_r : entity work.shell_tmds_video
   generic map (CHANNEL => 2)
   port map (i_clk => i_clk, i_data => i_rgb_1(23 downto 16), i_de => i_de_1,
             i_code => codes_2(8 downto 6), o_q => o_tmds_r);

end architecture;
