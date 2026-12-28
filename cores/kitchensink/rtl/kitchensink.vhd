-- StalePixels FPGA Framework: Kitchen Sink
-- SPDX-License-Identifier: MPL-2.0
--
-- Test picture at 15 kHz arcade timing, a tone, and every input on screen.
--
-- Each of these files is an example of one part of the shell, and works
-- without the others. Its header says how to use it in another core and how
-- to remove it from this one:
--
--   sram_test.vhd      the SRAM port
--   mouse_pointer.vhd  the mouse port
--   typed_text.vhd     the keyboard's event view, with the printed symbols
--
-- core_top, the entity that the shell takes, is in core_top.vhd. The build with
-- two-rates.ini has two_rates.vhd in its place, which changes long_frame, and
-- the one with save.ini has saving.vhd, which gives saved.
--
-- clk(0) runs at 24 MHz (see core.ini). ce_pix pulses every fourth clock,
-- so pixels run at 6 MHz.
--
--   line:  384 pixels, 320 visible, HSync on pixels 328 to 359
--          15.625 kHz
--   frame: 262 lines, 240 visible, VSync on lines 243 and 244
--          59.64 Hz
--          with long_frame 312 lines, 50.08 Hz
--
-- Picture, 320 x 240:
--   rows   0-63   eight colour bars, 40 pixels each: white, yellow, cyan,
--                 green, magenta, red, blue, black
--   rows  64-71   a white block 8 pixels wide on black. After reset it
--                 starts at the left edge and moves one pixel per frame
--                 until it reaches the right edge, where it stops. Reset
--                 restarts only the block: the picture's timing runs on, so
--                 the HUD shows while the shell holds the core in reset.
--   rows  72-175  the input panel, 13 lines of 40 characters (below)
--   rows 176-239  four ramps, 16 rows each: red, green, blue, grey. Each has
--                 eight steps of 40 pixels, step n with n in the top three
--                 bits of the channel.
--   edges         a white line on the outermost pixels, with a black line
--                 just inside it
--   on top        the mouse pointer, when there is a mouse
--
-- Input panel, one character in from the left edge; anything pressed shows
-- black on green:
--   line 0, 1   joystick_0 and joystick_1, one letter per bit from bit 0:
--               R L D U B C A S Y Z X M (S = Start, M = Mode)
--   lines 2-9   right: the last eight ps2_key events, newest at the top:
--               E0 when extended, the code in hex, DN or UP
--   line 2      left: the SRAM test. SRAM TESTING, then SRAM NONE, or the
--               size and PASS, or the size and ERRORS with the number of
--               wrong words in hex (FFFF for that many or more)
--   line 3      left: MOUSE NONE, or MOUSE and its buttons, L M R
--   line 4      left: KEY and the name of the last key pressed, when it has
--               no character
--   line 5      left: the text typed, with a cursor
--   line 6      left: with saved_on, SAVED and the count in saved, in hex
--   line 10     how many NMI presses have arrived (nmi_press), in hex;
--               green while nmi_press is high. Then the shell's settings:
--               SD card found (SD), FAT32 found (FAT), and the Next's
--               scandoubler (DBL), 50_60hz (60HZ) and hdmisound (SND),
--               each 0 or 1
--   line 11     the download port: the last ioctl_index (I), the bytes
--               received since reset (N) and their sum (S), then the sum
--               of the whole 2 KB load RAM (R) and its first six bytes, all
--               in hex. R and the bytes are read back from the RAM after
--               each download.
--   line 12     the DIP switch bytes, 0 to 7, in hex
--
-- Download port: with ioctl_index 254 (DIP switches), a byte with
-- ioctl_addr below 8 goes into the DIP switch bytes. With any other index,
-- a byte with ioctl_addr below 2048 goes into the 2 KB load RAM, and counts
-- in line 11. ioctl_wait stays low.
--
-- Every colour in the picture is RGB333. Each 8-bit channel is its three
-- bits repeated: c2 c1 c0 c2 c1 c0 c2 c1.
--
-- Sound: a sine tone on each channel, 440 Hz on the left and 880 Hz on the
-- right, at half full scale, signed. Once DIP switch bytes have arrived,
-- bit 7 of byte 0 at 0 (the test games' Demo sound Off) silences both. A new sample every
-- CORE_CLOCK_HZ(0) / AUDIO_SAMPLE_RATE clocks (core.ini [audio]).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.core_build_pkg.all;
use work.font8x8_pkg.all;

entity kitchensink is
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
      long_frame : in  std_logic;   -- changes in VBlank
      saved_on   : in  std_logic;   -- the panel shows saved
      saved      : in  std_logic_vector(15 downto 0);

      AUDIO_L : out std_logic_vector(15 downto 0);
      AUDIO_R : out std_logic_vector(15 downto 0);
      AUDIO_S : out std_logic;

      joystick_0 : in  std_logic_vector(31 downto 0);
      joystick_1 : in  std_logic_vector(31 downto 0);
      ps2_key    : in  std_logic_vector(10 downto 0);
      nmi_press  : in  std_logic;
      settings   : in  std_logic_vector(4 downto 0);   -- scandoubler, 50_60hz, hdmisound, SD, FAT32

      ioctl_download : in  std_logic;
      ioctl_index    : in  std_logic_vector(7 downto 0);
      ioctl_addr     : in  std_logic_vector(26 downto 0);
      ioctl_dout     : in  std_logic_vector(7 downto 0);
      ioctl_wr       : in  std_logic;
      ioctl_wait     : out std_logic;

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

architecture rtl of kitchensink is

   constant H_VISIBLE  : natural := 320;
   constant H_SYNC_ON  : natural := 328;
   constant H_SYNC_OFF : natural := 360;
   constant H_TOTAL    : natural := 384;
   constant V_VISIBLE  : natural := 240;
   constant V_SYNC_ON  : natural := 243;
   constant V_SYNC_OFF : natural := 245;
   constant V_TOTAL    : natural := 262;
   constant V_LONG     : natural := 312;

   constant BLOCK_W    : natural := 8;
   constant BLOCK_LAST : natural := H_VISIBLE - BLOCK_W;

   signal clk_sys   : std_logic;
   signal ce_div    : unsigned(1 downto 0) := (others => '0');
   signal ce        : std_logic := '0';

   signal hcount    : natural range 0 to H_TOTAL - 1 := 0;
   signal vcount    : natural range 0 to V_LONG - 1 := 0;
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

   -- input panel
   constant PANEL_TOP  : natural := 72;
   constant PANEL_ROWS : natural := 13;

   constant JOY_NAME   : string(1 to 4) := "JOY0";
   constant JOY_LABEL  : string(1 to 12) := "RLDUBCASYZXM";
   constant NMI_TEXT   : string(1 to 12) := "NMI PRESSES ";
   constant SET_TEXT   : string(1 to 24) := "SD0 FAT0 DBL0 60HZ0 SND0";
   constant LOAD_TEXT  : string(1 to 25) := "LD I00 N0000 S0000 R0000 ";
   constant DIP_TEXT   : string(1 to 4) := "DIP ";
   constant KEY_TEXT   : string(1 to 4) := "KEY ";
   constant SAVED_TEXT : string(1 to 6) := "SAVED ";

   constant LEFT_COLUMNS : natural := 28;   -- the panel left of the events
   subtype left_t is string(1 to LEFT_COLUMNS);
   constant SRAM_TESTING : left_t := "SRAM TESTING                ";
   constant SRAM_NONE    : left_t := "SRAM NONE                   ";
   constant SRAM_PASS    : left_t := "SRAM 0 MB PASS              ";
   constant SRAM_ERRORS  : left_t := "SRAM 0 MB ERRORS 0000       ";
   constant MOUSE_NONE   : left_t := "MOUSE NONE                  ";
   constant MOUSE_THERE  : left_t := "MOUSE L M R                 ";

   -- the example parts' results. The initial values are what shows when a
   -- part's instance is not there.
   signal sram_busy    : std_logic := '0';
   signal sram_mb      : natural range 0 to 4 := 0;
   signal sram_wrong   : std_logic_vector(15 downto 0) := (others => '0');
   signal mouse_ready  : std_logic := '0';
   signal mouse_x      : natural range 0 to H_VISIBLE - 1 := 0;
   signal mouse_y      : natural range 0 to V_VISIBLE - 1 := 0;
   signal mouse_button : std_logic_vector(2 downto 0) := (others => '0');   -- middle, right, left
   signal text_column  : natural range 0 to LEFT_COLUMNS - 1;
   signal text_char    : natural range FONT_FIRST to FONT_LAST := 32;
   signal name_pos     : natural range 0 to 8;
   signal name_char    : natural range FONT_FIRST to FONT_LAST := 32;

   -- the mouse pointer: X black, O white
   type pointer_t is array (0 to 7) of string(1 to 8);
   constant POINTER : pointer_t := (
      "XXXXXXX ",
      "XOOOOX  ",
      "XOOOX   ",
      "XOOOOX  ",
      "XOXOOOX ",
      "XX XOOOX",
      "X   XOX ",
      "     X  "
   );

   type events_t is array (0 to 7) of std_logic_vector(9 downto 0);   -- down, key

   signal toggle_d   : std_logic := '0';
   signal events     : events_t := (others => (others => '0'));
   signal event_count : natural range 0 to 8 := 0;   -- how many events have arrived, up to 8
   signal nmi_d      : std_logic := '0';
   signal nmi_count  : unsigned(7 downto 0) := (others => '0');

   -- download port target
   type load_ram_t is array (0 to 2047) of std_logic_vector(7 downto 0);
   type bytes_t is array (0 to 5) of std_logic_vector(7 downto 0);
   signal load_ram   : load_ram_t := (others => (others => '0'));
   signal reset_d    : std_logic := '0';
   signal dl_d       : std_logic := '0';
   signal ld_index   : std_logic_vector(7 downto 0) := (others => '0');
   signal rx_count   : unsigned(15 downto 0) := (others => '0');
   signal rx_sum     : unsigned(15 downto 0) := (others => '0');
   signal scan       : std_logic := '0';
   signal scan_addr  : natural range 0 to 2047 := 0;
   signal scan_valid : std_logic := '0';
   signal scan_last  : natural range 0 to 2047 := 0;
   signal scan_data  : std_logic_vector(7 downto 0) := (others => '0');
   signal scan_acc   : unsigned(15 downto 0) := (others => '0');
   signal ram_sum    : unsigned(15 downto 0) := (others => '0');
   signal ram_first  : bytes_t := (others => (others => '0'));
   type dips_t is array (0 to 7) of std_logic_vector(7 downto 0);
   signal dips       : dips_t := (others => (others => '0'));
   signal dips_in    : std_logic := '0';   -- DIP switch bytes have arrived
   signal mute       : std_logic;

   signal char_index : natural range 0 to FONT_LAST - FONT_FIRST := 0;
   signal char_hl    : std_logic := '0';
   signal font_row   : std_logic_vector(7 downto 0) := (others => '0');
   attribute rom_style of font_row : signal is "distributed";
   signal font_hl    : std_logic := '0';

   function hex(v : std_logic_vector(3 downto 0)) return natural is
      variable n : natural range 0 to 15;
   begin
      n := to_integer(unsigned(v));
      if n < 10 then
         return 48 + n;
      else
         return 55 + n;
      end if;
   end function;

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
            block_x <= 0;
         end if;
         if ce = '1' then
            if hcount = H_TOTAL - 1 then
               hcount <= 0;
               if (long_frame = '0' and vcount = V_TOTAL - 1) or (long_frame = '1' and vcount = V_LONG - 1) then
                  vcount <= 0;
                  if block_x /= BLOCK_LAST and reset = '0' then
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

   -- the example parts

   sram : entity work.sram_test
   port map (
      i_clk        => clk_sys,
      i_reset      => reset,
      i_sram_ready => sram_ready,
      o_sram_req   => sram_req,
      o_sram_we    => sram_we,
      o_sram_addr  => sram_addr,
      o_sram_be    => sram_be,
      o_sram_din   => sram_din,
      i_sram_done  => sram_done,
      i_sram_dout  => sram_dout,
      o_busy       => sram_busy,
      o_megabytes  => sram_mb,
      o_errors     => sram_wrong
   );

   mouse : entity work.mouse_pointer
   generic map (
      CLOCK_HZ => CORE_CLOCK_HZ(0),
      WIDTH    => H_VISIBLE,
      HEIGHT   => V_VISIBLE
   )
   port map (
      i_clk         => clk_sys,
      i_ps2_clk     => ps2_b_clk_i,
      i_ps2_dat     => ps2_b_dat_i,
      o_ps2_clk_low => ps2_b_clk_low,
      o_ps2_dat_low => ps2_b_dat_low,
      o_ready       => mouse_ready,
      o_x           => mouse_x,
      o_y           => mouse_y,
      o_buttons     => mouse_button
   );

   typed : entity work.typed_text
   generic map (
      COLUMNS => LEFT_COLUMNS
   )
   port map (
      i_clk       => clk_sys,
      i_ps2_key   => ps2_key,
      i_column    => text_column,
      o_char      => text_char,
      i_name_pos  => name_pos,
      o_name_char => name_char
   );

   -- the panel starts one character in from the left edge, and the key's name
   -- after KEY_TEXT
   text_column <= (hcount / 8 + 63) mod 64 when hcount >= 8 and hcount < (LEFT_COLUMNS + 1) * 8 else 0;
   name_pos    <= text_column - 4 when text_column >= 4 and text_column <= 12 else 0;

   -- inputs: keep the last eight key events, count NMI presses

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         toggle_d <= ps2_key(10);
         if ps2_key(10) /= toggle_d then
            for i in 7 downto 1 loop
               events(i) <= events(i - 1);
            end loop;
            events(0) <= ps2_key(9 downto 0);
            if event_count /= 8 then
               event_count <= event_count + 1;
            end if;
         end if;

         nmi_d <= nmi_press;
         if nmi_press = '1' and nmi_d = '0' then
            nmi_count <= nmi_count + 1;
         end if;
      end if;
   end process;

   -- panel text for the pixel the next ce_pix sends: the character and
   -- whether it shows pressed (ce_div 1), then its font row (ce_div 2)

   process (clk_sys)
      variable tr, tc : natural range 0 to 63;
      variable code   : natural range FONT_FIRST to FONT_LAST;
      variable hl     : std_logic;
      variable joy    : std_logic_vector(31 downto 0);
      variable e      : std_logic_vector(9 downto 0);
      variable left   : left_t;
      variable pos    : natural range 0 to 39;
   begin
      if rising_edge(clk_sys) then
         if ce_div = 1 then
            tr   := vcount / 8 mod 64;
            tc   := (hcount / 8 + 63) mod 64;   -- one character in from the left edge
            code := 32;
            hl   := '0';
            if vcount < PANEL_TOP or vcount >= PANEL_TOP + PANEL_ROWS * 8 or hcount >= H_VISIBLE then
               null;
            elsif tr - PANEL_TOP / 8 <= 1 then
               tr := tr - PANEL_TOP / 8;
               if tr = 0 then
                  joy := joystick_0;
               else
                  joy := joystick_1;
               end if;
               if tc < 4 then
                  code := character'pos(JOY_NAME(tc + 1));
                  if tc = 3 and tr = 1 then
                     code := 49;
                  end if;
               elsif tc >= 5 and tc < 28 and (tc - 5) mod 2 = 0 then
                  code := character'pos(JOY_LABEL((tc - 5) / 2 + 1));
                  hl   := joy((tc - 5) / 2);
               elsif tc >= 29 and tc < 37 then
                  pos  := 36 - tc;   -- hex digit, most significant first
                  code := hex(std_logic_vector(shift_right(unsigned(joy), pos * 4)(3 downto 0)));
               end if;
            elsif tr - PANEL_TOP / 8 <= 9 then
               tr := tr - PANEL_TOP / 8;
               if tc < LEFT_COLUMNS then
                  case tr is
                     when 2 =>
                        if sram_busy = '1' then
                           left := SRAM_TESTING;
                        elsif sram_mb = 0 then
                           left := SRAM_NONE;
                        elsif unsigned(sram_wrong) = 0 then
                           left := SRAM_PASS;
                        else
                           left := SRAM_ERRORS;
                        end if;
                        code := character'pos(left(tc + 1));
                        if sram_busy = '0' and sram_mb /= 0 then
                           if tc = 5 then
                              code := 48 + sram_mb;
                           elsif tc >= 17 and tc < 21 and unsigned(sram_wrong) /= 0 then
                              code := hex(std_logic_vector(shift_right(unsigned(sram_wrong), (20 - tc) * 4)(3 downto 0)));
                           end if;
                        end if;
                     when 3 =>
                        if mouse_ready = '1' then
                           left := MOUSE_THERE;
                        else
                           left := MOUSE_NONE;
                        end if;
                        code := character'pos(left(tc + 1));
                        case tc is
                           when 6  => hl := mouse_button(0);
                           when 8  => hl := mouse_button(2);
                           when 10 => hl := mouse_button(1);
                           when others => null;
                        end case;
                     when 4 =>
                        if tc < 4 then
                           code := character'pos(KEY_TEXT(tc + 1));
                        elsif tc < 13 then
                           code := name_char;
                        end if;
                     when 5 =>
                        code := text_char;
                     when 6 =>
                        if saved_on = '1' and tc < 6 then
                           code := character'pos(SAVED_TEXT(tc + 1));
                        elsif saved_on = '1' and tc < 10 then
                           code := hex(std_logic_vector(shift_right(unsigned(saved), (9 - tc) * 4)(3 downto 0)));
                        end if;
                     when others => null;
                  end case;
               elsif tc >= 29 and tc < 37 then
                  e := events(tr - 2);
                  if tr - 2 < event_count then
                     case tc - 29 is
                        when 0 => if e(8) = '1' then code := 69; end if;   -- E
                        when 1 => if e(8) = '1' then code := 48; end if;   -- 0
                        when 3 => code := hex(e(7 downto 4));
                        when 4 => code := hex(e(3 downto 0));
                        when 6 => if e(9) = '1' then code := 68; else code := 85; end if;   -- D, U
                        when 7 => if e(9) = '1' then code := 78; else code := 80; end if;   -- N, P
                        when others => null;
                     end case;
                  end if;
               end if;
            elsif tr - PANEL_TOP / 8 = 10 then
               if tc < 12 then
                  code := character'pos(NMI_TEXT(tc + 1));
               elsif tc = 12 then
                  code := hex(std_logic_vector(nmi_count(7 downto 4)));
               elsif tc = 13 then
                  code := hex(std_logic_vector(nmi_count(3 downto 0)));
               end if;
               if tc < 14 then
                  hl := nmi_press;
               end if;
               if tc >= 15 and tc < 39 then
                  code := character'pos(SET_TEXT(tc - 14));
                  case tc - 15 is
                     when 2  => code := 48 + to_integer(unsigned'("" & settings(3)));
                     when 7  => code := 48 + to_integer(unsigned'("" & settings(4)));
                     when 12 => code := 48 + to_integer(unsigned'("" & settings(0)));
                     when 18 => code := 48 + to_integer(unsigned'("" & settings(1)));
                     when 23 => code := 48 + to_integer(unsigned'("" & settings(2)));
                     when others => null;
                  end case;
               end if;
            elsif tr - PANEL_TOP / 8 = 11 then
               if tc < 25 then
                  code := character'pos(LOAD_TEXT(tc + 1));
                  case tc is
                     when 4  => code := hex(ld_index(7 downto 4));
                     when 5  => code := hex(ld_index(3 downto 0));
                     when 8 to 11 =>
                        code := hex(std_logic_vector(shift_right(rx_count, (11 - tc) * 4)(3 downto 0)));
                     when 14 to 17 =>
                        code := hex(std_logic_vector(shift_right(rx_sum, (17 - tc) * 4)(3 downto 0)));
                     when 20 to 23 =>
                        code := hex(std_logic_vector(shift_right(ram_sum, (23 - tc) * 4)(3 downto 0)));
                     when others => null;
                  end case;
               elsif tc < 37 then
                  pos := tc - 25;   -- byte pos / 2, high digit first
                  if pos mod 2 = 0 then
                     code := hex(ram_first(pos / 2)(7 downto 4));
                  else
                     code := hex(ram_first(pos / 2)(3 downto 0));
                  end if;
               end if;
            elsif tr - PANEL_TOP / 8 = 12 then
               if tc < 4 then
                  code := character'pos(DIP_TEXT(tc + 1));
               elsif tc < 20 then
                  pos := tc - 4;
                  if pos mod 2 = 0 then
                     code := hex(dips(pos / 2)(7 downto 4));
                  else
                     code := hex(dips(pos / 2)(3 downto 0));
                  end if;
               end if;
            end if;
            char_index <= code - FONT_FIRST;
            char_hl   <= hl;
         elsif ce_div = 2 then
            font_row <= FONT(char_index * 8 + vcount mod 8);   -- PANEL_TOP is a multiple of 8
            font_hl  <= char_hl;
         end if;
      end if;
   end process;

   -- download port: bytes into the load RAM, counted and summed; after
   -- each download, the whole RAM read back and summed

   ioctl_wait <= '0';

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         if ioctl_wr = '1' and ioctl_index /= x"FE" and unsigned(ioctl_addr(26 downto 11)) = 0 then
            load_ram(to_integer(unsigned(ioctl_addr(10 downto 0)))) <= ioctl_dout;
         end if;
         scan_data <= load_ram(scan_addr);
      end if;
   end process;

   process (clk_sys)
   begin
      if rising_edge(clk_sys) then
         reset_d <= reset;
         dl_d    <= ioctl_download;
         if reset = '1' and reset_d = '0' then
            rx_count <= (others => '0');
            rx_sum   <= (others => '0');
         elsif ioctl_wr = '1' and ioctl_index /= x"FE" then
            rx_count <= rx_count + 1;
            rx_sum   <= rx_sum + unsigned(ioctl_dout);
         end if;
         if ioctl_wr = '1' and ioctl_index = x"FE" then
            dips_in <= '1';
            for i in 0 to 7 loop
               if unsigned(ioctl_addr) = i then
                  dips(i) <= ioctl_dout;
               end if;
            end loop;
         end if;
         if ioctl_download = '1' and dl_d = '0' and ioctl_index /= x"FE" then
            ld_index <= ioctl_index;
         end if;

         -- read back: scan_data belongs to the address one clock earlier
         scan_valid <= scan;
         scan_last  <= scan_addr;
         if scan_valid = '1' then
            scan_acc <= scan_acc + unsigned(scan_data);
            for i in 0 to 5 loop
               if scan_last = i then
                  ram_first(i) <= scan_data;
               end if;
            end loop;
            if scan_last = 2047 then
               ram_sum <= scan_acc + unsigned(scan_data);
            end if;
         end if;
         if ioctl_download = '0' and dl_d = '1' then
            scan      <= '1';
            scan_addr <= 0;
            scan_acc  <= (others => '0');
         elsif scan = '1' then
            if scan_addr = 2047 then
               scan <= '0';
            else
               scan_addr <= scan_addr + 1;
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
               if hcount >= block_x and hcount < block_x + BLOCK_W then
                  rgb := "111111111";
               else
                  rgb := "000000000";
               end if;
            elsif vcount < PANEL_TOP + PANEL_ROWS * 8 then
               -- text: white on black, or black on green when pressed
               if (font_row(hcount mod 8) xor font_hl) = '1' then
                  if font_hl = '1' then
                     rgb := "000110000";
                  else
                     rgb := "111111111";
                  end if;
               else
                  rgb := "000000000";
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

            -- the pointer's top left pixel is the mouse's position
            if mouse_ready = '1' and hcount >= mouse_x and hcount < mouse_x + 8
               and vcount >= mouse_y and vcount < mouse_y + 8 then
               case POINTER(vcount - mouse_y)(hcount - mouse_x + 1) is
                  when 'X'    => rgb := "000000000";
                  when 'O'    => rgb := "111111111";
                  when others => null;
               end case;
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

   -- DIP switch byte 0 bit 7 (Demo sound in the test games) off mutes the
   -- tone, once DIP switch bytes have arrived
   mute <= dips_in and not dips(0)(7);

   AUDIO_L <= (others => '0') when mute = '1' else std_logic_vector(sound_l);
   AUDIO_R <= (others => '0') when mute = '1' else std_logic_vector(sound_r);
   AUDIO_S <= '1';

   R <= r3 & r3 & r3(2 downto 1);
   G <= g3 & g3 & g3(2 downto 1);
   B <= b3 & b3 & b3(2 downto 1);

end architecture;
