-- StalePixels FPGA Framework: Kitchen Sink 2, SD card example
-- SPDX-License-Identifier: MPL-2.0
--
-- Starts the SD card in SPI mode and reads sector 0, the partition table. It
-- never writes to the card.
--
-- The shell has the card first. The core holds chip select at 1 and the
-- clock at 0 until sd_grant is 1, then starts the card from CMD0, as after
-- power-on.
--
-- The start, from the SD specification:
--
--   80 clocks or more with chip select at 1, at 400 kHz or less
--   CMD0            into the idle state: answer 01
--   CMD8            a version 2 card gives four more bytes that end in 1AA.
--                   A version 1 card does not know the command.
--   CMD55, ACMD41   again and again until the answer is 00, one second at most
--   CMD58           version 2: bit 30 of its four bytes says high capacity
--   CMD16           version 1 and standard capacity: blocks of 512 bytes
--   CMD17           read a sector: answer 00, then FE, 512 bytes, 2 CRC bytes
--
-- CMD17 takes a sector number on a high capacity card and a byte address on
-- the others. Sector 0 is 0 on both. For sector n, send n or n * 512.
--
-- SPI mode 0: the card takes MOSI when the clock rises and changes MISO when
-- it falls. This module takes MISO at the edge that raises the clock, half
-- an SPI clock after it lowered it. The shell's pin limits need 30 ns there.
--
-- To use it in another core: list this file in core.ini [sources], add
--
--   [sd]
--   core = yes         (with [core] games = no)
--
-- and the sd_* ports to core_top, and connect the instance as computer.vhd
-- does. For another sector, change the argument of CMD17, and take each byte
-- of the data where READ_DATA counts it. To remove it: delete [sd] and this
-- file's line from core.ini, and the sd_* ports and the instance from
-- computer.vhd.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sd_sector is
   generic (
      CLOCK_HZ : positive   -- the rate of i_clk, up to 50 MHz
   );
   port (
      i_clk       : in  std_logic;
      i_reset     : in  std_logic;                       -- starts again when it goes to 0

      -- the shell's SD card port
      i_sd_grant  : in  std_logic;
      o_sd_cs_n   : out std_logic;
      o_sd_sclk   : out std_logic;
      o_sd_mosi   : out std_logic;
      i_sd_miso   : in  std_logic;

      -- the result: one of these is 1
      o_waiting   : out std_logic;                       -- no grant yet, or still reading
      o_no_card   : out std_logic;
      o_failed    : out std_logic;                       -- the card stopped at a step
      o_done      : out std_logic;                       -- what follows is valid

      o_version2  : out std_logic;
      o_high_cap  : out std_logic;                       -- high capacity
      o_signature : out std_logic_vector(15 downto 0);   -- bytes 510 and 511: 55AA
      o_part_type : out std_logic_vector(7 downto 0);    -- partition 1: its type
      o_part_lba  : out std_logic_vector(31 downto 0)    -- and its first sector
   );
end entity;

architecture rtl of sd_sector is

   constant SLOW_HALF : positive := (CLOCK_HZ + 799999) / 800000;   -- half an SPI clock at 400 kHz
   constant FAST_HALF : positive := 2;                              -- a quarter of CLOCK_HZ

   type command_t is (CMD0, CMD8, CMD55, ACMD41, CMD58, CMD16, CMD17);
   type state_t is (WAIT_GRANT, CLOCKS, GAP, SEND, ANSWER, MORE, TOKEN, READ_DATA,
                    NO_CARD, FAILED, DONE);

   signal state     : state_t := WAIT_GRANT;
   signal command   : command_t := CMD0;
   signal bytes     : natural range 0 to 514 := 0;   -- bytes so far in this state
   signal tries     : natural range 0 to 255 := 0;   -- of CMD0
   signal timer     : natural range 0 to CLOCK_HZ := 0;
   signal volts_ok  : std_logic := '0';   -- the card gave the 1 of 1AA back

   signal version2  : std_logic := '0';
   signal high_cap  : std_logic := '0';
   signal signature : std_logic_vector(15 downto 0) := (others => '0');
   signal part_type : std_logic_vector(7 downto 0) := (others => '0');
   signal part_lba  : std_logic_vector(31 downto 0) := (others => '0');

   -- one byte each way: tx goes out, rx comes in, byte_end is 1 for a clock
   signal fast      : std_logic := '0';
   signal running   : std_logic;
   signal divide    : natural range 0 to SLOW_HALF - 1 := 0;
   signal bit_count : natural range 0 to 7 := 0;
   signal sclk      : std_logic := '0';
   signal mosi      : std_logic := '1';
   signal cs_n      : std_logic := '1';
   signal select_n  : std_logic := '1';   -- cs_n follows it while the clock is low
   signal rx        : std_logic_vector(7 downto 0) := (others => '1');
   signal byte_end  : std_logic := '0';
   signal tx        : std_logic_vector(7 downto 0);

   -- the six bytes of a command. The card checks the last one, the CRC, for
   -- CMD0 and CMD8 only.
   function frame(c : command_t; v2 : std_logic) return std_logic_vector is
   begin
      case c is
         when CMD0   => return x"40" & x"00000000" & x"95";
         when CMD8   => return x"48" & x"000001AA" & x"87";
         when CMD55  => return x"77" & x"00000000" & x"FF";
         when ACMD41 => return x"69" & '0' & v2 & "00" & x"0000000" & x"FF";
         when CMD58  => return x"7A" & x"00000000" & x"FF";
         when CMD16  => return x"50" & x"00000200" & x"FF";
         when CMD17  => return x"51" & x"00000000" & x"FF";
      end case;
   end function;

begin

   process (state, command, version2, bytes)
      variable f : std_logic_vector(47 downto 0);
   begin
      f  := frame(command, version2);
      tx <= x"FF";
      if state = SEND then
         case bytes is
            when 0      => tx <= f(47 downto 40);
            when 1      => tx <= f(39 downto 32);
            when 2      => tx <= f(31 downto 24);
            when 3      => tx <= f(23 downto 16);
            when 4      => tx <= f(15 downto 8);
            when others => tx <= f(7 downto 0);
         end case;
      end if;
   end process;

   -- the SPI clock runs in every state from CLOCKS to READ_DATA

   running <= '0' when state = WAIT_GRANT or state = NO_CARD or state = FAILED or state = DONE else '1';

   process (i_clk)
      variable half_end : boolean;
   begin
      if rising_edge(i_clk) then
         byte_end <= '0';
         if running = '0' or i_reset = '1' then
            sclk      <= '0';
            mosi      <= '1';
            cs_n      <= '1';
            divide    <= 0;
            bit_count <= 0;
         else
            if fast = '1' then
               half_end := divide >= FAST_HALF - 1;
            else
               half_end := divide = SLOW_HALF - 1;
            end if;
            if sclk = '0' then
               mosi <= tx(7 - bit_count);
               cs_n <= select_n;
            end if;
            if half_end then
               divide <= 0;
               sclk   <= not sclk;
               if sclk = '0' then
                  rx <= rx(6 downto 0) & i_sd_miso;
                  if bit_count = 7 then
                     byte_end <= '1';
                  end if;
               elsif bit_count = 7 then
                  bit_count <= 0;
               else
                  bit_count <= bit_count + 1;
               end if;
            else
               divide <= divide + 1;
            end if;
         end if;
      end if;
   end process;

   process (i_clk)
      variable next_cmd : command_t;
      variable ask      : boolean;   -- send next_cmd
      variable late     : boolean;
   begin
      if rising_edge(i_clk) then
         ask      := false;
         next_cmd := command;
         late     := timer = CLOCK_HZ;
         if not late then
            timer <= timer + 1;
         end if;

         if i_reset = '1' then
            state     <= WAIT_GRANT;
            select_n  <= '1';
            fast      <= '0';
            version2  <= '0';
            high_cap  <= '0';

         elsif state = WAIT_GRANT then
            bytes <= 0;
            tries <= 0;
            if i_sd_grant = '1' then
               state <= CLOCKS;
            end if;

         elsif byte_end = '1' then
            bytes <= bytes + 1;

            case state is
               when CLOCKS =>
                  if bytes = 9 then
                     next_cmd := CMD0;
                     ask      := true;
                  end if;

               -- a byte with chip select at 1 before each command
               when GAP =>
                  select_n <= '0';
                  bytes    <= 0;
                  state    <= SEND;

               when SEND =>
                  if bytes = 5 then
                     bytes <= 0;
                     state <= ANSWER;
                  end if;

               -- the answer has bit 7 at 0, and comes within eight bytes
               when ANSWER =>
                  if rx(7) = '0' then
                     bytes <= 0;
                     case command is
                        when CMD0 =>
                           if rx = x"01" then
                              next_cmd := CMD8;
                              ask      := true;
                           elsif tries = 255 then
                              state <= NO_CARD;
                           else
                              tries <= tries + 1;
                              ask   := true;
                           end if;
                        when CMD8 =>
                           timer <= 0;
                           if rx(2) = '1' then          -- illegal command
                              next_cmd := CMD55;
                              ask      := true;
                           else
                              state <= MORE;
                           end if;
                        when CMD55 =>
                           if rx(7 downto 1) = "0000000" then
                              next_cmd := ACMD41;
                              ask      := true;
                           else
                              state <= FAILED;
                           end if;
                        when ACMD41 =>
                           if rx = x"00" then
                              if version2 = '1' then
                                 next_cmd := CMD58;
                              else
                                 next_cmd := CMD16;
                              end if;
                              ask := true;
                           elsif rx = x"01" and not late then
                              next_cmd := CMD55;
                              ask      := true;
                           else
                              state <= FAILED;
                           end if;
                        when CMD58 =>
                           state <= MORE;
                        when CMD16 =>
                           if rx = x"00" then
                              next_cmd := CMD17;
                              ask      := true;
                           else
                              state <= FAILED;
                           end if;
                        when CMD17 =>
                           timer <= 0;
                           if rx = x"00" then
                              state <= TOKEN;
                           else
                              state <= FAILED;
                           end if;
                     end case;
                  elsif bytes = 8 then
                     if command /= CMD0 then
                        state <= FAILED;
                     elsif tries = 255 then
                        state <= NO_CARD;
                     else
                        tries <= tries + 1;
                        ask   := true;
                     end if;
                  end if;

               -- the four bytes after the answer to CMD8 and CMD58
               when MORE =>
                  if bytes = 0 and command = CMD58 then
                     high_cap <= rx(6);                 -- bit 30 of the four bytes
                  end if;
                  if bytes = 2 then
                     volts_ok <= '0';
                     if rx(3 downto 0) = x"1" then
                        volts_ok <= '1';
                     end if;
                  end if;
                  if bytes = 3 then
                     if command = CMD8 then
                        if volts_ok = '1' and rx = x"AA" then
                           version2 <= '1';
                           next_cmd := CMD55;
                           ask      := true;
                        else
                           state <= FAILED;
                        end if;
                     else
                        if high_cap = '1' then
                           next_cmd := CMD17;
                        else
                           next_cmd := CMD16;
                        end if;
                        ask := true;
                     end if;
                  end if;

               -- FF until the data comes. Anything but FE is an error.
               when TOKEN =>
                  bytes <= 0;
                  if rx = x"FE" then
                     state <= READ_DATA;
                  elsif rx /= x"FF" or late then
                     state <= FAILED;
                  end if;

               when READ_DATA =>
                  case bytes is
                     when 450        => part_type <= rx;
                     when 454 to 457 => part_lba <= rx & part_lba(31 downto 8);   -- low byte first
                     when 510 | 511  => signature <= signature(7 downto 0) & rx;
                     when 513        => state <= DONE;
                     when others     => null;
                  end case;

               when others =>
                  null;
            end case;

            if ask then
               command  <= next_cmd;
               bytes    <= 0;
               select_n <= '1';
               state    <= GAP;
               if next_cmd = CMD58 or next_cmd = CMD16 or next_cmd = CMD17 then
                  fast <= '1';                          -- the card has started
               end if;
            end if;

         end if;
      end if;
   end process;

   o_sd_cs_n   <= cs_n;
   o_sd_sclk   <= sclk;
   o_sd_mosi   <= mosi;

   o_waiting   <= '1' when running = '1' or state = WAIT_GRANT else '0';
   o_no_card   <= '1' when state = NO_CARD else '0';
   o_failed    <= '1' when state = FAILED else '0';
   o_done      <= '1' when state = DONE else '0';
   o_version2  <= version2;
   o_high_cap  <= high_cap;
   o_signature <= signature;
   o_part_type <= part_type;
   o_part_lba  <= part_lba;

end architecture;
