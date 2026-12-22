-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The two PS/2 ports of the Next's socket, for the keyboard and the mouse.
--
-- The socket has two pairs of pins: the first is clock and data, the second
-- pin 6 (clock) and pin 2 (data). The Next's ps2 setting (i_mode) says which
-- pair has which, as on the ZX Spectrum Next core:
--
--   0  keyboard on the first pair, mouse on the second
--   1  mouse on the first pair, keyboard on the second
--
-- Every build follows it for the shell's keyboard receiver. With
-- MOUSE_TO_CORE the other pair goes to the core, as open-drain lines. The
-- shell only listens to the keyboard, so it never pulls the keyboard's pins.
--
-- i_mode is on another clock. It is 1 until the microcontroller has read the
-- setting, and changes at most once.

library ieee;
use ieee.std_logic_1164.all;

use work.shell_input_pkg.all;

entity shell_ps2_ports is
   port (
      i_clk            : in  std_logic;
      i_mode           : in  std_logic;

      -- levels at the pins, and '1' to pull a pin low
      i_first_clk      : in  std_logic;
      i_first_data     : in  std_logic;
      i_second_clk     : in  std_logic;
      i_second_data    : in  std_logic;
      o_first_clk_low  : out std_logic;
      o_first_data_low : out std_logic;
      o_second_clk_low  : out std_logic;
      o_second_data_low : out std_logic;

      o_kbd_clk        : out std_logic;
      o_kbd_data       : out std_logic;

      o_mouse_clk      : out std_logic;
      o_mouse_data     : out std_logic;
      i_mouse_clk_low  : in  std_logic;
      i_mouse_data_low : in  std_logic
   );
end entity;

architecture rtl of shell_ps2_ports is

   signal mode : std_logic;

begin

   mode_sync : entity work.shell_sync
   generic map (INIT => '1')
   port map (i_clk => i_clk, i_level => i_mode, o_level => mode);

   o_kbd_clk  <= i_second_clk  when mode = '1' else i_first_clk;
   o_kbd_data <= i_second_data when mode = '1' else i_first_data;

   o_first_clk_low   <= i_mouse_clk_low  and mode;
   o_first_data_low  <= i_mouse_data_low and mode;
   o_second_clk_low  <= i_mouse_clk_low  and not mode;
   o_second_data_low <= i_mouse_data_low and not mode;

   gen_mouse : if MOUSE_TO_CORE generate
      o_mouse_clk  <= i_first_clk  when mode = '1' else i_second_clk;
      o_mouse_data <= i_first_data when mode = '1' else i_second_data;
   end generate;

   -- shell_core then pulls no pin: it gives the inverse of these
   gen_no_mouse : if not MOUSE_TO_CORE generate
      o_mouse_clk  <= '1';
      o_mouse_data <= '1';
   end generate;

end architecture;
