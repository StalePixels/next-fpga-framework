-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The frame store's display side, on the HDMI pixel clock: 640 x 480 at 60 Hz,
-- CEA-861 mode 1, whatever the core sends.
--
-- Three lines before the picture it asks for the newest whole frame
-- (o_go), and shell_store_mem sends that one from its start. A frame is thus
-- shown whole, and is shown again when no newer one is there. The picture is
-- in the middle. One of 320 pixels or fewer is shown twice as wide, and one
-- of 240 lines or fewer twice as high.
--
-- shell_store_code has the words of a frame. They are turned into colour
-- numbers in one line buffer: a line replaces the one before it while that
-- one is on the screen, always behind the beam. So a block that is the same
-- as in the line before needs nothing. The numbers become colours as they
-- leave the buffer. There are two sets of colours. A number that is new in
-- the frame gets its colour in both at once. When numbers get other colours,
-- the set that is not in use has them first, and the line they are for
-- changes the sets as it comes on the screen. The other set has them after.
--
-- Output: as shell_hdmi, the position (o_h, o_v) and syncs (o_hs_0, o_vs_0),
-- and one clock later the picture (o_rgb_1, o_de_1) and syncs. The HUD is
-- mixed in here, from i_hud_*, one clock before o_rgb_1.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_video_pkg.all;

entity shell_store_show is
   port (
      i_clk    : in  std_logic;

      o_go     : out std_logic;
      i_word   : in  std_logic_vector(16 downto 0);
      i_valid  : in  std_logic;
      o_pop    : out std_logic;

      -- to the HUD and back, in the same clock
      o_rgb_h  : out std_logic_vector(23 downto 0);
      o_hblank : out std_logic;
      o_vblank : out std_logic;
      i_rgb_h  : in  std_logic_vector(23 downto 0);

      o_h      : out natural range 0 to HDMI_H_TOTAL - 1;
      o_v      : out natural range 0 to HDMI_V_TOTAL - 1;
      o_hs_0   : out std_logic;
      o_vs_0   : out std_logic;
      o_rgb_1  : out std_logic_vector(23 downto 0) := (others => '0');
      o_de_1   : out std_logic := '0';
      o_hs_1   : out std_logic := '1';
      o_vs_1   : out std_logic := '1'
   );
end entity;

architecture rtl of shell_store_show is

   subtype byte_t is std_logic_vector(7 downto 0);
   subtype quad_t is std_logic_vector(31 downto 0);

   signal h        : natural range 0 to HDMI_H_TOTAL - 1 := 0;
   signal v        : natural range 0 to HDMI_V_TOTAL - 1 := HDMI_V_ACTIVE;
   -- the same three clocks later, when the pixel at h is at the HUD
   signal h_1, h_2, h_3 : natural range 0 to HDMI_H_TOTAL - 1 := 0;
   signal v_1, v_2, v_3 : natural range 0 to HDMI_V_TOTAL - 1 := HDMI_V_ACTIVE;
   signal hs, vs, de : std_logic;

   -- the line buffer, 160 words of 4 numbers, and the two sets of colours.
   -- Every second frame uses the upper half of the line buffer: with all 512
   -- places in use, ISE does not take a 9 Kbit block RAM.
   type line_t is array (0 to 511) of quad_t;
   signal line     : line_t := (others => (others => '0'));
   signal line_q   : quad_t := (others => '0');
   type colours_t is array (0 to 511) of std_logic_vector(23 downto 0);
   signal colours  : colours_t := (others => (others => '0'));
   signal colour_we : std_logic;
   signal colour_at : std_logic_vector(8 downto 0);
   signal colour_d : std_logic_vector(23 downto 0);
   signal colour_q : std_logic_vector(23 downto 0) := (others => '0');
   signal number   : byte_t;

   -- the picture on the screen
   signal wide     : std_logic := '0';                         -- shown twice as wide
   signal tall     : std_logic := '0';
   signal left     : natural range 0 to 320 := 0;
   signal top      : natural range 0 to 240 := 0;
   signal rows     : unsigned(8 downto 0) := (others => '0');  -- lines still to show
   signal open_v   : std_logic := '0';
   signal again    : std_logic := '0';                         -- the second showing of a line
   signal open_h   : std_logic := '0';
   signal bx       : unsigned(9 downto 0) := (others => '0');  -- the beam's pixel
   signal bx_half  : std_logic := '0';
   signal on_line  : std_logic := '0';                         -- the buffer's line is on the screen
   signal final    : std_logic;                                -- and for the last time
   signal lane_1   : unsigned(1 downto 0) := "00";
   signal vis_1    : std_logic := '0';
   signal vis_2    : std_logic := '0';

   -- the words of a frame
   type state_t is (IDLE, SEEK, WIDTH, HEIGHT, HEAD, COLOUR_1, COLOUR_2, KINDS, BLOCK_IN, FLUSH);
   signal state    : state_t := IDLE;
   signal go       : std_logic := '0';
   signal size_x   : unsigned(9 downto 0) := (others => '0');
   signal size_y   : unsigned(8 downto 0) := (others => '0');
   signal todo     : unsigned(8 downto 0) := (others => '0');  -- lines still to come
   signal ahead    : std_logic := '0';                         -- the next line to show is in the buffer
   signal early    : std_logic := '0';                         -- it is on the screen before that
   signal count    : unsigned(8 downto 0) := (others => '0');
   signal both     : std_logic := '0';                         -- the colours go into both sets
   signal set      : std_logic := '0';                         -- the set in use
   signal change   : std_logic := '0';                         -- the next line changes it
   signal other    : std_logic := '0';                         -- the colour goes into the second set
   signal rgb_c    : std_logic_vector(23 downto 0) := (others => '0');
   signal at_c     : std_logic_vector(8 downto 0) := (others => '0');
   signal number_c : byte_t := (others => '0');
   signal red      : byte_t := (others => '0');
   signal fixed    : std_logic := '0';
   signal kind_0   : unsigned(3 downto 0) := (others => '0');
   signal kind_1   : unsigned(3 downto 0) := (others => '0');
   signal kind     : unsigned(3 downto 0);
   signal second   : std_logic := '0';                         -- the pair's second block
   signal step     : unsigned(2 downto 0) := (others => '0');  -- bytes of the block taken
   signal at       : unsigned(7 downto 0) := (others => '0');  -- word of the line buffer
   signal use0, use1 : byte_t := (others => '0');
   signal mask     : byte_t := (others => '0');
   signal past     : std_logic_vector(23 downto 0) := (others => '0');   -- the last three bytes
   signal upper    : std_logic := '0';                         -- the next byte is the upper one
   signal byte     : byte_t;
   signal free     : std_logic;                                -- the beam has left word at
   signal take     : std_logic;                                -- a byte
   signal pop_word : std_logic;
   signal put      : std_logic;                                -- d into word at
   signal d        : quad_t;
   signal last     : std_logic;                                -- the block ends

begin

   ------------------------------------------------------------------
   -- position
   ------------------------------------------------------------------

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if h = HDMI_H_TOTAL - 1 then
            h <= 0;
            if v = HDMI_V_TOTAL - 1 then
               v <= 0;
            else
               v <= v + 1;
            end if;
         else
            h <= h + 1;
         end if;
         h_1 <= h;
         v_1 <= v;
         h_2 <= h_1;
         v_2 <= v_1;
         h_3 <= h_2;
         v_3 <= v_2;
      end if;
   end process;

   de <= '1' when h_3 < HDMI_H_ACTIVE and v_3 < HDMI_V_ACTIVE else '0';
   hs <= '0' when h_3 >= HDMI_H_SYNC_START and h_3 < HDMI_H_SYNC_END else '1';
   -- a CEA line starts at its HSync, as in shell_hdmi
   vs <= '0' when (v_3 > HDMI_V_SYNC_START - 1 or (v_3 = HDMI_V_SYNC_START - 1 and h_3 >= HDMI_H_SYNC_START)) and
                  (v_3 < HDMI_V_SYNC_END - 1 or (v_3 = HDMI_V_SYNC_END - 1 and h_3 < HDMI_H_SYNC_START)) else '1';

   o_h    <= h_3;
   o_v    <= v_3;
   o_hs_0 <= hs;
   o_vs_0 <= vs;

   ------------------------------------------------------------------
   -- the beam
   ------------------------------------------------------------------

   final <= again or not tall;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         wide <= '0';
         left <= to_integer(320 - size_x(9 downto 1));
         if size_x <= 320 then
            wide <= '1';
            left <= to_integer(320 - size_x);
         end if;
         tall <= '0';
         top  <= to_integer(240 - size_y(8 downto 1));
         if size_y <= 240 then
            tall <= '1';
            top  <= to_integer(240 - size_y);
         end if;

         if h = HDMI_H_TOTAL - 1 then
            -- the next line
            if v = HDMI_V_TOTAL - 1 then
               open_v <= '0';
               again  <= '0';
               rows   <= size_y;
               if top = 0 and size_y /= 0 then
                  open_v <= '1';
               end if;
            elsif v + 1 = top and rows /= 0 then
               open_v <= '1';
            elsif rows = 0 then
               open_v <= '0';
            end if;
         end if;

         vis_1 <= '0';
         if open_v = '1' and h = left and h < HDMI_H_ACTIVE and rows /= 0 then
            open_h  <= '1';
            on_line <= '1';
            bx      <= (others => '0');
            bx_half <= '0';
         elsif open_h = '1' then
            bx_half <= wide and not bx_half;
            if wide = '0' or bx_half = '1' then
               bx <= bx + 1;
               if bx + 1 = size_x then
                  open_h <= '0';
                  again  <= tall and not again;
                  if final = '1' then
                     on_line <= '0';
                     rows    <= rows - 1;
                  end if;
               end if;
            end if;
         end if;

         lane_1 <= bx(1 downto 0);
         vis_1  <= open_h;
         vis_2  <= vis_1;
         line_q <= line(to_integer(go & bx(9 downto 2)));
         colour_q <= colours(to_integer(unsigned(set & number)));
      end if;
   end process;

   with lane_1 select number <=
      line_q(7 downto 0)   when "00",
      line_q(15 downto 8)  when "01",
      line_q(23 downto 16) when "10",
      line_q(31 downto 24) when others;

   o_rgb_h  <= colour_q when vis_2 = '1' else (others => '0');
   o_hblank <= '0' when h_3 < HDMI_H_ACTIVE else '1';
   o_vblank <= '0' when v_3 < HDMI_V_ACTIVE else '1';

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         o_rgb_1 <= i_rgb_h;
         o_de_1  <= de;
         o_hs_1  <= hs;
         o_vs_1  <= vs;
      end if;
   end process;

   ------------------------------------------------------------------
   -- the words
   ------------------------------------------------------------------

   byte <= i_word(15 downto 8) when upper = '1' else i_word(7 downto 0);
   kind <= kind_1 when second = '1' else kind_0;

   -- the beam reads a word one clock after bx is on it, and has left it for
   -- good when bx is on a later one in the last showing. When the beam is on
   -- the line that still comes in, the words are ahead of it.
   free <= '1' when on_line = '0' or early = '1' or (final = '1' and open_h = '1' and bx(9 downto 2) > at) else '0';

   -- the line buffer's word from the bytes: four pixels
   process (kind, step, byte, past, mask, use0, use1)
      variable m : std_logic_vector(3 downto 0);
   begin
      if step(0) = '0' then
         m := mask(3 downto 0);
      else
         m := mask(7 downto 4);
      end if;
      d <= byte & past;                                        -- BYTE
      case to_integer(kind) is
         when 1 to 5 =>
            for i in 0 to 3 loop
               if (kind(2) = '1' and m(i) = '1') or kind = 2 then
                  d(8 * i + 7 downto 8 * i) <= use1;
               else
                  d(8 * i + 7 downto 8 * i) <= use0;
               end if;
            end loop;
         when 6 =>
            d <= x"0" & byte(7 downto 4) & x"0" & byte(7 downto 4) & x"0" & byte(3 downto 0) & x"0" & byte(3 downto 0);
         when 7 =>
            d <= x"0" & byte(7 downto 4) & x"0" & byte(3 downto 0) &
                 x"0" & past(23 downto 20) & x"0" & past(19 downto 16);
         when 8 =>
            d <= byte & byte & past(23 downto 16) & past(23 downto 16);
         when others =>
            null;
      end case;
   end process;

   process (state, i_valid, free, kind, step)
   begin
      take <= '0';
      put  <= '0';
      last <= '0';
      if state = KINDS then
         take <= i_valid;
      elsif state = BLOCK_IN then
         case to_integer(kind) is
            when 0 =>
               last <= '1';
            when 1 | 2 =>
               put  <= free;
               last <= step(0) and free;
            when 3 =>                                          -- colour, two words
               if step(1) = '0' then
                  take <= i_valid;
               else
                  put  <= free;
                  last <= step(0) and free;
               end if;
            when 4 | 5 =>                                      -- colours, mask, two words
               if step(2) = '0' then
                  take <= i_valid;
               else
                  put  <= free;
                  last <= step(0) and free;
               end if;
            when 6 =>
               take <= i_valid and free;
               put  <= i_valid and free;
               last <= i_valid and free and step(0);
            when 7 | 8 =>
               take <= i_valid and (free or not step(0));
               put  <= i_valid and free and step(0);
               last <= i_valid and free and step(0) and step(1);
            when others =>
               if step(1 downto 0) = 3 then
                  take <= i_valid and free;
                  put  <= i_valid and free;
                  last <= i_valid and free and step(2);
               else
                  take <= i_valid;
               end if;
         end case;
      end if;
   end process;

   process (state, i_valid, ahead, take, upper, todo)
   begin
      pop_word <= '0';
      case state is
         when SEEK =>
            pop_word <= i_valid;
         when WIDTH | HEIGHT | COLOUR_1 | COLOUR_2 =>
            pop_word <= i_valid;
         when HEAD =>
            if ahead = '0' and todo /= 0 then
               pop_word <= i_valid;
            end if;
         when KINDS | BLOCK_IN =>
            pop_word <= take and upper;
         when FLUSH =>
            pop_word <= upper;
         when others =>
            null;
      end case;
   end process;

   colour_we <= '1' when other = '1' or (state = COLOUR_2 and i_valid = '1') else '0';
   colour_at <= at_c  when other = '1' else (not set) & number_c;
   colour_d  <= rgb_c when other = '1' else red & i_word(15 downto 0);

   o_pop <= pop_word;
   o_go  <= go;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if put = '1' then
            line(to_integer(go & at)) <= d;
         end if;
         -- the set that is not in use, and in the clock after that the other
         if colour_we = '1' then
            colours(to_integer(unsigned(colour_at))) <= colour_d;
         end if;
      end if;
   end process;

   process (i_clk)
      variable next_block : boolean;
      variable full       : boolean;   -- the buffer has all of a line
   begin
      if rising_edge(i_clk) then
         next_block := false;
         other      <= '0';

         full := state = FLUSH or (state = HEAD and pop_word = '1' and i_word(15 downto 14) = "00" and
                                   i_word(5 downto 0) = "000000");
         -- a line goes to the screen. If it is not all in the buffer yet, the
         -- rest comes in ahead of the beam.
         if open_v = '1' and h = left and rows /= 0 and again = '0' then
            if ahead = '0' and not full then
               early <= '1';
            end if;
            ahead  <= '0';
            set    <= set xor change;
            change <= '0';
         elsif full then
            ahead <= not early;
            early <= '0';
         end if;

         case state is
            when IDLE =>
               null;

            when SEEK =>
               if i_valid = '1' and i_word(16) = '1' then
                  state <= WIDTH;
               end if;

            when WIDTH =>
               if i_valid = '1' then
                  size_x <= unsigned(i_word(9 downto 0));
                  state  <= HEIGHT;
               end if;

            when HEIGHT =>
               if i_valid = '1' then
                  size_y <= unsigned(i_word(8 downto 0));
                  todo   <= unsigned(i_word(8 downto 0));
                  ahead  <= '0';
                  early  <= '0';
                  change <= '0';
                  use0   <= (others => '0');
                  use1   <= (others => '0');
                  state  <= HEAD;
               end if;

            when HEAD =>
               upper  <= '0';
               second <= '0';
               at     <= (others => '0');
               if todo = 0 then
                  state <= IDLE;
               elsif ahead = '0' and i_valid = '1' then
                  count    <= unsigned(i_word(8 downto 0));
                  both     <= not i_word(15);
                  fixed    <= i_word(13);
                  step     <= (others => '0');
                  if i_word(15 downto 14) /= "00" then
                     state <= COLOUR_1;
                     if i_word(15 downto 14) = "10" then
                        change <= '1';
                     end if;
                  else
                     kind_0 <= unsigned(i_word(12 downto 9));
                     kind_1 <= unsigned(i_word(12 downto 9));
                     count  <= "000" & unsigned(i_word(5 downto 0));
                     if i_word(5 downto 0) = "000000" then
                        todo  <= todo - 1;
                     elsif i_word(13) = '1' then
                        state <= BLOCK_IN;
                     else
                        state <= KINDS;
                     end if;
                  end if;
               end if;

            when COLOUR_1 =>
               if pop_word = '1' then
                  number_c <= i_word(15 downto 8);
                  red      <= i_word(7 downto 0);
                  state    <= COLOUR_2;
               end if;

            when COLOUR_2 =>
               if i_valid = '1' then
                  other <= both;
                  rgb_c <= red & i_word(15 downto 0);
                  at_c  <= set & number_c;
                  count <= count - 1;
                  state <= COLOUR_1;
                  if count = 1 then
                     state <= HEAD;
                  end if;
               end if;

            when KINDS =>
               if take = '1' then
                  kind_0 <= unsigned(byte(3 downto 0));
                  kind_1 <= unsigned(byte(7 downto 4));
                  state  <= BLOCK_IN;
                  if unsigned(byte(3 downto 0)) = 4 then
                     step <= "010";
                  end if;
               end if;

            when BLOCK_IN =>
               if take = '1' then
                  past <= byte & past(23 downto 8);
                  if kind = 3 then
                     use0 <= byte;
                  elsif kind = 5 and step(1 downto 0) = 0 then
                     use0 <= byte;
                  elsif kind = 5 and step(1 downto 0) = 1 then
                     use1 <= byte;
                  elsif kind = 4 or kind = 5 then
                     mask <= byte;
                  end if;
               end if;
               if take = '1' or put = '1' then
                  step <= step + 1;
                  if kind = 3 and step(1) = '0' then
                     step <= "010";
                  elsif (kind = 4 or kind = 5) and step(2 downto 1) = "01" then
                     step <= "100";
                  end if;
               end if;
               if put = '1' then
                  at <= at + 1;
               elsif kind = 0 then
                  at <= at + 2;
               end if;
               if last = '1' then
                  step       <= (others => '0');
                  next_block := true;
               end if;

            when FLUSH =>
               upper <= '0';
               todo  <= todo - 1;
               state <= HEAD;
         end case;

         if take = '1' then
            upper <= not upper;
         end if;

         if next_block then
            second <= not second;
            if second = '0' then
               if kind_1 = 4 then
                  step <= "010";
               end if;
            else
               count <= count - 1;
               if count = 1 then
                  state <= FLUSH;
               elsif fixed = '0' then
                  state <= KINDS;
               end if;
            end if;
         end if;

         if h = 0 and v = HDMI_V_TOTAL - 3 then
            go    <= not go;
            state <= SEEK;
         end if;
      end if;
   end process;

end architecture;
