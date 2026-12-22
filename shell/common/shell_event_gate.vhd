-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The event view's way to the core, with the HUD in between.
--
-- While the HUD is open, a key that goes down does not reach the core. A key
-- that goes up does, so that no key stays down in the core when it is
-- released with the HUD open.
--
-- Bit 10 of both signals changes at each event. The core gets a bit 10 of
-- its own: with some events left out, the one from the key table could have
-- the same value at two events in a row, and the core would miss the second.

library ieee;
use ieee.std_logic_1164.all;

entity shell_event_gate is
   port (
      i_clk      : in  std_logic;
      i_hud_open : in  std_logic;
      i_event    : in  std_logic_vector(10 downto 0);
      o_event    : out std_logic_vector(10 downto 0)
   );
end entity;

architecture rtl of shell_event_gate is

   signal seen : std_logic := '0';
   signal gate : std_logic_vector(10 downto 0) := (others => '0');

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         seen <= i_event(10);
         if i_event(10) /= seen and (i_hud_open = '0' or i_event(9) = '0') then
            gate <= (not gate(10)) & i_event(9 downto 0);
         end if;
      end if;
   end process;

   o_event <= gate;

end architecture;
