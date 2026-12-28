-- StalePixels FPGA Framework: Kitchen Sink
-- SPDX-License-Identifier: MPL-2.0
--
-- An example of a core with two refresh rates (core.ini [video2]): core_top for
-- the build with two-rates.ini, in place of core_top.vhd. The picture is the
-- one of kitchensink.vhd, in frames of 262 or 312 lines.
--
-- rate_choice is what the user asks for in the menu: "01" the first timing,
-- "10" the second. At "00" the Next's 50_60hz setting decides, 1 for 60 Hz.
-- The core takes it at the start of VBlank, and video_2 shows the timing that
-- it sends.

library ieee;
use ieee.std_logic_1164.all;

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

      -- core.ini [video2]
      video_2     : out std_logic;
      rate_choice : in  std_logic_vector(1 downto 0);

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

   signal video_blank : std_logic;
   signal blank_d     : std_logic := '0';
   signal wanted      : std_logic;
   signal second      : std_logic := '0';

begin

   wanted <= not settings(1) when rate_choice = "00" else rate_choice(1);

   process (clk(0))
   begin
      if rising_edge(clk(0)) then
         blank_d <= video_blank;
         if video_blank = '1' and blank_d = '0' then
            second <= wanted;
         end if;
      end if;
   end process;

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
      VBlank         => video_blank,
      long_frame     => second,
      saved_on       => '0',
      saved          => (others => '0'),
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

   VBlank   <= video_blank;
   video_2  <= second;
   keyb_row <= (others => '1');

end architecture;
