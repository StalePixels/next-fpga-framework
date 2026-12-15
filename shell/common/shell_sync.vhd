-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Two-register synchroniser for a level that changes slowly compared with
-- i_clk. The first register is named cdc_meta: the board constraint files
-- remove timing checks on paths into it.

library ieee;
use ieee.std_logic_1164.all;

entity shell_sync is
   generic (
      INIT    : std_logic := '0'
   );
   port (
      i_clk   : in  std_logic;
      i_level : in  std_logic;
      o_level : out std_logic
   );
end entity;

architecture rtl of shell_sync is

   signal cdc_meta : std_logic := INIT;
   signal cdc_sync : std_logic := INIT;

   attribute ASYNC_REG : string;
   attribute ASYNC_REG of cdc_meta : signal is "TRUE";
   attribute ASYNC_REG of cdc_sync : signal is "TRUE";

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         cdc_meta <= i_level;
         cdc_sync <= cdc_meta;
      end if;
   end process;

   o_level <= cdc_sync;

end architecture;
