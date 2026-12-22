-- StalePixels FPGA Framework: Kitchen Sink, mouse example
-- SPDX-License-Identifier: MPL-2.0
--
-- A PS/2 mouse on the shell's mouse port: starts the mouse, reads its
-- 3-byte packets, and keeps a pointer position and the button states.
--
-- The port is two open-drain lines, clock and data. Each has a pull-up. An
-- output here at 1 pulls its line low, and at 0 releases it. The inputs are
-- the levels at the pins, which this module synchronises.
--
-- Starting the mouse: a mouse sends nothing until it is told to. This module
-- sends a reset (FF) every two seconds until a mouse answers. After a reset,
-- and after it is plugged in, a mouse sends AA 00. Then this module enables
-- reporting (F4), and the mouse is ready when it acknowledges that (FA). So a
-- mouse can be plugged in at any time, or not at all. The reset also ends the
-- 4-byte packets that another core can have turned on.
--
-- A packet:
--
--   byte 0   bit 0 left button, 1 right, 2 middle, 3 always 1,
--            bit 4 sign of X, 5 sign of Y, 6 and 7 overflow
--   byte 1   movement in X, positive to the right
--   byte 2   movement in Y, positive up
--
-- A core that wants the movement and not a position takes move_x and move_y
-- where the packet ends, below.
--
-- To use it in another core: list this file in core.ini [sources], set
--
--   [input]
--   mouse = yes
--
-- add the ps2_b_* ports to core_top, and connect the instance as
-- kitchensink.vhd does.
--
-- To remove it: delete the mouse key and this file's line from core.ini, and
-- the ps2_b_* ports and the mouse_pointer instance from kitchensink.vhd. The
-- panel then shows MOUSE NONE, and there is no pointer.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mouse_pointer is
   generic (
      CLOCK_HZ : positive;   -- the rate of i_clk, 2 MHz or more
      WIDTH    : positive;   -- the pointer stays inside WIDTH x HEIGHT
      HEIGHT   : positive
   );
   port (
      i_clk         : in  std_logic;

      -- the shell's mouse port
      i_ps2_clk     : in  std_logic;
      i_ps2_dat     : in  std_logic;
      o_ps2_clk_low : out std_logic;
      o_ps2_dat_low : out std_logic;

      o_ready       : out std_logic;                      -- a mouse has answered
      o_x           : out natural range 0 to WIDTH - 1;
      o_y           : out natural range 0 to HEIGHT - 1;
      o_buttons     : out std_logic_vector(2 downto 0)    -- middle, right, left
   );
end entity;

architecture rtl of mouse_pointer is

   constant US : positive := CLOCK_HZ / 1000000;   -- clocks in a microsecond

   constant HOLD_CLOCKS   : positive := 120 * US;       -- clock held low before a command: 100 us or more
   constant GIVE_UP       : positive := 20000 * US;     -- a mouse takes a command within 20 ms
   constant RETRY         : positive := 2000000 * US;   -- longer than a mouse's self test
   constant BYTE_BREAK    : positive := 1000 * US;      -- no clock for this long: a new byte starts
   constant PACKET_BREAK  : positive := 5000 * US;      -- and for this long: a new packet

   constant CMD_RESET  : std_logic_vector(7 downto 0) := x"FF";
   constant CMD_ENABLE : std_logic_vector(7 downto 0) := x"F4";
   constant ACK        : std_logic_vector(7 downto 0) := x"FA";
   constant TEST_OK    : std_logic_vector(7 downto 0) := x"AA";

   type state_t is (RECEIVE, HOLD, SEND);
   signal state     : state_t := RECEIVE;

   signal clk_taps  : std_logic_vector(9 downto 0) := (others => '1');
   signal clk_level : std_logic := '1';
   signal dat_taps  : std_logic_vector(1 downto 0) := (others => '1');

   signal timer     : natural range 0 to RETRY := 0;          -- since the last command
   signal quiet     : natural range 0 to PACKET_BREAK := 0;   -- since the last clock from the mouse
   signal bits      : natural range 0 to 10 := 0;
   signal rx        : std_logic_vector(10 downto 1) := (others => '1');
   signal tx        : std_logic_vector(8 downto 0) := (others => '1');   -- parity, data; then ones, for the stop bit
   signal enabling  : std_logic := '0';   -- the last command was CMD_ENABLE
   signal ack_due   : std_logic := '0';

   signal count     : natural range 0 to 2 := 0;   -- bytes of the packet so far
   signal byte0     : std_logic_vector(7 downto 0) := (others => '0');
   signal byte1     : std_logic_vector(7 downto 0) := (others => '0');

   signal clk_low   : std_logic := '0';
   signal dat_low   : std_logic := '0';
   signal ready     : std_logic := '0';
   signal x         : natural range 0 to WIDTH - 1 := WIDTH / 2;
   signal y         : natural range 0 to HEIGHT - 1 := HEIGHT / 2;
   signal buttons   : std_logic_vector(2 downto 0) := (others => '0');

   function odd_parity(v : std_logic_vector(7 downto 0)) return std_logic is
      variable p : std_logic := '1';
   begin
      for i in v'range loop
         p := p xor v(i);
      end loop;
      return p;
   end function;

   function clip(v : integer; size : positive) return natural is
   begin
      if v < 0 then
         return 0;
      elsif v > size - 1 then
         return size - 1;
      end if;
      return v;
   end function;

begin

   process (i_clk)
      variable fall    : boolean;                         -- the mouse's clock fell
      variable frame   : std_logic_vector(10 downto 0);   -- stop, parity, data, start
      variable data    : std_logic_vector(7 downto 0);
      variable got     : boolean;                         -- data is a new byte
      variable start   : boolean;                         -- send next_cmd
      variable move_x  : signed(8 downto 0);
      variable move_y  : signed(8 downto 0);
      variable next_cmd : std_logic_vector(7 downto 0);
   begin
      if rising_edge(i_clk) then
         -- two synchronising stages, then a clock level that changes when
         -- eight samples agree
         clk_taps <= clk_taps(8 downto 0) & i_ps2_clk;
         dat_taps <= dat_taps(0) & i_ps2_dat;
         fall := false;
         if clk_taps(9 downto 2) = x"00" then
            fall      := clk_level = '1';
            clk_level <= '0';
         elsif clk_taps(9 downto 2) = x"FF" then
            clk_level <= '1';
         end if;

         if timer /= RETRY then
            timer <= timer + 1;
         end if;
         if fall then
            quiet <= 0;
         elsif quiet /= PACKET_BREAK then
            quiet <= quiet + 1;
         end if;

         got      := false;
         start    := false;
         next_cmd := CMD_RESET;
         frame    := dat_taps(1) & rx;
         data     := frame(8 downto 1);

         case state is
            -- a byte from the mouse: 11 bits, each valid at a falling clock
            when RECEIVE =>
               if fall then
                  rx <= frame(10 downto 1);
                  if bits = 10 then
                     bits <= 0;
                     got  := frame(0) = '0' and frame(10) = '1' and frame(9) = odd_parity(data);
                  else
                     bits <= bits + 1;
                  end if;
               elsif quiet = BYTE_BREAK then
                  bits <= 0;
               end if;
               if quiet = PACKET_BREAK then
                  count <= 0;
               end if;
               if ready = '0' and timer = RETRY then
                  start := true;
               end if;

            -- a command to the mouse: hold the clock low, pull data low as
            -- the start bit, release the clock
            when HOLD =>
               if timer = HOLD_CLOCKS / 2 then
                  dat_low <= '1';
               elsif timer = HOLD_CLOCKS then
                  clk_low <= '0';
                  state   <= SEND;
               end if;

            -- then the mouse gives the clocks. The next bit goes out after each
            -- falling one, and the mouse acknowledges at the eleventh.
            when SEND =>
               if fall then
                  dat_low <= not tx(0);
                  tx      <= '1' & tx(8 downto 1);
                  if bits = 10 then
                     bits  <= 0;
                     state <= RECEIVE;
                  else
                     bits <= bits + 1;
                  end if;
               elsif timer = GIVE_UP then
                  dat_low <= '0';
                  bits    <= 0;
                  state   <= RECEIVE;
               end if;
         end case;

         if got then
            case count is
               when 0 =>
                  if data = ACK and ack_due = '1' then
                     ack_due <= '0';
                     if enabling = '1' then
                        ready <= '1';
                     end if;
                  elsif data(3) = '1' then
                     byte0 <= data;
                     count <= 1;
                  end if;

               when 1 =>
                  byte1 <= data;
                  count <= 2;
                  if byte0 = TEST_OK and data = x"00" then
                     start    := true;
                     next_cmd := CMD_ENABLE;
                  end if;

               when 2 =>
                  count <= 0;
                  if ready = '1' then
                     buttons <= byte0(2 downto 0);
                     move_x  := signed(byte0(4) & byte1);
                     move_y  := signed(byte0(5) & data);
                     x <= clip(x + to_integer(move_x), WIDTH);
                     y <= clip(y - to_integer(move_y), HEIGHT);   -- lines count down the screen
                  end if;
            end case;
         end if;

         if start then
            if next_cmd = CMD_ENABLE then
               enabling <= '1';
            else
               enabling <= '0';
            end if;
            tx      <= odd_parity(next_cmd) & next_cmd;
            ready   <= '0';
            ack_due <= '1';
            buttons <= (others => '0');
            clk_low <= '1';
            timer   <= 0;
            bits    <= 0;
            count   <= 0;
            state   <= HOLD;
         end if;
      end if;
   end process;

   o_ps2_clk_low <= clk_low;
   o_ps2_dat_low <= dat_low;
   o_ready       <= ready;
   o_x           <= x;
   o_y           <= y;
   o_buttons     <= buttons;

end architecture;
