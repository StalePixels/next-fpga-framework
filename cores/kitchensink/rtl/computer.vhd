-- StalePixels FPGA Framework: Kitchen Sink 2
-- SPDX-License-Identifier: MPL-2.0
--
-- The core_top of computer.ini: a second Kitchen Sink, for the parts of the
-- shell that cannot be in the same build as those of kitchensink.vhd.
--
-- Each of these files is an example of one part, and its header says how to
-- use it in another core:
--
--   sd_sector.vhd      the SD card for the core
--   sram_preload.vhd   a file that the Next firmware loads into the SRAM
--   sram_test.vhd      the SRAM port, here on a clock of its own
--   panel_rom.v        a Verilog file, and a memory file for $readmemh
--   computer.ucf, .xdc the core's own timing constraints
--
-- This file shows the matrix view, a picture of 640 pixels a line, unsigned
-- audio, and two clocks.
--
-- clk(0) runs at 50 MHz and ce_pix pulses every fourth clock, so pixels run
-- at 12.5 MHz. clk(1) runs at 100 MHz, for the SRAM. Both come from one PLL,
-- so they are in step, and the build times the paths between them. A signal
-- from one to the other needs a register, and no synchroniser.
--
--   line:  800 pixels, 640 visible, HSync on pixels 664 to 727
--          15.625 kHz
--   frame: 262 lines, 240 visible, VSync on lines 243 and 244
--          59.64 Hz
--
-- Picture, 640 x 240, with the layout of kitchensink.vhd:
--   rows   0-63   eight colour bars, 80 pixels each
--   rows  64-71   a white block that moves one pixel per frame from the left
--                 edge to the right, and starts again after a reset
--   rows  72-175  the panel, 13 lines of 80 characters
--   rows 176-239  four ramps: red, green, blue, grey
--   edges         a white line, with a black line inside it
--
-- The panel's text is fixed and comes from panel_rom. A cell of it has 16
-- bits:
--
--   bits 7 to 0   below 128: a character
--                 128 and up: a hex digit, number (n - 128) of "digits"
--   bits 15 to 8  the number of the cell's lamp in "lamps", 0 for none. A
--                 lit cell is black on green.
--
-- So the panel shows a state with a word that lights up. The numbers are in
-- tests/make_computer.py too, which writes the text.
--
-- Sound: a sine tone on each channel, 440 Hz on the left and 880 Hz on the
-- right, unsigned, for the shell's sample rate converter.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.core_build_pkg.all;
use work.font8x8_pkg.all;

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
      keyb_row   : out std_logic_vector(7 downto 0);   -- matrix view: low = row selected
      keyb_col   : in  std_logic_vector(6 downto 0);   -- low = key down in a selected row
      nmi_press  : in  std_logic;
      settings   : in  std_logic_vector(4 downto 0);   -- scandoubler, 50_60hz, hdmisound, SD, FAT32

      ioctl_download : in  std_logic;
      ioctl_index    : in  std_logic_vector(7 downto 0);
      ioctl_addr     : in  std_logic_vector(26 downto 0);
      ioctl_dout     : in  std_logic_vector(7 downto 0);
      ioctl_wr       : in  std_logic;
      ioctl_wait     : out std_logic;

      -- core.ini [sram], on clk(1)
      sram_ready : in  std_logic;
      sram_req   : out std_logic;
      sram_we    : out std_logic;
      sram_addr  : out std_logic_vector(20 downto 0);
      sram_be    : out std_logic_vector(1 downto 0);
      sram_din   : out std_logic_vector(15 downto 0);
      sram_done  : in  std_logic;
      sram_dout  : in  std_logic_vector(15 downto 0);

      -- core.ini [sd] core
      sd_grant : in  std_logic;
      sd_cs_n  : out std_logic;
      sd_sclk  : out std_logic;
      sd_mosi  : out std_logic;
      sd_miso  : in  std_logic
   );
end entity;

architecture rtl of core_top is

   constant H_VISIBLE  : natural := 640;
   constant H_SYNC_ON  : natural := 664;
   constant H_SYNC_OFF : natural := 728;
   constant H_TOTAL    : natural := 800;
   constant V_VISIBLE  : natural := 240;
   constant V_SYNC_ON  : natural := 243;
   constant V_SYNC_OFF : natural := 245;
   constant V_TOTAL    : natural := 262;

   constant BLOCK_W    : natural := 16;
   constant BLOCK_LAST : natural := H_VISIBLE - BLOCK_W;

   constant PANEL_TOP  : natural := 72;
   constant PANEL_ROWS : natural := 13;

   -- the test file, as in computer.ini and tests/make_computer.py
   constant FILE_PAGE  : natural := 10;
   constant FILE_WORDS : natural := 1024;

   signal clk_sys   : std_logic;
   signal clk_mem   : std_logic;
   signal ce_div    : unsigned(1 downto 0) := (others => '0');
   signal ce        : std_logic := '0';
   signal hcount    : natural range 0 to H_TOTAL - 1 := 0;
   signal vcount    : natural range 0 to V_TOTAL - 1 := 0;
   signal block_x   : natural range 0 to BLOCK_LAST := 0;
   signal rgb_q     : std_logic_vector(8 downto 0) := (others => '0');

   -- inputs
   type events_t is array (0 to 7) of std_logic_vector(9 downto 0);   -- down, key
   signal krow      : natural range 0 to 7 := 0;
   signal matrix    : std_logic_vector(0 to 55) := (others => '0');   -- row * 7 + column
   signal toggle_d  : std_logic := '0';
   signal events    : events_t := (others => (others => '0'));
   signal event_count : natural range 0 to 8 := 0;   -- how many events have come, up to 8
   signal dl_index  : std_logic_vector(7 downto 0) := (others => '0');
   signal dl_addr   : std_logic_vector(26 downto 0) := (others => '0');
   signal dl_data   : std_logic_vector(7 downto 0) := (others => '0');

   -- the SRAM side, on clk_mem
   signal reset_mem    : std_logic := '1';
   signal test_reset   : std_logic;
   signal file_req     : std_logic;
   signal file_addr    : std_logic_vector(20 downto 0);
   signal file_busy    : std_logic;
   signal file_loaded  : std_logic;
   signal file_good    : std_logic;
   signal test_req     : std_logic;
   signal test_we      : std_logic;
   signal test_addr    : std_logic_vector(20 downto 0);
   signal test_busy    : std_logic;
   signal test_mb      : natural range 0 to 4;
   signal test_errors  : std_logic_vector(15 downto 0);

   -- its results, on clk_sys
   signal shown_errors : std_logic_vector(15 downto 0) := (others => '0');
   signal file_lamps   : std_logic_vector(0 to 2) := (others => '0');   -- OK, BAD, NOT LOADED
   signal test_lamps   : std_logic_vector(0 to 6) := (others => '0');   -- TESTING, 1, 2, 4, NONE, PASS, ERRORS

   signal sd_waiting   : std_logic;
   signal sd_no_card   : std_logic;
   signal sd_failed    : std_logic;
   signal sd_done      : std_logic;
   signal sd_version2  : std_logic;
   signal sd_high_cap  : std_logic;
   signal sd_signature : std_logic_vector(15 downto 0);
   signal sd_part_type : std_logic_vector(7 downto 0);
   signal sd_part_lba  : std_logic_vector(31 downto 0);

   -- the panel
   signal rom_addr   : std_logic_vector(10 downto 0);
   signal cell       : std_logic_vector(15 downto 0);
   signal lamps      : std_logic_vector(0 to 255);
   signal digits     : std_logic_vector(0 to 511);   -- digit n is bits 4n to 4n + 3
   signal char_index : natural range 0 to FONT_LAST - FONT_FIRST := 0;
   signal char_lit   : std_logic := '0';
   signal font_row   : std_logic_vector(7 downto 0) := (others => '0');
   signal font_lit   : std_logic := '0';
   attribute rom_style : string;
   attribute rom_style of font_row : signal is "distributed";

   -- sound: phase accumulators of 20 bits, the top 8 bits index the table
   constant SAMPLE_CLOCKS : positive := CORE_CLOCK_HZ(0) / AUDIO_SAMPLE_RATE;
   constant STEP_L : natural := 440 * 2 ** 20 / AUDIO_SAMPLE_RATE;
   constant STEP_R : natural := 880 * 2 ** 20 / AUDIO_SAMPLE_RATE;

   type sine_t is array (0 to 255) of unsigned(15 downto 0);

   function sine_table return sine_t is
      variable t : sine_t;
   begin
      for i in 0 to 255 loop
         t(i) := to_unsigned(32768 + integer(round(16383.0 * sin(MATH_2_PI * real(i) / 256.0))), 16);
      end loop;
      return t;
   end function;

   constant SINE : sine_t := sine_table;

   signal sample_count : natural range 0 to SAMPLE_CLOCKS - 1 := 0;
   signal phase_l      : unsigned(19 downto 0) := (others => '0');
   signal phase_r      : unsigned(19 downto 0) := (others => '0');
   signal sound_l      : unsigned(15 downto 0) := x"8000";
   signal sound_r      : unsigned(15 downto 0) := x"8000";
   attribute rom_style of sound_l : signal is "distributed";
   attribute rom_style of sound_r : signal is "distributed";

   function to_bit(b : boolean) return std_logic is
   begin
      if b then
         return '1';
      end if;
      return '0';
   end function;

begin

   clk_sys <= clk(0);
   clk_mem <= clk(1);

   -- the SRAM: first the file check, once, then the test, which overwrites it

   process (clk_mem)
   begin
      if rising_edge(clk_mem) then
         reset_mem <= reset;
      end if;
   end process;

   preload : entity work.sram_preload
   generic map (
      PAGE  => FILE_PAGE,
      WORDS => FILE_WORDS
   )
   port map (
      i_clk        => clk_mem,
      i_reset      => reset_mem,
      i_sram_ready => sram_ready,
      o_sram_req   => file_req,
      o_sram_addr  => file_addr,
      i_sram_done  => sram_done,
      i_sram_dout  => sram_dout,
      o_busy       => file_busy,
      o_loaded     => file_loaded,
      o_good       => file_good
   );

   test_reset <= reset_mem or file_busy;

   sram : entity work.sram_test
   port map (
      i_clk        => clk_mem,
      i_reset      => test_reset,
      i_sram_ready => sram_ready,
      o_sram_req   => test_req,
      o_sram_we    => test_we,
      o_sram_addr  => test_addr,
      o_sram_be    => sram_be,
      o_sram_din   => sram_din,
      i_sram_done  => sram_done,
      i_sram_dout  => sram_dout,
      o_busy       => test_busy,
      o_megabytes  => test_mb,
      o_errors     => test_errors
   );

   -- file_busy goes to 0 when the last read has its answer, so the port is
   -- free when it changes hands
   sram_req  <= file_req  when file_busy = '1' else test_req;
   sram_addr <= file_addr when file_busy = '1' else test_addr;
   sram_we   <= test_we and not file_busy;

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         shown_errors  <= test_errors;
         file_lamps(0) <= file_loaded and file_good;
         file_lamps(1) <= file_loaded and not file_good;
         file_lamps(2) <= not file_loaded and not file_busy;
         test_lamps(0) <= test_busy;
         test_lamps(1) <= not test_busy and to_bit(test_mb = 1);
         test_lamps(2) <= not test_busy and to_bit(test_mb = 2);
         test_lamps(3) <= not test_busy and to_bit(test_mb = 4);
         test_lamps(4) <= not test_busy and to_bit(test_mb = 0);
         test_lamps(5) <= not test_busy and to_bit(test_mb /= 0 and unsigned(test_errors) = 0);
         test_lamps(6) <= not test_busy and to_bit(unsigned(test_errors) /= 0);
      end if;
   end process;

   sd : entity work.sd_sector
   generic map (
      CLOCK_HZ => CORE_CLOCK_HZ(0)
   )
   port map (
      i_clk       => clk_sys,
      i_reset     => reset,
      i_sd_grant  => sd_grant,
      o_sd_cs_n   => sd_cs_n,
      o_sd_sclk   => sd_sclk,
      o_sd_mosi   => sd_mosi,
      i_sd_miso   => sd_miso,
      o_waiting   => sd_waiting,
      o_no_card   => sd_no_card,
      o_failed    => sd_failed,
      o_done      => sd_done,
      o_version2  => sd_version2,
      o_high_cap  => sd_high_cap,
      o_signature => sd_signature,
      o_part_type => sd_part_type,
      o_part_lba  => sd_part_lba
   );

   -- inputs: scan the matrix view one row a clock, keep the last eight key
   -- events, keep the last download byte. This build has no games, so no byte
   -- comes, and NMI stays with the shell, so nmi_press stays 0.

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         -- keyb_col answers the row keyb_row selects now
         krow <= (krow + 1) mod 8;
         for r in 0 to 7 loop
            if krow = r then
               for c in 0 to 6 loop
                  matrix(r * 7 + c) <= not keyb_col(c);
               end loop;
            end if;
         end loop;

         toggle_d <= ps2_key(10);
         if ps2_key(10) /= toggle_d then
            events  <= ps2_key(9 downto 0) & events(0 to 6);
            if event_count /= 8 then
               event_count <= event_count + 1;
            end if;
         end if;

         if ioctl_wr = '1' then
            dl_index <= ioctl_index;
            dl_addr  <= ioctl_addr;
            dl_data  <= ioctl_dout;
         end if;
      end if;
   end process;

   gen_rows : for r in 0 to 7 generate
      keyb_row(r) <= '0' when krow = r else '1';
   end generate;

   ioctl_wait <= '0';

   -- the panel's lamps and digits, by number

   process (joystick_0, joystick_1, matrix, events, event_count, nmi_press, ioctl_download, file_lamps, test_lamps,
            sd_waiting, sd_no_card, sd_failed, sd_done, sd_version2, sd_high_cap, sd_signature)
   begin
      lamps <= (others => '0');
      for i in 0 to 11 loop
         lamps(1 + i)  <= joystick_0(i);
         lamps(13 + i) <= joystick_1(i);
      end loop;
      lamps(25 to 80) <= matrix;
      for i in 0 to 7 loop
         lamps(81 + i) <= events(i)(8);                                       -- E0
         lamps(89 + i) <= to_bit(i < event_count) and events(i)(9);         -- DN
         lamps(97 + i) <= to_bit(i < event_count) and not events(i)(9);     -- UP
      end loop;
      lamps(105)        <= nmi_press;
      lamps(106 to 112) <= test_lamps;
      lamps(113 to 115) <= file_lamps;
      lamps(116)        <= sd_waiting;
      lamps(117)        <= sd_no_card;
      lamps(118)        <= sd_failed;
      lamps(119)        <= sd_done and not sd_version2;                       -- V1
      lamps(120)        <= sd_done and sd_version2 and not sd_high_cap;       -- V2
      lamps(121)        <= sd_done and sd_version2 and sd_high_cap;           -- HIGH CAPACITY
      lamps(122)        <= sd_done and to_bit(sd_signature = x"55AA");
      lamps(123)        <= ioctl_download;
   end process;

   digits(0 to 31)    <= joystick_0;
   digits(32 to 63)   <= joystick_1;
   gen_event_digits : for i in 0 to 7 generate
      digits(64 + 8 * i to 71 + 8 * i) <= events(i)(7 downto 0);
   end generate;
   digits(128 to 143) <= shown_errors;
   digits(144 to 159) <= sd_signature;
   digits(160 to 167) <= sd_part_type;
   digits(168 to 199) <= sd_part_lba;
   digits(200 to 207) <= (others => '0');
   digits(208 to 215) <= dl_index;
   digits(216 to 243) <= '0' & dl_addr;
   digits(244 to 251) <= dl_data;
   gen_setting_digits : for i in 0 to 4 generate
      digits(252 + 4 * i to 255 + 4 * i) <= "000" & settings(i);
   end generate;
   digits(272 to 511) <= (others => '0');

   -- panel text for the pixel the next ce_pix sends: the cell (ce_div 1), its
   -- character and lamp (ce_div 2), its font row (ce_div 3)

   rom_addr <= std_logic_vector(to_unsigned((vcount - PANEL_TOP) / 8 mod 16, 4)) &
               std_logic_vector(to_unsigned(hcount / 8, 7)) when vcount >= PANEL_TOP else (others => '0');

   text_rom : entity work.panel_rom
   port map (
      clk    => clk_sys,
      addr   => rom_addr,
      cell_q => cell
   );

   process (clk_sys)
      variable digit : std_logic_vector(3 downto 0);
      variable n     : natural range 0 to 127;
   begin
      if rising_edge(clk_sys) then
         if ce_div = 2 then
            n := to_integer(unsigned(cell(6 downto 0)));
            for i in 0 to 3 loop
               digit(3 - i) := digits(4 * n + i);
            end loop;
            if cell(7) = '0' then
               char_index <= n - FONT_FIRST;
            elsif unsigned(digit) < 10 then
               char_index <= 48 - FONT_FIRST + to_integer(unsigned(digit));
            else
               char_index <= 55 - FONT_FIRST + to_integer(unsigned(digit));
            end if;
            char_lit <= lamps(to_integer(unsigned(cell(15 downto 8))));
         end if;
         if ce_div = 3 then
            font_row <= FONT(char_index * 8 + vcount mod 8);   -- PANEL_TOP is a multiple of 8
            font_lit <= char_lit;
         end if;
      end if;
   end process;

   -- the picture

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         ce_div <= ce_div + 1;
         ce     <= to_bit(ce_div = 3);

         if reset = '1' then
            block_x <= 0;
         end if;
         if ce = '1' then
            if hcount /= H_TOTAL - 1 then
               hcount <= hcount + 1;
            else
               hcount <= 0;
               if vcount /= V_TOTAL - 1 then
                  vcount <= vcount + 1;
               else
                  vcount <= 0;
                  if block_x /= BLOCK_LAST and reset = '0' then
                     block_x <= block_x + 1;
                  end if;
               end if;
            end if;
         end if;
      end if;
   end process;

   ce_pix <= ce;

   process (clk_sys)
      variable bar  : natural range 0 to 7;
      variable rgb  : std_logic_vector(8 downto 0);
      variable step : std_logic_vector(2 downto 0);
   begin
      if rising_edge(clk_sys) then
         if ce = '1' then
            bar  := hcount / 16 / 5 mod 8;
            step := std_logic_vector(to_unsigned(bar, 3));

            if hcount = 0 or hcount = H_VISIBLE - 1 or vcount = 0 or vcount = V_VISIBLE - 1 then
               rgb := "111111111";
            elsif hcount = 1 or hcount = H_VISIBLE - 2 or vcount = 1 or vcount = V_VISIBLE - 2 then
               rgb := "000000000";
            elsif vcount < 64 then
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
            elsif vcount < PANEL_TOP then
               rgb := (others => to_bit(hcount >= block_x and hcount < block_x + BLOCK_W));
            elsif vcount < PANEL_TOP + PANEL_ROWS * 8 then
               -- text: white on black, or black on green when lit
               if font_row(hcount mod 8) = font_lit then
                  rgb := "000000000";
               elsif font_lit = '1' then
                  rgb := "000110000";
               else
                  rgb := "111111111";
               end if;
            elsif vcount < 192 then
               rgb := step & "000" & "000";
            elsif vcount < 208 then
               rgb := "000" & step & "000";
            elsif vcount < 224 then
               rgb := "000" & "000" & step;
            else
               rgb := step & step & step;
            end if;
            rgb_q <= rgb;

            HBlank <= to_bit(hcount >= H_VISIBLE);
            VBlank <= to_bit(vcount >= V_VISIBLE);
            HSync  <= to_bit(hcount >= H_SYNC_ON and hcount < H_SYNC_OFF);
            VSync  <= to_bit(vcount >= V_SYNC_ON and vcount < V_SYNC_OFF);
         end if;
      end if;
   end process;

   R <= rgb_q(8 downto 6) & rgb_q(8 downto 6) & rgb_q(8 downto 7);
   G <= rgb_q(5 downto 3) & rgb_q(5 downto 3) & rgb_q(5 downto 4);
   B <= rgb_q(2 downto 0) & rgb_q(2 downto 0) & rgb_q(2 downto 1);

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
   AUDIO_S <= '0';

end architecture;
