-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- PS/2 keyboard, receive only, to key events.
--
-- The PS/2 clock and data pins pass a synchroniser and a filter that takes
-- a level held for four samples, one sample a microsecond. Each falling
-- edge of the clock takes one bit: start (0), eight data bits from bit 0,
-- odd parity, stop (1). A frame with a bad start, parity or stop bit is
-- dropped, and a frame that stops for more than 2 ms starts over.
--
-- While i_run is low the receiver takes nothing. After it rises, the clock
-- must first rest for QUIET_US. So the receiver never starts in the middle of
-- a frame or of a key's code, which could give a key that nobody pressed. The
-- shell raises i_run when it knows which pins have the keyboard.
--
-- Bytes become events in scan code set 2: E0 marks the next code as
-- extended, F0 marks it as a release. Pause (E1 and seven more bytes) and
-- the keyboard's own replies (AA, EE, FA, FC, FE, 00, FF) give no event.
-- o_valid pulses for one clock with the key number (shell_keys_pkg) and
-- whether it went down.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_keys_pkg.all;

entity shell_ps2_keys is
   generic (
      CLK_HZ : positive
   );
   port (
      i_clk      : in  std_logic;
      i_run      : in  std_logic;   -- on another clock
      i_ps2_clk  : in  std_logic;
      i_ps2_data : in  std_logic;
      o_valid    : out std_logic;
      o_key      : out key_t;
      o_down     : out std_logic
   );
end entity;

architecture rtl of shell_ps2_keys is

   constant US_TICKS   : positive := CLK_HZ / 1_000_000;
   constant TIMEOUT_US : positive := 2000;
   constant QUIET_US   : positive := 16000;

   signal clk_sync   : std_logic;
   signal data_sync  : std_logic;
   signal us_count   : natural range 0 to US_TICKS - 1 := 0;
   signal us_tick    : std_logic := '0';
   signal clk_hist   : std_logic_vector(3 downto 0) := (others => '1');
   signal clk_filt   : std_logic := '1';
   signal clk_filt_d : std_logic := '1';

   signal bits       : std_logic_vector(9 downto 0) := (others => '0');   -- the bits after the first
   signal bit_count  : natural range 0 to 11 := 0;
   signal idle_us    : natural range 0 to QUIET_US := 0;   -- since the last falling edge
   signal run_sync   : std_logic;
   signal started    : std_logic := '0';

   signal byte       : std_logic_vector(7 downto 0) := (others => '0');
   signal byte_valid : std_logic := '0';

   signal extended   : std_logic := '0';
   signal key_up    : std_logic := '0';
   signal skip       : natural range 0 to 7 := 0;

   signal valid      : std_logic := '0';
   signal key        : key_t := (others => '0');
   signal down       : std_logic := '0';

begin

   clk_sync_i : entity work.shell_sync
   generic map (INIT => '1')
   port map (i_clk => i_clk, i_level => i_ps2_clk, o_level => clk_sync);

   data_sync_i : entity work.shell_sync
   generic map (INIT => '1')
   port map (i_clk => i_clk, i_level => i_ps2_data, o_level => data_sync);

   run_sync_i : entity work.shell_sync
   port map (i_clk => i_clk, i_level => i_run, o_level => run_sync);

   -- clock filter, one sample a microsecond

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         us_tick <= '0';
         if us_count = US_TICKS - 1 then
            us_count <= 0;
            us_tick  <= '1';
         else
            us_count <= us_count + 1;
         end if;
         if us_tick = '1' then
            clk_hist <= clk_hist(2 downto 0) & clk_sync;
            if clk_hist = "0000" then
               clk_filt <= '0';
            elsif clk_hist = "1111" then
               clk_filt <= '1';
            end if;
         end if;
      end if;
   end process;

   -- frames

   process (i_clk)
      variable b : std_logic_vector(10 downto 0);
   begin
      if rising_edge(i_clk) then
         clk_filt_d <= clk_filt;
         byte_valid <= '0';
         if clk_filt_d = '1' and clk_filt = '0' then
            idle_us <= 0;
         end if;
         if started = '0' then
            bit_count <= 0;
         elsif clk_filt_d = '1' and clk_filt = '0' then
            b := data_sync & bits;
            bits <= b(10 downto 1);
            if bit_count = 10 then
               bit_count <= 0;
               -- b(0) start, b(8:1) data, b(9) parity, b(10) stop
               if b(0) = '0' and b(10) = '1' and
                  (b(1) xor b(2) xor b(3) xor b(4) xor b(5) xor b(6) xor b(7) xor b(8) xor b(9)) = '1' then
                  byte       <= b(8 downto 1);
                  byte_valid <= '1';
               end if;
            else
               bit_count <= bit_count + 1;
            end if;
         elsif us_tick = '1' and idle_us = TIMEOUT_US then
            bit_count <= 0;
         end if;
         if clk_filt_d = clk_filt and us_tick = '1' then
            if idle_us /= QUIET_US then
               idle_us <= idle_us + 1;
            else
               started <= '1';
            end if;
         end if;
         if run_sync = '0' then
            idle_us <= 0;
            started <= '0';
         end if;
      end if;
   end process;

   -- bytes to key events

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         valid <= '0';
         if byte_valid = '1' then
            if skip /= 0 then
               skip <= skip - 1;
            else
               case byte is
                  when x"E0" =>
                     extended <= '1';
                  when x"F0" =>
                     key_up <= '1';
                  when x"E1" =>
                     skip     <= 7;
                     extended <= '0';
                     key_up  <= '0';
                  when x"AA" | x"EE" | x"FA" | x"FC" | x"FE" | x"00" | x"FF" =>
                     extended <= '0';
                     key_up  <= '0';
                  when others =>
                     key      <= extended & unsigned(byte);
                     down     <= not key_up;
                     valid    <= '1';
                     extended <= '0';
                     key_up  <= '0';
               end case;
            end if;
         end if;
      end if;
   end process;

   o_valid <= valid;
   o_key   <= key;
   o_down  <= down;

end architecture;
