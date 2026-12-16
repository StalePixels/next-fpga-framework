-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- The key-state table and the keyboard views.
--
-- The table holds, for every key number (shell_keys_pkg), whether PS/2 has
-- it down and whether the matrix has it down. A key is down when either
-- has it down. Each change of that comes out as one key event, which the
-- views follow:
--
--   o_ps2_key  event view, MiSTer ps2_key: bit 10 toggles at every event,
--              bit 9 = down, bits 8:0 = key number
--   o_matrix   matrix view: '1' = down, one bit per matrix position
--              (row * 7 + col)
--   o_pad      pad view, the fixed default map, in joystick bit order:
--              right, left, down, up, fire
--   o_hud      the HUD menu's keys, '1' = down: right, left, down, up,
--              Enter, Space from bit 0. Always built.
--
-- The table takes one change every two clocks: a PS/2 event first, else
-- the next matrix or combo key (i_matrix, from shell_matrix_keys) whose
-- state differs from the state last entered. The table is LUT RAM with a
-- registered read.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_keys_pkg.all;
use work.shell_input_pkg.all;

entity shell_key_table is
   port (
      i_clk       : in  std_logic;
      i_ps2_valid : in  std_logic;
      i_ps2_key   : in  key_t;
      i_ps2_down  : in  std_logic;
      i_matrix    : in  std_logic_vector(MATRIX_KEYS + COMBOS - 1 downto 0);
      o_ps2_key   : out std_logic_vector(10 downto 0);
      o_matrix    : out std_logic_vector(MATRIX_KEYS - 1 downto 0);
      o_pad       : out std_logic_vector(4 downto 0);
      o_hud       : out std_logic_vector(5 downto 0)
   );
end entity;

architecture rtl of shell_key_table is

   constant SLOTS : positive := MATRIX_KEYS + COMBOS;

   function slot_key(i : natural) return key_t is
   begin
      if i < MATRIX_KEYS then
         return MATRIX_MAP(i);
      else
         return COMBO_KEY(i - MATRIX_KEYS);
      end if;
   end function;

   -- bit 0: down on PS/2, bit 1: down on the matrix
   type table_t is array (0 to 511) of std_logic_vector(1 downto 0);
   signal table : table_t := (others => (others => '0'));
   attribute ram_style : string;
   attribute ram_style of table : signal is "distributed";

   signal pend       : std_logic := '0';
   signal pend_key   : key_t := (others => '0');
   signal pend_down  : std_logic := '0';
   signal slot       : natural range 0 to SLOTS - 1 := 0;
   signal entered    : std_logic_vector(SLOTS - 1 downto 0) := (others => '0');

   -- one event every two clocks: choose it and read its entry, then update
   signal phase      : std_logic := '0';
   signal sel        : std_logic := '0';
   signal sel_key    : key_t := (others => '0');
   signal sel_matrix : std_logic := '0';   -- '1': matrix bit, '0': PS/2 bit
   signal sel_down   : std_logic := '0';
   signal entry      : std_logic_vector(1 downto 0) := (others => '0');

   signal ev_valid   : std_logic := '0';
   signal ev_key     : key_t := (others => '0');
   signal ev_down    : std_logic := '0';
   signal hud_k      : std_logic_vector(5 downto 0) := (others => '0');

begin

   process (i_clk)
      variable want  : std_logic;
      variable had   : std_logic;
      variable new_s : std_logic_vector(1 downto 0);
      variable key   : key_t;
   begin
      if rising_edge(i_clk) then
         ev_valid <= '0';
         phase    <= not phase;

         if phase = '0' then
            -- choose: a PS/2 event first, else this matrix slot if it changed
            sel <= '0';
            want := '0';
            had  := '0';
            for i in 0 to SLOTS - 1 loop
               if slot = i then
                  want := i_matrix(i);
                  had  := entered(i);
               end if;
            end loop;
            key := slot_key(slot);
            if pend = '1' then
               key        := pend_key;
               sel        <= '1';
               sel_matrix <= '0';
               sel_down   <= pend_down;
               pend       <= '0';
            elsif want /= had then
               sel        <= '1';
               sel_matrix <= '1';
               sel_down   <= want;
               for i in 0 to SLOTS - 1 loop
                  if slot = i then
                     entered(i) <= want;
                  end if;
               end loop;
            end if;
            sel_key <= key;
            entry   <= table(to_integer(key));   -- registered read
            if slot = SLOTS - 1 then
               slot <= 0;
            else
               slot <= slot + 1;
            end if;
         elsif sel = '1' then
            -- update: entry is the table entry for sel_key
            if sel_matrix = '1' then
               new_s := sel_down & entry(0);
            else
               new_s := entry(1) & sel_down;
            end if;
            table(to_integer(sel_key)) <= new_s;
            if (entry(0) or entry(1)) /= (new_s(0) or new_s(1)) then
               ev_valid <= '1';
               ev_key   <= sel_key;
               ev_down  <= new_s(0) or new_s(1);
            end if;
         end if;

         if i_ps2_valid = '1' then
            pend      <= '1';
            pend_key  <= i_ps2_key;
            pend_down <= i_ps2_down;
         end if;
      end if;
   end process;

   gen_event : if VIEW_EVENT generate
      signal toggle : std_logic := '0';
      signal key_q  : std_logic_vector(9 downto 0) := (others => '0');
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if ev_valid = '1' then
               toggle <= not toggle;
               key_q  <= ev_down & std_logic_vector(ev_key);
            end if;
         end if;
      end process;
      o_ps2_key <= toggle & key_q;
   end generate;

   gen_no_event : if not VIEW_EVENT generate
      o_ps2_key <= (others => '0');
   end generate;

   gen_matrix : if VIEW_MATRIX generate
      signal mv : std_logic_vector(MATRIX_KEYS - 1 downto 0) := (others => '0');
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if ev_valid = '1' then
               for p in 0 to MATRIX_KEYS - 1 loop
                  if ev_key = MATRIX_MAP(p) then
                     mv(p) <= ev_down;
                  end if;
               end loop;
            end if;
         end if;
      end process;
      o_matrix <= mv;
   end generate;

   gen_no_matrix : if not VIEW_MATRIX generate
      o_matrix <= (others => '0');
   end generate;

   gen_pad : if VIEW_PAD generate
      signal pk : std_logic_vector(PAD_KEYS'range) := (others => '0');
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if ev_valid = '1' then
               for i in PAD_KEYS'range loop
                  if ev_key = PAD_KEYS(i) then
                     pk(i) <= ev_down;
                  end if;
               end loop;
            end if;
         end if;
      end process;
      o_pad <= pk(4) & pk(3) & pk(2) & pk(1) & pk(0);
   end generate;

   gen_no_pad : if not VIEW_PAD generate
      o_pad <= (others => '0');
   end generate;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if ev_valid = '1' then
            for i in HUD_KEYS'range loop
               if ev_key = HUD_KEYS(i) then
                  hud_k(i) <= ev_down;
               end if;
            end loop;
         end if;
      end if;
   end process;

   o_hud <= hud_k;

end architecture;
