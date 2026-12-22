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
--
-- With KEY_SYMBOLS the matrix gives the keys of a US PC layout
-- (shell_keys_pkg SYMBOL_MAP):
--
--   * SYMBOL SHIFT gives no key. A key pressed while it is down gives the
--     symbol's key. The slot keeps which of its two keys it gave, so its
--     release goes to the same one.
--   * A symbol needs the PC's Shift down, or up. From its press until its
--     release, or until another key goes down, Shift events follow the symbol
--     and not the Shift keys (symbol_on). Then Shift goes back to what the Shift
--     keys say. Shift stays with the symbol for as long as it is down, because
--     a held key repeats.
--   * Shift events come out before the key that needs them. The slot waits
--     for them.
--   * A matrix key that goes down always gives an event, also when another
--     position already holds the same PC key.
--   * The matrix view cannot be built with it.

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

   gen_plain : if not KEY_SYMBOLS generate
      signal entered : std_logic_vector(SLOTS - 1 downto 0) := (others => '0');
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
   end generate;

   gen_symbols : if KEY_SYMBOLS generate
      -- for each slot, bit 0: the state last entered, bit 1: a press gave
      -- the symbol. LUT RAM takes less logic than registers here. ISE needs
      -- the write in a process of its own to use it.
      type slots_t is array (0 to 127) of std_logic_vector(1 downto 0);
      signal slots_mem : slots_t := (others => (others => '0'));
      attribute ram_style of slots_mem : signal is "distributed";
      signal state      : std_logic_vector(1 downto 0);   -- slot's entry
      signal state_we   : std_logic := '0';
      signal state_slot : natural range 0 to SLOTS - 1 := 0;
      signal state_new  : std_logic_vector(1 downto 0) := "00";
      signal shift_real   : std_logic := '0';   -- a Shift key is down
      signal shift_sent   : std_logic := '0';   -- Shift as the events have it
      signal symbol_on    : std_logic := '0';   -- a symbol sets Shift, to symbol_shift
      signal symbol_shift : std_logic := '0';
      signal symbol_slot  : natural range 0 to SLOTS - 1 := 0;
      signal sel_shift    : std_logic := '0';   -- this event is Shift for a symbol
   begin

      state <= slots_mem(slot);

      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if state_we = '1' then
               slots_mem(state_slot) <= state_new;
            end if;
         end if;
      end process;

      process (i_clk)
         variable want  : std_logic;
         variable had   : std_logic;
         variable new_s : std_logic_vector(1 downto 0);
         variable key   : key_t;
         variable low   : natural range 0 to 63;
         variable layer : std_logic;
         variable index : std_logic_vector(6 downto 0);
         variable need  : std_logic_vector(1 downto 0);
         variable goal  : std_logic;
         variable step  : boolean;   -- on to the next slot
         variable take  : boolean;   -- this slot's change is dealt with
      begin
         if rising_edge(i_clk) then
            ev_valid <= '0';
            state_we <= '0';
            phase    <= not phase;

            if phase = '0' then
               sel       <= '0';
               sel_shift <= '0';
               step      := true;
               take      := false;
               want      := '0';
               for i in 0 to SLOTS - 1 loop
                  if slot = i then
                     want := i_matrix(i);
                  end if;
               end loop;
               had       := state(0);

               -- the slot's key: a press picks the symbol or the plain key, a
               -- release takes the one the press gave
               low   := slot mod 64;
               layer := '0';
               if slot < 64 then
                  if want = '1' then
                     layer := i_matrix(POS_SYMBOL);
                     if slot = POS_DELETE and i_matrix(POS_EXTEND) = '1' and i_matrix(POS_GRAPH) = '1' then
                        layer := '1';
                     end if;
                  else
                     layer := state(1);
                  end if;
               end if;
               index := layer & std_logic_vector(to_unsigned(low, 6));
               if slot >= 64 then
                  -- F9 and F10 are in SYMBOL SHIFT's own entries
                  index := std_logic_vector(to_unsigned(POS_SYMBOL + 64 * (slot - 64), 7));
               end if;
               key  := unsigned(SYMBOL_MAP(to_integer(unsigned(index)))(8 downto 0));
               need := SYMBOL_MAP(to_integer(unsigned(index)))(10 downto 9);
               if slot = POS_SYMBOL then
                  need := "11";
               end if;

               if symbol_on = '1' then
                  goal := symbol_shift;
               else
                  goal := shift_real;
               end if;

               sel_matrix <= '1';
               sel_down   <= want;
               if shift_sent /= goal then
                  -- Shift first; everything else waits
                  sel        <= '1';
                  sel_shift  <= '1';
                  key        := KEY_SHIFT;
                  sel_down   <= goal;
                  shift_sent <= goal;
                  step       := false;
               elsif pend = '1' then
                  step := false;
                  if pend_down = '1' and symbol_on = '1' and pend_key /= KEY_SHIFT then
                     symbol_on <= '0';
                  else
                     key        := pend_key;
                     sel        <= '1';
                     sel_matrix <= '0';
                     sel_down   <= pend_down;
                     pend       <= '0';
                  end if;
               elsif want /= had then
                  if need = "11" then
                     take := true;
                  elsif want = '0' then
                     sel  <= '1';
                     take := true;
                     if symbol_slot = slot then
                        symbol_on <= '0';
                     end if;
                  elsif need = "00" then
                     if symbol_on = '1' and slot /= POS_CAPS then
                        symbol_on <= '0';
                        step  := false;
                     else
                        sel  <= '1';
                        take := true;
                     end if;
                  elsif symbol_on = '1' and symbol_shift = need(1) and symbol_slot = slot then
                     sel  <= '1';
                     take := true;
                  else
                     symbol_on    <= '1';
                     symbol_shift <= need(1);
                     symbol_slot  <= slot;
                     step         := false;
                  end if;
               end if;

               if take then
                  state_we   <= '1';   -- in place before the next slot is read
                  state_slot <= slot;
                  state_new  <= layer & want;
               end if;
               sel_key <= key;
               entry   <= table(to_integer(key));   -- registered read
               if step then
                  if slot = SLOTS - 1 then
                     slot <= 0;
                  else
                     slot <= slot + 1;
                  end if;
               end if;
            elsif sel = '1' then
               ev_key  <= sel_key;
               if sel_shift = '1' then
                  ev_valid <= '1';
                  ev_down  <= sel_down;
               else
                  if sel_matrix = '1' then
                     new_s := sel_down & entry(0);
                  else
                     new_s := entry(1) & sel_down;
                  end if;
                  table(to_integer(sel_key)) <= new_s;
                  ev_down <= new_s(0) or new_s(1);
                  if sel_key = KEY_SHIFT then
                     shift_real <= new_s(0) or new_s(1);
                  elsif (entry(0) or entry(1)) /= (new_s(0) or new_s(1)) or
                        (sel_matrix = '1' and sel_down = '1') then
                     ev_valid <= '1';
                  end if;
               end if;
            end if;

            if i_ps2_valid = '1' then
               pend      <= '1';
               pend_key  <= i_ps2_key;
               pend_down <= i_ps2_down;
            end if;
         end if;
      end process;
   end generate;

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
