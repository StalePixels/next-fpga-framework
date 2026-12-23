-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- A queue of 1024 words between two clocks. Up to 18 bits fit one block RAM.
--
-- Write side: i_push takes i_word whether there is room or not, so the writer
-- looks at o_level first. Read side: o_word is the next word while o_valid is high, and
-- i_pop takes it. Each side has its own count of the words: the write side
-- never counts too few, the read side never too many.
--
-- The pointers cross in Gray code through two registers each.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity shell_fifo is
   generic (
      WIDTH  : positive;
      COUNTS : boolean                       -- o_half is in use; if not, it is 0
   );
   port (
      i_wclk  : in  std_logic;
      i_push  : in  std_logic;
      i_word  : in  std_logic_vector(WIDTH - 1 downto 0);
      o_level : out unsigned(10 downto 0);   -- on i_wclk

      i_rclk  : in  std_logic;
      i_pop   : in  std_logic;
      o_word  : out std_logic_vector(WIDTH - 1 downto 0);
      o_valid : out std_logic;
      o_half  : out std_logic                -- on i_rclk: 512 words or more
   );
end entity;

architecture rtl of shell_fifo is

   subtype ptr_t is unsigned(10 downto 0);
   type mem_t is array (0 to 1023) of std_logic_vector(WIDTH - 1 downto 0);
   signal mem      : mem_t := (others => (others => '0'));

   function gray(p : ptr_t) return std_logic_vector is
   begin
      return std_logic_vector(p xor ('0' & p(10 downto 1)));
   end function;

   function plain(g : std_logic_vector(10 downto 0)) return ptr_t is
      variable p : ptr_t;
   begin
      p(10) := g(10);
      for i in 9 downto 0 loop
         p(i) := p(i + 1) xor g(i);
      end loop;
      return p;
   end function;

   signal wp       : ptr_t := (others => '0');
   signal wp_g     : std_logic_vector(10 downto 0) := (others => '0');
   signal rp       : ptr_t := (others => '0');   -- words read from the memory
   signal rp_n     : ptr_t;
   signal rp_g     : std_logic_vector(10 downto 0) := (others => '0');
   signal wp_g_r   : std_logic_vector(10 downto 0);
   signal rp_g_w   : std_logic_vector(10 downto 0);
   signal wp_r     : ptr_t := (others => '0');
   signal rp_w     : ptr_t := (others => '0');
   signal level_w  : ptr_t;
   signal valid    : std_logic := '0';
   signal fetch    : std_logic;
   signal q        : std_logic_vector(WIDTH - 1 downto 0) := (others => '0');

begin

   gen_sync : for i in 0 to 10 generate
      to_read : entity work.shell_sync
      port map (i_clk => i_rclk, i_level => wp_g(i), o_level => wp_g_r(i));
      to_write : entity work.shell_sync
      port map (i_clk => i_wclk, i_level => rp_g(i), o_level => rp_g_w(i));
   end generate;

   process (i_wclk)
   begin
      if rising_edge(i_wclk) then
         if i_push = '1' then
            mem(to_integer(wp(9 downto 0))) <= i_word;
            wp   <= wp + 1;
            wp_g <= gray(wp + 1);
         end if;
         rp_w <= plain(rp_g_w);
      end if;
   end process;

   level_w <= wp - rp_w;
   o_level <= level_w;

   -- one word waits at the memory's output
   fetch <= '1' when wp_r /= rp and (valid = '0' or i_pop = '1') else '0';
   rp_n  <= rp + 1;

   process (i_rclk)
   begin
      if rising_edge(i_rclk) then
         wp_r    <= plain(wp_g_r);
         if fetch = '1' then
            q     <= mem(to_integer(rp(9 downto 0)));
            rp    <= rp_n;
            rp_g  <= gray(rp_n);
            valid <= '1';
         elsif i_pop = '1' then
            valid <= '0';
         end if;
      end if;
   end process;

   o_word  <= q;
   o_valid <= valid;

   gen_half : if COUNTS generate
      process (i_rclk)
         variable level : ptr_t;
      begin
         if rising_edge(i_rclk) then
            level  := wp_r - rp;
            o_half <= level(10) or level(9);
         end if;
      end process;
   end generate;

   gen_no_half : if not COUNTS generate
      o_half <= '0';
   end generate;

end architecture;
