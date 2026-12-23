-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The frame store's memory side, on the clock of the SRAM port. It writes the
-- coded frames of shell_store_code to the SRAM, and reads the newest whole
-- one for shell_store_show.
--
-- Two buffers of 160 K words, from STORE_BASE. A frame goes into the buffer
-- that does not have the newest whole frame, and becomes the newest when all
-- of it is there. The reader can still be in that buffer, so a word is
-- written only behind the reader. When the writer comes too close, it gives
-- the frame up. A frame that is given up, or that is not good, is never read.
--
-- To save SRAM time some frames are not written:
--   * One that is the same as the newest, as far as the frame before it
--     shows: two frames in a row were equal, and the store has them. Every
--     32nd is written all the same.
--   * The one after a frame of 96 K words or more.
--
-- Words from the coder: bits 17 and 16 are 00 for data, 01 for the start of a
-- frame, 10 for its width, and 11 for its end, with bit 15 good, bit 14 equal
-- to the frame before, and the height. Words to shell_store_show: bit 16 is 1 for
-- the start of a frame, before its width and its height. A height
-- of 0 is no frame.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_store_pkg.all;

entity shell_store_mem is
   port (
      i_clk    : in  std_logic;

      -- from the coder's queue
      i_word   : in  std_logic_vector(17 downto 0);
      i_valid  : in  std_logic;
      i_half   : in  std_logic;
      i_ended  : in  std_logic;                     -- the queue has the rest of a frame
      o_pop    : out std_logic;

      -- to the display's queue
      i_go     : in  std_logic;                     -- changes for each frame to read
      i_level  : in  unsigned(10 downto 0);
      o_push   : out std_logic := '0';
      o_word   : out std_logic_vector(16 downto 0) := (others => '0');

      -- SRAM, through shell_sram_share
      o_req    : out std_logic;
      o_urgent : out std_logic;
      o_we     : out std_logic;
      o_addr   : out std_logic_vector(20 downto 0);
      o_din    : out std_logic_vector(15 downto 0);
      i_start  : in  std_logic;
      i_read   : in  std_logic;
      i_dout   : in  std_logic_vector(15 downto 0)
   );
end entity;

architecture rtl of shell_store_mem is

   subtype addr_t is unsigned(20 downto 0);
   constant BASE_0  : addr_t := to_unsigned(STORE_BASE, 21);
   constant BASE_1  : addr_t := to_unsigned(STORE_BASE + 5 * 32768, 21);

   -- the two buffers: what the last whole frame there has
   type addrs_t is array (0 to 1) of addr_t;
   type sizes_t is array (0 to 1) of std_logic_vector(9 downto 0);
   signal ends      : addrs_t := (others => (others => '0'));
   signal widths    : sizes_t := (others => (others => '0'));
   signal heights   : sizes_t := (others => (others => '0'));
   signal newest    : natural range 0 to 1 := 0;
   -- in registers: for a RAM this small ISE takes one with a port that has no
   -- use, and reports it (Par:288)
   attribute ram_extract : string;
   attribute ram_extract of ends    : signal is "no";
   attribute ram_extract of widths  : signal is "no";
   attribute ram_extract of heights : signal is "no";

   -- writer
   signal writing   : std_logic := '0';                      -- this frame goes to the SRAM
   signal w_buf     : natural range 0 to 1 := 0;
   signal w_addr    : addr_t := BASE_0;
   signal w_blocks  : unsigned(2 downto 0) := (others => '0'); -- whole 32 K words written
   signal w_width   : std_logic_vector(9 downto 0) := (others => '0');
   signal behind    : std_logic := '0';                      -- w_addr is free to write
   signal settled   : std_logic := '0';                      -- behind is for this w_addr
   signal kept      : std_logic := '0';                      -- the store has the last frame sent
   signal still     : std_logic := '0';                      -- the last two frames were equal
   signal rest      : std_logic := '0';                      -- the newest frame was large
   signal skipped   : unsigned(4 downto 0) := (others => '0');
   signal kind      : std_logic_vector(1 downto 0);
   signal load      : std_logic;                             -- a word goes from the queue to w_word
   signal pop       : std_logic;
   signal ended     : std_logic;
   -- the word to write next, and its place. The request to the SRAM comes from
   -- registers only.
   signal w_word    : std_logic_vector(15 downto 0) := (others => '0');
   signal w_at      : addr_t := BASE_0;
   signal w_full    : std_logic := '0';
   signal w_hurry   : std_logic := '0';                      -- the queue is half full, or has the end of a frame

   -- reader
   signal go        : std_logic;
   signal go_d      : std_logic := '0';
   -- the three words before a frame, one bit for each: start, width, height
   signal head      : std_logic_vector(1 to 3) := "000";
   signal r_buf     : natural range 0 to 1 := 0;
   signal r_addr    : addr_t := BASE_0;
   signal r_end     : addr_t := BASE_0;
   signal r_more    : std_logic := '0';
   signal room      : std_logic := '0';
   signal low       : std_logic := '0';
   signal short     : std_logic := '0';
   signal running   : natural range 0 to 3 := 0;             -- reads without their word
   signal r_want    : std_logic := '0';
   signal reads     : std_logic;                             -- the request is the reader's

begin

   kind   <= i_word(17 downto 16);
   -- both are urgent when their queue is on the wrong side of the middle, and
   -- so is the end of a frame. The display goes first when it has less than a quarter, or else the coder.
   reads    <= r_want and (short or not (w_full and w_hurry));
   o_req    <= r_want or w_full;
   o_urgent <= (r_want and low) or (w_full and w_hurry);
   o_we     <= not reads;
   o_addr   <= std_logic_vector(r_addr) when reads = '1' else std_logic_vector(w_at);
   o_din    <= w_word;

   -- the end of a frame waits until its last word is on the way
   load <= i_valid and writing and settled and behind and not w_full when kind = "00" else '0';
   pop  <= '0' when i_valid = '0' else
           load or not writing when kind = "00" else
           not w_full;
   o_pop <= pop;

   ended_sync : entity work.shell_sync
   port map (i_clk => i_clk, i_level => i_ended, o_level => ended);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         w_hurry <= i_half or ended;
         if load = '1' then
            w_word <= i_word(15 downto 0);
            w_at   <= w_addr;
            w_full <= '1';
         elsif i_start = '1' and reads = '0' then
            w_full <= '0';
         end if;

         behind  <= '0';
         if w_buf /= r_buf or (r_more = '0' and head = "000") or w_addr(20 downto 3) < r_addr(20 downto 3) then
            behind <= '1';
         end if;
         settled <= '1';

         if pop = '1' then
            case kind is
               when "00" =>
                  if writing = '1' then
                     w_addr <= w_addr + 1;
                     if w_addr(14 downto 0) = (14 downto 0 => '1') then
                        w_blocks <= w_blocks + 1;
                        if w_blocks = 4 then
                           writing <= '0';
                        end if;
                     end if;
                  end if;
                  settled <= '0';
               when "01" =>
                  w_buf    <= 1 - newest;
                  w_blocks <= (others => '0');
                  if newest = 1 then
                     w_addr <= BASE_0;
                  else
                     w_addr <= BASE_1;
                  end if;
                  settled <= '0';
                  if rest = '1' or (kept = '1' and still = '1' and skipped /= 31) then
                     writing <= '0';
                     skipped <= skipped + 1;
                  else
                     writing <= '1';
                     skipped <= (others => '0');
                  end if;
               when "10" =>
                  w_width <= i_word(9 downto 0);
               when others =>
                  still <= i_word(15) and i_word(14);
                  rest  <= '0';
                  if writing = '1' and i_word(15) = '1' then
                     newest         <= w_buf;
                     ends(w_buf)    <= w_addr;
                     widths(w_buf)  <= w_width;
                     heights(w_buf) <= i_word(9 downto 0);
                     kept           <= '1';
                     if w_blocks >= 3 then
                        rest <= '1';
                     end if;
                  else
                     kept <= kept and i_word(15) and i_word(14);
                  end if;
                  writing <= '0';
            end case;
         elsif i_valid = '1' and kind = "00" and writing = '1' and settled = '1' and behind = '0' then
            writing <= '0';
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- reader
   ------------------------------------------------------------------

   go_sync : entity work.shell_sync
   port map (i_clk => i_clk, i_level => i_go, o_level => go);

   process (i_clk)
      variable n : natural range 0 to 4;
   begin
      if rising_edge(i_clk) then
         go_d   <= go;
         low    <= not (i_level(10) or i_level(9));
         short  <= not (i_level(10) or i_level(9) or i_level(8));
         room   <= '0';
         if i_level < 1016 then
            room <= '1';
         end if;
         o_push <= '0';

         -- one clock after a read has started this is for the next one
         r_want <= '0';
         if r_more = '1' and room = '1' and head = "000" and running /= 3 and i_start = '0' then
            r_want <= '1';
         end if;

         n := running;
         if i_read = '1' then
            n      := n - 1;
            o_push <= '1';
            o_word <= '0' & i_dout;
         end if;
         if i_start = '1' and reads = '1' then
            n      := n + 1;
            r_addr <= r_addr + 1;
            if r_addr + 1 = r_end then
               r_more <= '0';
            end if;
         end if;
         running <= n;

         if go /= go_d then
            head   <= "100";
            r_more <= '0';
         elsif head /= "000" and running = 0 then
            o_push <= '1';
            head <= '0' & head(1 to 2);
            if head(1) = '1' then
               r_buf  <= newest;
               if newest = 0 then
                  r_addr <= BASE_0;
               else
                  r_addr <= BASE_1;
               end if;
               o_word <= '1' & x"0000";
            elsif head(2) = '1' then
               o_word <= "0000000" & widths(r_buf);
               r_end  <= ends(r_buf);
            else
               o_word <= "0000000" & heights(r_buf);
               if heights(r_buf) /= "0000000000" then
                  r_more <= '1';
               end if;
            end if;
         end if;
      end if;
   end process;

end architecture;
