-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The Next's matrix keyboard and its NMI combos, as key states for the
-- key-state table.
--
-- Scan: one row at a time is driven low (o_rows_oe high), for 625 us, and
-- the 7 columns are read at the end of it, so the whole matrix every 5 ms.
-- A key's state changes when two scans in a row agree.
--
-- NMI (btn_multiface_n) passes two debounce filters, as RESET does. Combos
-- (shell_keys_pkg): a digit pressed while NMI is held gives its function
-- key. Then:
--
--   * neither NMI nor that digit reaches the table until it is released;
--   * the function key goes up when either NMI or the digit is released,
--     whichever is first.
--
-- NMI pressed and released with no digit pressed in between pulses
-- o_nmi_alone for one clock.
--
-- o_keys: one state per matrix position (row * 7 + col), then one per
-- combo, '1' = down.

library ieee;
use ieee.std_logic_1164.all;

use work.shell_keys_pkg.all;

entity shell_matrix_keys is
   generic (
      CLK_HZ : positive
   );
   port (
      i_clk       : in  std_logic;
      i_cols      : in  std_logic_vector(MATRIX_COLS - 1 downto 0);   -- low = key down
      i_nmi_n     : in  std_logic;
      o_rows_oe   : out std_logic_vector(MATRIX_ROWS - 1 downto 0);   -- drive this row low
      o_keys      : out std_logic_vector(MATRIX_KEYS + COMBOS - 1 downto 0);
      o_nmi_alone : out std_logic
   );
end entity;

architecture rtl of shell_matrix_keys is

   constant ROW_TICKS : positive := CLK_HZ / 1600;   -- 625 us
   constant MS_TICKS  : positive := CLK_HZ / 1000;

   subtype keys_t is std_logic_vector(MATRIX_KEYS - 1 downto 0);

   signal cols_meta  : std_logic_vector(MATRIX_COLS - 1 downto 0) := (others => '1');
   signal cols_sync  : std_logic_vector(MATRIX_COLS - 1 downto 0) := (others => '1');
   signal row        : natural range 0 to MATRIX_ROWS - 1 := 0;
   signal row_count  : natural range 0 to ROW_TICKS - 1 := 0;
   signal scan       : keys_t := (others => '0');   -- this scan, '1' = down
   signal last_scan  : keys_t := (others => '0');
   signal keys       : keys_t := (others => '0');   -- debounced

   signal ms_count   : natural range 0 to MS_TICKS - 1 := 0;
   signal ms_tick    : std_logic := '0';
   signal db_count   : natural range 0 to 9 := 0;
   signal db_tick    : std_logic := '0';
   signal nmi_sync_n : std_logic;
   signal nmi_noise_n : std_logic;
   signal nmi_n      : std_logic;
   signal nmi_d_n    : std_logic := '1';

   signal digit_d    : std_logic_vector(COMBOS - 1 downto 0) := (others => '0');
   signal consumed   : std_logic_vector(COMBOS - 1 downto 0) := (others => '0');
   signal combo      : std_logic_vector(COMBOS - 1 downto 0) := (others => '0');
   signal nmi_used   : std_logic := '0';
   signal nmi_alone  : std_logic := '0';

begin

   ------------------------------------------------------------------
   -- scan
   ------------------------------------------------------------------

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         cols_meta <= i_cols;
         cols_sync <= cols_meta;
         if row_count = ROW_TICKS - 1 then
            row_count <= 0;
            for c in 0 to MATRIX_COLS - 1 loop
               scan(row * MATRIX_COLS + c) <= not cols_sync(c);
            end loop;
            if row = MATRIX_ROWS - 1 then
               row <= 0;
            else
               row <= row + 1;
            end if;
         else
            row_count <= row_count + 1;
         end if;
         -- after the last row: keys that read the same twice take that state
         if row_count = 0 and row = 0 then
            for p in 0 to MATRIX_KEYS - 1 loop
               if scan(p) = last_scan(p) then
                  keys(p) <= scan(p);
               end if;
            end loop;
            last_scan <= scan;
         end if;
      end if;
   end process;

   gen_rows : for r in 0 to MATRIX_ROWS - 1 generate
      o_rows_oe(r) <= '1' when row = r else '0';
   end generate;

   ------------------------------------------------------------------
   -- NMI button
   ------------------------------------------------------------------

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         ms_tick <= '0';
         db_tick <= '0';
         if ms_count = MS_TICKS - 1 then
            ms_count <= 0;
            ms_tick  <= '1';
         else
            ms_count <= ms_count + 1;
         end if;
         if ms_tick = '1' then
            if db_count = 9 then
               db_count <= 0;
               db_tick  <= '1';
            else
               db_count <= db_count + 1;
            end if;
         end if;
      end if;
   end process;

   nmi_sync : entity work.shell_sync
   generic map (INIT => '1')
   port map (i_clk => i_clk, i_level => i_nmi_n, o_level => nmi_sync_n);

   nmi_noise : entity work.shell_debounce
   generic map (INITIAL_LEVEL => '1', COUNTER_SIZE => 4)
   port map (i_clk => i_clk, i_ce => '1', i_level => nmi_sync_n, o_level => nmi_noise_n);

   nmi_bounce : entity work.shell_debounce
   generic map (INITIAL_LEVEL => '1', COUNTER_SIZE => 3)
   port map (i_clk => i_clk, i_ce => db_tick, i_level => nmi_noise_n, o_level => nmi_n);

   ------------------------------------------------------------------
   -- combos
   ------------------------------------------------------------------

   process (i_clk)
      variable digit : std_logic;
      variable used  : std_logic;
   begin
      if rising_edge(i_clk) then
         nmi_d_n   <= nmi_n;
         nmi_alone <= '0';
         used      := nmi_used;
         for d in 0 to COMBOS - 1 loop
            digit := keys(COMBO_POS(d));
            digit_d(d) <= digit;
            if digit = '1' and digit_d(d) = '0' and nmi_n = '0' then
               consumed(d) <= '1';
               combo(d)    <= '1';
               used        := '1';
            elsif digit = '0' or nmi_n = '1' then
               combo(d) <= '0';
            end if;
            if digit = '0' then
               consumed(d) <= '0';
            end if;
         end loop;
         if nmi_n = '1' and nmi_d_n = '0' then
            nmi_alone <= not used;
            used      := '0';
         end if;
         nmi_used <= used;
      end if;
   end process;

   process (keys, consumed, combo)
   begin
      o_keys <= combo & keys;
      for d in 0 to COMBOS - 1 loop
         if consumed(d) = '1' then
            o_keys(COMBO_POS(d)) <= '0';
         end if;
      end loop;
   end process;

   o_nmi_alone <= nmi_alone;

end architecture;
