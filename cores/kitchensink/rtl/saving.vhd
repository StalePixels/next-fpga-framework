-- StalePixels FPGA Framework: Kitchen Sink
-- SPDX-License-Identifier: MPL-2.0
--
-- The entity that the shell takes in the build with save.ini, around the core
-- in kitchensink.vhd, in place of core_top.vhd. It adds a memory that the
-- shell keeps in a file (save_memory.vhd), with a count of the presses of fire
-- on pad 0, or Space, in it.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.core_build_pkg.all;

entity core_top is
   port (
      clk    : in  std_logic_vector(CORE_CLOCKS - 1 downto 0);
      reset  : in  std_logic;

      ce_pix : out std_logic;
      R      : out std_logic_vector(7 downto 0);
      G      : out std_logic_vector(7 downto 0);
      B      : out std_logic_vector(7 downto 0);
      HSync  : out std_logic;
      VSync  : out std_logic;
      HBlank : out std_logic;
      VBlank : out std_logic;

      AUDIO_L : out std_logic_vector(15 downto 0);
      AUDIO_R : out std_logic_vector(15 downto 0);
      AUDIO_S : out std_logic;

      joystick_0 : in  std_logic_vector(31 downto 0);
      joystick_1 : in  std_logic_vector(31 downto 0);
      ps2_key    : in  std_logic_vector(10 downto 0);
      keyb_row   : out std_logic_vector(7 downto 0);   -- matrix view: not in this build, and every core has the ports
      keyb_col   : in  std_logic_vector(6 downto 0);   -- not read, so the tools warn about it
      nmi_press  : in  std_logic;
      settings   : in  std_logic_vector(4 downto 0);   -- scandoubler, 50_60hz, hdmisound, SD, FAT32

      ioctl_download : in  std_logic;
      ioctl_index    : in  std_logic_vector(7 downto 0);
      ioctl_addr     : in  std_logic_vector(26 downto 0);
      ioctl_dout     : in  std_logic_vector(7 downto 0);
      ioctl_wr       : in  std_logic;
      ioctl_wait     : out std_logic;

      -- core.ini [core] save, on clk(0)
      ioctl_upload     : in  std_logic;
      ioctl_rd         : in  std_logic;
      ioctl_din        : out std_logic_vector(7 downto 0);
      ioctl_upload_req : out std_logic;

      -- core.ini [sram], on clk(0)
      sram_ready : in  std_logic;
      sram_req   : out std_logic;
      sram_we    : out std_logic;
      sram_addr  : out std_logic_vector(20 downto 0);
      sram_be    : out std_logic_vector(1 downto 0);
      sram_din   : out std_logic_vector(15 downto 0);
      sram_done  : in  std_logic;
      sram_dout  : in  std_logic_vector(15 downto 0);

      -- core.ini [input] mouse
      ps2_b_clk_i   : in  std_logic;
      ps2_b_dat_i   : in  std_logic;
      ps2_b_clk_low : out std_logic;
      ps2_b_dat_low : out std_logic
   );
end entity;

architecture rtl of core_top is

   constant FIRE : natural := 4;   -- the bit of joystick_0

   signal fire_d : std_logic := '0';
   signal count  : unsigned(15 downto 0) := (others => '0');
   signal high   : std_logic := '0';   -- the byte of the count that addr is at
   signal high_d : std_logic := '0';
   signal write  : std_logic_vector(1 downto 0) := "00";
   signal saved_on : std_logic;
   signal addr   : std_logic_vector(10 downto 0);
   signal din    : std_logic_vector(7 downto 0);
   signal dout   : std_logic_vector(7 downto 0);

begin

   -- the panel's line goes off while the shell reads the memory
   saved_on <= not ioctl_upload;

   memory : entity work.save_memory
   port map (
      i_clk            => clk(0),
      i_we             => write(1),
      i_addr           => addr,
      i_data           => din,
      o_data           => dout,
      ioctl_download   => ioctl_download,
      ioctl_index      => ioctl_index,
      ioctl_addr       => ioctl_addr(10 downto 0),
      ioctl_dout       => ioctl_dout,
      ioctl_wr         => ioctl_wr,
      ioctl_rd         => ioctl_rd,
      ioctl_din        => ioctl_din,
      ioctl_upload_req => ioctl_upload_req
   );

   -- The count's low byte is the memory's first byte and its high byte the
   -- last. In reset the count comes from the memory, one byte and the other in
   -- turn. After a press it goes back there in two writes.

   process (clk(0))
   begin
      if rising_edge(clk(0)) then
         fire_d <= joystick_0(FIRE);
         high   <= not high;
         high_d <= high;
         write  <= write(0) & '0';
         if reset = '1' then
            write <= "00";
            if high_d = '1' then
               count(15 downto 8) <= unsigned(dout);
            else
               count(7 downto 0) <= unsigned(dout);
            end if;
         elsif joystick_0(FIRE) = '1' and fire_d = '0' then
            count <= count + 1;
            write <= "11";
         end if;
      end if;
   end process;

   addr <= (others => high);
   din  <= std_logic_vector(count(15 downto 8)) when high = '1' else std_logic_vector(count(7 downto 0));

   core : entity work.kitchensink
   port map (
      clk            => clk,
      reset          => reset,
      ce_pix         => ce_pix,
      R              => R,
      G              => G,
      B              => B,
      HSync          => HSync,
      VSync          => VSync,
      HBlank         => HBlank,
      VBlank         => VBlank,
      long_frame     => '0',
      saved_on       => saved_on,
      saved          => std_logic_vector(count),
      AUDIO_L        => AUDIO_L,
      AUDIO_R        => AUDIO_R,
      AUDIO_S        => AUDIO_S,
      joystick_0     => joystick_0,
      joystick_1     => joystick_1,
      ps2_key        => ps2_key,
      nmi_press      => nmi_press,
      settings       => settings,
      ioctl_download => ioctl_download,
      ioctl_index    => ioctl_index,
      ioctl_addr     => ioctl_addr,
      ioctl_dout     => ioctl_dout,
      ioctl_wr       => ioctl_wr,
      ioctl_wait     => ioctl_wait,
      sram_ready     => sram_ready,
      sram_req       => sram_req,
      sram_we        => sram_we,
      sram_addr      => sram_addr,
      sram_be        => sram_be,
      sram_din       => sram_din,
      sram_done      => sram_done,
      sram_dout      => sram_dout,
      ps2_b_clk_i    => ps2_b_clk_i,
      ps2_b_dat_i    => ps2_b_dat_i,
      ps2_b_clk_low  => ps2_b_clk_low,
      ps2_b_dat_low  => ps2_b_dat_low
   );

   keyb_row <= (others => '1');

end architecture;
