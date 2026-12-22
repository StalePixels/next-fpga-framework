-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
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

   -- KEY_SYMBOLS (core.ini [input] symbols): the matrix gives a PC with a US
   -- layout what the Next's keys have printed on them. SYMBOL_MAP has two
   -- entries for each matrix position and then for F1 to F8: 0 to 63 for the
   -- key alone, 64 to 127 for the key with SYMBOL SHIFT. Bits 8..0 are the
   -- key number, bits 10..9 what the PC's Shift must be:
   --   00 as it is, 01 up, 10 down, 11 the key gives nothing
   -- EXTEND is left Ctrl and GRAPH left Alt. With SYMBOL SHIFT, DELETE is the
   -- PC's Delete key, F1 is F11 and F2 is F12. SYMBOL SHIFT itself gives
   -- nothing, so its two entries hold F9 and F10.
   constant POS_CAPS   : natural := 0;
   constant POS_EXTEND : natural := 5;
   constant POS_GRAPH  : natural := 13;
   constant POS_DELETE : natural := 47;
   constant POS_SYMBOL : natural := 50;
   constant KEY_SHIFT  : key_t := to_unsigned(16#12#, 9);
   type symbol_map_t is array (0 to 127) of std_logic_vector(10 downto 0);
   constant SYMBOL_MAP : symbol_map_t := (
      "00000010010", "00000011010", "00000100010", "00000100001", "00000101010", "00000010100", "00101110101",
      "00000011100", "00000011011", "00000100011", "00000101011", "00000110100", "00001011000", "00000010001",
      "00000010101", "00000011101", "00000100100", "00000101101", "00000101100", "00000001101", "00001011101",
      "00000010110", "00000011110", "00000100110", "00000100101", "00000101110", "00001110110", "00000001110",
      "00001000101", "00001000110", "00000111110", "00000111101", "00000110110", "00001001100", "00001010010",
      "00001001101", "00001000100", "00001000011", "00000111100", "00000110101", "00001000001", "00001001001",
      "00001011010", "00001001011", "00001000010", "00000111011", "00000110011", "00001100110", "00101110100",
      "00000101001", "00000000001", "00000111010", "00000110001", "00000110010", "00101101011", "00101110010",
      "00000000101", "00000000110", "00000000100", "00000001100",
      "00000000011", "00000001011", "00010000011", "00000001010",

      "00000010010", "10001001100", "11000000000", "10001001010", "01001001010", "00000010100", "00101110101",
      "10000001110", "10001011101", "01001011101", "10001010100", "10001011011", "00001011000", "00000010001",
      "11000000000", "11000000000", "11000000000", "10001000001", "10001001001", "00000001101", "00001011101",
      "10000010110", "10000011110", "10000100110", "10000100101", "10000101110", "00001110110", "00000001110",
      "10001001110", "10001000101", "10001000110", "01001010010", "10000111101", "00001001100", "00001010010",
      "10001010010", "01001001100", "11000000000", "01001011011", "01001010100", "00001000001", "00001001001",
      "00001011010", "01001010101", "10001010101", "01001001110", "10000110110", "00101110001", "00101110100",
      "00000101001", "00000001001", "01001001001", "01001000001", "10000111110", "00101101011", "00101110010",
      "00001111000", "00000000111", "00000000100", "00000001100",
      "00000000011", "00000001011", "00010000011", "00000001010"
   );

   -- pad view, the fixed default: the arrow keys (the Next's own and PS/2)
   -- for the directions, Space for fire. Order: right, left, down, up, fire.
   constant PAD_KEYS : key_array_t(0 to 4) := (
      to_unsigned(256 + 16#74#, 9), to_unsigned(256 + 16#6B#, 9), to_unsigned(256 + 16#72#, 9), to_unsigned(256 + 16#75#, 9), to_unsigned(16#29#, 9)
   );

   -- the HUD menu's keys: the arrow keys, Enter, Space, Esc (BREAK). Order:
   -- right, left, down, up, Enter, Space, Esc.
   constant HUD_KEYS : key_array_t(0 to 6) := (
      to_unsigned(256 + 16#74#, 9), to_unsigned(256 + 16#6B#, 9), to_unsigned(256 + 16#72#, 9), to_unsigned(256 + 16#75#, 9), to_unsigned(16#5A#, 9), to_unsigned(16#29#, 9), to_unsigned(16#76#, 9)
   );

end package;
