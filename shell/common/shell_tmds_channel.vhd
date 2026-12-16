-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- One HDMI TMDS channel (HDMI 1.4 section 5.4). CHANNEL is 0, 1 or 2 (blue,
-- green, red). Per pixel, i_mode selects what the channel sends:
--
--   TMDS_CONTROL  control token for i_ctl (bit 0 = C0, bit 1 = C1)
--   TMDS_VIDEO    i_data, transition minimised and DC balanced (DVI 1.0)
--   TMDS_VGUARD   video leading guard band
--   TMDS_ISLAND   TERC4 code for i_aux
--   TMDS_IGUARD   data island guard band: TERC4 code for i_aux on channel 0,
--                 the fixed guard band on channels 1 and 2
--
-- Two clocks from input to o_q. o_q(0) is sent first. The running disparity
-- is always even, so it is kept in units of two, and it restarts at every
-- video period.

library ieee;
use ieee.std_logic_1164.all;

package shell_tmds_pkg is
   subtype tmds_mode_t is std_logic_vector(2 downto 0);
   constant TMDS_CONTROL : tmds_mode_t := "000";
   constant TMDS_VIDEO   : tmds_mode_t := "001";
   constant TMDS_VGUARD  : tmds_mode_t := "010";
   constant TMDS_ISLAND  : tmds_mode_t := "011";
   constant TMDS_IGUARD  : tmds_mode_t := "100";
end package;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_tmds_pkg.all;

entity shell_tmds_channel is
   generic (
      CHANNEL : natural range 0 to 2
   );
   port (
      i_clk  : in  std_logic;
      i_mode : in  tmds_mode_t;
      i_data : in  std_logic_vector(7 downto 0);
      i_ctl  : in  std_logic_vector(1 downto 0);
      i_aux  : in  std_logic_vector(3 downto 0);
      o_q    : out std_logic_vector(9 downto 0)
   );
end entity;

architecture rtl of shell_tmds_channel is

   type symbols_t is array (0 to 15) of std_logic_vector(9 downto 0);

   constant TERC4 : symbols_t := (
      "1010011100", "1001100011", "1011100100", "1011100010",
      "0101110001", "0100011110", "0110001110", "0100111100",
      "1011001100", "0100111001", "0110011100", "1011000110",
      "1010001110", "1001110001", "0101100011", "1011000011"
   );

   function control_token(c : std_logic_vector(1 downto 0)) return std_logic_vector is
   begin
      case c is
         when "00"   => return "1101010100";
         when "01"   => return "0010101011";
         when "10"   => return "0101010100";
         when others => return "1010101011";
      end case;
   end function;

   function video_guard return std_logic_vector is
   begin
      if CHANNEL = 1 then
         return "0100110011";
      else
         return "1011001100";
      end if;
   end function;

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

   -- stage 1: transition-minimised video word, or the whole symbol for the
   -- other modes
   signal q_m     : std_logic_vector(8 downto 0) := (others => '0');
   signal video_1 : std_logic := '0';
   signal sym_1   : std_logic_vector(9 downto 0) := (others => '0');

   -- stage 2: DC balance, disparity / 2
   signal disp    : integer range -8 to 8 := 0;
   signal q_out   : std_logic_vector(9 downto 0) := (others => '0');

begin

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         q_m <= minimise(i_data);
         if i_mode = TMDS_VIDEO then
            video_1 <= '1';
         else
            video_1 <= '0';
         end if;
         case i_mode is
            when TMDS_VGUARD =>
               sym_1 <= video_guard;
            when TMDS_ISLAND =>
               sym_1 <= TERC4(to_integer(unsigned(i_aux)));
            when TMDS_IGUARD =>
               if CHANNEL = 0 then
                  sym_1 <= TERC4(to_integer(unsigned(i_aux)));
               else
                  sym_1 <= "0100110011";
               end if;
            when others =>
               sym_1 <= control_token(i_ctl);
         end case;
      end if;
   end process;

   process (i_clk)
      variable n1 : integer range 0 to 8;
      variable n0 : integer range 0 to 8;
      variable d  : integer range -4 to 4;   -- (n1 - n0) / 2
   begin
      if rising_edge(i_clk) then
         n1 := ones(q_m(7 downto 0));
         n0 := 8 - n1;
         d  := n1 - 4;
         if video_1 = '0' then
            disp  <= 0;
            q_out <= sym_1;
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
