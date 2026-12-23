-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The frame store's coder, on the core's video clock. It takes the core's
-- pixels as colour numbers (i_index), and sends each frame as a short list of
-- 16-bit words. No pixel is lost: shell_store_show gets back the same
-- numbers, and the 24-bit colour that each one had.
--
-- A frame is at most 640 x 480. Of a larger one, evenly spaced pixels and
-- lines are left out. A picture is coded by blocks of 8 pixels, two blocks to
-- a pair. The code of a line:
--
--   colours    01, 10 or 11 in bits 15 and 14, and their count in bits 8 to 0.
--              Then two words for each: number and red, green and blue. 01: the
--              numbers are new in this frame. 10: some had another colour in
--              the lines before. The same list then comes once more after the
--              line, with 11, for the second set of colours that
--              shell_store_show has.
--   the line   00 in bits 15 and 14, and the count of pairs in bits 5 to 0. The
--              rest of the line is the same as in the line before. Bit 13 set:
--              every block has the kind in bits 12 to 9. If not, a byte with
--              the two kinds, first block in the low half, is before each pair.
--   the blocks bytes, the low half of each word first:
--
--     0 SAME    none     as in the line before
--     1 FLAT0   none     the first of the two colours in use
--     2 FLAT1   none     the second
--     3 FLAT    1        a colour, which becomes the first in use
--     4 MASK    1        a bit a pixel, bit 0 the leftmost: first or second in use
--     5 TWO     3        two colours, which become the ones in use, and the mask
--     6 NIB2    2        4 bits a pixel, each pixel shown twice
--     7 NIB     4        4 bits a pixel
--     8 BYTE2   4        8 bits a pixel, each pixel shown twice
--     9 BYTE    8        8 bits a pixel
--
-- Bit 13 is for lines that gain nothing from kinds of their own: the line
-- before had fewer than CHEAP_MIN blocks of the kinds 0 to 5.
--
-- Each line is coded while the next one comes in. One block RAM has three
-- lines: the one that comes in, the one that is coded and the one before. The
-- other has the colour of each number, and a queue of the ones to send.
--
-- A frame is not good when a line in it has another width than the line
-- before, when the words did not fit in the queue, or when it starts within
-- 256 clocks of the one before. The first frame after a
-- change of width is such a frame.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity shell_store_code is
   port (
      i_clk    : in  std_logic;
      i_ce_pix : in  std_logic;                       -- not in two clocks running
      i_index  : in  std_logic_vector(7 downto 0);
      i_rgb    : in  std_logic_vector(23 downto 0);
      i_hblank : in  std_logic;
      i_vblank : in  std_logic;

      o_push   : out std_logic := '0';
      o_word   : out std_logic_vector(17 downto 0) := (others => '0');
      i_level  : in  unsigned(10 downto 0);
      o_ended  : out std_logic := '0'                 -- all words of the frame are out
   );
end entity;

architecture rtl of shell_store_code is

   constant CHEAP_MIN : natural := 6;                               -- even

   subtype byte_t is std_logic_vector(7 downto 0);
   subtype quad_t is std_logic_vector(31 downto 0);
   subtype kind_t is unsigned(3 downto 0);
   constant K_SAME  : kind_t := x"0";
   constant K_FLAT0 : kind_t := x"1";
   constant K_FLAT1 : kind_t := x"2";
   constant K_FLAT  : kind_t := x"3";
   constant K_MASK  : kind_t := x"4";
   constant K_TWO   : kind_t := x"5";
   constant K_NIB2  : kind_t := x"6";
   constant K_NIB   : kind_t := x"7";
   constant K_BYTE2 : kind_t := x"8";
   constant K_BYTE  : kind_t := x"9";

   -- three lines of 160 words of 4 pixels, from 0, 160 and 320
   type lines_t is array (0 to 511) of quad_t;
   signal lines     : lines_t := (others => (others => '0'));
   type bank_t is array (0 to 2) of unsigned(8 downto 0);
   constant BANK    : bank_t := (to_unsigned(0, 9), to_unsigned(160, 9), to_unsigned(320, 9));
   signal la_addr   : unsigned(8 downto 0);
   signal la_we     : std_logic;
   signal la_q      : quad_t := (others => '0');
   signal lb_addr   : unsigned(8 downto 0);
   signal lb_q      : quad_t := (others => '0');

   -- 0 to 255: bit 32 set when the number is in use in this frame, and its
   -- colour. 256 to 511: the queue, number and colour.
   type colours_t is array (0 to 511) of std_logic_vector(32 downto 0);
   signal colours   : colours_t := (others => (others => '0'));
   signal ta_addr   : std_logic_vector(8 downto 0);
   signal ta_we     : std_logic;
   signal ta_d      : std_logic_vector(32 downto 0);
   signal tb_addr   : std_logic_vector(8 downto 0);
   signal tb_q      : std_logic_vector(32 downto 0) := (others => '0');

   ------------------------------------------------------------------
   -- pixels in
   ------------------------------------------------------------------

   signal act       : std_logic;
   signal act_d     : std_logic := '0';
   signal vb_d      : std_logic := '1';
   signal seen      : unsigned(11 downto 0) := (others => '0');   -- pixels of this line
   signal width     : unsigned(11 downto 0) := (others => '0');   -- and of the last one
   signal wide      : std_logic := '0';                           -- width above 640
   signal acc_x     : unsigned(11 downto 0) := (others => '0');
   signal rows      : unsigned(10 downto 0) := (others => '0');
   signal height    : unsigned(10 downto 0) := (others => '0');
   signal tall      : std_logic := '0';                           -- height above 480
   signal acc_y     : unsigned(10 downto 0) := (others => '0');
   signal keep_y    : std_logic := '1';

   signal x         : unsigned(9 downto 0) := (others => '0');    -- pixels kept, up to 640
   signal sr        : quad_t := (others => '0');
   signal px        : byte_t := (others => '0');
   signal px_rgb    : std_logic_vector(23 downto 0) := (others => '0');
   signal px_ev     : std_logic := '0';                           -- one clock after a pixel
   signal px_new    : std_logic := '0';                           -- and it is the core's
   signal px_at     : unsigned(9 downto 0) := (others => '0');
   signal look      : std_logic := '0';                           -- tb_q has the colour of px
   signal add       : std_logic := '0';                           -- entry goes into the queue
   signal entry     : quad_t := (others => '0');
   signal pad       : std_logic := '0';                           -- the line has ended, fill the block
   signal commit    : std_logic := '0';
   signal differs   : std_logic;
   signal same_colour : std_logic;

   signal b_in, b_cur, b_old : natural range 0 to 2;
   signal turn      : natural range 0 to 2 := 0;
   signal first_in  : std_logic := '1';                           -- no line of this frame yet
   signal pairs_in  : unsigned(5 downto 0) := (others => '0');
   signal low_in    : std_logic := '1';                           -- every number is below 16
   signal twin_in   : std_logic := '1';                           -- every second pixel repeats the first
   signal size_x    : unsigned(9 downto 0) := (others => '0');
   signal size_y    : unsigned(8 downto 0) := (others => '0');
   signal qw        : unsigned(7 downto 0) := (others => '0');
   signal more      : unsigned(8 downto 0) := (others => '0');    -- numbers for this line
   signal changed   : std_logic := '0';                           -- one had another colour
   signal clear     : unsigned(8 downto 0) := (others => '1');    -- bit 8 set: at rest
   signal sum       : quad_t := (others => '0');
   signal sum_last  : quad_t := (others => '0');
   signal bad       : std_logic := '0';
   signal done_in   : std_logic := '0';                           -- the frame has ended
   signal done_good : std_logic := '0';
   signal done_same : std_logic := '0';
   signal done_x    : unsigned(9 downto 0) := (others => '0');
   signal done_y    : unsigned(8 downto 0) := (others => '0');

   ------------------------------------------------------------------
   -- the line that is coded
   ------------------------------------------------------------------

   type state_t is (IDLE, START, LIST, AGAIN, COLOUR_1, COLOUR_2, HEAD, CODE, LAST, SIZE, FINISH);
   signal state     : state_t := IDLE;
   signal line_due  : std_logic := '0';
   signal end_due   : std_logic := '0';
   signal l_first   : std_logic := '0';
   signal l_pairs   : unsigned(5 downto 0) := (others => '0');
   signal l_low     : std_logic := '0';
   signal l_twin    : std_logic := '0';
   signal l_more    : unsigned(8 downto 0) := (others => '0');
   signal l_changed : std_logic := '0';
   signal l_count   : unsigned(8 downto 0) := (others => '0');
   signal l_again   : std_logic := '0';                           -- the list goes out once more
   signal l_from    : unsigned(7 downto 0) := (others => '0');    -- its first entry in the queue
   signal l_held    : std_logic := '0';                           -- and it still has to be read
   signal l_blocks  : unsigned(6 downto 0) := (others => '0');
   signal qr        : unsigned(7 downto 0) := (others => '0');
   signal qr_ok     : std_logic := '0';                           -- tb_q has the entry at qr
   signal gb       : std_logic_vector(15 downto 0) := (others => '0');
   signal lost      : std_logic := '0';                           -- the queue had no room
   signal room      : std_logic := '0';
   signal fixed     : std_logic := '0';
   signal fixed_k   : kind_t := K_SAME;

   -- look at the blocks of a pair, one pixel a clock
   signal t         : unsigned(4 downto 0) := (others => '1');    -- 31: at rest
   signal t_wait    : std_logic := '0';                           -- a pair is ready for the writer
   signal c_pair    : unsigned(5 downto 0) := (others => '0');
   signal word_at   : unsigned(7 downto 0) := (others => '0');
   signal cw        : quad_t := (others => '0');
   signal p         : byte_t;
   signal p_d       : byte_t := (others => '0');
   signal use0, use1 : byte_t := (others => '0');                 -- the two colours in use
   signal a, b      : byte_t := (others => '0');                  -- the first two in this block
   signal has_b     : std_logic := '0';
   signal more_ab   : std_logic := '0';
   signal in_use    : std_logic := '0';
   signal mask_use  : byte_t := (others => '0');
   signal mask_ab   : std_logic_vector(7 downto 1) := (others => '0');   -- pixel 0 is always a
   signal same      : std_logic := '0';
   signal twin      : std_logic := '0';
   signal low       : std_logic := '0';
   signal cheap     : unsigned(6 downto 1) := (others => '1');    -- half of their number
   signal cheap_n   : unsigned(6 downto 0) := (others => '0');
   signal half_p    : std_logic := '0';                           -- half of the pixel store
   type kinds_t is array (0 to 1) of kind_t;
   type bytes_t is array (0 to 1) of byte_t;
   signal ck        : kinds_t := (others => K_SAME);
   signal ca, cb, cm : bytes_t := (others => (others => '0'));

   -- write the bytes of a pair
   signal w_run     : std_logic := '0';
   signal w_kinds   : std_logic := '0';                           -- the byte with the kinds is next
   signal w_blk     : natural range 0 to 1 := 0;
   signal w_at      : unsigned(2 downto 0) := (others => '0');
   signal w_half    : std_logic := '0';
   signal wk        : kinds_t := (others => K_SAME);
   signal wa, wb, wm : bytes_t := (others => (others => '0'));
   signal w_nib     : std_logic_vector(3 downto 0) := (others => '0');
   signal w_kind    : kind_t;                                     -- of the block
   signal two       : std_logic_vector(15 downto 0);
   signal two_at    : unsigned(1 downto 0);
   signal two_ra    : unsigned(3 downto 0);
   signal two_wa    : unsigned(3 downto 0);
   signal two_we    : std_logic;
   signal two_d     : std_logic_vector(15 downto 0);
   signal byte      : byte_t;
   signal byte_ok   : std_logic;
   signal w_next    : std_logic;                                  -- the block ends
   signal hold      : byte_t := (others => '0');
   signal hold_ok   : std_logic := '0';

   -- eleven steps of a 32-bit shift register with feedback, and the pixel
   function add_sum(s : quad_t; d : std_logic_vector(23 downto 0)) return quad_t is
      variable v : quad_t := s;
   begin
      for i in 1 to 11 loop
         if v(31) = '1' then
            v := (v(30 downto 0) & '0') xor x"04C11DB7";
         else
            v := v(30 downto 0) & '0';
         end if;
      end loop;
      v(23 downto 0) := v(23 downto 0) xor d;
      return v;
   end function;

begin

   ------------------------------------------------------------------
   -- memories
   ------------------------------------------------------------------

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if la_we = '1' then
            lines(to_integer(la_addr)) <= sr;
         end if;
         la_q <= lines(to_integer(la_addr));
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         lb_q <= lines(to_integer(lb_addr));
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if ta_we = '1' then
            colours(to_integer(unsigned(ta_addr))) <= ta_d;
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         tb_q <= colours(to_integer(unsigned(tb_addr)));
      end if;
   end process;

   b_in  <= turn;
   b_cur <= 2 when turn = 0 else turn - 1;
   b_old <= 0 when turn = 2 else turn + 1;

   ------------------------------------------------------------------
   -- pixels in
   ------------------------------------------------------------------

   act <= not (i_hblank or i_vblank);

   process (i_clk)
      variable keep : boolean;
      variable s    : unsigned(11 downto 0);
      variable sy   : unsigned(10 downto 0);
   begin
      if rising_edge(i_clk) then
         px_ev  <= '0';
         commit <= '0';
         if i_ce_pix = '1' then
            act_d <= act;
            vb_d  <= i_vblank;
            keep  := false;
            if act = '1' then
               seen <= seen + 1;
               s    := acc_x + 640;
               if wide = '0' then
                  keep := true;
               elsif s >= width then
                  keep  := true;
                  acc_x <= s - width;
               else
                  acc_x <= s;
               end if;
               px     <= i_index;
               px_rgb <= i_rgb;
            end if;
            if x /= 640 and (keep or (pad = '1' and x(2 downto 0) /= 0)) then
               -- the lanes above the pixel get it too, so a word is always whole
               for i in 0 to 3 loop
                  if i >= to_integer(x(1 downto 0)) then
                     if act = '1' then
                        sr(8 * i + 7 downto 8 * i) <= i_index;
                     else
                        sr(8 * i + 7 downto 8 * i) <= px;
                     end if;
                  end if;
               end loop;
               px_ev  <= '1';
               px_new <= act;
               px_at  <= x;
               x      <= x + 1;
            end if;

            if act_d = '1' and act = '0' then
               -- a line has ended
               pad    <= '1';
               size_x <= x;
               width  <= seen;
               wide   <= '0';
               if seen > 640 then
                  wide <= '1';
               end if;
               seen   <= (others => '0');
               acc_x  <= (others => '0');
               rows   <= rows + 1;
               sy     := acc_y + 480;
               keep_y <= '1';
               if tall = '1' then
                  if sy >= height then
                     acc_y <= sy - height;
                  else
                     acc_y  <= sy;
                     keep_y <= '0';
                  end if;
               end if;
            elsif pad = '1' and x(2 downto 0) = 0 then
               pad    <= '0';
               x      <= (others => '0');
               commit <= keep_y;
            end if;

            if vb_d = '1' and i_vblank = '0' then
               acc_y <= (others => '0');
            end if;
            if rows /= 0 and i_vblank = '1' and vb_d = '1' and pad = '0' and act_d = '0' then
               -- the frame has ended, and its last line is in
               rows   <= (others => '0');
               height <= rows;
               tall   <= '0';
               if rows > 480 then
                  tall <= '1';
               end if;
            end if;
         end if;
      end if;
   end process;

   -- port A of the lines: the word that has come in, or before that the same
   -- word of the line before, to compare
   la_we   <= px_ev when px_at(1 downto 0) = 3 else '0';
   la_addr <= BANK(b_in) + px_at(9 downto 2) when px_at(1 downto 0) = 3 else
              BANK(b_cur) + px_at(9 downto 2);
   differs <= '1' when first_in = '1' or la_q /= sr else '0';

   -- the colour of a number: port B reads it one clock after the pixel
   same_colour <= '1' when tb_q = '1' & x"00" & px_rgb else '0';

   process (add, entry, look, same_colour, clear, px, px_rgb, qw)
   begin
      ta_we   <= '0';
      ta_addr <= '0' & px;
      ta_d    <= '1' & x"00" & px_rgb;
      if clear(8) = '0' then
         ta_we   <= '1';
         ta_addr <= '0' & std_logic_vector(clear(7 downto 0));
         ta_d    <= (others => '0');
      elsif look = '1' then
         ta_we   <= not same_colour;
      elsif add = '1' then
         ta_we   <= '1';
         ta_addr <= '1' & std_logic_vector(qw);
         ta_d    <= '0' & entry;
      end if;
   end process;

   tb_addr <= '0' & px when px_ev = '1' else '1' & std_logic_vector(qr);

   process (i_clk)
      variable frame_end : boolean;
   begin
      if rising_edge(i_clk) then
         look <= px_ev and px_new;
         add  <= look and not same_colour;
         if look = '1' then
            entry <= px & px_rgb;      -- px is the next pixel in the clock after
         end if;
         if look = '1' and same_colour = '0' and tb_q(32) = '1' then
            changed <= '1';
         end if;
         if add = '1' then
            qw   <= qw + 1;
            more <= more + 1;
         end if;

         if px_ev = '1' then
            if px_new = '1' then
               sum <= add_sum(sum, px_rgb);
            end if;
            if px(7 downto 4) /= x"0" then
               low_in <= '0';
            end if;
            if (px_at(1 downto 0) = 1 and sr(15 downto 8) /= sr(7 downto 0)) or
               (px_at(1 downto 0) = 3 and sr(31 downto 24) /= sr(23 downto 16)) then
               twin_in <= '0';
            end if;
            if px_at(1 downto 0) = 3 and differs = '1' then
               pairs_in <= px_at(9 downto 4) + 1;
            end if;
         end if;

         if clear(8) = '0' then
            clear <= clear + 1;
         end if;

         frame_end := false;
         done_in   <= '0';
         if i_ce_pix = '1' then
            if act_d = '1' and act = '0' and seen /= width then
               bad <= '1';
            end if;
            if rows /= 0 and i_vblank = '1' and vb_d = '1' and pad = '0' and act_d = '0' then
               frame_end := true;
            end if;
         end if;

         if add = '1' and (more(8) = '1' or (l_held = '1' and more + l_count = 256)) then
            bad <= '1';                 -- the queue is full
         end if;
         if px_ev = '1' and clear(8) = '0' then
            bad <= '1';                 -- too soon after the frame before
         end if;

         if commit = '1' then
            turn     <= b_old;
            first_in <= '0';
            pairs_in <= (others => '0');
            low_in   <= '1';
            twin_in  <= '1';
            more     <= (others => '0');
            changed  <= '0';
            size_y   <= size_y + 1;
            sum      <= add_sum(sum, x"A5C3F0");
            if state /= IDLE or line_due = '1' then
               bad <= '1';
            end if;
         elsif pad = '1' and keep_y = '0' and x(2 downto 0) = 0 and i_ce_pix = '1' then
            -- a line that is left out
            pairs_in <= (others => '0');
            low_in   <= '1';
            twin_in  <= '1';
         end if;

         if frame_end then
            done_in   <= '1';
            done_good <= not bad;
            done_same <= '0';
            if sum = sum_last then
               done_same <= not bad;
            end if;
            sum_last <= sum;
            done_x   <= size_x;
            done_y   <= size_y;
            sum      <= (others => '1');
            size_y   <= (others => '0');
            bad      <= '0';
            if rows /= height and (tall = '1' or rows > 480) then
               done_good <= '0';
            end if;
            first_in <= '1';
            clear    <= (others => '0');
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- port B of the lines: the words of the pair, and those of the line before
   ------------------------------------------------------------------

   lb_addr <= BANK(b_old) + word_at when t(1 downto 0) = 1 else BANK(b_cur) + word_at;
   p       <= cw(7 downto 0);

   ------------------------------------------------------------------
   -- the bytes of a pair
   ------------------------------------------------------------------

   w_kind <= wk(w_blk);
   two_at <= w_at(1 downto 0) when w_kind /= K_BYTE else w_at(2 downto 1);
   two_ra <= not half_p & to_unsigned(w_blk, 1) & two_at;

   process (w_run, w_kinds, w_blk, w_at, w_kind, wk, wa, wb, wm, two, w_nib)
   begin
      byte    <= two(7 downto 0);
      byte_ok <= '0';
      w_next  <= '0';
      if w_run = '1' then
         if w_kinds = '1' then
            byte    <= std_logic_vector(wk(1)) & std_logic_vector(wk(0));
            byte_ok <= '1';
         else
            case w_kind is
               when K_FLAT =>
                  byte    <= wa(w_blk);
                  byte_ok <= '1';
                  w_next  <= '1';
               when K_MASK =>
                  byte    <= wm(w_blk);
                  byte_ok <= '1';
                  w_next  <= '1';
               when K_TWO =>
                  byte_ok <= '1';
                  if w_at = 0 then
                     byte <= wa(w_blk);
                  elsif w_at = 1 then
                     byte <= wb(w_blk);
                  else
                     byte   <= wm(w_blk);
                     w_next <= '1';
                  end if;
               when K_NIB2 =>
                  byte    <= two(3 downto 0) & w_nib;
                  byte_ok <= w_at(0);
                  if w_at = 3 then
                     w_next <= '1';
                  end if;
               when K_NIB =>
                  byte    <= two(11 downto 8) & two(3 downto 0);
                  byte_ok <= '1';
                  if w_at = 3 then
                     w_next <= '1';
                  end if;
               when K_BYTE2 =>
                  byte_ok <= '1';
                  if w_at = 3 then
                     w_next <= '1';
                  end if;
               when K_BYTE =>
                  byte_ok <= '1';
                  if w_at(0) = '1' then
                     byte <= two(15 downto 8);
                  end if;
                  if w_at = 7 then
                     w_next <= '1';
                  end if;
               when others =>
                  w_next <= '1';
            end case;
         end if;
      end if;
   end process;

   -- two pixels at a time, the second in the high half. A RAM for each bit: for
   -- a wider one ISE takes RAM32M, and reports its fourth port (Par:288).
   two_we <= '1' when t >= 3 and t <= 17 and t(0) = '1' else '0';
   two_wa <= half_p & resize(t(4 downto 1) - 1, 3);
   two_d  <= p & p_d;

   gen_pixels : for i in 0 to 15 generate
      type bits_t is array (0 to 15) of std_logic_vector(0 downto 0);
      signal bits : bits_t := (others => "0");
      attribute ram_style : string;
      attribute ram_style of bits : signal is "distributed";
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if two_we = '1' then
               bits(to_integer(two_wa))(0) <= two_d(i);
            end if;
         end if;
      end process;
      two(i) <= bits(to_integer(two_ra))(0);
   end generate;

   ------------------------------------------------------------------
   -- one line at a time
   ------------------------------------------------------------------

   process (i_clk)
      variable k      : kind_t;
      variable send   : boolean;
      variable word   : std_logic_vector(17 downto 0);
      variable eq_a, eq_b, eq_0, eq_1 : boolean;
      variable new_0, new_1 : boolean;
      variable blk    : natural range 0 to 1;
      variable v_same, v_twin, v_low, v_use : std_logic;
      variable n      : natural range 0 to 7;
   begin
      if rising_edge(i_clk) then
         send   := false;
         word   := (others => '0');
         o_push <= '0';
         room   <= '0';
         if i_level < 1016 then
            room <= '1';
         end if;
         qr_ok  <= '0';

         if commit = '1' then
            line_due  <= '1';
            l_first   <= first_in;
            l_pairs   <= pairs_in;
            l_low     <= low_in;
            l_twin    <= twin_in;
            l_more    <= more;
            l_changed <= changed;
            l_count   <= more;
            l_from    <= qw - more(7 downto 0);
            l_held    <= '1';
            l_blocks  <= size_x(9 downto 3);
            if size_x(2 downto 0) /= 0 then
               l_blocks <= size_x(9 downto 3) + 1;
            end if;
         end if;
         if done_in = '1' then
            end_due <= '1';
         end if;

         case state is
            when IDLE =>
               -- the end of a frame goes before the first line of the next
               if line_due = '1' and not (end_due = '1' and l_first = '1') then
                  if l_first = '1' then
                     state <= START;
                  else
                     state <= LIST;
                  end if;
               elsif end_due = '1' then
                  state <= SIZE;
               end if;

            when START =>
               if room = '1' then
                  o_push <= '1';
                  o_word <= "01" & x"0000";
                  lost   <= '0';
                  o_ended <= '0';
                  cheap  <= (others => '1');
                  use0   <= (others => '0');
                  use1   <= (others => '0');
                  state  <= LIST;
               end if;

            when LIST =>
               state   <= HEAD;
               l_again <= '0';
               qr      <= l_from;
               if l_more /= 0 then
                  send  := true;
                  word  := "00" & l_changed & not l_changed & "00000" & std_logic_vector(l_more);
                  state <= COLOUR_1;
               end if;

            when AGAIN =>
               send    := true;
               word    := "00" & "11" & "00000" & std_logic_vector(l_count);
               qr      <= l_from;
               l_more  <= l_count;
               l_again <= '1';
               state   <= COLOUR_1;

            when COLOUR_1 =>
               -- tb_q has the entry when the clock before was not a pixel's
               if qr_ok = '1' then
                  send     := true;
                  word     := "00" & tb_q(31 downto 16);
                  gb       <= tb_q(15 downto 0);
                  qr       <= qr + 1;
                  l_more   <= l_more - 1;
                  state    <= COLOUR_2;
               else
                  qr_ok <= not px_ev;
               end if;

            when COLOUR_2 =>
               send  := true;
               word  := "00" & gb;
               qr_ok <= not px_ev;
               state <= COLOUR_1;
               if l_more = 0 then
                  state  <= HEAD;
                  l_held <= l_changed and not l_again;
                  if l_again = '1' then
                     line_due <= '0';
                     state    <= IDLE;
                  end if;
               end if;

            when HEAD =>
               send  := true;
               fixed <= '0';
               if cheap < CHEAP_MIN / 2 then
                  fixed <= '1';
                  word(13) := '1';
               end if;
               if l_low = '1' and l_twin = '1' then
                  k := K_NIB2;
               elsif l_low = '1' then
                  k := K_NIB;
               elsif l_twin = '1' then
                  k := K_BYTE2;
               else
                  k := K_BYTE;
               end if;
               fixed_k <= k;
               word(12 downto 9) := std_logic_vector(k);
               word(5 downto 0)  := std_logic_vector(l_pairs);
               c_pair  <= (others => '0');
               word_at <= (others => '0');
               cheap_n <= (others => '0');
               hold_ok <= '0';
               t_wait  <= '0';
               if l_pairs = 0 then
                  state <= LAST;
               else
                  t     <= (others => '0');
                  state <= CODE;
               end if;

            when CODE =>
               new_0 := false;
               new_1 := false;
               -- the kind of a block, one clock after its last pixel
               if t = 10 or t = 18 then
                  blk := 0;
                  if t = 18 then
                     blk := 1;
                  end if;
                  if same = '1' or c_pair & to_unsigned(blk, 1) = l_blocks then
                     k := K_SAME;
                  elsif has_b = '0' and a = use0 then
                     k := K_FLAT0;
                  elsif has_b = '0' and a = use1 then
                     k := K_FLAT1;
                  elsif has_b = '0' then
                     k := K_FLAT;
                  elsif in_use = '1' then
                     k := K_MASK;
                  elsif more_ab = '0' then
                     k := K_TWO;
                  elsif twin = '1' and low = '1' then
                     k := K_NIB2;
                  elsif low = '1' then
                     k := K_NIB;
                  elsif twin = '1' then
                     k := K_BYTE2;
                  else
                     k := K_BYTE;
                  end if;
                  if k <= K_TWO then
                     cheap_n <= cheap_n + 1;
                  end if;
                  if fixed = '1' then
                     ck(blk) <= fixed_k;
                  else
                     ck(blk) <= k;
                     if k = K_FLAT or k = K_TWO then
                        use0  <= a;
                        new_0 := true;
                     end if;
                     if k = K_TWO then
                        use1  <= b;
                        new_1 := true;
                     end if;
                  end if;
                  ca(blk) <= a;
                  cb(blk) <= b;
                  cm(blk) <= mask_ab & '0';
                  if k = K_MASK then
                     cm(blk) <= mask_use;
                  end if;
               end if;

               ----------------------------------------------------
               -- look: words read at t = 0, 1, 4, 5 and so on, pixel n of the
               -- pair at t = n + 2
               ----------------------------------------------------
               if t /= 31 then
                  t <= t + 1;
                  p_d <= p;
                  cw  <= x"00" & cw(31 downto 8);
                  if t(1 downto 0) = 1 and t(4) = '0' then
                     cw      <= lb_q;
                     word_at <= word_at + 1;
                  end if;
                  if t >= 2 and t <= 17 then
                     n     := to_integer(t(2 downto 0) - 2);
                     eq_a  := p = a;
                     eq_b  := p = b;
                     -- the first pixel of a block meets the colours that the
                     -- block before puts into use in this clock
                     eq_0  := p = use0;
                     eq_1  := p = use1;
                     if new_0 then
                        eq_0 := eq_a;
                     end if;
                     if new_1 then
                        eq_1 := eq_b;
                     end if;
                     v_same := same;
                     v_twin := twin;
                     v_low  := low;
                     v_use  := in_use;
                     if n = 0 then
                        a        <= p;
                        has_b    <= '0';
                        more_ab  <= '0';
                        mask_ab  <= (others => '0');
                        v_same   := not l_first;
                        v_twin   := '1';
                        v_low    := '1';
                        v_use    := '1';
                     elsif not eq_a then
                        mask_ab(n) <= '1';
                        if has_b = '0' then
                           b     <= p;
                           has_b <= '1';
                        elsif not eq_b then
                           more_ab <= '1';
                        end if;
                     end if;
                     -- the word of the line before is there with pixel 0 and 4
                     if (n = 0 or n = 4) and lb_q /= cw then
                        v_same := '0';
                     end if;
                     mask_use(n) <= '0';
                     if eq_1 and not eq_0 then
                        mask_use(n) <= '1';
                     end if;
                     if not eq_0 and not eq_1 then
                        v_use := '0';
                     end if;
                     if p(7 downto 4) /= x"0" then
                        v_low := '0';
                     end if;
                     if (n mod 2) = 1 and p /= p_d then
                        v_twin := '0';
                     end if;
                     same   <= v_same;
                     twin   <= v_twin;
                     low    <= v_low;
                     in_use <= v_use;
                  end if;
                  if t = 18 then
                     t      <= (others => '1');
                     t_wait <= '1';
                  end if;
               end if;

               -- a pair goes to the writer when that has ended the one before
               if t_wait = '1' and w_run = '0' then
                  t_wait  <= '0';
                  half_p  <= not half_p;
                  wk      <= ck;
                  wa      <= ca;
                  wb      <= cb;
                  wm      <= cm;
                  w_run   <= '1';
                  w_kinds <= not fixed;
                  w_blk   <= 0;
                  w_at    <= (others => '0');
                  c_pair  <= c_pair + 1;
                  if c_pair + 1 /= l_pairs then
                     t <= (others => '0');
                  end if;
               elsif t = 31 and t_wait = '0' and w_run = '0' then
                  state <= LAST;
               end if;

               ----------------------------------------------------
               -- write
               ----------------------------------------------------
               w_nib <= two(3 downto 0);
               if w_run = '1' then
                  if w_kinds = '1' then
                     w_kinds <= '0';
                  elsif w_next = '1' then
                     w_at <= (others => '0');
                     if w_blk = 1 then
                        w_run <= '0';
                     else
                        w_blk <= 1;
                     end if;
                  else
                     w_at <= w_at + 1;
                  end if;
               end if;
               if byte_ok = '1' then
                  hold    <= byte;
                  hold_ok <= not hold_ok;
                  if hold_ok = '1' then
                     send := true;
                     word := "00" & byte & hold;
                  end if;
               end if;

            when LAST =>
               if hold_ok = '1' then
                  send := true;
                  word := "00" & x"00" & hold;
               end if;
               if l_pairs /= 0 then
                  cheap <= cheap_n(6 downto 1);
               end if;
               if l_changed = '1' then
                  state <= AGAIN;
               else
                  line_due <= '0';
                  state    <= IDLE;
               end if;

            when SIZE =>
               if room = '1' then
                  o_push <= '1';
                  o_word <= "10" & "000000" & std_logic_vector(done_x);
                  state  <= FINISH;
               end if;

            when FINISH =>
               if room = '1' then
                  o_push  <= '1';
                  o_word  <= "11" & (done_good and not lost) & (done_same and not lost) & "00000" & std_logic_vector(done_y);
                  end_due <= '0';
                  o_ended <= '1';
                  state   <= IDLE;
               end if;
         end case;

         if send then
            if room = '1' and lost = '0' then
               o_push <= '1';
               o_word <= word;
            else
               lost <= '1';
            end if;
         end if;
      end if;
   end process;

end architecture;
