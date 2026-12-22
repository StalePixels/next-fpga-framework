-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- Debounce filter for one level.
--
-- o_level takes the value of i_level when i_level has not changed for
-- 2**COUNTER_SIZE clocks with i_ce high. Any change of i_level starts the
-- count again, also a change between two of those clocks. o_level is
-- INITIAL_LEVEL at start.
--
-- i_level must be synchronous to i_clk.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity shell_debounce is
   generic (
      INITIAL_LEVEL : std_logic := '1';
      COUNTER_SIZE  : positive
   );
   port (
      i_clk   : in  std_logic;
      i_ce    : in  std_logic;
      i_level : in  std_logic;
      o_level : out std_logic
   );
end entity;

architecture rtl of shell_debounce is

   constant STEADY : unsigned(COUNTER_SIZE - 1 downto 0) := (others => '1');

   signal previous : std_logic := INITIAL_LEVEL;
   signal level    : std_logic := INITIAL_LEVEL;
   signal count    : unsigned(COUNTER_SIZE - 1 downto 0) := (others => '0');

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         previous <= i_level;
         if i_level /= previous then
            count <= (others => '0');
         elsif i_ce = '1' then
            if count = STEADY then
               level <= previous;
            else
               count <= count + 1;
            end if;
         end if;
      end if;
   end process;

   o_level <= level;

end architecture;
