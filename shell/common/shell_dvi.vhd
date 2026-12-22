-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- Digital video with the core's own timing ([video] timing = direct), in DVI
-- coding (DVI 1.0): colour while the core shows a pixel, control characters
-- with the two syncs while it blanks, and nothing else. The other control
-- bits are 0.
--
-- i_clk_pixel runs at the core's pixel rate and comes from the same PLL as
-- i_clk. Each pixel is held for one i_clk_pixel clock, so i_clk_pixel takes
-- each one once, whichever i_clk clock i_ce_pix is on. The pixel crosses from
-- the falling edge of i_clk, which leaves half an i_clk clock for setup and
-- half for hold.
--
-- Nothing here counts pixels or lines, so any timing works, also one that
-- changes from one line to the next. The syncs keep the levels the core
-- gives them.

library ieee;
use ieee.std_logic_1164.all;

entity shell_dvi is
   port (
      i_clk       : in  std_logic;
      i_ce_pix    : in  std_logic;
      i_r         : in  std_logic_vector(7 downto 0);
      i_g         : in  std_logic_vector(7 downto 0);
      i_b         : in  std_logic_vector(7 downto 0);
      i_hsync     : in  std_logic;
      i_vsync     : in  std_logic;
      i_hblank    : in  std_logic;
      i_vblank    : in  std_logic;

      -- TMDS symbols for the board's serialiser
      i_clk_pixel : in  std_logic;
      o_tmds_r    : out std_logic_vector(9 downto 0);
      o_tmds_g    : out std_logic_vector(9 downto 0);
      o_tmds_b    : out std_logic_vector(9 downto 0)
   );
end entity;

architecture rtl of shell_dvi is

   -- on i_clk: the pixel the core sent last
   signal px_rgb : std_logic_vector(23 downto 0) := (others => '0');
   signal px_de  : std_logic := '0';
   signal px_syn : std_logic_vector(1 downto 0) := "11";   -- VSync, HSync

   -- the same, on the falling edge of i_clk
   signal ho_rgb : std_logic_vector(23 downto 0) := (others => '0');
   signal ho_de  : std_logic := '0';
   signal ho_syn : std_logic_vector(1 downto 0) := "11";

   -- on i_clk_pixel
   signal rgb    : std_logic_vector(23 downto 0) := (others => '0');
   signal de     : std_logic := '0';
   signal syn    : std_logic_vector(1 downto 0) := "11";

   -- shell_tmds_video takes its code one clock after the data. Codes 0 to 3
   -- are the control characters.
   signal code_b : std_logic_vector(2 downto 0) := "011";

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_ce_pix = '1' then
            px_syn <= i_vsync & i_hsync;
            if i_hblank = '1' or i_vblank = '1' then
               px_rgb <= (others => '0');
               px_de  <= '0';
            else
               px_rgb <= i_r & i_g & i_b;
               px_de  <= '1';
            end if;
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if falling_edge(i_clk) then
         ho_rgb <= px_rgb;
         ho_de  <= px_de;
         ho_syn <= px_syn;
      end if;
   end process;

   process (i_clk_pixel)
   begin
      if rising_edge(i_clk_pixel) then
         rgb    <= ho_rgb;
         de     <= ho_de;
         syn    <= ho_syn;
         code_b <= '0' & syn;
      end if;
   end process;

   enc_b : entity work.shell_tmds_video
   generic map (CHANNEL => 0)
   port map (i_clk => i_clk_pixel, i_data => rgb(7 downto 0), i_de => de,
             i_code => code_b, o_q => o_tmds_b);

   enc_g : entity work.shell_tmds_video
   generic map (CHANNEL => 1)
   port map (i_clk => i_clk_pixel, i_data => rgb(15 downto 8), i_de => de,
             i_code => "000", o_q => o_tmds_g);

   enc_r : entity work.shell_tmds_video
   generic map (CHANNEL => 2)
   port map (i_clk => i_clk_pixel, i_data => rgb(23 downto 16), i_de => de,
             i_code => "000", o_q => o_tmds_r);

end architecture;
