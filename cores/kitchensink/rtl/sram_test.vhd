-- StalePixels FPGA Framework: Kitchen Sink, SRAM example
-- SPDX-License-Identifier: MPL-2.0
--
-- Finds how much SRAM the board has, then writes and reads back all of it.
-- It is an example of the shell's SRAM port: the request, the answer, how to
-- match the two, and the byte enables.
--
-- THE TEST DESTROYS THE CONTENTS OF THE SRAM, after every reset.
--
-- The request: set sram_we, sram_addr, sram_be and sram_din, and raise
-- sram_req. Hold them all until a clock edge with sram_ready at 1. The access
-- starts at that edge. Then set up the next request, or lower sram_req.
--
-- The answer: sram_done is 1 for one clock when an access has ended. For a
-- read, sram_dout has the word from that clock on. sram_done comes
-- SRAM_READ_CLOCKS or SRAM_WRITE_CLOCKS (shell_sram_pkg) after the start.
-- They depend on the clock's rate and are 2 or more. This module counts no
-- clocks: it waits for sram_ready and sram_done.
--
-- Which request an answer belongs to: sram_ready is 1 in the last clock of an
-- access, so the next access starts with no gap. sram_done of the first then
-- comes in the first clock of the second. At that clock the request signals,
-- and a register loaded at the start edge, already belong to the second
-- access. So this module loads "taken" at the start edge, and "asked" from
-- "taken" one clock later. When sram_done is 1, "asked" is the access that
-- has ended. A core that waits for sram_done before its next request needs
-- none of this, and is slower.
--
-- sram_be picks the bytes that a write changes. A read gives both bytes.
--
-- i_reset stops the requests at once. It has to last longer than one access,
-- as the shell's reset does: the access that runs then ends, and its answer is
-- not used.
--
-- To use it in another core: list this file in core.ini [sources], add
--
--   [sram]
--   clock = sys        (a name from [clocks])
--
-- and the sram_* ports to core_top, and connect the instance as
-- kitchensink.vhd does. i_clk is the clock that [sram] names. i_reset and
-- the results are on it too.
--
-- To remove it: delete [sram] and this file's line from core.ini, and the
-- sram_* ports and the sram_test instance from kitchensink.vhd. The panel
-- then shows SRAM NONE.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sram_test is
   port (
      i_clk        : in  std_logic;
      i_reset      : in  std_logic;                       -- the test starts when it goes to 0

      -- the shell's SRAM port
      i_sram_ready : in  std_logic;
      o_sram_req   : out std_logic;
      o_sram_we    : out std_logic;
      o_sram_addr  : out std_logic_vector(20 downto 0);   -- counts 16-bit words
      o_sram_be    : out std_logic_vector(1 downto 0);
      o_sram_din   : out std_logic_vector(15 downto 0);
      i_sram_done  : in  std_logic;
      i_sram_dout  : in  std_logic_vector(15 downto 0);

      -- the result
      o_busy       : out std_logic;                       -- the test is running
      o_megabytes  : out natural range 0 to 4;            -- the size found, 0 for none
      o_errors     : out std_logic_vector(15 downto 0)    -- wrong words; stops at FFFF
   );
end entity;

architecture rtl of sram_test is

   type step_t is (
      MARK,        -- write a different marker at the start of each megabyte
      CLEAR_BUS,   -- write another value elsewhere
      FIND,        -- read the markers back
      WRITE_LOW,   -- write the low byte of every word
      WRITE_HIGH,  -- write the high byte of every word
      CHECK,       -- read every word
      ANSWERS,     -- no request: wait for the last answer
      FINISHED
   );

   -- an access: what it is for, and its word address
   type access_t is record
      step : step_t;
      addr : unsigned(20 downto 0);
   end record;

   -- addr(20 downto 19) is the megabyte: one has 512 K words
   constant TOP_MEGABYTE : unsigned(20 downto 0) := "11" & "0000000000000000000";
   constant FIRST_ACCESS : access_t := (MARK, TOP_MEGABYTE);

   signal ask       : access_t := FIRST_ACCESS;   -- the request
   signal taken     : access_t := FIRST_ACCESS;   -- the last access that started
   signal asked     : access_t := FIRST_ACCESS;   -- the access that sram_done is for
   signal req       : std_logic;

   signal megabytes : natural range 0 to 4 := 0;
   signal errors    : unsigned(15 downto 0) := (others => '0');

   function megabyte(addr : unsigned(20 downto 0)) return natural is
   begin
      return to_integer(addr(20 downto 19));
   end function;

   function marker(addr : unsigned(20 downto 0)) return std_logic_vector is
   begin
      case addr(20 downto 19) is
         when "00"   => return x"5AA5";
         when "01"   => return x"A55A";
         when "10"   => return x"0FF0";
         when others => return x"C33C";
      end case;
   end function;

   -- every address bit changes the pattern
   function pattern(addr : unsigned(20 downto 0)) return std_logic_vector is
   begin
      return std_logic_vector(addr(15 downto 0) xor (addr(20 downto 16) & "00000000000"));
   end function;

begin

   -- the request

   req         <= '0' when i_reset = '1' or ask.step = ANSWERS or ask.step = FINISHED else '1';
   o_sram_req  <= req;
   o_sram_we   <= '0' when ask.step = FIND or ask.step = CHECK else '1';
   o_sram_addr <= std_logic_vector(ask.addr);

   -- The two byte writes put the wrong value on the byte that is not enabled.
   -- An SRAM or a port that writes it all the same fails the check.
   process (ask)
      variable word : std_logic_vector(15 downto 0);
   begin
      word := pattern(ask.addr);
      o_sram_be <= "11";
      case ask.step is
         when WRITE_LOW =>
            o_sram_be  <= "01";
            o_sram_din <= not word(15 downto 8) & word(7 downto 0);
         when WRITE_HIGH =>
            o_sram_be  <= "10";
            o_sram_din <= word(15 downto 8) & not word(7 downto 0);
         when CLEAR_BUS =>
            o_sram_din <= x"FFFF";
         when others =>
            o_sram_din <= marker(ask.addr);
      end case;
   end process;

   process (i_clk)
      variable last_word : boolean;   -- of the SRAM, for the address in ask
   begin
      if rising_edge(i_clk) then
         asked <= taken;

         if i_reset = '1' then
            ask       <= FIRST_ACCESS;
            megabytes <= 0;
            errors    <= (others => '0');
         else

            -- an access starts: go on to the next request
            if req = '1' and i_sram_ready = '1' then
               taken    <= ask;
               ask.addr <= ask.addr + 1;
               last_word := megabyte(ask.addr) + 1 = megabytes and ask.addr(18 downto 0) = 2 ** 19 - 1;

               case ask.step is
                  -- Finding the size. Address bits that a board does not have are
                  -- ignored, so on a smaller SRAM a high megabyte is a low one
                  -- again. The markers go in from the highest megabyte down: the
                  -- low one's own marker is the last one written there.
                  when MARK =>
                     ask.addr <= ask.addr - 2 ** 19;
                     if megabyte(ask.addr) = 0 then
                        ask <= (CLEAR_BUS, to_unsigned(1, 21));
                     end if;

                  -- With empty sockets nothing drives the data pins, and they can
                  -- keep the last value. That value is now not a marker.
                  when CLEAR_BUS =>
                     ask <= (FIND, to_unsigned(0, 21));

                  when FIND =>
                     ask.addr <= ask.addr + 2 ** 19;
                     if megabyte(ask.addr) = 3 then
                        ask.step <= ANSWERS;
                     end if;

                  when WRITE_LOW =>
                     if last_word then
                        ask <= (WRITE_HIGH, to_unsigned(0, 21));
                     end if;

                  when WRITE_HIGH =>
                     if last_word then
                        ask <= (CHECK, to_unsigned(0, 21));
                     end if;

                  when CHECK =>
                     if last_word then
                        ask.step <= ANSWERS;
                     end if;

                  when ANSWERS | FINISHED =>
                     null;
               end case;
            end if;

            -- an access has ended: "asked" says which one
            if i_sram_done = '1' then
               if asked.step = FIND then
                  if megabyte(asked.addr) = megabytes and i_sram_dout = marker(asked.addr) then
                     megabytes <= megabytes + 1;
                  end if;
               elsif asked.step = CHECK then
                  if i_sram_dout /= pattern(asked.addr) and errors /= x"FFFF" then
                     errors <= errors + 1;
                  end if;
               end if;
            end if;

            -- The last request has started, and its answer comes now. The one
            -- before it can come here first, so this looks at "asked" too.
            if ask.step = ANSWERS and i_sram_done = '1' then
               if asked.step = CHECK and asked.addr = taken.addr then
                  ask.step <= FINISHED;
               elsif asked.step = FIND and megabyte(asked.addr) = 3 then
                  if megabytes = 0 then
                     ask.step <= FINISHED;
                  else
                     ask <= (WRITE_LOW, to_unsigned(0, 21));
                  end if;
               end if;
            end if;
         end if;
      end if;
   end process;

   o_busy      <= '0' when ask.step = FINISHED else '1';
   o_megabytes <= megabytes;
   o_errors    <= std_logic_vector(errors);

end architecture;
