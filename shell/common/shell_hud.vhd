-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- HUD overlay: 32 x 24 cells of 8 x 8 pixels over the core's picture, at
-- the core's own resolution, with its top left pixel at (HUD_X0, HUD_Y0) in
-- the visible picture (shell_hud_pkg).
--
-- The HUD memory holds, by byte address:
--   0x000 - 0x3FF  128 tiles of 8 bytes, one byte per row from the top,
--                  bit 7 the leftmost pixel, 1 = ink
--   0x400 - 0x6FF  the tilemap: one tile code per cell, row by row
--   0x800 - 0xAFF  the attribute map, one byte per cell, ZX Spectrum style:
--                  bits 2..0 ink, bits 5..3 paper (green, red, blue from
--                  bit 2 down), bit 6 bright, bit 7 transparent: the core's
--                  picture shows and the tile is not drawn
-- The bitstream loads the tiles (shell_hud_font_pkg). The microcontroller
-- writes the two maps on i_mcu_clk; it cannot read them back.
--
-- While i_show is low, or outside the HUD's cells, the core's colour passes
-- through. The mix is combinational from registers that step on i_ce_pix,
-- so it adds no delay and the syncs and blanking need none. Each cell's
-- tile row and attribute are read during the cell before it, the first
-- cell of a line during horizontal blanking: six clocks, within the eight
-- pixels of a cell at two or more clocks a pixel.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_hud_pkg.all;
use work.shell_hud_font_pkg.all;

entity shell_hud is
   port (
      i_clk      : in  std_logic;
      i_ce_pix   : in  std_logic;
      i_r        : in  std_logic_vector(7 downto 0);
      i_g        : in  std_logic_vector(7 downto 0);
      i_b        : in  std_logic_vector(7 downto 0);
      i_hblank   : in  std_logic;
      i_vblank   : in  std_logic;
      i_show     : in  std_logic;   -- on i_clk

      i_mcu_clk  : in  std_logic;
      i_mcu_we   : in  std_logic;
      i_mcu_addr : in  std_logic_vector(11 downto 0);
      i_mcu_data : in  std_logic_vector(7 downto 0);

      o_r        : out std_logic_vector(7 downto 0);
      o_g        : out std_logic_vector(7 downto 0);
      o_b        : out std_logic_vector(7 downto 0)
   );
end entity;

architecture rtl of shell_hud is

   signal mem   : hud_mem_t := HUD_FONT;
   signal raddr : unsigned(11 downto 0) := (others => '0');
   signal rdata : std_logic_vector(7 downto 0) := (others => '0');

   -- position of the pixel the core sends next, counted in visible pixels
   -- and lines from the top left
   signal x       : natural range 0 to 4095 := 0;
   signal y       : natural range 0 to 4095 := 0;
   signal hb_d    : std_logic := '1';

   -- fetch of one cell's tile row and attribute, one step a clock:
   -- 1 tilemap address, 2 attribute address, 3 tile code arrives and gives
   -- the tile row address, 4 attribute arrives, 5 tile row arrives
   signal step    : natural range 0 to 5 := 0;
   signal f_cell  : natural range 0 to 767 := 0;   -- row * 32 + column
   signal f_tline : natural range 0 to 7 := 0;     -- row of the tile
   signal f_attr  : std_logic_vector(7 downto 0) := x"80";
   signal f_row   : std_logic_vector(7 downto 0) := (others => '0');
   signal pre     : std_logic := '0';   -- first cell of the line fetched

   -- the cell being shown
   signal c_attr  : std_logic_vector(7 downto 0) := x"80";
   signal c_row   : std_logic_vector(7 downto 0) := (others => '0');
   signal c_px    : natural range 0 to 7 := 0;
   signal inside  : std_logic := '0';

   function level(lit, bright : std_logic) return std_logic_vector is
   begin
      if lit = '0' then
         return x"00";
      elsif bright = '1' then
         return x"FF";
      else
         return x"D7";
      end if;
   end function;

begin

   process (i_mcu_clk)
   begin
      if rising_edge(i_mcu_clk) then
         if i_mcu_we = '1' then
            mem(to_integer(unsigned(i_mcu_addr))) <= i_mcu_data;
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         rdata <= mem(to_integer(raddr));
      end if;
   end process;

   -- At each i_ce_pix the shell's video paths take the pixel the core sends
   -- then; the state set at that edge describes the pixel they take at the
   -- next one, which follows the pixel just taken.
   process (i_clk)
      variable nx, ny : natural range 0 to 4095;
      variable hx, hy : integer range -4096 to 4095;
      variable start  : boolean;
   begin
      if rising_edge(i_clk) then
         start := false;
         if i_ce_pix = '1' then
            hb_d <= i_hblank;
            if i_hblank = '1' then
               nx := 0;
            elsif x /= 4095 then
               nx := x + 1;
            else
               nx := x;
            end if;
            ny := y;
            if i_vblank = '1' then
               ny := 0;
            elsif i_hblank = '1' and hb_d = '0' and y /= 4095 then
               ny := y + 1;   -- a visible line has ended
            end if;
            x <= nx;
            y <= ny;
            hx := nx - HUD_X0;
            hy := ny - HUD_Y0;

            inside <= '0';
            if i_hblank = '0' then
               pre <= '0';
            end if;
            if hy >= 0 and hy < 192 then
               -- once in each blanking period, the line's first cell
               if i_hblank = '1' and pre = '0' then
                  pre     <= '1';
                  f_cell  <= (hy / 8) * 32;
                  f_tline <= hy mod 8;
                  start   := true;
               end if;
               if hx >= 0 and hx < 256 then
                  inside <= '1';
                  c_px   <= hx mod 8;
                  if hx mod 8 = 0 then
                     c_row  <= f_row;
                     c_attr <= f_attr;
                     if hx < 248 then
                        f_cell  <= (hy / 8) * 32 + hx / 8 + 1;
                        f_tline <= hy mod 8;
                        start   := true;
                     end if;
                  end if;
               end if;
            end if;
         end if;

         if start then
            step <= 1;
         elsif step = 5 then
            step <= 0;
         elsif step /= 0 then
            step <= step + 1;
         end if;

         case step is
            when 1 =>
               raddr <= to_unsigned(16#400# + f_cell, 12);
            when 2 =>
               raddr <= to_unsigned(16#800# + f_cell, 12);
            when 3 =>
               raddr <= "00" & unsigned(rdata(6 downto 0)) & to_unsigned(f_tline, 3);
            when 4 =>
               f_attr <= rdata;
            when 5 =>
               f_row <= rdata;
            when others =>
               null;
         end case;
      end if;
   end process;

   process (i_r, i_g, i_b, i_show, inside, c_attr, c_row, c_px)
      variable ink : std_logic;
      variable col : std_logic_vector(2 downto 0);
   begin
      if i_show = '1' and inside = '1' and c_attr(7) = '0' then
         ink := c_row(7 - c_px);
         if ink = '1' then
            col := c_attr(2 downto 0);
         else
            col := c_attr(5 downto 3);
         end if;
         o_g <= level(col(2), c_attr(6));
         o_r <= level(col(1), c_attr(6));
         o_b <= level(col(0), c_attr(6));
      else
         o_r <= i_r;
         o_g <= i_g;
         o_b <= i_b;
      end if;
   end process;

end architecture;
