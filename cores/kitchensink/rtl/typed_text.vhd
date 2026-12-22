-- StalePixels FPGA Framework: Kitchen Sink, keyboard example
-- SPDX-License-Identifier: MPL-2.0
--
-- Turns the event view of the keyboard, ps2_key, into a line of text and
-- the name of the last key that has no character.
--
-- ps2_key follows MiSTer:
--
--   bit 10       changes at every event
--   bit 9        1 when the key goes down, 0 when it goes up
--   bits 8 to 0  the key: its PS/2 scan code (set 2), plus 256 for a code
--                after E0
--
-- The keys are those of a PC with a US layout. With symbols = yes in
-- core.ini, the Next's own keyboard gives the PC keys for the symbols printed
-- on it, with the Shift events they need, so one table does for both
-- keyboards.
--
-- Two events can be two clocks apart. This module deals with each in one
-- clock. A core that takes longer needs a queue.
--
-- A character goes at the end of the line. When the line is full, the text
-- moves left. Backspace takes the last character away, and Enter empties the
-- line. The shell gives one event for a press, and a held key does not
-- repeat.
--
-- To use it in another core: list this file in core.ini [sources], set
--
--   [input]
--   views = event      (with others, but not with matrix)
--   symbols = yes
--
-- and connect the instance as kitchensink.vhd does. ps2_key is a port of
-- every core. Without symbols = yes, SYMBOL SHIFT is Ctrl and the symbols on
-- the Next's keys do not type.
--
-- To remove it: delete the symbols key and this file's line from core.ini,
-- and the typed_text instance from kitchensink.vhd. The panel's KEY and text
-- lines are then empty. The list of events there needs the event view.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity typed_text is
   generic (
      COLUMNS : positive                                -- the line's length, with the cursor
   );
   port (
      i_clk       : in  std_logic;
      i_ps2_key   : in  std_logic_vector(10 downto 0);

      -- the line: the ASCII code of the character in a column, from 0
      i_column    : in  natural range 0 to COLUMNS - 1;
      o_char      : out natural range 32 to 126;

      -- the key's name, 9 characters
      i_name_pos  : in  natural range 0 to 8;
      o_name_char : out natural range 32 to 126
   );
end entity;

architecture rtl of typed_text is

   subtype key_t is std_logic_vector(8 downto 0);
   subtype pair_t is string(1 to 2);

   constant KEY_LEFT_SHIFT  : key_t := "000010010";   -- 12
   constant KEY_RIGHT_SHIFT : key_t := "001011001";   -- 59
   constant KEY_BACKSPACE   : key_t := "001100110";   -- 66
   constant KEY_ENTER       : key_t := "001011010";   -- 5A
   constant KEY_PAD_ENTER   : key_t := "101011010";   -- E0 5A

   constant NO_CHARACTER    : character := NUL;

   -- a key's characters, without and with Shift
   function characters(key : key_t) return pair_t is
      variable c : pair_t;
   begin
      c := NO_CHARACTER & NO_CHARACTER;
      if key(8) = '1' then
         if key(7 downto 0) = x"4A" then
            c := "//";   -- the keypad's
         end if;
         return c;
      end if;
      case key(7 downto 0) is
         when x"1C" => c := "aA";
         when x"32" => c := "bB";
         when x"21" => c := "cC";
         when x"23" => c := "dD";
         when x"24" => c := "eE";
         when x"2B" => c := "fF";
         when x"34" => c := "gG";
         when x"33" => c := "hH";
         when x"43" => c := "iI";
         when x"3B" => c := "jJ";
         when x"42" => c := "kK";
         when x"4B" => c := "lL";
         when x"3A" => c := "mM";
         when x"31" => c := "nN";
         when x"44" => c := "oO";
         when x"4D" => c := "pP";
         when x"15" => c := "qQ";
         when x"2D" => c := "rR";
         when x"1B" => c := "sS";
         when x"2C" => c := "tT";
         when x"3C" => c := "uU";
         when x"2A" => c := "vV";
         when x"1D" => c := "wW";
         when x"22" => c := "xX";
         when x"35" => c := "yY";
         when x"1A" => c := "zZ";
         when x"16" => c := "1!";
         when x"1E" => c := "2@";
         when x"26" => c := "3#";
         when x"25" => c := "4$";
         when x"2E" => c := "5%";
         when x"36" => c := "6^";
         when x"3D" => c := "7&";
         when x"3E" => c := "8*";
         when x"46" => c := "9(";
         when x"45" => c := "0)";
         when x"0E" => c := "`~";
         when x"4E" => c := "-_";
         when x"55" => c := "=+";
         when x"54" => c := "[{";
         when x"5B" => c := "]}";
         when x"5D" => c := "\|";
         when x"4C" => c := ";:";
         when x"52" => c := "'""";
         when x"41" => c := ",<";
         when x"49" => c := ".>";
         when x"4A" => c := "/?";
         when x"29" => c := "  ";
         -- the keypad
         when x"70" => c := "00";
         when x"69" => c := "11";
         when x"72" => c := "22";
         when x"7A" => c := "33";
         when x"6B" => c := "44";
         when x"73" => c := "55";
         when x"74" => c := "66";
         when x"6C" => c := "77";
         when x"75" => c := "88";
         when x"7D" => c := "99";
         when x"71" => c := "..";
         when x"79" => c := "++";
         when x"7B" => c := "--";
         when x"7C" => c := "**";
         when others => null;
      end case;
      return c;
   end function;

   -- the names of the keys with no character. 0 is for the other keys.
   type names_t is array (0 to 31) of string(1 to 9);
   constant NAMES : names_t := (
      "         ", "UNKNOWN  ", "UP       ", "DOWN     ", "LEFT     ",
      "RIGHT    ", "CTRL     ", "ALT      ", "ENTER    ", "INSERT   ",
      "DELETE   ", "HOME     ", "END      ", "PAGE UP  ", "PAGE DOWN",
      "SHIFT    ", "CAPS LOCK", "BACKSPACE", "TAB      ", "ESC      ",
      "F1       ", "F2       ", "F3       ", "F4       ", "F5       ",
      "F6       ", "F7       ", "F8       ", "F9       ", "F10      ",
      "F11      ", "F12      "
   );

   -- where a key's name is in NAMES
   function name_index(key : key_t) return natural is
      variable n : natural range NAMES'range;
   begin
      n := 1;   -- UNKNOWN
      if key(8) = '1' then
         case key(7 downto 0) is
            when x"75" => n := 2;   -- UP
            when x"72" => n := 3;   -- DOWN
            when x"6B" => n := 4;   -- LEFT
            when x"74" => n := 5;   -- RIGHT
            when x"14" => n := 6;   -- CTRL
            when x"11" => n := 7;   -- ALT
            when x"5A" => n := 8;   -- ENTER
            when x"70" => n := 9;   -- INSERT
            when x"71" => n := 10;   -- DELETE
            when x"6C" => n := 11;   -- HOME
            when x"69" => n := 12;   -- END
            when x"7D" => n := 13;   -- PAGE UP
            when x"7A" => n := 14;   -- PAGE DOWN
            when others => null;
         end case;
      else
         case key(7 downto 0) is
            when x"12" | x"59" => n := 15;   -- SHIFT
            when x"14" => n := 6;   -- CTRL
            when x"11" => n := 7;   -- ALT
            when x"58" => n := 16;   -- CAPS LOCK
            when x"5A" => n := 8;   -- ENTER
            when x"66" => n := 17;   -- BACKSPACE
            when x"0D" => n := 18;   -- TAB
            when x"76" => n := 19;   -- ESC
            when x"05" => n := 20;   -- F1
            when x"06" => n := 21;   -- F2
            when x"04" => n := 22;   -- F3
            when x"0C" => n := 23;   -- F4
            when x"03" => n := 24;   -- F5
            when x"0B" => n := 25;   -- F6
            when x"83" => n := 26;   -- F7
            when x"0A" => n := 27;   -- F8
            when x"01" => n := 28;   -- F9
            when x"09" => n := 29;   -- F10
            when x"78" => n := 30;   -- F11
            when x"07" => n := 31;   -- F12
            when others => null;
         end case;
      end if;
      return n;
   end function;

   type line_t is array (0 to COLUMNS - 2) of natural range 32 to 126;

   signal toggle_d    : std_logic := '0';
   signal left_shift  : std_logic := '0';
   signal right_shift : std_logic := '0';
   signal text        : line_t := (others => 32);
   signal length      : natural range 0 to COLUMNS - 1 := 0;   -- characters in the line
   signal name        : natural range NAMES'range := 0;        -- the last key pressed, in NAMES

begin

   process (i_clk)
      variable key  : key_t;
      variable down : std_logic;
      variable pair : pair_t;
      variable c    : character;
   begin
      if rising_edge(i_clk) then
         toggle_d <= i_ps2_key(10);

         if i_ps2_key(10) /= toggle_d then
            key  := i_ps2_key(8 downto 0);
            down := i_ps2_key(9);

            if key = KEY_LEFT_SHIFT then
               left_shift <= down;
            elsif key = KEY_RIGHT_SHIFT then
               right_shift <= down;
            end if;

            pair := characters(key);
            if left_shift = '1' or right_shift = '1' then
               c := pair(2);
            else
               c := pair(1);
            end if;

            if down = '1' then
               name <= 0;
               if c = NO_CHARACTER then
                  name <= name_index(key);
                  if key = KEY_BACKSPACE and length /= 0 then
                     length <= length - 1;
                  elsif key = KEY_ENTER or key = KEY_PAD_ENTER then
                     length <= 0;
                  end if;
               elsif length = COLUMNS - 1 then
                  for i in 1 to COLUMNS - 2 loop
                     text(i - 1) <= text(i);
                  end loop;
                  text(COLUMNS - 2) <= character'pos(c);
               else
                  text(length) <= character'pos(c);
                  length       <= length + 1;
               end if;
            end if;
         end if;
      end if;
   end process;

   -- the line, with a cursor after the last character
   process (i_column, text, length)
   begin
      if i_column < length then
         o_char <= text(i_column);
      elsif i_column = length then
         o_char <= character'pos('_');
      else
         o_char <= 32;
      end if;
   end process;

   -- ISE 14.7 ties a signal to its initial value when only a character'pos
   -- reads it. The comparison reads name too.
   o_name_char <= 32 when name = 0 else character'pos(NAMES(name)(i_name_pos + 1));

end architecture;
