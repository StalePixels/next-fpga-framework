-- StalePixels FPGA Framework: Kitchen Sink, saved memory example
-- SPDX-License-Identifier: MPL-2.0
--
-- A memory of 2048 bytes that the shell keeps in a file on the SD card, one
-- file for each game. It is an example of [core] save in core.ini.
--
-- The file to the memory: after a game file, and while the core is still in
-- reset, the shell sends the file's bytes with ioctl_index 253. It sends
-- nothing when there is no file. So the memory gets its empty contents, 0
-- here, at the start of each game file, and the file's bytes then go over
-- them. Index 254 is the DIP switches, which can also come while the core
-- runs, so it changes nothing here.
--
-- The memory to the file: ioctl_upload_req says that a byte has changed. When
-- half a second has gone with no more changes, the shell raises ioctl_upload
-- and gives ioctl_rd with an address for each byte. ioctl_din has the byte
-- from the next clock on, and keeps it until the next ioctl_rd. The core runs
-- on during that, and can change the memory: the shell then reads it again.
--
-- To use it in another core: list this file in core.ini [sources], add
--
--   [core]
--   save = 2048
--
-- and the ports ioctl_upload, ioctl_rd, ioctl_din and ioctl_upload_req to
-- core_top, and connect the instance as saving.vhd does. For another size,
-- change ADDR_BITS and save together. This size fills one block RAM. See the
-- README on small memories and Issue 2 before a smaller one.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity save_memory is
   generic (
      ADDR_BITS : positive := 11;
      EMPTY     : std_logic_vector(7 downto 0) := x"00"
   );
   port (
      i_clk  : in  std_logic;                                -- clk(0)

      -- the core's side
      i_we   : in  std_logic;
      i_addr : in  std_logic_vector(ADDR_BITS - 1 downto 0);
      i_data : in  std_logic_vector(7 downto 0);
      o_data : out std_logic_vector(7 downto 0);             -- a clock after i_addr

      -- the shell's download port, the same signals as on core_top, with only
      -- the address bits that the memory has
      ioctl_download   : in  std_logic;
      ioctl_index      : in  std_logic_vector(7 downto 0);
      ioctl_addr       : in  std_logic_vector(ADDR_BITS - 1 downto 0);
      ioctl_dout       : in  std_logic_vector(7 downto 0);
      ioctl_wr         : in  std_logic;
      ioctl_rd         : in  std_logic;
      ioctl_din        : out std_logic_vector(7 downto 0);
      ioctl_upload_req : out std_logic
   );
end entity;

architecture rtl of save_memory is

   constant SAVE_INDEX : natural := 253;

   type memory_t is array (0 to 2 ** ADDR_BITS - 1) of std_logic_vector(7 downto 0);
   signal memory : memory_t;

   signal index : natural range 0 to 255;
   signal clear : unsigned(ADDR_BITS - 1 downto 0) := (others => '0');
   signal we    : std_logic;
   signal addr  : std_logic_vector(ADDR_BITS - 1 downto 0);
   signal data  : std_logic_vector(7 downto 0);

begin

   index <= to_integer(unsigned(ioctl_index));

   -- one write port: the empty contents, the file, or the core

   process (ioctl_download, index, clear, ioctl_addr, ioctl_dout, ioctl_wr, i_we, i_addr, i_data)
   begin
      we   <= i_we;
      addr <= i_addr;
      data <= i_data;
      if ioctl_download = '1' and index < SAVE_INDEX then
         we   <= '1';
         addr <= std_logic_vector(clear);
         data <= EMPTY;
      elsif ioctl_download = '1' and index = SAVE_INDEX then
         we   <= ioctl_wr;
         addr <= ioctl_addr;
         data <= ioctl_dout;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         clear <= clear + 1;
         if we = '1' then
            memory(to_integer(unsigned(addr))) <= data;
         end if;
         o_data <= memory(to_integer(unsigned(addr)));
         if ioctl_rd = '1' then
            ioctl_din <= memory(to_integer(unsigned(ioctl_addr)));
         end if;
      end if;
   end process;

   -- a write of the core, and not one of the shell
   ioctl_upload_req <= i_we;

end architecture;
