-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- Reboot of a Spartan-6 from flash address 0, through ICAP_SPARTAN6.
--
-- The first rising edge of i_start after i_reset sends the IPROG sequence of
-- Xilinx UG380, table 7-1. The FPGA then clears itself and loads the
-- bitstream at the address in GENERAL1 and GENERAL2. The module does not run
-- again before the next i_reset.
--
-- Two things in the sequence depend on the board. Its flash has 24-bit
-- addresses, and the bitstream loads over four data lines:
--
--   * the read command in GENERAL2 and GENERAL4 is 6Bh, fast read with quad
--     output;
--   * MODE_REG (UG380, table 5-44) selects SPI with four data lines for the
--     reboot. IPROG does not reset that register, so without this word the
--     width would be the one that the running bitstream set.
--
-- GENERAL3 and GENERAL4, the fallback bitstream, have address 0 too.
--
-- ICAP takes each byte with its bits in reverse order (UG380, "Parallel Bus
-- Bit Order"). WRITE is always low, because a change of WRITE while CE is low
-- aborts the access. i_clk must be 20 MHz or less, the limit of ICAP.

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

entity shell_reboot_s6 is
   port (
      i_clk   : in std_logic;
      i_reset : in std_logic;
      i_start : in std_logic
   );
end entity;

architecture rtl of shell_reboot_s6 is

   type words_t is array (natural range <>) of std_logic_vector(15 downto 0);

   constant WORDS : words_t := (
      x"FFFF",             -- dummy word
      x"AA99", x"5566",    -- sync word
      x"3261", x"0000",    -- GENERAL1: address bits 15 to 0
      x"3281", x"6B00",    -- GENERAL2: read command, address bits 23 to 16
      x"32A1", x"0000",    -- GENERAL3: fallback address bits 15 to 0
      x"32C1", x"6B00",    -- GENERAL4: read command, fallback bits 23 to 16
      x"3301", x"3100",    -- MODE_REG: use this register, four lines, SPI
      x"30A1", x"000E",    -- CMD: IPROG
      x"2000", x"2000"     -- no operation
   );

   function swap_bytes_bits (word : std_logic_vector(15 downto 0)) return std_logic_vector is
      variable swapped : std_logic_vector(15 downto 0);
   begin
      for b in 0 to 1 loop
         for i in 0 to 7 loop
            swapped(8 * b + i) := word(8 * b + 7 - i);
         end loop;
      end loop;
      return swapped;
   end function;

   signal start_d : std_logic := '1';
   signal done    : std_logic := '0';
   signal sending : std_logic := '0';
   signal index   : natural range 0 to WORDS'high := 0;

   signal icap_ce_n : std_logic := '1';
   signal icap_data : std_logic_vector(15 downto 0) := (others => '1');

   -- the words stay in LUTs: with [build] goal = area XST takes a 9 Kbit block
   -- RAM, and its start-up contents can be wrong on this FPGA
   attribute rom_style : string;
   attribute rom_style of icap_data : signal is "distributed";

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         start_d   <= i_start;
         icap_ce_n <= not sending;
         icap_data <= swap_bytes_bits(WORDS(index));
         if i_reset = '1' then
            start_d   <= '1';
            done      <= '0';
            sending   <= '0';
            index     <= 0;
            icap_ce_n <= '1';
         elsif sending = '1' then
            if index = WORDS'high then
               sending <= '0';
            else
               index <= index + 1;
            end if;
         elsif i_start = '1' and start_d = '0' and done = '0' then
            sending <= '1';
            done    <= '1';
         end if;
      end if;
   end process;

   icap : ICAP_SPARTAN6
   port map (
      CLK   => i_clk,
      CE    => icap_ce_n,
      WRITE => '0',
      I     => icap_data,
      O     => open,
      BUSY  => open
   );

end architecture;
