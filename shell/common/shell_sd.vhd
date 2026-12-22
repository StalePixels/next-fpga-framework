-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The SD card's handover from the microcontroller to the core.
--
-- The microcontroller has the card from the start. When it has read its
-- files it leaves the card deselected and raises i_give. The core then gets
-- the card's chip select, clock and data lines, and o_core_owns goes high.
-- The core keeps the card until i_reset.
--
-- The lines change hands only while both chip selects are high, so the card
-- sees no edge of its select, and ignores what its clock does.
--
-- i_core_cs_n is on the core's clock. Everything else is on i_clk.

library ieee;
use ieee.std_logic_1164.all;

entity shell_sd is
   port (
      i_clk       : in  std_logic;
      i_reset     : in  std_logic;
      i_give      : in  std_logic;
      o_core_owns : out std_logic;

      i_mcu_cs_n  : in  std_logic;
      i_mcu_sclk  : in  std_logic;
      i_mcu_mosi  : in  std_logic;

      i_core_cs_n : in  std_logic;
      i_core_sclk : in  std_logic;
      i_core_mosi : in  std_logic;

      o_cs_n      : out std_logic;
      o_sclk      : out std_logic;
      o_mosi      : out std_logic
   );
end entity;

architecture rtl of shell_sd is

   signal owns      : std_logic := '0';
   signal core_idle : std_logic;

begin

   idle_sync : entity work.shell_sync
   port map (i_clk => i_clk, i_level => i_core_cs_n, o_level => core_idle);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_reset = '1' then
            owns <= '0';
         elsif i_give = '1' and i_mcu_cs_n = '1' and core_idle = '1' then
            owns <= '1';
         end if;
      end if;
   end process;

   o_core_owns <= owns;

   o_cs_n <= i_core_cs_n when owns = '1' else i_mcu_cs_n;
   o_sclk <= i_core_sclk when owns = '1' else i_mcu_sclk;
   o_mosi <= i_core_mosi when owns = '1' else i_mcu_mosi;

end architecture;
