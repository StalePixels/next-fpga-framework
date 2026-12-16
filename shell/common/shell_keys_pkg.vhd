-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Keyboard key numbers and the fixed maps that use them.
--
-- A key is numbered by its PS/2 scan code set 2 make code, with bit 8 set
-- for codes that follow E0: the same as bits 8:0 of MiSTer's ps2_key. The
-- key-state table, the event view and the pad view all use these numbers.
--
-- The Next's matrix has 8 rows and 7 columns. Columns 0 to 4 are the
-- Spectrum keys; columns 5 and 6 are the Next's extra keys. Each matrix
-- position has the key number of the PS/2 key the ZX Spectrum Next core
-- pairs it with (its keymaps.vhd):
--
--   col  0      1     2   3   4   5           6
--   row 0 CAPS   Z     X   C   V   EXTEND      UP
--       1 A      S     D   F   G   CAPS LOCK   GRAPH
--       2 Q      W     E   R   T   TRUE VIDEO  INV VIDEO
--       3 1      2     3   4   5   BREAK       EDIT
--       4 0      9     8   7   6   ;           "
--       5 P      O     I   U   Y   ,           .
--       6 ENTER  L     K   J   H   DELETE      RIGHT
--       7 SPACE  SYM   M   N   B   LEFT        DOWN
--
--   CAPS SHIFT = left Shift, SYMBOL SHIFT = left Ctrl, EXTEND = left Alt,
--   GRAPH = right Alt, TRUE VIDEO = Tab, INV VIDEO = \, BREAK = Esc,
--   EDIT = `, DELETE = Backspace, " = '.
--
-- Matrix combos, NMI held as the modifier: NMI + 1 to 9 and 0 give F1 to
-- F10.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package shell_keys_pkg is

   subtype key_t is unsigned(8 downto 0);
   type key_array_t is array (natural range <>) of key_t;

   constant MATRIX_ROWS : positive := 8;
   constant MATRIX_COLS : positive := 7;
   constant MATRIX_KEYS : positive := MATRIX_ROWS * MATRIX_COLS;

   -- position row * 7 + col
   constant MATRIX_MAP : key_array_t(0 to MATRIX_KEYS - 1) := (
      to_unsigned(16#12#, 9), to_unsigned(16#1A#, 9), to_unsigned(16#22#, 9), to_unsigned(16#21#, 9), to_unsigned(16#2A#, 9), to_unsigned(16#11#, 9), to_unsigned(256 + 16#75#, 9),
      to_unsigned(16#1C#, 9), to_unsigned(16#1B#, 9), to_unsigned(16#23#, 9), to_unsigned(16#2B#, 9), to_unsigned(16#34#, 9), to_unsigned(16#58#, 9), to_unsigned(256 + 16#11#, 9),
      to_unsigned(16#15#, 9), to_unsigned(16#1D#, 9), to_unsigned(16#24#, 9), to_unsigned(16#2D#, 9), to_unsigned(16#2C#, 9), to_unsigned(16#0D#, 9), to_unsigned(16#5D#, 9),
      to_unsigned(16#16#, 9), to_unsigned(16#1E#, 9), to_unsigned(16#26#, 9), to_unsigned(16#25#, 9), to_unsigned(16#2E#, 9), to_unsigned(16#76#, 9), to_unsigned(16#0E#, 9),
      to_unsigned(16#45#, 9), to_unsigned(16#46#, 9), to_unsigned(16#3E#, 9), to_unsigned(16#3D#, 9), to_unsigned(16#36#, 9), to_unsigned(16#4C#, 9), to_unsigned(16#52#, 9),
      to_unsigned(16#4D#, 9), to_unsigned(16#44#, 9), to_unsigned(16#43#, 9), to_unsigned(16#3C#, 9), to_unsigned(16#35#, 9), to_unsigned(16#41#, 9), to_unsigned(16#49#, 9),
      to_unsigned(16#5A#, 9), to_unsigned(16#4B#, 9), to_unsigned(16#42#, 9), to_unsigned(16#3B#, 9), to_unsigned(16#33#, 9), to_unsigned(16#66#, 9), to_unsigned(256 + 16#74#, 9),
      to_unsigned(16#29#, 9), to_unsigned(16#14#, 9), to_unsigned(16#3A#, 9), to_unsigned(16#31#, 9), to_unsigned(16#32#, 9), to_unsigned(256 + 16#6B#, 9), to_unsigned(256 + 16#72#, 9)
   );

   -- combos: the matrix position of each digit 1, 2, ... 9, 0, and the key
   -- it gives with NMI held, F1 ... F10
   constant COMBOS : positive := 10;
   type natural_array_t is array (natural range <>) of natural;
   constant COMBO_POS : natural_array_t(0 to COMBOS - 1) := (
      21, 22, 23, 24, 25, 32, 31, 30, 29, 28
   );
   constant COMBO_KEY : key_array_t(0 to COMBOS - 1) := (
      to_unsigned(16#05#, 9), to_unsigned(16#06#, 9), to_unsigned(16#04#, 9), to_unsigned(16#0C#, 9), to_unsigned(16#03#, 9),
      to_unsigned(16#0B#, 9), to_unsigned(16#83#, 9), to_unsigned(16#0A#, 9), to_unsigned(16#01#, 9), to_unsigned(16#09#, 9)
   );

   -- pad view, the fixed default: the arrow keys (the Next's own and PS/2)
   -- for the directions, Space for fire. Order: right, left, down, up, fire.
   constant PAD_KEYS : key_array_t(0 to 4) := (
      to_unsigned(256 + 16#74#, 9), to_unsigned(256 + 16#6B#, 9), to_unsigned(256 + 16#72#, 9), to_unsigned(256 + 16#75#, 9), to_unsigned(16#29#, 9)
   );

   -- the HUD menu's keys: the arrow keys, Enter, Space. Order: right, left,
   -- down, up, Enter, Space.
   constant HUD_KEYS : key_array_t(0 to 5) := (
      to_unsigned(256 + 16#74#, 9), to_unsigned(256 + 16#6B#, 9), to_unsigned(256 + 16#72#, 9), to_unsigned(256 + 16#75#, 9), to_unsigned(16#5A#, 9), to_unsigned(16#29#, 9)
   );

end package;
