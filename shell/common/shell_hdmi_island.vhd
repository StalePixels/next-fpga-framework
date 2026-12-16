-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- HDMI data islands (HDMI 1.4 section 5.2.3): audio and InfoFrames.
--
-- Every line has one data island in its horizontal blanking, counted from
-- the end of active video (HDMI_H_ACTIVE):
--
--   +4  .. +11   island preamble
--   +12 .. +13   leading guard band
--   +14 .. +45   packet slot 0: audio samples, or a null packet
--   +46 .. +77   packet slot 1: audio clock regeneration, AVI InfoFrame,
--                audio InfoFrame, or a null packet
--   +78 .. +79   trailing guard band
--
-- Audio samples arrive as i_sample_valid pulses with a stereo 16-bit
-- signed sample, at the rate HDMI_AUDIO_N and HDMI_AUDIO_CTS describe. An
-- eight-sample queue holds them until slot 0, which sends up to four (IEC
-- 60958 frames, 2-channel layout, consumer channel status for 48 kHz
-- 16-bit PCM). Slot 1 sends audio clock regeneration (N, CTS) once every 48
-- samples, about once a millisecond, and the AVI and audio InfoFrames once
-- per frame each, after i_frame.
--
-- Each packet is a 24-bit header and four 56-bit subpackets, each with its
-- BCH parity, sent over 32 pixels: header bit k on channel 0 bit 2,
-- subpacket bits 2k and 2k+1 on channels 1 and 2.
--
-- i_h, i_hs and i_vs are the timing generator's position and sync levels.
-- The outputs follow them by one clock.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_video_pkg.all;
use work.shell_clocks_pkg.all;

entity shell_hdmi_island is
   port (
      i_clk          : in  std_logic;
      i_h            : in  natural range 0 to HDMI_H_TOTAL - 1;
      i_hs           : in  std_logic;
      i_vs           : in  std_logic;
      i_frame        : in  std_logic;   -- once per frame, in vertical blanking

      i_sample_valid : in  std_logic;
      i_sample_l     : in  std_logic_vector(15 downto 0);
      i_sample_r     : in  std_logic_vector(15 downto 0);

      o_preamble     : out std_logic;
      o_guard        : out std_logic;
      o_data         : out std_logic;
      o_aux0         : out std_logic_vector(3 downto 0);
      o_aux1         : out std_logic_vector(3 downto 0);
      o_aux2         : out std_logic_vector(3 downto 0)
   );
end entity;

architecture rtl of shell_hdmi_island is

   constant PRE_START : natural := HDMI_H_ACTIVE + 4;
   constant LG_START  : natural := HDMI_H_ACTIVE + 12;
   constant P0_START  : natural := HDMI_H_ACTIVE + 14;
   constant P1_START  : natural := HDMI_H_ACTIVE + 46;
   constant TG_START  : natural := HDMI_H_ACTIVE + 78;

   subtype byte_t   is std_logic_vector(7 downto 0);
   subtype header_t is std_logic_vector(23 downto 0);
   subtype sub_t    is std_logic_vector(55 downto 0);
   type    subs_t   is array (0 to 3) of sub_t;
   type    bytes_t  is array (natural range <>) of byte_t;
   type    ecc_t    is array (0 to 3) of byte_t;

   -- BCH parity, generator x^8 + x^7 + x^6 + 1, one bit at a time
   function ecc_next(e : byte_t; b : std_logic) return byte_t is
      variable r : byte_t;
   begin
      r := '0' & e(7 downto 1);
      if (e(0) xor b) = '1' then
         r := r xor x"83";
      end if;
      return r;
   end function;

   -- InfoFrame: header type, version, length, then payload bytes PB1 on;
   -- PB0 is the checksum that makes all the bytes sum to zero.
   function infoframe_header(t, ver, len : natural) return header_t is
   begin
      return std_logic_vector(to_unsigned(len, 8)) &
             std_logic_vector(to_unsigned(ver, 8)) &
             std_logic_vector(to_unsigned(t, 8));
   end function;

   function infoframe_subs(hdr : header_t; pb : bytes_t) return subs_t is
      variable bytes : bytes_t(0 to 27) := (others => x"00");
      variable sum   : natural := 0;
      variable s     : subs_t;
   begin
      sum := to_integer(unsigned(hdr(7 downto 0))) +
             to_integer(unsigned(hdr(15 downto 8))) +
             to_integer(unsigned(hdr(23 downto 16)));
      for i in pb'range loop
         bytes(i - pb'low + 1) := pb(i);
         sum := sum + to_integer(unsigned(pb(i)));
      end loop;
      bytes(0) := std_logic_vector(to_unsigned((256 - sum mod 256) mod 256, 8));
      for i in 0 to 3 loop
         for j in 0 to 6 loop
            s(i)(8 * j + 7 downto 8 * j) := bytes(7 * i + j);
         end loop;
      end loop;
      return s;
   end function;

   -- AVI InfoFrame, version 2: RGB, 4:3 picture, full-range RGB, the VIC
   constant AVI_HDR  : header_t := infoframe_header(16#82#, 2, 13);
   constant AVI_SUBS : subs_t := infoframe_subs(AVI_HDR, (
      x"00",                                             -- PB1: RGB, no bar or scan data
      x"18",                                             -- PB2: 4:3, active format as picture
      x"08",                                             -- PB3: RGB full range
      std_logic_vector(to_unsigned(HDMI_VIC, 8)),        -- PB4: VIC
      x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00"));

   -- audio InfoFrame, version 1: two channels, the rest from the stream
   constant AIF_HDR  : header_t := infoframe_header(16#84#, 1, 10);
   constant AIF_SUBS : subs_t := infoframe_subs(AIF_HDR, (
      x"01", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00"));

   -- audio clock regeneration: SB1-3 CTS, SB4-6 N, high byte first
   constant ACR_SUB : sub_t :=
      std_logic_vector(to_unsigned(HDMI_AUDIO_N mod 256, 8)) &
      std_logic_vector(to_unsigned(HDMI_AUDIO_N / 256 mod 256, 8)) &
      std_logic_vector(to_unsigned(HDMI_AUDIO_N / 65536, 8)) &
      std_logic_vector(to_unsigned(HDMI_AUDIO_CTS mod 256, 8)) &
      std_logic_vector(to_unsigned(HDMI_AUDIO_CTS / 256 mod 256, 8)) &
      std_logic_vector(to_unsigned(HDMI_AUDIO_CTS / 65536, 8)) &
      x"00";
   constant ACR_HDR  : header_t := x"000001";

   -- IEC 60958 consumer channel status: copyright not asserted (bit 2),
   -- channel number 1 or 2 (bits 20, 21), 48 kHz (bit 25), 16-bit word
   -- (bit 33)
   function channel_status(frame : natural; right : boolean) return std_logic is
   begin
      if frame = 2 or frame = 25 or frame = 33 then
         return '1';
      elsif (frame = 20 and not right) or (frame = 21 and right) then
         return '1';
      else
         return '0';
      end if;
   end function;

   function parity(v : std_logic_vector) return std_logic is
      variable p : std_logic := '0';
   begin
      for i in v'range loop
         p := p xor v(i);
      end loop;
      return p;
   end function;

   -- sample queue: entry 0 is the oldest; slot 0 takes entries from 0 up
   type queue_t is array (natural range <>) of std_logic_vector(31 downto 0);
   signal queue     : queue_t(0 to 7) := (others => (others => '0'));
   signal q_count   : natural range 0 to 8 := 0;
   signal iec_frame : natural range 0 to 191 := 0;

   signal acr_count : natural range 0 to 47 := 0;
   signal acr_due   : std_logic := '0';
   signal avi_due   : std_logic := '0';
   signal aif_due   : std_logic := '0';

   -- packet being sent: its kind, and for audio the samples, how many,
   -- and the IEC 60958 frame number of the first. The header and
   -- subpackets follow from these and constants.
   type kind_t is (K_NULL, K_AUDIO, K_ACR, K_AVI, K_AIF);
   signal kind      : kind_t := K_NULL;
   signal a_samples : queue_t(0 to 3) := (others => (others => '0'));
   signal a_count   : natural range 0 to 4 := 0;
   signal a_frame   : natural range 0 to 191 := 0;
   signal hdr       : header_t;
   signal subs      : subs_t;
   signal ecc_hdr   : byte_t := (others => '0');
   signal ecc_sub   : ecc_t := (others => (others => '0'));

begin

   process (kind, a_samples, a_count, a_frame)
      variable fr      : natural range 0 to 191;
      variable l24     : std_logic_vector(23 downto 0);
      variable r24     : std_logic_vector(23 downto 0);
      variable cl, cr  : std_logic;
      variable present : std_logic_vector(3 downto 0);
      variable block_s : std_logic_vector(3 downto 0);
      variable s       : subs_t;
   begin
      present := (others => '0');
      block_s := (others => '0');
      s := (others => (others => '0'));
      for i in 0 to 3 loop
         if i < a_count then
            fr  := (a_frame + i) mod 192;
            l24 := a_samples(i)(15 downto 0) & x"00";
            r24 := a_samples(i)(31 downto 16) & x"00";
            cl  := channel_status(fr, false);
            cr  := channel_status(fr, true);
            present(i) := '1';
            if fr = 0 then
               block_s(i) := '1';
            end if;
            -- P C U V for right, then left; V and U are 0
            s(i) := (parity(r24) xor cr) & cr & "00" & (parity(l24) xor cl) & cl & "00" & r24 & l24;
         end if;
      end loop;
      case kind is
         when K_AUDIO =>
            hdr  <= block_s & "0000" & "0000" & present & x"02";
            subs <= s;
         when K_ACR =>
            hdr  <= ACR_HDR;
            subs <= (others => ACR_SUB);
         when K_AVI =>
            hdr  <= AVI_HDR;
            subs <= AVI_SUBS;
         when K_AIF =>
            hdr  <= AIF_HDR;
            subs <= AIF_SUBS;
         when others =>
            hdr  <= (others => '0');
            subs <= (others => (others => '0'));
      end case;
   end process;

   process (i_clk)
      variable in_pkt  : boolean;
      variable k       : natural range 0 to 31;
      variable n       : natural range 0 to 4;
      variable bch     : std_logic_vector(63 downto 0);
      variable hbit    : std_logic;
      variable q       : queue_t(0 to 7);
      variable cnt     : natural range 0 to 8;
   begin
      if rising_edge(i_clk) then
         in_pkt := i_h >= P0_START and i_h < P0_START + 64;
         if in_pkt then
            k := (i_h - P0_START) mod 32;
         else
            k := 0;
         end if;

         ---------------------------------------------------------------
         -- outputs for this pixel
         ---------------------------------------------------------------
         if i_h >= PRE_START and i_h < PRE_START + 8 then
            o_preamble <= '1';
         else
            o_preamble <= '0';
         end if;
         if (i_h >= LG_START and i_h < LG_START + 2) or (i_h >= TG_START and i_h < TG_START + 2) then
            o_guard <= '1';
         else
            o_guard <= '0';
         end if;

         if k < 24 then
            hbit := hdr(k);
         else
            hbit := ecc_hdr(k - 24);
         end if;
         if in_pkt then
            o_data <= '1';
            if i_h = P0_START then
               o_aux0 <= '0' & hbit & i_vs & i_hs;   -- first pixel of the island
            else
               o_aux0 <= '1' & hbit & i_vs & i_hs;
            end if;
         else
            o_data <= '0';
            o_aux0 <= "11" & i_vs & i_hs;            -- guard band
         end if;
         for i in 0 to 3 loop
            bch := ecc_sub(i) & subs(i);
            o_aux1(i) <= bch(2 * k);
            o_aux2(i) <= bch(2 * k + 1);
         end loop;

         -- parity, sent after the data it covers
         if in_pkt and k < 28 then
            for i in 0 to 3 loop
               ecc_sub(i) <= ecc_next(ecc_next(ecc_sub(i), subs(i)(2 * k)), subs(i)(2 * k + 1));
            end loop;
            if k < 24 then
               ecc_hdr <= ecc_next(ecc_hdr, hdr(k));
            end if;
         elsif not in_pkt or k = 31 then
            ecc_sub <= (others => (others => '0'));
            ecc_hdr <= (others => '0');
         end if;

         ---------------------------------------------------------------
         -- packet choice, the pixel before each slot; the queue
         ---------------------------------------------------------------
         q   := queue;
         cnt := q_count;
         if i_h = P0_START - 1 then
            if cnt > 4 then
               n := 4;
            else
               n := cnt;
            end if;
            if n = 0 then
               kind <= K_NULL;
            else
               kind      <= K_AUDIO;
               a_samples <= q(0 to 3);
               a_count   <= n;
               a_frame   <= iec_frame;
               iec_frame <= (iec_frame + n) mod 192;
               for j in 0 to 7 loop
                  if j + n <= 7 then
                     q(j) := q(j + n);
                  end if;
               end loop;
               cnt := cnt - n;
            end if;
         elsif i_h = P1_START - 1 then
            if acr_due = '1' then
               kind    <= K_ACR;
               acr_due <= '0';
            elsif avi_due = '1' then
               kind    <= K_AVI;
               avi_due <= '0';
            elsif aif_due = '1' then
               kind    <= K_AIF;
               aif_due <= '0';
            else
               kind <= K_NULL;
            end if;
         end if;

         if i_frame = '1' then
            avi_due <= '1';
            aif_due <= '1';
         end if;

         if i_sample_valid = '1' then
            if cnt < 8 then
               q(cnt) := i_sample_r & i_sample_l;
               cnt    := cnt + 1;
            end if;
            if acr_count = 47 then
               acr_count <= 0;
               acr_due   <= '1';
            else
               acr_count <= acr_count + 1;
            end if;
         end if;
         queue   <= q;
         q_count <= cnt;
      end if;
   end process;

end architecture;
