-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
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
-- Slot 1 packets are constant for a build: the preprocessing tool encodes
-- them, parity included, into PACKET_ROM (shell_packets_pkg), and slot 1
-- reads them out. Slot 0 builds the audio sample packet as it sends it:
-- shift registers hold the header and the four subpackets, and the parity
-- is computed bit by bit behind them. The queue is a 16-entry single-port
-- memory with at most eight samples in it; slot 0 reads its samples one per
-- pixel over the packet's first four pixels, while subpacket bits 0 to 7
-- (the low byte of the left sample, always zero) go out. A sample that
-- arrives then waits in a register until the memory is free.
--
-- With two core timings the AVI InfoFrame has two forms, and i_rate picks one.
-- PACKET_AVI_OTHER is what is different in the second.
--
-- i_h, i_hs and i_vs are the timing generator's position and sync levels.
-- The outputs follow them by one clock.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_video_pkg.all;
use work.shell_packets_pkg.all;

entity shell_hdmi_island is
   port (
      i_clk          : in  std_logic;
      i_h            : in  natural range 0 to HDMI_H_TOTAL - 1;
      i_hs           : in  std_logic;
      i_vs           : in  std_logic;
      i_rate         : in  std_logic;   -- the core timing that the generator sends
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

   subtype byte_t is std_logic_vector(7 downto 0);
   type    ecc_t  is array (0 to 3) of byte_t;
   -- subpacket bits 55..8: bits 7..0 are the left sample's low byte, zero
   type    sub_t  is array (0 to 3) of std_logic_vector(47 downto 0);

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

   -- sample queue: q_count samples from entry rd on, right & left
   type ram_t is array (0 to 15) of std_logic_vector(31 downto 0);
   signal ram       : ram_t;
   signal ram_addr  : unsigned(3 downto 0);
   signal ram_load  : boolean;
   signal ram_word  : std_logic_vector(31 downto 0);
   signal pend      : std_logic := '0';
   signal pend_addr : unsigned(3 downto 0) := (others => '0');
   signal pend_data : std_logic_vector(31 downto 0) := (others => '0');
   signal wr        : unsigned(3 downto 0) := (others => '0');
   signal rd        : unsigned(3 downto 0) := (others => '0');
   signal q_count   : natural range 0 to 8 := 0;
   signal iec_frame : natural range 0 to 191 := 0;

   signal acr_count : natural range 0 to 47 := 0;
   signal acr_due   : std_logic := '0';
   signal avi_due   : std_logic := '0';
   signal aif_due   : std_logic := '0';

   -- slot 0: samples in the packet, the first one's queue entry, the IEC
   -- 60958 frame number of the next one to load
   signal a_count   : natural range 0 to 4 := 0;
   signal a_base    : unsigned(3 downto 0) := (others => '0');
   signal a_frame   : natural range 0 to 191 := 0;
   signal hdr_sr    : std_logic_vector(23 downto 0) := (others => '0');
   signal ecc_hdr   : byte_t := (others => '0');
   signal sub_sr    : sub_t := (others => (others => '0'));
   signal ecc_sub   : ecc_t := (others => (others => '0'));

   -- slot 1: the PACKET_ROM packet
   signal packet    : natural range 0 to 3 := PACKET_NULL;

   -- pixel within the packet, and the PACKET_ROM entry for it
   signal k         : natural range 0 to 31;
   signal rom_q     : std_logic_vector(8 downto 0);
   attribute rom_style : string;
   attribute rom_style of rom_q : signal is "distributed";

   function build_other return avi_rom_t is
      variable t : avi_rom_t;
   begin
      for i in 0 to 31 loop
         t(i) := PACKET_ROM(32 * PACKET_AVI + i) xor PACKET_AVI_2(i);
      end loop;
      return t;
   end function;

   constant PACKET_AVI_OTHER : avi_rom_t := build_other;

begin

   k <= (i_h - P0_START) mod 32 when i_h >= P0_START and i_h < P0_START + 64 else 0;
   rom_q <= PACKET_ROM(32 * packet + k) xor PACKET_AVI_OTHER(k)
            when i_rate = '1' and packet = PACKET_AVI else PACKET_ROM(32 * packet + k);

   -- the queue memory: slot 0 reads over its first four pixels, a waiting
   -- sample is written at any other time
   ram_load <= i_h >= P0_START and i_h < P0_START + 4;
   ram_addr <= a_base + to_unsigned(k mod 4, 4) when ram_load else pend_addr;
   ram_word <= ram(to_integer(ram_addr));

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if pend = '1' and not ram_load then
            ram(to_integer(ram_addr)) <= pend_data;
         end if;
      end if;
   end process;

   process (i_clk)
      variable slot0   : boolean;
      variable slot1   : boolean;
      variable n       : natural range 0 to 4;
      variable cnt     : natural range 0 to 8;
      variable word    : std_logic_vector(31 downto 0);
      variable cl, cr  : std_logic;
      variable hbit    : std_logic;
      variable present : std_logic_vector(3 downto 0);
      variable block_s : std_logic_vector(3 downto 0);
   begin
      if rising_edge(i_clk) then
         slot0 := i_h >= P0_START and i_h < P1_START;
         slot1 := i_h >= P1_START and i_h < P1_START + 32;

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

         if slot1 then
            hbit := rom_q(8);
            o_aux1 <= rom_q(3 downto 0);
            o_aux2 <= rom_q(7 downto 4);
         else
            if k < 24 then
               hbit := hdr_sr(0);
            else
               hbit := ecc_hdr(k - 24);
            end if;
            for i in 0 to 3 loop
               if k < 4 then
                  o_aux1(i) <= '0';
                  o_aux2(i) <= '0';
               elsif k < 28 then
                  o_aux1(i) <= sub_sr(i)(0);
                  o_aux2(i) <= sub_sr(i)(1);
               else
                  o_aux1(i) <= ecc_sub(i)(2 * (k - 28));
                  o_aux2(i) <= ecc_sub(i)(2 * (k - 28) + 1);
               end if;
            end loop;
         end if;
         if slot0 or slot1 then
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

         ---------------------------------------------------------------
         -- slot 0: load the samples, shift, parity
         ---------------------------------------------------------------
         if slot0 then
            if k < 24 then
               hdr_sr  <= '0' & hdr_sr(23 downto 1);
               ecc_hdr <= ecc_next(ecc_hdr, hdr_sr(0));
            end if;
            if k < 4 then
               word := ram_word;
               cl := channel_status(a_frame, false);
               cr := channel_status(a_frame, true);
               a_frame <= (a_frame + 1) mod 192;
               for i in 0 to 3 loop
                  if i = k then
                     if i < a_count then
                        -- P C U V for right, then left; V and U are 0
                        sub_sr(i) <= (parity(word(31 downto 16)) xor cr) & cr & "00" &
                                     (parity(word(15 downto 0)) xor cl) & cl & "00" &
                                     word(31 downto 16) & x"00" & word(15 downto 0);
                     else
                        sub_sr(i) <= (others => '0');
                     end if;
                  end if;
               end loop;
            elsif k < 28 then
               for i in 0 to 3 loop
                  sub_sr(i)  <= "00" & sub_sr(i)(47 downto 2);
                  ecc_sub(i) <= ecc_next(ecc_next(ecc_sub(i), sub_sr(i)(0)), sub_sr(i)(1));
               end loop;
            end if;
         end if;

         ---------------------------------------------------------------
         -- packet choice, the pixel before each slot; the queue
         ---------------------------------------------------------------
         cnt := q_count;
         if i_h = P0_START - 1 then
            if cnt > 4 then
               n := 4;
            else
               n := cnt;
            end if;
            present := (others => '0');
            block_s := (others => '0');
            for i in 0 to 3 loop
               if i < n then
                  present(i) := '1';
                  if iec_frame + i = 0 or iec_frame + i = 192 then
                     block_s(i) := '1';
                  end if;
               end if;
            end loop;
            if n = 0 then
               hdr_sr <= (others => '0');                     -- null packet
            else
               hdr_sr <= block_s & "0000" & "0000" & present & x"02";
            end if;
            ecc_hdr   <= (others => '0');
            ecc_sub   <= (others => (others => '0'));
            a_count   <= n;
            a_base    <= rd;
            a_frame   <= iec_frame;
            iec_frame <= (iec_frame + n) mod 192;
            rd        <= rd + n;
            cnt       := cnt - n;
         elsif i_h = P1_START - 1 then
            if acr_due = '1' then
               packet  <= PACKET_ACR;
               acr_due <= '0';
            elsif avi_due = '1' then
               packet  <= PACKET_AVI;
               avi_due <= '0';
            elsif aif_due = '1' then
               packet  <= PACKET_AIF;
               aif_due <= '0';
            else
               packet <= PACKET_NULL;
            end if;
         end if;

         if i_frame = '1' then
            avi_due <= '1';
            aif_due <= '1';
         end if;

         -- a sample lands after the a_count entries from a_base that slot 0
         -- reads, and at most eight entries past a_base, so never on them
         if pend = '1' and not ram_load then
            pend <= '0';
         end if;
         if i_sample_valid = '1' then
            if cnt < 8 then
               pend      <= '1';
               pend_addr <= wr;
               pend_data <= i_sample_r & i_sample_l;
               wr        <= wr + 1;
               cnt       := cnt + 1;
            end if;
            if acr_count = 47 then
               acr_count <= 0;
               acr_due   <= '1';
            else
               acr_count <= acr_count + 1;
            end if;
         end if;
         q_count <= cnt;
      end if;
   end process;

end architecture;
