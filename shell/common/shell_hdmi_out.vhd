-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- HDMI output encoding, after shell_hdmi's timing generator and line
-- buffers. A build has one of the two (shell_audio_pkg HDMI_AUDIO):
--
--   shell_hdmi_out        the core's audio: each line has a data island with
--                         audio and InfoFrames (shell_hdmi_island)
--   shell_hdmi_video_out  silence: each line has a data island with one
--                         packet, and every packet is a constant
--
-- Both are HDMI coding: each active line has its video preamble and guard
-- band.
--
-- Inputs: the generator's position and syncs (i_h, i_v, i_hs_0, i_vs_0),
-- and one clock later the picture and syncs (i_rgb_1, i_de_1, i_hs_1,
-- i_vs_1). i_rate is the core timing that the generator sends, and picks the
-- AVI InfoFrame. Output: TMDS symbols for the board's serialiser.

library ieee;
use ieee.std_logic_1164.all;

use work.shell_video_pkg.all;
use work.shell_parts_pkg.all;
use work.shell_tmds_pkg.all;

entity shell_hdmi_out is
   port (
      i_clk          : in  std_logic;
      i_h            : in  natural range 0 to HDMI_H_TOTAL - 1;
      i_v            : in  natural range 0 to HDMI_V_TOTAL - 1;
      i_hs_0         : in  std_logic;
      i_vs_0         : in  std_logic;
      i_rate         : in  std_logic;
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

   -- the line that asks for the InfoFrames: the first one after the picture.
   -- With two core timings it is the last one before the picture, so the
   -- display knows of a new timing before its first picture.
   function info_line return natural is
   begin
      if CORE_RATES = 2 then
         return HDMI_V_TOTAL - 1;
      end if;
      return HDMI_V_ACTIVE;
   end function;

   -- the pixel in that line. With two core timings the line can start late,
   -- from pixel LATE_START of shell_hdmi, so it is one after that.
   function info_pixel return natural is
   begin
      if CORE_RATES = 2 then
         return HDMI_H_ACTIVE - 1;
      end if;
      return 0;
   end function;

begin

   -- the video preamble and guard band end the line before each active line
   vpre_0   <= '1' when (i_v = HDMI_V_TOTAL - 1 or i_v < HDMI_V_ACTIVE - 1) and
                        i_h >= HDMI_H_TOTAL - 10 and i_h < HDMI_H_TOTAL - 2 else '0';
   vguard_0 <= '1' when (i_v = HDMI_V_TOTAL - 1 or i_v < HDMI_V_ACTIVE - 1) and
                        i_h >= HDMI_H_TOTAL - 2 else '0';
   frame_0  <= '1' when i_v = info_line and i_h = info_pixel else '0';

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
      i_rate         => i_rate,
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
use ieee.numeric_std.all;

use work.shell_video_pkg.all;
use work.shell_parts_pkg.all;
use work.shell_clocks_pkg.all;
use work.shell_packets_pkg.all;
use work.shell_tmds_pkg.all;

entity shell_hdmi_video_out is
   port (
      i_clk    : in  std_logic;
      i_h      : in  natural range 0 to HDMI_H_TOTAL - 1;
      i_v      : in  natural range 0 to HDMI_V_TOTAL - 1;
      i_rate   : in  std_logic;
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

   -- The island has one packet, in the horizontal blanking of every line:
   --
   --   P0 - 10 .. P0 - 3    island preamble
   --   P0 - 2  .. P0 - 1    leading guard band
   --   P0      .. P0 + 31   packet
   --   P0 + 32 .. P0 + 33   trailing guard band
   --
   -- P0 is a multiple of 32, so the low bits of i_h are the pixel within the
   -- packet. The line's packet is, in this order: the AVI InfoFrame on
   -- avi_line, the first line after the picture, the audio InfoFrame two lines later, an
   -- audio sample packet when one is due, audio clock regeneration when it is
   -- due, or a null packet.
   constant P0     : natural := (HDMI_H_ACTIVE + 14 + 31) / 32 * 32;
   constant CHOOSE : natural := P0 - 16;   -- picks the line's packet

   -- Each audio sample packet has four samples of zero, so 48 packets make an
   -- IEC 60958 block of 192 frames. The display takes one sample every
   -- 128 * CTS / N clocks. With N = 6144 that is 12 packets every CTS clocks:
   -- LONG of them come after PERIOD + 1 clocks, and the others after PERIOD.
   -- Audio clock regeneration goes out once every 12 packets, a millisecond.
   constant PERIOD : natural := HDMI_AUDIO_CTS / 12;
   constant LONG   : natural := HDMI_AUDIO_CTS mod 12;

   -- packets: 0 to 3 from PACKET_ROM, 4 to 7 from SILENCE_ROM
   subtype packet_t is unsigned(2 downto 0);

   -- The ROM: header bit, channel 2, channel 1. Of a channel's four bits,
   -- bit 3 is set only when all four are, so it is left out.
   subtype word_t is std_logic_vector(6 downto 0);
   type    rom_t  is array (0 to 255) of word_t;
   type    rom32_t is array (0 to 31) of word_t;

   function build_rom return rom_t is
      variable t : rom_t;
      variable p : std_logic_vector(8 downto 0);
   begin
      for n in 0 to 7 loop
         for k in 0 to 31 loop
            if n < 4 then
               p := PACKET_ROM(32 * n + k);
            else
               p := SILENCE_ROM(32 * (n - 4) + k);
            end if;
            assert p(7) = (p(6) and p(4)) and p(3) = (p(2) and p(0))
               report "bit 3 of a packet pixel does not follow from bits 2 and 0" severity failure;
            t(32 * n + k) := p(8) & p(6 downto 4) & p(2 downto 0);
         end loop;
      end loop;
      return t;
   end function;

   constant ROM : rom_t := build_rom;

   function terc4_of(b : std_logic_vector(2 downto 0)) return std_logic_vector is
   begin
      return TERC4(to_integer(unsigned'((b(2) and b(0)) & b(2) & b(1) & b(0))));
   end function;

   -- the AVI InfoFrame's line. With two core timings it is the last one before
   -- the picture, so the display knows of a new timing before its first picture.
   function avi_line return natural is
   begin
      if CORE_RATES = 2 then
         return HDMI_V_TOTAL - 1;
      end if;
      return HDMI_V_ACTIVE;
   end function;

   -- what is different in the second timing's AVI InfoFrame
   function build_other return rom32_t is
      variable t : rom32_t;
      variable p : std_logic_vector(8 downto 0);
   begin
      for k in 0 to 31 loop
         p := PACKET_ROM(32 * PACKET_AVI + k) xor PACKET_AVI_2(k);
         t(k) := p(8) & p(6 downto 4) & p(2 downto 0);
      end loop;
      return t;
   end function;

   constant OTHER : rom32_t := build_other;

   -- packet schedule
   signal clocks    : natural range 0 to PERIOD := 0;   -- to the next audio sample packet
   signal audio_due : std_logic := '0';
   signal acr_due   : std_logic := '0';
   signal twelfth   : natural range 0 to 11 := 0;       -- the next packet's number in the block
   signal quarter   : natural range 0 to 3 := 0;        -- is 12 * quarter + twelfth
   signal packet    : packet_t := (others => '0');

   signal rom_q     : word_t;
   attribute rom_style : string;
   attribute rom_style of rom_q : signal is "distributed";

   -- one clock after i_h
   signal word_1    : word_t := (others => '0');
   signal first_1   : std_logic := '0';
   signal data_1    : std_logic := '0';
   signal iguard_1  : std_logic := '0';
   signal ipre_1    : std_logic := '0';
   signal vguard_1  : std_logic := '0';
   signal vpre_1    : std_logic := '0';

   -- shell_tmds_symbol takes the symbols one clock after the data
   signal sym_b     : std_logic_vector(9 downto 0) := "1010101011";
   signal sym_g     : std_logic_vector(9 downto 0) := "1101010100";
   signal sym_r     : std_logic_vector(9 downto 0) := "1101010100";

begin

   assert HDMI_AUDIO_N = 6144 report "silence needs N = 6144" severity failure;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_h = CHOOSE then
            packet <= to_unsigned(PACKET_NULL, 3);
            if i_v = avi_line then
               packet <= to_unsigned(PACKET_AVI, 3);
            elsif i_v = HDMI_V_ACTIVE + 2 then
               packet <= to_unsigned(PACKET_AIF, 3);
            elsif audio_due = '1' then
               packet <= to_unsigned(4 + SILENCE_PLAIN, 3);
               if quarter = 0 then
                  case twelfth is
                     when 0      => packet <= to_unsigned(4 + SILENCE_0, 3);
                     when 5      => packet <= to_unsigned(4 + SILENCE_5, 3);
                     when 6 | 8  => packet <= to_unsigned(4 + SILENCE_6_8, 3);
                     when others => null;
                  end case;
               end if;
               audio_due <= '0';
               if twelfth = 11 then
                  twelfth <= 0;
                  quarter <= (quarter + 1) mod 4;
                  acr_due <= '1';
               else
                  twelfth <= twelfth + 1;
               end if;
            elsif acr_due = '1' then
               packet  <= to_unsigned(PACKET_ACR, 3);
               acr_due <= '0';
            end if;
         end if;

         -- A due packet waits two lines at most, less than PERIOD.
         if clocks = 0 then
            audio_due <= '1';
            if twelfth < LONG then
               clocks <= PERIOD;
            else
               clocks <= PERIOD - 1;
            end if;
         else
            clocks <= clocks - 1;
         end if;
      end if;
   end process;

   rom_q <= ROM(to_integer(packet & to_unsigned(i_h mod 32, 5)));

   process (i_clk)
      variable before_line : boolean;
   begin
      if rising_edge(i_clk) then
         word_1   <= rom_q;
         if i_rate = '1' and packet = PACKET_AVI then
            word_1 <= rom_q xor OTHER(i_h mod 32);
         end if;
         first_1  <= '0';
         data_1   <= '0';
         iguard_1 <= '0';
         ipre_1   <= '0';
         vguard_1 <= '0';
         vpre_1   <= '0';
         if i_h mod 32 = 0 then
            first_1 <= '1';
         end if;
         if i_h >= P0 and i_h < P0 + 32 then
            data_1 <= '1';
         end if;
         if (i_h >= P0 - 2 and i_h < P0) or (i_h >= P0 + 32 and i_h < P0 + 34) then
            iguard_1 <= '1';
         end if;
         if i_h >= P0 - 10 and i_h < P0 - 2 then
            ipre_1 <= '1';
         end if;

         -- the video preamble and guard band end the line before each active line
         before_line := i_v = HDMI_V_TOTAL - 1 or i_v < HDMI_V_ACTIVE - 1;
         if before_line and i_h >= HDMI_H_TOTAL - 10 and i_h < HDMI_H_TOTAL - 2 then
            vpre_1 <= '1';
         end if;
         if before_line and i_h >= HDMI_H_TOTAL - 2 then
            vguard_1 <= '1';
         end if;

         if data_1 = '1' then
            sym_b <= TERC4(to_integer(unsigned'((not first_1) & word_1(6) & i_vs_1 & i_hs_1)));
            sym_g <= terc4_of(word_1(2 downto 0));
            sym_r <= terc4_of(word_1(5 downto 3));
         elsif iguard_1 = '1' then
            sym_b <= TERC4(to_integer(unsigned'("11" & i_vs_1 & i_hs_1)));
            sym_g <= "0100110011";
            sym_r <= "0100110011";
         elsif vguard_1 = '1' then
            sym_b <= video_guard(0);
            sym_g <= video_guard(1);
            sym_r <= video_guard(2);
         else
            sym_b <= control_token(i_vs_1 & i_hs_1);
            sym_g <= control_token('0' & (vpre_1 or ipre_1));
            sym_r <= control_token('0' & ipre_1);
         end if;
      end if;
   end process;

   enc_b : entity work.shell_tmds_symbol
   port map (i_clk => i_clk, i_data => i_rgb_1(7 downto 0), i_de => i_de_1,
             i_sym => sym_b, o_q => o_tmds_b);

   enc_g : entity work.shell_tmds_symbol
   port map (i_clk => i_clk, i_data => i_rgb_1(15 downto 8), i_de => i_de_1,
             i_sym => sym_g, o_q => o_tmds_g);

   enc_r : entity work.shell_tmds_symbol
   port map (i_clk => i_clk, i_data => i_rgb_1(23 downto 16), i_de => i_de_1,
             i_sym => sym_r, o_q => o_tmds_r);

end architecture;
