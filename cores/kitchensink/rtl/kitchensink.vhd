-- StalePixels FPGA Framework: Kitchen Sink
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Test picture at 15 kHz arcade timing.
--
-- clk(0) runs at 24 MHz (see core.ini). ce_pix pulses every fourth clock,
-- so pixels run at 6 MHz.
--
--   line:  384 pixels, 320 visible, HSync on pixels 328 to 359
--          15.625 kHz
--   frame: 262 lines, 240 visible, VSync on lines 243 and 244
--          59.64 Hz
--
-- Picture, 320 x 240:
--   rows   0-127  eight colour bars, 40 pixels each: white, yellow, cyan,
--                 green, magenta, red, blue, black
--   rows 128-143  a white block 8 pixels wide on black. After reset it
--                 starts at the left edge and moves one pixel per frame
--                 until it reaches the right edge, where it stops.
--   rows 144-239  four ramps, 24 rows each: red, green, blue, grey. Each has
--                 eight steps of 40 pixels, step n with n in the top three
--                 bits of the channel.
--   edges         a white line on the outermost pixels, with a black line
--                 just inside it
--
-- Every colour in the picture is RGB333. Each 8-bit channel is its three
-- bits repeated: c2 c1 c0 c2 c1 c0 c2 c1.
--
-- Sound: a sine tone on each channel, 440 Hz on the left and 880 Hz on the
-- right, at half full scale, signed. A new sample every
-- CORE_CLOCK_HZ(0) / AUDIO_SAMPLE_RATE clocks (core.ini [audio]).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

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
      AUDIO_S : out std_logic
   );
end entity;

architecture rtl of core_top is

   constant H_VISIBLE  : natural := 320;
   constant H_SYNC_ON  : natural := 328;
   constant H_SYNC_OFF : natural := 360;
   constant H_TOTAL    : natural := 384;
   constant V_VISIBLE  : natural := 240;
   constant V_SYNC_ON  : natural := 243;
   constant V_SYNC_OFF : natural := 245;
   constant V_TOTAL    : natural := 262;

   constant BLOCK_W    : natural := 8;
   constant BLOCK_LAST : natural := H_VISIBLE - BLOCK_W;

   signal clk_sys   : std_logic;
   signal ce_div    : unsigned(1 downto 0) := (others => '0');
   signal ce        : std_logic := '0';

   signal hcount    : natural range 0 to H_TOTAL - 1 := 0;
   signal vcount    : natural range 0 to V_TOTAL - 1 := 0;
   signal block_x   : natural range 0 to BLOCK_LAST := 0;

   signal r3, g3, b3 : std_logic_vector(2 downto 0) := (others => '0');

   -- sound: phase accumulators of 20 bits, the top 8 bits index the table
   constant SAMPLE_CLOCKS : positive := CORE_CLOCK_HZ(0) / AUDIO_SAMPLE_RATE;
   constant STEP_L : natural := 440 * 2 ** 20 / AUDIO_SAMPLE_RATE;
   constant STEP_R : natural := 880 * 2 ** 20 / AUDIO_SAMPLE_RATE;

   type sine_t is array (0 to 255) of signed(15 downto 0);

   function sine_table return sine_t is
      variable t : sine_t;
   begin
      for i in 0 to 255 loop
         t(i) := to_signed(integer(round(16383.0 * sin(MATH_2_PI * real(i) / 256.0))), 16);
      end loop;
      return t;
   end function;

   constant SINE : sine_t := sine_table;

   signal sample_count : natural range 0 to SAMPLE_CLOCKS - 1 := 0;
   signal phase_l      : unsigned(19 downto 0) := (others => '0');
   signal phase_r      : unsigned(19 downto 0) := (others => '0');
   signal sound_l      : signed(15 downto 0) := (others => '0');
   signal sound_r      : signed(15 downto 0) := (others => '0');

   -- the table is small: logic, not block RAM
   attribute rom_style : string;
   attribute rom_style of sound_l : signal is "distributed";
   attribute rom_style of sound_r : signal is "distributed";

begin

   clk_sys <= clk(0);

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         ce_div <= ce_div + 1;
         if ce_div = 3 then
            ce <= '1';
         else
            ce <= '0';
         end if;
      end if;
   end process;

   ce_pix <= ce;

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         if reset = '1' then
            hcount  <= 0;
            vcount  <= 0;
            block_x <= 0;
         elsif ce = '1' then
            if hcount = H_TOTAL - 1 then
               hcount <= 0;
               if vcount = V_TOTAL - 1 then
                  vcount <= 0;
                  if block_x /= BLOCK_LAST then
                     block_x <= block_x + 1;
                  end if;
               else
                  vcount <= vcount + 1;
               end if;
            else
               hcount <= hcount + 1;
            end if;
         end if;
      end if;
   end process;

   process (clk_sys)
      variable bar  : natural range 0 to 7;
      variable rgb  : std_logic_vector(8 downto 0);
      variable step : std_logic_vector(2 downto 0);
   begin
      if rising_edge(clk_sys) then
         if ce = '1' then
            bar  := hcount / 40 mod 8;
            step := std_logic_vector(to_unsigned(bar, 3));

            if hcount = 0 or hcount = H_VISIBLE - 1 or vcount = 0 or vcount = V_VISIBLE - 1 then
               rgb := "111111111";
            elsif hcount = 1 or hcount = H_VISIBLE - 2 or vcount = 1 or vcount = V_VISIBLE - 2 then
               rgb := "000000000";
            elsif vcount < 128 then
               case bar is
                  when 0      => rgb := "111111111";   -- white
                  when 1      => rgb := "111111000";   -- yellow
                  when 2      => rgb := "000111111";   -- cyan
                  when 3      => rgb := "000111000";   -- green
                  when 4      => rgb := "111000111";   -- magenta
                  when 5      => rgb := "111000000";   -- red
                  when 6      => rgb := "000000111";   -- blue
                  when others => rgb := "000000000";   -- black
               end case;
            elsif vcount < 144 then
               if hcount >= block_x and hcount < block_x + BLOCK_W then
                  rgb := "111111111";
               else
                  rgb := "000000000";
               end if;
            elsif vcount < 168 then
               rgb := step & "000" & "000";
            elsif vcount < 192 then
               rgb := "000" & step & "000";
            elsif vcount < 216 then
               rgb := "000" & "000" & step;
            else
               rgb := step & step & step;
            end if;

            r3 <= rgb(8 downto 6);
            g3 <= rgb(5 downto 3);
            b3 <= rgb(2 downto 0);

            if hcount >= H_VISIBLE then HBlank <= '1'; else HBlank <= '0'; end if;
            if vcount >= V_VISIBLE then VBlank <= '1'; else VBlank <= '0'; end if;
            if hcount >= H_SYNC_ON and hcount < H_SYNC_OFF then HSync <= '1'; else HSync <= '0'; end if;
            if vcount >= V_SYNC_ON and vcount < V_SYNC_OFF then VSync <= '1'; else VSync <= '0'; end if;
         end if;
      end if;
   end process;

   -- sound: at each sample, step both phases and look both up

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         if sample_count = SAMPLE_CLOCKS - 1 then
            sample_count <= 0;
            phase_l      <= phase_l + STEP_L;
            phase_r      <= phase_r + STEP_R;
            sound_l      <= SINE(to_integer(phase_l(19 downto 12)));
            sound_r      <= SINE(to_integer(phase_r(19 downto 12)));
         else
            sample_count <= sample_count + 1;
         end if;
      end if;
   end process;

   AUDIO_L <= std_logic_vector(sound_l);
   AUDIO_R <= std_logic_vector(sound_r);
   AUDIO_S <= '1';

   R <= r3 & r3 & r3(2 downto 1);
   G <= g3 & g3 & g3(2 downto 1);
   B <= b3 & b3 & b3(2 downto 1);

end architecture;
