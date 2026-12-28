-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The core side of the download port when it runs the other way, MiSTer style,
-- on the core's clock. The microcontroller reads a memory of the core and
-- writes it to a file on the SD card:
--
--   ioctl_upload      high while the microcontroller reads the memory
--   ioctl_rd          a one-clock pulse for each byte, with ioctl_addr valid.
--                     None comes while the core holds ioctl_wait high.
--   ioctl_upload_req  from the core: 1 for a clock or more when a byte of the
--                     memory has changed
--
-- shell_ioctl carries the bytes of both directions, and this only says which
-- way they go: i_up is still from before i_on rises until after it has gone.
--
-- o_changed keeps the core's request until the next upload starts. A change
-- while an upload runs sets it again, so the microcontroller sees every one.

library ieee;
use ieee.std_logic_1164.all;

entity shell_upload is
   port (
      i_clk            : in  std_logic;

      i_up             : in  std_logic;   -- the microcontroller's, on its clock

      i_on             : in  std_logic;   -- from shell_ioctl: the port runs, and
      i_byte           : in  std_logic;   -- a byte's pulse
      o_changed        : out std_logic := '0';

      ioctl_download   : out std_logic;
      ioctl_wr         : out std_logic;
      ioctl_upload     : out std_logic;
      ioctl_rd         : out std_logic;
      ioctl_upload_req : in  std_logic
   );
end entity;

architecture rtl of shell_upload is

   signal up   : std_logic;
   signal on_d : std_logic := '0';

begin

   up_sync : entity work.shell_sync
   port map (i_clk => i_clk, i_level => i_up, o_level => up);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         on_d <= i_on;
         if ioctl_upload_req = '1' then
            o_changed <= '1';
         elsif i_on = '1' and on_d = '0' and up = '1' then
            o_changed <= '0';
         end if;
      end if;
   end process;

   ioctl_download <= i_on and not up;
   ioctl_wr       <= i_byte and not up;
   ioctl_upload   <= i_on and up;
   ioctl_rd       <= i_byte and up;

end architecture;
