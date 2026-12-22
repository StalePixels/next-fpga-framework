-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- HUD overlay for a core with its own timing ([video] timing = direct). It is
-- the same entity as in shell_hud.vhd, with the same memory, cells and
-- colours, and shell_files.tcl gives a build one of the two files.
--
-- This one takes its place from the picture the core sends. It counts each
-- line and each frame, and puts the HUD in the middle of the next one. A HUD
-- pixel is two core pixels wide in a picture 512 pixels wide or more, and
-- two lines high in one of 320 lines or more. Of 320 to 383 lines, the outer
-- rows of cells are cut.
--
-- While i_show is low, or outside the HUD's cells, the core's colour passes
-- through. The mix is combinational from registers that step on i_ce_pix,
-- so it adds no delay and the syncs and blanking need none. Each cell's
-- tile row and attribute are read during the cell before it, or during
-- horizontal blanking: six clocks, within the eight pixels of a cell.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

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

   type mem_t is array (0 to 4095) of std_logic_vector(7 downto 0);
   signal mem   : mem_t := (others => (others => '0'));
   signal raddr : unsigned(11 downto 0) := (others => '0');
   signal rdata : std_logic_vector(7 downto 0) := (others => '0');

   signal hb_d    : std_logic := '1';
   signal vb_d    : std_logic := '1';
   signal vb_dd   : std_logic := '1';

   -- 511 less the visible pixels of this line, and 319 less the visible
   -- lines of this frame: negative when the picture has room for a HUD
   -- of twice the size
   signal left_x  : signed(11 downto 0) := (others => '0');
   signal left_y  : signed(11 downto 0) := (others => '0');
   signal wide    : std_logic := '0';
   signal tall    : std_logic := '0';

   -- place in the HUD of the pixel the core sends next, in core pixels.
   -- hx is one cell ahead: it is in the cell to read, and the cell before
   -- that one is on the screen.
   signal hx      : signed(11 downto 0) := (others => '1');
   signal hy      : signed(11 downto 0) := (others => '1');
   signal col     : unsigned(4 downto 0);
   signal row     : unsigned(4 downto 0);
   signal tline   : unsigned(2 downto 0);
   signal in_hud  : std_logic;   -- (hx, hy) is in a cell of the HUD

   -- fetch of one cell's tile row and attribute, one step a clock:
   -- 1 tilemap address, 2 attribute address, 3 tile code arrives and gives
   -- the tile row address, 4 attribute arrives, 5 tile row arrives
   signal step    : natural range 0 to 5 := 0;
   signal f_attr  : std_logic_vector(7 downto 0) := x"80";
   signal f_row   : std_logic_vector(7 downto 0) := (others => '0');

   -- the cell being shown
   signal c_attr  : std_logic_vector(7 downto 0) := x"80";
   signal c_row   : std_logic_vector(7 downto 0) := (others => '0');
   signal c_px    : natural range 0 to 7;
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

   process (hx, hy, wide, tall)
   begin
      if wide = '1' then
         col  <= unsigned(hx(8 downto 4));
         c_px <= to_integer(unsigned(hx(3 downto 1)));
      else
         col  <= unsigned(hx(7 downto 3));
         c_px <= to_integer(unsigned(hx(2 downto 0)));
      end if;
      if tall = '1' then
         row   <= unsigned(hy(8 downto 4));
         tline <= unsigned(hy(3 downto 1));
      else
         row   <= unsigned(hy(7 downto 3));
         tline <= unsigned(hy(2 downto 0));
      end if;
   end process;

   in_hud <= '1' when hx(11 downto 9) = 0 and (wide = '1' or hx(8) = '0') and
                      hy(11 downto 9) = 0 and (tall = '1' or hy(8) = '0') and
                      row(4 downto 3) /= "11" else '0';

   -- At each i_ce_pix the shell's video paths take the pixel the core sends
   -- then; the state set at that edge describes the pixel they take at the
   -- next one.
   process (i_clk)
      variable start : boolean;
   begin
      if rising_edge(i_clk) then
         start := false;
         if i_ce_pix = '1' then
            hb_d  <= i_hblank;
            vb_d  <= i_vblank;
            vb_dd <= vb_d;

            if i_hblank = '0' then
               hx     <= hx + 1;
               left_x <= left_x - 1;
               if hx(2 downto 0) = "111" and (hx(3) = '1' or wide = '0') then
                  c_row  <= f_row;
                  c_attr <= f_attr;
                  inside <= in_hud;
                  start  := true;
               end if;
            elsif hb_d = '0' then
               -- a line has ended: where the next one starts, one cell ahead
               if left_x < 0 then
                  hx <= shift_right(left_x, 1) + 16;
               else
                  hx <= shift_right(left_x, 1) - 128 + 8;
               end if;
               wide   <= left_x(11);
               left_x <= to_signed(511, 12);
               inside <= '0';
               start  := true;
            end if;

            if vb_d = '1' and vb_dd = '0' then
               -- a picture has ended: where the next one starts
               if left_y < 0 then
                  hy <= shift_right(left_y, 1) + 32;
               else
                  hy <= shift_right(left_y, 1) - 64;
               end if;
               tall   <= left_y(11);
               left_y <= to_signed(319, 12);
            elsif i_hblank = '1' and hb_d = '0' and vb_d = '0' then
               hy     <= hy + 1;
               left_y <= left_y - 1;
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
               raddr <= "01" & row & col;
            when 2 =>
               raddr <= "10" & row & col;
            when 3 =>
               raddr <= "00" & unsigned(rdata(6 downto 0)) & tline;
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
