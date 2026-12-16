-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- First-order delta-sigma DAC for one analogue audio output. The pin's
-- density of ones follows the sample: 16-bit signed in, offset to unsigned,
-- added into a 16-bit accumulator every clock; the carry out is the pin.
-- The board's RC filter on the pin turns the bit stream into the audio
-- level.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity shell_audio_dac is
   port (
      i_clk    : in  std_logic;
      i_sample : in  std_logic_vector(15 downto 0);   -- signed
      o_pin    : out std_logic
   );
end entity;

architecture rtl of shell_audio_dac is

   signal level : unsigned(15 downto 0);
   signal sigma : unsigned(16 downto 0) := (others => '0');

begin

   level <= unsigned((not i_sample(15)) & i_sample(14 downto 0));

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         sigma <= ('0' & sigma(15 downto 0)) + ('0' & level);
      end if;
   end process;

   o_pin <= sigma(16);

end architecture;
