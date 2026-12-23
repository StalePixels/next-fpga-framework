-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The core side of the download port, MiSTer style, on the core's clock:
--
--   ioctl_download  high while a download runs
--   ioctl_index     what is being downloaded, valid while ioctl_download
--                   is high
--   ioctl_wr        a one-clock pulse for each byte, with ioctl_addr and
--                   ioctl_dout valid
--   ioctl_wait      from the core: while high, no ioctl_wr comes
--
-- A byte that still waits for the core when the download ends is dropped:
-- there is no ioctl_wr with ioctl_download low, and the next download starts
-- with its own first byte.
--
-- The microcontroller (shell_mcu, on i_mcu_clk) holds each byte's address
-- and data still until this side has taken them: a change of i_req asks,
-- and o_ack follows i_req once the byte is out or dropped. The address, data and index
-- pass two-register synchronisers, whose first registers are named
-- cdc_meta_* (the board constraint files remove timing checks on paths
-- into them), and are taken a clock after the change of i_req has passed
-- its own synchroniser, when they have been still for longer.

library ieee;
use ieee.std_logic_1164.all;

entity shell_ioctl is
   port (
      i_clk          : in  std_logic;

      i_on           : in  std_logic;   -- the microcontroller's, on i_mcu_clk
      i_index        : in  std_logic_vector(7 downto 0);
      i_addr         : in  std_logic_vector(26 downto 0);
      i_data         : in  std_logic_vector(7 downto 0);
      i_req          : in  std_logic;
      o_ack          : out std_logic := '0';

      ioctl_download : out std_logic := '0';
      ioctl_index    : out std_logic_vector(7 downto 0);
      ioctl_addr     : out std_logic_vector(26 downto 0);
      ioctl_dout     : out std_logic_vector(7 downto 0);
      ioctl_wr       : out std_logic := '0';
      ioctl_wait     : in  std_logic
   );
end entity;

architecture rtl of shell_ioctl is

   signal on_sync        : std_logic;
   signal on_d           : std_logic := '0';
   signal req_sync       : std_logic;
   signal req_seen       : std_logic := '0';
   signal cdc_meta_index : std_logic_vector(7 downto 0) := (others => '0');
   signal cdc_meta_addr  : std_logic_vector(26 downto 0) := (others => '0');
   signal cdc_meta_data  : std_logic_vector(7 downto 0) := (others => '0');
   signal index_sync     : std_logic_vector(7 downto 0) := (others => '0');
   signal addr_sync      : std_logic_vector(26 downto 0) := (others => '0');
   signal data_sync      : std_logic_vector(7 downto 0) := (others => '0');
   signal index          : std_logic_vector(7 downto 0) := (others => '0');
   signal addr           : std_logic_vector(26 downto 0) := (others => '0');
   signal data           : std_logic_vector(7 downto 0) := (others => '0');
   signal pending        : std_logic := '0';

   attribute ASYNC_REG : string;
   attribute ASYNC_REG of cdc_meta_index : signal is "TRUE";
   attribute ASYNC_REG of cdc_meta_addr  : signal is "TRUE";
   attribute ASYNC_REG of cdc_meta_data  : signal is "TRUE";
   attribute ASYNC_REG of index_sync     : signal is "TRUE";
   attribute ASYNC_REG of addr_sync      : signal is "TRUE";
   attribute ASYNC_REG of data_sync      : signal is "TRUE";

begin

   on_sync_i : entity work.shell_sync
   port map (i_clk => i_clk, i_level => i_on, o_level => on_sync);

   req_sync_i : entity work.shell_sync
   port map (i_clk => i_clk, i_level => i_req, o_level => req_sync);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         cdc_meta_index <= i_index;
         cdc_meta_addr  <= i_addr;
         cdc_meta_data  <= i_data;
         index_sync     <= cdc_meta_index;
         addr_sync      <= cdc_meta_addr;
         data_sync      <= cdc_meta_data;

         -- the index is still from before the download starts
         on_d <= on_sync;
         if on_sync = '1' and on_d = '0' then
            index <= index_sync;
         end if;
         ioctl_download <= on_d;

         ioctl_wr <= '0';
         if pending = '1' then
            pending  <= '0';
            addr     <= addr_sync;
            data     <= data_sync;
            ioctl_wr <= '1';
            req_seen <= not req_seen;
            o_ack    <= not req_seen;
         elsif req_sync /= req_seen then
            if on_sync = '0' then
               -- the download is over: the byte counts as taken, with no ioctl_wr
               req_seen <= not req_seen;
               o_ack    <= not req_seen;
            elsif ioctl_wait = '0' then
               pending <= '1';
            end if;
         end if;
      end if;
   end process;

   ioctl_index <= index;
   ioctl_addr  <= addr;
   ioctl_dout  <= data;

end architecture;
