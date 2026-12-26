-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- HDMI video: frame-locked line buffers.
--
-- Write side, on i_clk (the core's video clock): the core's visible pixels
-- go into a buffer of HDMI_BUF_LINES lines, with HDMI_COLOUR_BITS bits for each
-- colour. Line 0 is the first visible line after VBlank. A frame start toggles a
-- flag for the HDMI side.
--
-- Read side, on i_clk_hdmi: a CEA-861 timing generator (shell_video_pkg).
-- Counters start at the first active pixel. At the end of line
-- RATE_WAIT_LINE, in the back porch, the generator waits for the core's
-- next frame, so one HDMI frame takes exactly one core frame. The HDMI
-- pixel clock runs a little fast, so the wait is a few pixels.
--
--   * No core frame within HOLD_MAX pixels: the generator carries on, so a
--     core in reset still gets a steady HDMI signal. The wait is short, so
--     a core frame that lasts two HDMI frames changes only the length of
--     one blanking line, and every HDMI frame keeps its number of lines.
--   * A core frame that starts away from the wait point (at power-on, or
--     after the core restarts its video): the generator jumps to the line
--     after the wait point, and the next frame is locked again.
--
-- Each core line shows on RATE_V_SCALE HDMI lines, from HDMI line
-- RATE_V_PICTURE. Across the 720 active pixels, HDMI pixel x shows core pixel
-- x * HDMI_SRC_WIDTH / 720, rounded down. Outside the picture the active
-- area is black.
--
-- When the picture starts well down the HDMI frame, RATE_FRAME_LINE moves
-- the frame flag to an earlier core line, so the buffer still holds what
-- HDMI shows. The flag then comes at the start of that line's HBlank, which
-- the core must give during VBlank too.
--
-- With two core timings (CORE_RATES = 2) the generator has a set of numbers
-- for each (RATE_ in shell_video_pkg), and the HDMI pixel clock is the same.
--
--   * i_video_2 picks the set. o_rate, the set in use, changes only as the
--     generator leaves the wait line or starts again after it.
--   * The counters have the same numbers for both sets at the end of a line,
--     in the last active line and at the end of the frame, so the coding after
--     this entity does not depend on the set. The pixel counter skips at
--     HDMI_SKIP_PIXEL what the line is short of its range. The line counter
--     goes from the wait line to the back porch lines after it.
--   * In the second timing, lines below RATE_LONG_LINES are one pixel longer.
--     They take up what whole lines leave of the core's frame.
--   * A core frame that starts away from the wait point does not cut a data
--     island, a video preamble or its guard band: the generator starts again
--     after them, up to 81 pixels late. It then counts from pixel LATE_START
--     to make up for that, so it is a few pixels early or late, and the next
--     core frame puts it right in the wait line.
--
-- Output: the generator's position (o_h, o_v) and syncs (o_hs_0, o_vs_0),
-- and one clock later the picture (o_rgb_1, o_de_1) and syncs (o_hs_1,
-- o_vs_1), for shell_hdmi_out or shell_hdmi_video_out to encode. Syncs are active
-- low, as CEA-861 480p and 576p need.
--
-- In a buffer of four lines, a line holds 2 ** HDMI_X_BITS pixels: 512, or 1024
-- for a core with a wider picture. In a deeper one it holds HDMI_SRC_WIDTH, so no
-- block RAM goes to pixels that are never there. tools/shelltool.py checks the
-- timing against the number of lines.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_video_pkg.all;
use work.shell_parts_pkg.all;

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
      i_video_2  : in  std_logic;   -- the core sends its second timing

      -- HDMI side
      i_clk_hdmi : in  std_logic;
      o_rate     : out std_logic;   -- the timing that the generator sends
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

architecture rtl of shell_hdmi is

   constant LINE_BITS : positive := HDMI_LINE_BITS;
   constant C_BITS    : positive := HDMI_COLOUR_BITS;
   constant X_BITS    : positive := HDMI_X_BITS;
   constant VS_FROM   : rate_t   := (RATE_V_SYNC_START(0) - 1, RATE_V_SYNC_START(1) - 1);
   constant VS_TO     : rate_t   := (RATE_V_SYNC_END(0) - 1, RATE_V_SYNC_END(1) - 1);

   -- more than the wait of a locked frame: the pixel clock is at most 0.01%
   -- fast (MAX_HDMI_ERROR in tools/shelltool.py), 54 pixels in the longer frame
   constant HOLD_MAX  : natural  := 60;

   -- where a frame start must wait: the data island, from the pixel that picks
   -- its packet to the end of its guard band, and the end of the line, which
   -- has the video preamble and guard band
   constant ISLAND_FROM : natural := HDMI_H_ACTIVE;
   constant ISLAND_TO   : natural := HDMI_H_ACTIVE + 80;
   constant LINE_END    : natural := HDMI_H_TOTAL - 10;
   constant LATE_START  : natural := 32;

   function larger(t : rate_t) return natural is
   begin
      if t(0) > t(1) then
         return t(0);
      end if;
      return t(1);
   end function;

   -- n against the number for a timing
   function equals(n : natural; t : rate_t; rate : std_logic) return boolean is
   begin
      if CORE_RATES = 1 or rate = '0' then
         return n = t(0);
      end if;
      return n = t(1);
   end function;

   function from(n : natural; t : rate_t; rate : std_logic) return boolean is
   begin
      if CORE_RATES = 1 or rate = '0' then
         return n >= t(0);
      end if;
      return n >= t(1);
   end function;

   function pick(t : rate_t; rate : std_logic) return natural is
   begin
      if CORE_RATES = 1 or rate = '0' then
         return t(0);
      end if;
      return t(1);
   end function;

   constant V_PICTURE_END : rate_t := (RATE_V_PICTURE(0) + RATE_V_SCALE(0) * HDMI_SRC_LINES,
                                       RATE_V_PICTURE(1) + RATE_V_SCALE(1) * HDMI_SRC_LINES);
   constant SCALE_LAST    : rate_t := (RATE_V_SCALE(0) - 1, RATE_V_SCALE(1) - 1);

   subtype x_t      is unsigned(X_BITS - 1 downto 0);
   subtype slot_t   is unsigned(LINE_BITS - 1 downto 0);
   subtype colour_t is std_logic_vector(C_BITS - 1 downto 0);

   -- the buffer line after this one
   function next_line(line : slot_t) return slot_t is
   begin
      if line = HDMI_BUF_LINES - 1 then
         return to_unsigned(0, LINE_BITS);
      end if;
      return line + 1;
   end function;

   -- a colour at 8 bits: its bits, repeated from the top
   function widen(c : colour_t) return std_logic_vector is
      variable w : std_logic_vector(7 downto 0);
   begin
      for i in 0 to 7 loop
         w(7 - i) := c(C_BITS - 1 - i mod C_BITS);
      end loop;
      return w;
   end function;

   -- write side
   signal hb_d      : std_logic := '1';
   signal vb_d      : std_logic := '1';
   signal wline     : slot_t := (others => '0');
   signal wx        : x_t := (others => '0');
   signal wline_now : slot_t;      -- where the pixel at the input goes
   signal wx_now    : x_t;
   signal wr        : std_logic;
   signal frame_tgl : std_logic := '0';

   -- HDMI side
   signal frame_sync : std_logic;
   signal frame_d    : std_logic := '0';
   signal frame_ev   : std_logic;

   signal h          : natural range 0 to HDMI_H_TOTAL - 1 := 0;
   signal v          : natural range 0 to HDMI_V_TOTAL - 1 := RATE_WAIT_LINE(0);
   signal rate       : std_logic;   -- the core timing it sends
   signal rate_next  : std_logic;   -- the one it takes at the next start
   signal at_wait    : std_logic;
   signal start      : std_logic;
   signal blocked    : std_logic;   -- no start here
   signal waiting    : std_logic;   -- a core frame has started, and the generator not yet
   signal hold       : natural range 0 to HOLD_MAX := 0;

   signal rline      : slot_t := (others => '0');   -- buffer line of this HDMI line
   signal rsub       : natural range 0 to larger(RATE_V_SCALE) - 1 := 0;
   signal rx         : x_t := (others => '0');
   signal racc       : natural range 0 to HDMI_X_WRAP - 1 := 0;

   signal rdata      : std_logic_vector(3 * C_BITS - 1 downto 0);

   signal de_0, hs_0, vs_0, pic_0 : std_logic;
   signal de_1       : std_logic := '0';
   signal hs_1       : std_logic := '1';
   signal vs_1       : std_logic := '1';
   signal pic_1      : std_logic := '0';
   signal rgb_1      : std_logic_vector(23 downto 0);

begin

   ------------------------------------------------------------------
   -- write side
   ------------------------------------------------------------------

   process (wline, wx, hb_d, vb_d, i_hblank, i_vblank)
   begin
      wline_now <= wline;
      wx_now    <= wx;
      if vb_d = '1' and i_vblank = '0' then
         wline_now <= (others => '0');
         wx_now    <= (others => '0');
      elsif hb_d = '0' and i_hblank = '1' then
         wline_now <= next_line(wline);
         wx_now    <= (others => '0');
      end if;
   end process;

   wr <= i_ce_pix and not i_hblank and not i_vblank;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_ce_pix = '1' then
            hb_d  <= i_hblank;
            vb_d  <= i_vblank;
            wline <= wline_now;
            wx    <= wx_now;
            if wr = '1' and wx_now /= (wx_now'range => '1') then
               wx <= wx_now + 1;
            end if;
         end if;
      end if;
   end process;

   -- the frame flag: at the first visible line, or at RATE_FRAME_LINE

   gen_flag_visible : if larger(RATE_FRAME_LINE) = 0 generate
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if i_ce_pix = '1' and vb_d = '1' and i_vblank = '0' then
               frame_tgl <= not frame_tgl;
            end if;
         end if;
      end process;
   end generate;

   gen_flag_line : if larger(RATE_FRAME_LINE) /= 0 generate
      signal lines : natural range 0 to larger(RATE_FRAME_LINE) := 0;   -- since the first visible one
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if i_ce_pix = '1' then
               if vb_d = '1' and i_vblank = '0' then
                  lines <= 0;
                  if CORE_RATES = 2 and equals(0, RATE_FRAME_LINE, i_video_2) then
                     frame_tgl <= not frame_tgl;
                  end if;
               elsif hb_d = '0' and i_hblank = '1' and lines /= larger(RATE_FRAME_LINE) then
                  lines <= lines + 1;
                  if equals(lines + 1, RATE_FRAME_LINE, i_video_2) then
                     frame_tgl <= not frame_tgl;
                  end if;
               end if;
            end if;
         end if;
      end process;
   end generate;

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

   at_wait <= '1' when h = HDMI_H_TOTAL - 1 and equals(v, RATE_WAIT_LINE, rate) else '0';

   -- go to the line after the wait line: at the wait point for the core frame or
   -- at the end of the wait, and from any other place for the core frame
   start <= '1' when ((frame_ev = '1' or waiting = '1') and blocked = '0') or
                     (at_wait = '1' and hold = HOLD_MAX) else '0';

   gen_one_rate : if CORE_RATES = 1 generate
      rate_next <= i_video_2;
      rate      <= i_video_2;
      waiting   <= '0';
      blocked   <= '0';
   end generate;

   gen_two_rates : if CORE_RATES = 2 generate
      signal rate_q : std_logic := '0';
      signal wait_q : std_logic := '0';
   begin
      rate_sync : entity work.shell_sync
      port map (
         i_clk   => i_clk_hdmi,
         i_level => i_video_2,
         o_level => rate_next
      );

      blocked <= '1' when at_wait = '0' and
                          ((h >= ISLAND_FROM and h <= ISLAND_TO) or h >= LINE_END) else '0';

      process (i_clk_hdmi)
      begin
         if rising_edge(i_clk_hdmi) then
            wait_q <= (frame_ev or wait_q) and blocked;
            if start = '1' then
               rate_q <= rate_next;
            end if;
         end if;
      end process;

      rate    <= rate_q;
      waiting <= wait_q;
   end generate;

   process (i_clk_hdmi)
      variable next_v   : natural range 0 to HDMI_V_TOTAL - 1;
      variable new_line : boolean;
   begin
      if rising_edge(i_clk_hdmi) then
         new_line := false;
         next_v   := v;

         if start = '1' then
            hold     <= 0;
            h        <= 0;
            next_v   := pick(RATE_NEXT_LINE, rate_next);
            new_line := true;
            if waiting = '1' then
               h <= LATE_START;
            end if;
         elsif at_wait = '1' then
            hold <= hold + 1;
         elsif h = HDMI_H_TOTAL - 1 then
            h        <= 0;
            new_line := true;
            if v = HDMI_V_TOTAL - 1 then
               next_v := pick(RATE_V_FIRST, rate);
            else
               next_v := v + 1;
            end if;
         elsif CORE_RATES = 2 and h = HDMI_SKIP_PIXEL then
            if rate = '0' then
               h <= HDMI_SKIP_PIXEL + 1 + RATE_H_SKIP(0);
            elsif v < RATE_LONG_LINES then
               h <= HDMI_SKIP_PIXEL + RATE_H_SKIP(1);
            else
               h <= HDMI_SKIP_PIXEL + 1 + RATE_H_SKIP(1);
            end if;
         else
            h <= h + 1;
         end if;

         if new_line then
            v    <= next_v;
            racc <= 0;
            rx   <= (others => '0');
            if equals(next_v, RATE_V_PICTURE, rate) then
               rline <= (others => '0');
               rsub  <= 0;
            elsif from(rsub, SCALE_LAST, rate) then
               rline <= next_line(rline);
               rsub  <= 0;
            else
               rsub <= rsub + 1;
            end if;
         elsif h < HDMI_H_ACTIVE and at_wait = '0' then
            -- next source pixel: racc holds h * HDMI_X_STEP mod HDMI_X_WRAP
            if racc >= HDMI_X_WRAP - HDMI_X_STEP then
               racc <= racc + HDMI_X_STEP - HDMI_X_WRAP;
               rx   <= rx + HDMI_X_SKIP + 1;
            else
               racc <= racc + HDMI_X_STEP;
               if HDMI_X_SKIP /= 0 then
                  rx <= rx + HDMI_X_SKIP;
               end if;
            end if;
         end if;
      end if;
   end process;

   de_0  <= '1' when h < HDMI_H_ACTIVE and v < HDMI_V_ACTIVE else '0';
   pic_0 <= '1' when from(v, RATE_V_PICTURE, rate) and not from(v, V_PICTURE_END, rate) else '0';
   hs_0  <= '0' when from(h, RATE_H_SYNC_START, rate) and not from(h, RATE_H_SYNC_END, rate) else '1';
   -- A CEA line starts at its HSync. Counter line v holds the active part of
   -- CEA line v, so VSync starts and ends at the HSync of the line before.
   vs_0  <= '0' when ((from(v, VS_FROM, rate) and not equals(v, VS_FROM, rate)) or
                      (equals(v, VS_FROM, rate) and from(h, RATE_H_SYNC_START, rate))) and
                     (not from(v, VS_TO, rate) or
                      (equals(v, VS_TO, rate) and not from(h, RATE_H_SYNC_START, rate))) else '1';

   process (i_clk_hdmi)
   begin
      if rising_edge(i_clk_hdmi) then
         de_1  <= de_0;
         pic_1 <= pic_0;
         hs_1  <= hs_0;
         vs_1  <= vs_0;
      end if;
   end process;

   rgb_1 <= widen(rdata(3 * C_BITS - 1 downto 2 * C_BITS)) &
            widen(rdata(2 * C_BITS - 1 downto C_BITS)) &
            widen(rdata(C_BITS - 1 downto 0)) when pic_1 = '1' else (others => '0');

   ------------------------------------------------------------------
   -- the buffer
   ------------------------------------------------------------------

   -- four lines: one memory per colour. With 512-pixel lines, 2048 x 8, each
   -- fits one 18 Kbit block RAM.
   gen_four : if HDMI_BUF_LINES = 4 generate
      type   buffer_t is array (0 to 2 ** (LINE_BITS + X_BITS) - 1) of colour_t;
      signal buf_r : buffer_t := (others => (others => '0'));
      signal buf_g : buffer_t := (others => (others => '0'));
      signal buf_b : buffer_t := (others => (others => '0'));
      signal q     : std_logic_vector(3 * C_BITS - 1 downto 0) := (others => '0');
      signal waddr : unsigned(LINE_BITS + X_BITS - 1 downto 0);
      signal raddr : unsigned(LINE_BITS + X_BITS - 1 downto 0);
   begin
      waddr <= wline_now & wx_now;
      raddr <= rline & rx;

      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if wr = '1' then
               buf_r(to_integer(waddr)) <= i_r(7 downto 8 - C_BITS);
               buf_g(to_integer(waddr)) <= i_g(7 downto 8 - C_BITS);
               buf_b(to_integer(waddr)) <= i_b(7 downto 8 - C_BITS);
            end if;
         end if;
      end process;

      process (i_clk_hdmi)
      begin
         if rising_edge(i_clk_hdmi) then
            q <= buf_r(to_integer(raddr)) & buf_g(to_integer(raddr)) & buf_b(to_integer(raddr));
         end if;
      end process;

      rdata <= q;
   end generate;

   -- more lines: they follow each other with no gap, in banks of 2048 pixels.
   -- A bank takes one 18 Kbit block RAM for every 9 bits of a pixel.
   gen_deep : if HDMI_BUF_LINES /= 4 generate
      constant BANKS     : positive := (HDMI_BUF_LINES * HDMI_SRC_WIDTH + 2047) / 2048;
      constant ADDR_BITS : positive := LINE_BITS + X_BITS;
      subtype addr_t  is unsigned(ADDR_BITS - 1 downto 0);
      subtype pixel_t is std_logic_vector(3 * C_BITS - 1 downto 0);
      type    base_t  is array (0 to 2 ** LINE_BITS - 1) of addr_t;
      type    out_t   is array (0 to BANKS - 1) of pixel_t;

      -- the first address of each line
      function bases return base_t is
         variable t : base_t := (others => (others => '0'));
      begin
         for i in 0 to HDMI_BUF_LINES - 1 loop
            t(i) := to_unsigned(i * HDMI_SRC_WIDTH, ADDR_BITS);
         end loop;
         return t;
      end function;

      constant BASE  : base_t := bases;
      signal waddr   : addr_t := (others => '0');
      signal wdata   : pixel_t := (others => '0');
      signal we      : std_logic := '0';
      signal raddr   : addr_t;
      signal rbank   : natural range 0 to BANKS - 1 := 0;
      signal q       : out_t;
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            we    <= wr;
            waddr <= BASE(to_integer(wline_now)) + wx_now;
            wdata <= i_r(7 downto 8 - C_BITS) & i_g(7 downto 8 - C_BITS) & i_b(7 downto 8 - C_BITS);
         end if;
      end process;

      raddr <= BASE(to_integer(rline)) + rx;

      process (i_clk_hdmi)
      begin
         if rising_edge(i_clk_hdmi) then
            rbank <= 0;
            for i in 1 to BANKS - 1 loop
               if raddr(ADDR_BITS - 1 downto 11) = i then
                  rbank <= i;
               end if;
            end loop;
         end if;
      end process;

      gen_bank : for i in 0 to BANKS - 1 generate
         type   bank_t is array (0 to 2047) of pixel_t;
         signal mem : bank_t := (others => (others => '0'));
         signal d   : pixel_t := (others => '0');
      begin
         process (i_clk)
         begin
            if rising_edge(i_clk) then
               if we = '1' and waddr(ADDR_BITS - 1 downto 11) = i then
                  mem(to_integer(waddr(10 downto 0))) <= wdata;
               end if;
            end if;
         end process;

         process (i_clk_hdmi)
         begin
            if rising_edge(i_clk_hdmi) then
               d <= mem(to_integer(raddr(10 downto 0)));
            end if;
         end process;

         q(i) <= d;
      end generate;

      rdata <= q(rbank);
   end generate;

   o_rate  <= rate;
   o_h     <= h;
   o_v     <= v;
   o_hs_0  <= hs_0;
   o_vs_0  <= vs_0;
   o_rgb_1 <= rgb_1;
   o_de_1  <= de_1;
   o_hs_1  <= hs_1;
   o_vs_1  <= vs_1;

end architecture;
