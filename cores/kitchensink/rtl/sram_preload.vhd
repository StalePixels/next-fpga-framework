-- StalePixels FPGA Framework: Kitchen Sink 2, preloaded file example
-- SPDX-License-Identifier: MPL-2.0
--
-- Checks a file that the Next firmware put in the SRAM before it started the
-- core. In core.ini:
--
--   [core]
--   firmware =
--       resource=test.bin,10
--
--   [sram]
--   clock = mem        (a name from [clocks])
--
-- The file is in the core's folder on the SD card. The number is the SRAM page
-- where it starts, 0 to 15. A page is 16 KB, so byte n of the file is at byte
-- address page * 16384 + n. The SRAM port counts 16-bit words: word w has
-- byte 2w in bits 7 to 0 and byte 2w + 1 in bits 15 to 8.
--
-- The firmware loads the file only when it starts the core itself, and
-- nothing clears the SRAM. A core has to tell its own file from what
-- another core left there. This file starts with eight known bytes, and its
-- words add up to 0:
--
--   o_loaded = 0                the eight bytes are not there: not loaded
--   o_loaded = 1, o_good = 0    the file is there and damaged
--   o_loaded = 1, o_good = 1    the file is good
--
-- The check runs once, after the first i_reset, and keeps its result. The core
-- can use the memory for something else when o_busy is 0. It makes one read at
-- a time and waits for its answer. sram_test.vhd shows the fast way.
--
-- To use it in another core: list this file in core.ini [sources], and
-- connect the instance as computer.vhd does. Everything is on the clock that
-- [sram] names. To remove it: delete the firmware lines and this file's line
-- from core.ini, and the instance and the choice of who has the SRAM port
-- from computer.vhd.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sram_preload is
   generic (
      PAGE  : natural range 0 to 15;   -- where the file starts, as in core.ini
      WORDS : positive                 -- the file's length, in 16-bit words
   );
   port (
      i_clk        : in  std_logic;
      i_reset      : in  std_logic;

      -- the shell's SRAM port, for reads
      i_sram_ready : in  std_logic;
      o_sram_req   : out std_logic;
      o_sram_addr  : out std_logic_vector(20 downto 0);
      i_sram_done  : in  std_logic;
      i_sram_dout  : in  std_logic_vector(15 downto 0);

      o_busy       : out std_logic;
      o_loaded     : out std_logic;
      o_good       : out std_logic
   );
end entity;

architecture rtl of sram_preload is

   type words_t is array (0 to 3) of std_logic_vector(15 downto 0);
   constant START : words_t := (x"494B", x"4354", x"4548", x"324E");   -- "KITCHEN2"

   constant PAGE_WORDS : natural := 8192;

   signal busy   : std_logic := '1';
   signal req    : std_logic := '0';
   signal asked  : std_logic := '0';   -- the read has started
   signal word   : natural range 0 to WORDS - 1 := 0;
   signal sum    : unsigned(15 downto 0) := (others => '0');
   signal loaded : std_logic := '1';
   signal good   : std_logic := '0';

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if busy = '1' and i_reset = '0' then
            if req = '0' and asked = '0' then
               req <= '1';
            elsif req = '1' then
               if i_sram_ready = '1' then
                  req   <= '0';
                  asked <= '1';
               end if;
            elsif i_sram_done = '1' then
               asked <= '0';
               sum   <= sum + unsigned(i_sram_dout);
               if word < 4 then
                  if i_sram_dout /= START(word mod 4) then
                     loaded <= '0';
                  end if;
               end if;
               if word = WORDS - 1 then
                  busy <= '0';
                  if sum + unsigned(i_sram_dout) = 0 then
                     good <= '1';
                  end if;
               else
                  word <= word + 1;
               end if;
            end if;
         elsif busy = '1' then
            -- a reset during the check starts it again
            req    <= '0';
            asked  <= '0';
            word   <= 0;
            sum    <= (others => '0');
            loaded <= '1';
         end if;
      end if;
   end process;

   o_sram_req  <= req;
   o_sram_addr <= std_logic_vector(to_unsigned(PAGE * PAGE_WORDS + word, 21));
   o_busy      <= busy;
   o_loaded    <= loaded and not busy;
   o_good      <= good and loaded;

end architecture;
