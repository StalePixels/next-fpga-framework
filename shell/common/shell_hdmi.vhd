-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- HDMI video: frame-locked line buffers.
--
-- Write side, on i_clk (the core's video clock): the core's visible pixels
-- go into a buffer of four lines, full 24-bit colour. Line 0
-- is the first visible line after VBlank. A frame start toggles a flag for
-- the HDMI side.
--
-- Read side, on i_clk_hdmi: a CEA-861 timing generator (shell_video_pkg).
-- Counters start at the first active pixel. At the end of line
-- HDMI_WAIT_LINE, in the back porch, the generator waits for the core's
-- next frame, so one HDMI frame takes exactly one core frame. The HDMI
-- pixel clock runs a little fast, so the wait is a few pixels.
--
--   * No core frame within one HDMI line: the generator carries on, so a
--     core in reset still gets a steady HDMI signal.
--   * A core frame that starts away from the wait point (at power-on, or
--     after the core restarts its video): the generator jumps to the line
--     after the wait point, and the next frame is locked again.
--
-- Each core line shows on HDMI_V_SCALE HDMI lines, from HDMI line
-- HDMI_V_OFFSET. Across the 720 active pixels, HDMI pixel x shows core pixel
-- x * HDMI_SRC_WIDTH / 720, rounded down. Outside the picture the active
-- area is black.
--
-- Output: TMDS symbols for the three channels in HDMI coding: each active
-- line has its video preamble and guard band, and each line has a data
-- island with audio and InfoFrames (shell_hdmi_island). Syncs are active
-- low, as CEA-861 480p and 576p need.
--
-- The four lines and 512 pixels per line are the limits that
-- tools/shelltool.py checks (HDMI_BUFFER_LINES, HDMI_BUFFER_WIDTH).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_video_pkg.all;
use work.shell_tmds_pkg.all;

entity shell_hdmi is
   port (
      -- core side
      i_clk      : in  std_logic;
      i_ce_pix   : in  std_logic;
      i_r        : in  std_logic_vector(7 downto 0);
      i_g        : in  std_logic_vector(7 downto 0);
      i_b        : in  std_logic_vector(7 downto 0);
      i_hblank   : in  std_logic;
      i_vblank   : in  std_logic;

      -- HDMI side
      i_clk_hdmi     : in  std_logic;
      i_sample_valid : in  std_logic;   -- 48 kHz audio, on i_clk_hdmi
      i_sample_l     : in  std_logic_vector(15 downto 0);
      i_sample_r     : in  std_logic_vector(15 downto 0);
      o_tmds_r   : out std_logic_vector(9 downto 0);
      o_tmds_g   : out std_logic_vector(9 downto 0);
      o_tmds_b   : out std_logic_vector(9 downto 0)
   );
end entity;

architecture rtl of shell_hdmi is

   constant LINE_BITS : positive := 2;   -- four lines
   constant X_BITS    : positive := 9;   -- 512 pixels per line
   constant VS_FROM   : natural  := HDMI_V_SYNC_START - 1;
   constant VS_TO     : natural  := HDMI_V_SYNC_END - 1;

   subtype x_t      is unsigned(X_BITS - 1 downto 0);
   subtype slot_t   is unsigned(LINE_BITS - 1 downto 0);
   type    buffer_t is array (0 to 2 ** (LINE_BITS + X_BITS) - 1) of std_logic_vector(7 downto 0);

   -- one buffer per colour, 2048 x 8: each fits one 18 Kbit block RAM
   signal buf_r     : buffer_t := (others => (others => '0'));
   signal buf_g     : buffer_t := (others => (others => '0'));
   signal buf_b     : buffer_t := (others => (others => '0'));

   -- write side
   signal hb_d      : std_logic := '1';
   signal vb_d      : std_logic := '1';
   signal wline     : slot_t := (others => '0');
   signal wx        : x_t := (others => '0');
   signal frame_tgl : std_logic := '0';

   -- HDMI side
   signal frame_sync : std_logic;
   signal frame_d    : std_logic := '0';
   signal frame_ev   : std_logic;

   signal h          : natural range 0 to HDMI_H_TOTAL - 1 := 0;
   signal v          : natural range 0 to HDMI_V_TOTAL - 1 := HDMI_WAIT_LINE;
   signal hold       : natural range 0 to HDMI_H_TOTAL := 0;

   signal rline      : slot_t := (others => '0');   -- buffer line of this HDMI line
   signal rsub       : natural range 0 to HDMI_V_SCALE - 1 := 0;
   signal rx         : x_t := (others => '0');
   signal racc       : natural range 0 to HDMI_X_WRAP - 1 := 0;

   signal raddr      : unsigned(LINE_BITS + X_BITS - 1 downto 0);
   signal rdata      : std_logic_vector(23 downto 0) := (others => '0');

   signal de_0, hs_0, vs_0, pic_0 : std_logic;
   signal de_1       : std_logic := '0';
   signal hs_1       : std_logic := '1';
   signal vs_1       : std_logic := '1';
   signal pic_1      : std_logic := '0';
   signal vpre_0, vguard_0, frame_0 : std_logic;
   signal vpre_1     : std_logic := '0';
   signal vguard_1   : std_logic := '0';
   signal ipre_1     : std_logic;
   signal iguard_1   : std_logic;
   signal idata_1    : std_logic;
   signal aux0_1     : std_logic_vector(3 downto 0);
   signal aux1_1     : std_logic_vector(3 downto 0);
   signal aux2_1     : std_logic_vector(3 downto 0);
   signal mode_1     : tmds_mode_t;
   signal ctl0_1     : std_logic_vector(1 downto 0);
   signal ctl1_1     : std_logic_vector(1 downto 0);
   signal ctl2_1     : std_logic_vector(1 downto 0);
   signal rgb_1      : std_logic_vector(23 downto 0);

begin

   ------------------------------------------------------------------
   -- write side
   ------------------------------------------------------------------

   process (i_clk)
      variable line_v : slot_t;
      variable x_v    : x_t;
   begin
      if rising_edge(i_clk) then
         if i_ce_pix = '1' then
            hb_d   <= i_hblank;
            vb_d   <= i_vblank;
            line_v := wline;
            x_v    := wx;
            if hb_d = '0' and i_hblank = '1' then
               line_v := line_v + 1;
               x_v    := (others => '0');
            end if;
            if vb_d = '1' and i_vblank = '0' then
               line_v    := (others => '0');
               x_v       := (others => '0');
               frame_tgl <= not frame_tgl;
            end if;
            if i_hblank = '0' and i_vblank = '0' then
               buf_r(to_integer(line_v & x_v)) <= i_r;
               buf_g(to_integer(line_v & x_v)) <= i_g;
               buf_b(to_integer(line_v & x_v)) <= i_b;
               if x_v /= (x_v'range => '1') then
                  x_v := x_v + 1;
               end if;
            end if;
            wline <= line_v;
            wx    <= x_v;
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- frame start into the HDMI clock domain
   ------------------------------------------------------------------

   frame_sync_i : entity work.shell_sync
   port map (
      i_clk   => i_clk_hdmi,
      i_level => frame_tgl,
      o_level => frame_sync
   );

   process (i_clk_hdmi)
   begin
      if rising_edge(i_clk_hdmi) then
         frame_d <= frame_sync;
      end if;
   end process;

   frame_ev <= frame_sync xor frame_d;

   ------------------------------------------------------------------
   -- timing generator
   ------------------------------------------------------------------

   process (i_clk_hdmi)
      variable at_wait  : boolean;
      variable next_v   : natural range 0 to HDMI_V_TOTAL - 1;
      variable new_line : boolean;
   begin
      if rising_edge(i_clk_hdmi) then
         at_wait  := h = HDMI_H_TOTAL - 1 and v = HDMI_WAIT_LINE;
         new_line := false;
         next_v   := v;

         if at_wait then
            if frame_ev = '1' or hold = HDMI_H_TOTAL then
               hold     <= 0;
               h        <= 0;
               next_v   := HDMI_WAIT_LINE + 1;
               new_line := true;
            else
               hold <= hold + 1;
            end if;
         elsif frame_ev = '1' then
            -- core frame away from the wait point: start again after it
            h        <= 0;
            next_v   := HDMI_WAIT_LINE + 1;
            new_line := true;
         else
            if h = HDMI_H_TOTAL - 1 then
               h        <= 0;
               new_line := true;
               if v = HDMI_V_TOTAL - 1 then
                  next_v := 0;
               else
                  next_v := v + 1;
               end if;
            else
               h <= h + 1;
            end if;
         end if;

         if new_line then
            v    <= next_v;
            racc <= 0;
            rx   <= (others => '0');
            if next_v = HDMI_V_OFFSET then
               rline <= (others => '0');
               rsub  <= 0;
            elsif rsub = HDMI_V_SCALE - 1 then
               rline <= rline + 1;
               rsub  <= 0;
            else
               rsub <= rsub + 1;
            end if;
         elsif h < HDMI_H_ACTIVE and not at_wait then
            -- next source pixel: racc holds h * HDMI_X_STEP mod HDMI_X_WRAP
            if racc >= HDMI_X_WRAP - HDMI_X_STEP then
               racc <= racc + HDMI_X_STEP - HDMI_X_WRAP;
               rx   <= rx + 1;
            else
               racc <= racc + HDMI_X_STEP;
            end if;
         end if;
      end if;
   end process;

   de_0  <= '1' when h < HDMI_H_ACTIVE and v < HDMI_V_ACTIVE else '0';
   pic_0 <= '1' when v >= HDMI_V_OFFSET and v < HDMI_V_OFFSET + HDMI_V_SCALE * HDMI_SRC_LINES else '0';
   hs_0  <= '0' when h >= HDMI_H_SYNC_START and h < HDMI_H_SYNC_END else '1';
   -- A CEA line starts at its HSync. Counter line v holds the active part of
   -- CEA line v, so VSync starts and ends at the HSync of the line before.
   vs_0  <= '0' when (v > VS_FROM or (v = VS_FROM and h >= HDMI_H_SYNC_START)) and
                     (v < VS_TO or (v = VS_TO and h < HDMI_H_SYNC_START)) else '1';

   -- the video preamble and guard band end the line before each active line
   vpre_0   <= '1' when (v = HDMI_V_TOTAL - 1 or v < HDMI_V_ACTIVE - 1) and
                        h >= HDMI_H_TOTAL - 10 and h < HDMI_H_TOTAL - 2 else '0';
   vguard_0 <= '1' when (v = HDMI_V_TOTAL - 1 or v < HDMI_V_ACTIVE - 1) and
                        h >= HDMI_H_TOTAL - 2 else '0';
   frame_0  <= '1' when v = HDMI_V_ACTIVE and h = 0 else '0';

   raddr <= rline & rx;

   process (i_clk_hdmi)
   begin
      if rising_edge(i_clk_hdmi) then
         rdata <= buf_r(to_integer(raddr)) & buf_g(to_integer(raddr)) & buf_b(to_integer(raddr));
         de_1  <= de_0;
         pic_1 <= pic_0;
         hs_1  <= hs_0;
         vs_1  <= vs_0;
         vpre_1   <= vpre_0;
         vguard_1 <= vguard_0;
      end if;
   end process;

   rgb_1 <= rdata when pic_1 = '1' else (others => '0');

   ------------------------------------------------------------------
   -- TMDS
   ------------------------------------------------------------------

   island : entity work.shell_hdmi_island
   port map (
      i_clk          => i_clk_hdmi,
      i_h            => h,
      i_hs           => hs_0,
      i_vs           => vs_0,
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

   mode_1 <= TMDS_VIDEO  when de_1 = '1' else
             TMDS_VGUARD when vguard_1 = '1' else
             TMDS_ISLAND when idata_1 = '1' else
             TMDS_IGUARD when iguard_1 = '1' else
             TMDS_CONTROL;

   -- control bits: channel 0 VSync and HSync; channel 1 CTL1 and CTL0;
   -- channel 2 CTL3 and CTL2. Video preamble CTL3..0 = 0001, data island
   -- preamble 0101.
   ctl0_1 <= vs_1 & hs_1;
   ctl1_1 <= '0' & (vpre_1 or ipre_1);
   ctl2_1 <= '0' & ipre_1;

   enc_b : entity work.shell_tmds_channel
   generic map (CHANNEL => 0)
   port map (i_clk => i_clk_hdmi, i_mode => mode_1, i_data => rgb_1(7 downto 0),
             i_ctl => ctl0_1, i_aux => aux0_1, o_q => o_tmds_b);

   enc_g : entity work.shell_tmds_channel
   generic map (CHANNEL => 1)
   port map (i_clk => i_clk_hdmi, i_mode => mode_1, i_data => rgb_1(15 downto 8),
             i_ctl => ctl1_1, i_aux => aux1_1, o_q => o_tmds_g);

   enc_r : entity work.shell_tmds_channel
   generic map (CHANNEL => 2)
   port map (i_clk => i_clk_hdmi, i_mode => mode_1, i_data => rgb_1(23 downto 16),
             i_ctl => ctl2_1, i_aux => aux2_1, o_q => o_tmds_r);

end architecture;
