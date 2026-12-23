-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- Shares the SRAM port (shell_sram) between the core and the frame store.
-- Each side has the port's own handshake, and sees only its own answers.
--
-- The store goes first when it says urgent, but for four accesses in a row
-- at most while the core waits. Otherwise the store has the clocks the core
-- leaves. So the core waits for four accesses of the store at most.
--
-- o_core_ready does not depend on i_core_req, as on the port itself.

library ieee;
use ieee.std_logic_1164.all;

entity shell_sram_share is
   port (
      i_clk        : in  std_logic;

      o_core_ready : out std_logic;
      i_core_req   : in  std_logic;
      i_core_we    : in  std_logic;
      i_core_addr  : in  std_logic_vector(20 downto 0);
      i_core_be    : in  std_logic_vector(1 downto 0);
      i_core_din   : in  std_logic_vector(15 downto 0);
      o_core_done  : out std_logic;
      o_core_dout  : out std_logic_vector(15 downto 0);

      i_req        : in  std_logic;
      i_urgent     : in  std_logic;
      i_we         : in  std_logic;
      i_addr       : in  std_logic_vector(20 downto 0);
      i_din        : in  std_logic_vector(15 downto 0);
      o_start      : out std_logic;   -- the request has started
      o_read       : out std_logic;   -- i_ram_dout has the word of a read

      i_ram_ready  : in  std_logic;
      o_ram_req    : out std_logic;
      o_ram_we     : out std_logic;
      o_ram_addr   : out std_logic_vector(20 downto 0);
      o_ram_be     : out std_logic_vector(1 downto 0);
      o_ram_din    : out std_logic_vector(15 downto 0);
      i_ram_done   : in  std_logic;
      i_ram_dout   : in  std_logic_vector(15 downto 0)
   );
end entity;

architecture rtl of shell_sram_share is

   signal first    : std_logic;                 -- the store goes before the core
   signal store    : std_logic;                 -- the next access is the store's
   signal in_row   : natural range 0 to 4 := 0; -- the store's accesses since the core's last
   -- of the access that runs, and of the one that i_ram_done ends: it can
   -- come when the next access has started
   signal now_st   : std_logic := '0';
   signal now_rd   : std_logic := '0';
   signal end_st   : std_logic := '0';
   signal end_rd   : std_logic := '0';
   signal core_end : std_logic;
   signal held     : std_logic_vector(15 downto 0) := (others => '0');

begin

   first <= '1' when i_req = '1' and i_urgent = '1' and in_row /= 4 else '0';
   store <= first or (i_req and not i_core_req);

   o_core_ready <= i_ram_ready and not first;
   o_start      <= i_ram_ready and store;

   o_ram_req  <= i_core_req or i_req;
   o_ram_we   <= i_we   when store = '1' else i_core_we;
   o_ram_addr <= i_addr when store = '1' else i_core_addr;
   o_ram_din  <= i_din  when store = '1' else i_core_din;
   o_ram_be   <= "11"   when store = '1' else i_core_be;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         end_st <= now_st;
         end_rd <= now_rd;
         if i_ram_ready = '1' then
            now_st <= store;
            now_rd <= (store and not i_we) or (not store and not i_core_we);
            if store = '0' then
               in_row <= 0;
            elsif in_row /= 4 then
               in_row <= in_row + 1;
            end if;
         end if;
         if core_end = '1' and end_rd = '1' then
            held <= i_ram_dout;
         end if;
      end if;
   end process;

   core_end    <= i_ram_done and not end_st;
   o_core_done <= core_end;
   -- the word stays until the core's next read ends
   o_core_dout <= i_ram_dout when core_end = '1' and end_rd = '1' else held;
   o_read      <= i_ram_done and end_st and end_rd;

end architecture;
