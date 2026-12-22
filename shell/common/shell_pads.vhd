-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- Reader for the two pad sockets: Megadrive pads with 3 or 6 buttons, and
-- Atari-style joysticks with one or two buttons.
--
-- The sockets share the input pins through a multiplexer. o_socket chooses
-- the socket, 0 left and 1 right. o_select is pin 7 of the pads. All pins
-- read low for a pressed button. What a Megadrive pad gives on each pin:
--
--   select           pin 1  pin 2  pin 3  pin 4  pin 6  pin 9
--   high             up     down   left   right  B      C
--   low              up     down   low    low    A      Start
--   third time low   low    low    low    low    A      Start      6 buttons
--   high after that  Z      Y      X      Mode   B      C          6 buttons
--
-- A 6-button pad counts the pulses on select, and starts again when select
-- has not changed for about 1.5 ms.
--
-- One socket at a time: select stays high for PAUSE_TICKS, then goes low and
-- high three times. The pause is longer than the pad's 1.5 ms with a wide
-- margin, so the pulses for one socket do not count in the other, whether or
-- not select reaches both. It is also the settling time after a change of
-- o_socket.
--
-- After each change of o_select the pins have SETTLE_TICKS before they are
-- read. A released line rises through a resistor: 300 pF of cable and pins
-- and 37 kOhm, the weakest pull-up of an Artix-7 input, need 10 us to a high
-- level. The multiplexer in a pad needs well under 1 us.
--
-- Pins 3 and 4 both low while select is low show a Megadrive pad: a joystick
-- cannot be pushed left and right at once. Without that, A and Start stay
-- released, because a joystick does not know select and holds pin 6 or 9 low
-- in both states. Pins 1 to 4 all low the third time show a 6-button pad.
-- Without that, X, Y, Z and Mode stay released. An empty socket reads as
-- nothing pressed.
--
-- One bit per button, '1' = pressed:
--
--   11    10  9  8  7      6  5  4  3   2     1     0
--   Mode  X   Z  Y  Start  A  C  B  up  down  left  right
--
-- A joystick's fire is B, and its second button is C. All bits of a socket
-- change together, once in 2 * (PAUSE_TICKS + 6 * SETTLE_TICKS) ticks. At a
-- tick of 4.57 us that is 6.1 ms, with a pause of 2.9 ms and 18 us to settle.

library ieee;
use ieee.std_logic_1164.all;

entity shell_pads is
   generic (
      PAUSE_TICKS  : positive := 640;
      SETTLE_TICKS : positive := 4
   );
   port (
      i_clk    : in  std_logic;
      i_reset  : in  std_logic;
      i_tick   : in  std_logic;   -- one clock in each 4.57 us
      i_pin1   : in  std_logic;
      i_pin2   : in  std_logic;
      i_pin3   : in  std_logic;
      i_pin4   : in  std_logic;
      i_pin6   : in  std_logic;
      i_pin9   : in  std_logic;
      o_select : out std_logic;
      o_socket : out std_logic;
      o_left   : out std_logic_vector(11 downto 0);
      o_right  : out std_logic_vector(11 downto 0)
   );
end entity;

architecture rtl of shell_pads is

   -- bit 0 to 5: pins 1, 2, 3, 4, 6, 9
   signal pins_async : std_logic_vector(5 downto 0);
   signal pins_n     : std_logic_vector(5 downto 0);
   signal low        : std_logic_vector(5 downto 0);   -- '1' = low at the pin

   -- step 0 is the pause. Select is low in steps 1, 3 and 5.
   signal step      : natural range 0 to 6 := 0;
   signal ticks     : natural range 0 to PAUSE_TICKS - 1 := 0;
   signal sel       : std_logic := '1';
   signal socket    : std_logic := '0';

   signal megadrive : std_logic := '0';
   signal six       : std_logic := '0';
   signal buttons   : std_logic_vector(7 downto 0) := (others => '0');
   signal left      : std_logic_vector(11 downto 0) := (others => '0');
   signal right     : std_logic_vector(11 downto 0) := (others => '0');

begin

   pins_async <= i_pin9 & i_pin6 & i_pin4 & i_pin3 & i_pin2 & i_pin1;

   gen_sync : for i in pins_async'range generate
      sync : entity work.shell_sync
      generic map (INIT => '1')
      port map (i_clk => i_clk, i_level => pins_async(i), o_level => pins_n(i));
   end generate;

   low <= not pins_n;

   process (i_clk)
      variable extra : std_logic_vector(3 downto 0);
   begin
      if rising_edge(i_clk) then
         if i_reset = '1' then
            step   <= 0;
            ticks  <= 0;
            sel    <= '1';
            socket <= '0';
            left   <= (others => '0');
            right  <= (others => '0');
         elsif i_tick = '1' then
            if (step = 0 and ticks /= PAUSE_TICKS - 1) or
               (step /= 0 and ticks /= SETTLE_TICKS - 1) then
               ticks <= ticks + 1;
            else
               -- the last tick of a step: read the pins and change select
               ticks <= 0;
               if step /= 6 then
                  sel  <= not sel;
                  step <= step + 1;
               else
                  -- to the other socket's pause: select stays high
                  sel    <= '1';
                  socket <= not socket;
                  step   <= 0;
               end if;
               case step is
                  when 0 =>
                     buttons(5 downto 0) <= low(5) & low(4) & low(0) & low(1) & low(2) & low(3);
                  when 1 =>
                     megadrive           <= low(2) and low(3);
                     buttons(7 downto 6) <= low(5) & low(4);
                  when 5 =>
                     six <= low(0) and low(1) and low(2) and low(3);
                  when 6 =>
                     extra := low(3) & low(2) & low(0) & low(1);
                     if megadrive = '0' or six = '0' then
                        extra := "0000";
                     end if;
                     if socket = '0' then
                        left <= extra & (buttons(7) and megadrive) &
                                (buttons(6) and megadrive) & buttons(5 downto 0);
                     else
                        right <= extra & (buttons(7) and megadrive) &
                                 (buttons(6) and megadrive) & buttons(5 downto 0);
                     end if;
                  when others =>
                     null;
               end case;
            end if;
         end if;
      end if;
   end process;

   o_select <= sel;
   o_socket <= socket;
   o_left   <= left;
   o_right  <= right;

end architecture;
