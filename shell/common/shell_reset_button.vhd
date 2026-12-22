-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- RESET button.
--
-- Two debounce filters in a row clean the button's level: the first takes out
-- noise shorter than 16 clocks, the second waits for 80 ms without a change.
-- The press acts on release:
--
--   released before LONG_PRESS_MS : o_core_reset pulses for RESET_PULSE_MS
--   held for LONG_PRESS_MS or more: o_reboot rises and stays high
--
-- All logic runs on i_clk, which must be CLK_HZ.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity shell_reset_button is
   generic (
      CLK_HZ         : positive;
      LONG_PRESS_MS  : positive := 1000;
      RESET_PULSE_MS : positive := 2
   );
   port (
      i_clk          : in  std_logic;
      i_reset        : in  std_logic;
      i_button_n     : in  std_logic;   -- board pin, low while pressed
      o_core_reset   : out std_logic;
      o_reboot       : out std_logic
   );
end entity;

architecture rtl of shell_reset_button is

   constant MS_TICKS     : positive := CLK_HZ / 1000;

   signal button_meta    : std_logic := '1';
   signal button_sync    : std_logic := '1';
   signal button_noise_n : std_logic;
   signal button_db_n    : std_logic;
   signal button_db_n_d  : std_logic := '1';

   signal ms_count       : natural range 0 to MS_TICKS - 1 := 0;
   signal ms_tick        : std_logic := '0';
   signal db_tick        : std_logic := '0';
   signal db_count       : natural range 0 to 9 := 0;

   signal held_ms        : natural range 0 to LONG_PRESS_MS := 0;
   signal pulse_ms       : natural range 0 to RESET_PULSE_MS := 0;
   signal reboot         : std_logic := '0';

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         button_meta <= i_button_n;
         button_sync <= button_meta;
      end if;
   end process;

   -- 1 ms tick, and a 10 ms tick for the second debounce stage

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         ms_tick <= '0';
         db_tick <= '0';
         if ms_count = MS_TICKS - 1 then
            ms_count <= 0;
            ms_tick  <= '1';
            if db_count = 9 then
               db_count <= 0;
               db_tick  <= '1';
            else
               db_count <= db_count + 1;
            end if;
         else
            ms_count <= ms_count + 1;
         end if;
      end if;
   end process;

   db_noise : entity work.shell_debounce
   generic map (INITIAL_LEVEL => '1', COUNTER_SIZE => 4)   -- 16 clocks
   port map (i_clk => i_clk, i_ce => '1', i_level => button_sync, o_level => button_noise_n);

   db_bounce : entity work.shell_debounce
   generic map (INITIAL_LEVEL => '1', COUNTER_SIZE => 3)   -- 8 x 10 ms
   port map (i_clk => i_clk, i_ce => db_tick, i_level => button_noise_n, o_level => button_db_n);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         button_db_n_d <= button_db_n;
         if i_reset = '1' then
            held_ms  <= 0;
            pulse_ms <= 0;
            reboot   <= '0';
         else
            if button_db_n = '0' then
               if ms_tick = '1' and held_ms /= LONG_PRESS_MS then
                  held_ms <= held_ms + 1;
               end if;
            else
               held_ms <= 0;
            end if;

            if button_db_n = '1' and button_db_n_d = '0' then
               if held_ms = LONG_PRESS_MS then
                  reboot <= '1';
               else
                  pulse_ms <= RESET_PULSE_MS;
               end if;
            elsif ms_tick = '1' and pulse_ms /= 0 then
               pulse_ms <= pulse_ms - 1;
            end if;
         end if;
      end if;
   end process;

   o_core_reset <= '1' when pulse_ms /= 0 else '0';
   o_reboot     <= reboot;

end architecture;
