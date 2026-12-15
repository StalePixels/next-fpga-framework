-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- TMDS encoder for one channel, as in the DVI 1.0 specification, section
-- 3.2: 8-bit video data while i_de is high, the control token for i_c1 and
-- i_c0 while it is low. Two clocks from i_data and i_de to o_q, one clock
-- from i_c0 and i_c1: give the control bits one clock later than the data.
-- o_q(0) is sent first.
--
-- The running disparity is always even, so it is kept in units of two.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity shell_tmds_encoder is
   port (
      i_clk  : in  std_logic;
      i_data : in  std_logic_vector(7 downto 0);
      i_c0   : in  std_logic;
      i_c1   : in  std_logic;
      i_de   : in  std_logic;
      o_q    : out std_logic_vector(9 downto 0)
   );
end entity;

architecture rtl of shell_tmds_encoder is

   function ones(v : std_logic_vector) return natural is
      variable n : natural := 0;
   begin
      for i in v'range loop
         if v(i) = '1' then
            n := n + 1;
         end if;
      end loop;
      return n;
   end function;

   function minimise(d : std_logic_vector(7 downto 0)) return std_logic_vector is
      variable m : std_logic_vector(8 downto 0);
      variable n : natural range 0 to 8;
   begin
      n    := ones(d);
      m(0) := d(0);
      if n > 4 or (n = 4 and d(0) = '0') then
         for i in 1 to 7 loop
            m(i) := m(i - 1) xnor d(i);
         end loop;
         m(8) := '0';
      else
         for i in 1 to 7 loop
            m(i) := m(i - 1) xor d(i);
         end loop;
         m(8) := '1';
      end if;
      return m;
   end function;

   -- stage 1: transition-minimised word
   signal q_m   : std_logic_vector(8 downto 0) := (others => '0');
   signal de_1  : std_logic := '0';

   -- stage 2: DC balance, disparity / 2
   signal disp  : integer range -8 to 8 := 0;
   signal q_out : std_logic_vector(9 downto 0) := (others => '0');

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         q_m  <= minimise(i_data);
         de_1 <= i_de;
      end if;
   end process;

   process (i_clk)
      variable n1 : integer range 0 to 8;
      variable n0 : integer range 0 to 8;
      variable d  : integer range -4 to 4;   -- (n1 - n0) / 2
      variable c  : std_logic_vector(1 downto 0);
   begin
      if rising_edge(i_clk) then
         n1 := ones(q_m(7 downto 0));
         n0 := 8 - n1;
         d  := n1 - 4;
         c  := i_c1 & i_c0;
         if de_1 = '0' then
            disp <= 0;
            case c is
               when "00"   => q_out <= "1101010100";
               when "01"   => q_out <= "0010101011";
               when "10"   => q_out <= "0101010100";
               when others => q_out <= "1010101011";
            end case;
         elsif disp = 0 or n1 = n0 then
            q_out(9) <= not q_m(8);
            q_out(8) <= q_m(8);
            if q_m(8) = '1' then
               q_out(7 downto 0) <= q_m(7 downto 0);
               disp <= disp + d;
            else
               q_out(7 downto 0) <= not q_m(7 downto 0);
               disp <= disp - d;
            end if;
         elsif (disp > 0 and n1 > n0) or (disp < 0 and n0 > n1) then
            q_out(9) <= '1';
            q_out(8) <= q_m(8);
            q_out(7 downto 0) <= not q_m(7 downto 0);
            if q_m(8) = '1' then
               disp <= disp + 1 - d;
            else
               disp <= disp - d;
            end if;
         else
            q_out(9) <= '0';
            q_out(8) <= q_m(8);
            q_out(7 downto 0) <= q_m(7 downto 0);
            if q_m(8) = '1' then
               disp <= disp + d;
            else
               disp <= disp - 1 + d;
            end if;
         end if;
      end if;
   end process;

   o_q <= q_out;

end architecture;
