-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- Reboot of an Artix-7 from flash address 0, through ICAPE2.
--
-- The first rising edge of i_start after i_reset sends the IPROG sequence of
-- Xilinx UG470, table 7-1. The FPGA then clears itself and loads the
-- bitstream at the address in WBSTAR. The module does not run again before
-- the next i_reset.
--
-- With 32-bit SPI addresses WBSTAR has address bits 31 to 8, and bits 7 to 0
-- can have any value (UG470, table 7-2). The bitstream at address 0 therefore
-- has 256 dummy bytes at its start.
--
-- ICAPE2 takes each byte with its bits in reverse order (UG470, "Parallel Bus
-- Bit Order"). RDWRB is always low, because a change of RDWRB while CSIB is
-- low aborts the access.

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

entity shell_reboot_a7 is
   port (
      i_clk   : in std_logic;
      i_reset : in std_logic;
      i_start : in std_logic
   );
end entity;

architecture rtl of shell_reboot_a7 is

   type words_t is array (natural range <>) of std_logic_vector(31 downto 0);

   constant WORDS : words_t := (
      x"FFFFFFFF",               -- dummy word
      x"AA995566",               -- sync word
      x"20000000",               -- no operation
      x"30020001", x"00000000",  -- WBSTAR: address 0
      x"30008001", x"0000000F",  -- CMD: IPROG
      x"20000000"                -- no operation
   );

   function swap_bytes_bits (word : std_logic_vector(31 downto 0)) return std_logic_vector is
      variable swapped : std_logic_vector(31 downto 0);
   begin
      for b in 0 to 3 loop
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

   signal icap_cs_n : std_logic := '1';
   signal icap_data : std_logic_vector(31 downto 0) := (others => '1');

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         start_d   <= i_start;
         icap_cs_n <= not sending;
         icap_data <= swap_bytes_bits(WORDS(index));
         if i_reset = '1' then
            start_d   <= '1';
            done      <= '0';
            sending   <= '0';
            index     <= 0;
            icap_cs_n <= '1';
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

   icap : ICAPE2
   generic map (ICAP_WIDTH => "X32")
   port map (
      CLK   => i_clk,
      CSIB  => icap_cs_n,
      RDWRB => '0',
      I     => icap_data,
      O     => open
   );

end architecture;
