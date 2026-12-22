-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The core's SRAM port: 16 bits wide, on clk(SRAM_CLOCK), one access at a
-- time. It handles the pins, the timing, the byte lanes and the chip
-- selects. The core arbitrates between its own users of the SRAM.
--
--   o_ready  a request at this clock edge starts an access. It is high in
--            the last clock of an access, so the next one follows with no
--            gap.
--   i_req    start an access with i_we, i_addr (a word address), i_be and
--            i_din. i_be is for writes; a read gives both bytes.
--   o_done   high for one clock, SRAM_READ_CLOCKS or SRAM_WRITE_CLOCKS
--            after the edge that started the access. For a read, o_dout has
--            the word from then until the next read ends.
--
-- There is no reset: an access that has started always finishes, so a
-- write in progress when the core is reset still ends in order.
--
-- Read:  address, chip select and output enable change on the first edge,
--        and the data pins are taken SRAM_READ_CLOCKS later.
-- Write: address, chip select and data change on the first edge. Write
--        enable and the data drive start one clock later. Write enable
--        rises one clock before the end, and the rest holds until the end.
--
-- So the address never changes within a clock of a write pulse. A read
-- after a write turns output enable on one clock late: the FPGA has then
-- released the data pins. Every pin comes from a register.
--
-- Boards: Issue 2 has four 8-bit chips of 512 KB in two pairs. Address bit
-- 19 picks the pair, and each byte has its own chip select. Issue 4 and 5
-- have one 16-bit chip with byte lane pins. Address bits a board does not
-- have are ignored.

library ieee;
use ieee.std_logic_1164.all;

use work.shell_sram_pkg.all;

entity shell_sram is
   generic (
      BOARD   : natural                                -- 2, 4 or 5
   );
   port (
      i_clk   : in  std_logic;
      o_ready : out std_logic;
      i_req   : in  std_logic;
      i_we    : in  std_logic;
      i_addr  : in  std_logic_vector(20 downto 0);
      i_be    : in  std_logic_vector(1 downto 0);
      i_din   : in  std_logic_vector(15 downto 0);
      o_done  : out std_logic;
      o_dout  : out std_logic_vector(15 downto 0);

      -- pins
      o_a     : out std_logic_vector(20 downto 0);
      o_d     : out std_logic_vector(15 downto 0);
      o_d_oe  : out std_logic;
      i_d     : in  std_logic_vector(15 downto 0);
      o_ce_n  : out std_logic_vector(3 downto 0);
      o_lb_n  : out std_logic;
      o_ub_n  : out std_logic;
      o_oe_n  : out std_logic;
      o_we_n  : out std_logic
   );
end entity;

architecture rtl of shell_sram is

   function longest(a, b : positive) return positive is
   begin
      if a > b then
         return a;
      end if;
      return b;
   end function;

   signal busy     : std_logic := '0';
   signal writing  : std_logic := '0';
   signal step     : natural range 0 to longest(SRAM_READ_CLOCKS, SRAM_WRITE_CLOCKS) - 1 := 0;
   signal last     : std_logic;   -- the access ends at the next edge
   signal ready    : std_logic;
   signal start    : std_logic;
   signal lanes    : std_logic_vector(1 downto 0);
   signal done     : std_logic := '0';

   signal pin_a    : std_logic_vector(20 downto 0) := (others => '0');
   signal pin_d    : std_logic_vector(15 downto 0) := (others => '0');
   signal pin_d_oe : std_logic := '0';
   signal pin_q    : std_logic_vector(15 downto 0) := (others => '0');
   signal pin_ce_n : std_logic_vector(3 downto 0) := (others => '1');
   signal pin_oe_n : std_logic := '1';
   signal pin_we_n : std_logic := '1';

   -- the registers in the pads. A core's constraint files can name pin_a and
   -- pin_ce_n, for a request that comes from another of its clocks.
   attribute iob : string;
   attribute iob of pin_a    : signal is "TRUE";
   attribute iob of pin_d    : signal is "TRUE";
   attribute iob of pin_q    : signal is "TRUE";
   attribute iob of pin_ce_n : signal is "TRUE";
   attribute iob of pin_oe_n : signal is "TRUE";
   attribute iob of pin_we_n : signal is "TRUE";

begin

   last <= '1' when busy = '1' and ((writing = '1' and step = SRAM_WRITE_CLOCKS - 1) or
                                    (writing = '0' and step = SRAM_READ_CLOCKS - 1)) else '0';
   ready <= last or not busy;
   start <= ready and i_req;
   lanes <= i_be when i_we = '1' else "11";

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         done <= last;
         if last = '1' and writing = '0' then
            pin_q <= i_d;
         end if;

         if ready = '1' then
            busy     <= i_req;
            step     <= 0;
            pin_d_oe <= '0';
            pin_we_n <= '1';
            pin_oe_n <= '1';
            pin_ce_n <= (others => '1');
            if i_req = '1' then
               writing  <= i_we;
               pin_a    <= i_addr;
               pin_d    <= i_din;
               -- after a write, output enable waits for the next clock
               pin_oe_n <= i_we or (busy and writing);
               if BOARD /= 2 then
                  pin_ce_n(0) <= '0';
               elsif i_addr(19) = '0' then
                  pin_ce_n(1 downto 0) <= not lanes;
               else
                  pin_ce_n(3 downto 2) <= not lanes;
               end if;
            end if;
         else
            step <= step + 1;
            if writing = '1' then
               pin_d_oe <= '1';
               if step = SRAM_WRITE_CLOCKS - 2 then
                  pin_we_n <= '1';
               else
                  pin_we_n <= '0';
               end if;
            else
               pin_oe_n <= '0';
            end if;
         end if;
      end if;
   end process;

   -- byte lane pins; Issue 2 has none
   gen_lanes : if BOARD /= 2 generate
      signal pin_lb_n : std_logic := '1';
      signal pin_ub_n : std_logic := '1';
      attribute iob of pin_lb_n : signal is "TRUE";
      attribute iob of pin_ub_n : signal is "TRUE";
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if start = '1' then
               pin_lb_n <= not lanes(0);
               pin_ub_n <= not lanes(1);
            end if;
         end if;
      end process;
      o_lb_n <= pin_lb_n;
      o_ub_n <= pin_ub_n;
   end generate;

   gen_no_lanes : if BOARD = 2 generate
      o_lb_n <= '1';
      o_ub_n <= '1';
   end generate;

   o_ready <= ready;
   o_done  <= done;
   o_dout  <= pin_q;

   o_a     <= pin_a;
   o_d     <= pin_d;
   o_d_oe  <= pin_d_oe;
   o_ce_n  <= pin_ce_n;
   o_oe_n  <= pin_oe_n;
   o_we_n  <= pin_we_n;

end architecture;
