-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- VGA scan doubler.
--
-- With i_double high, the output is the scan doubler's. With it low, the
-- output is the core's video as it comes, at its own line rate.
--
-- Input is RGB333 from the core's arcade video (MiSTer signal set), on
-- i_clk. Colour is black during HBlank or VBlank. HSync and VSync from the
-- core are active high.
--
-- The scan doubler stores each input line and plays it out twice at twice
-- the pixel rate, so 15 kHz video leaves at 31 kHz with the same frame rate.
-- An output line starts on each rising edge of the core's HSync, so the
-- output stays locked to the core's frame. The doubler notes the pixel where
-- HSync falls, so the output HSync pulse is the input pulse at half its
-- length. VSync is taken once per input line and lasts two output lines per
-- input line.
--
-- Limits:
--   * ce_pix pulses once every VIDEO_CE_PERIOD i_clk cycles (2 or more,
--     from shell_video_pkg). The doubler adds one output pixel half way
--     between input pixels.
--   * A line holds at most 1024 pixels, blanking included. Longer lines are
--     cut short.
--
-- Outputs are registered on i_clk. Syncs are active low.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_video_pkg.all;

entity shell_vga is
   port (
      i_clk      : in  std_logic;
      i_ce_pix   : in  std_logic;
      i_r        : in  std_logic_vector(2 downto 0);
      i_g        : in  std_logic_vector(2 downto 0);
      i_b        : in  std_logic_vector(2 downto 0);
      i_hsync    : in  std_logic;
      i_vsync    : in  std_logic;
      i_hblank   : in  std_logic;
      i_vblank   : in  std_logic;
      i_double   : in  std_logic;

      o_r        : out std_logic_vector(2 downto 0) := (others => '0');
      o_g        : out std_logic_vector(2 downto 0) := (others => '0');
      o_b        : out std_logic_vector(2 downto 0) := (others => '0');
      o_hsync_n  : out std_logic := '1';
      o_vsync_n  : out std_logic := '1'
   );
end entity;

architecture rtl of shell_vga is

   constant ADDR_BITS : positive := 10;

   subtype rgb_t    is std_logic_vector(8 downto 0);
   subtype pos_t    is unsigned(ADDR_BITS - 1 downto 0);
   type    buffer_t is array (0 to 2 ** (ADDR_BITS + 1) - 1) of rgb_t;

   constant POS_MAX : pos_t := (others => '1');

   -- two lines: bank 0 and bank 1, 9 bits wide to fit one 18 Kbit block RAM
   signal line_buf  : buffer_t := (others => (others => '0'));

   -- write side
   signal hs_d      : std_logic := '0';
   signal line_new  : std_logic;
   signal wbank     : std_logic := '0';
   signal wpos      : pos_t := (others => '0');   -- last address written
   signal waddr     : unsigned(ADDR_BITS downto 0);
   signal wdata     : rgb_t;
   signal hs_end0   : pos_t := POS_MAX;   -- first pixel after HSync, bank 0
   signal hs_end1   : pos_t := POS_MAX;   -- first pixel after HSync, bank 1
   signal vs0       : std_logic := '0';   -- VSync at the start of bank 0
   signal vs1       : std_logic := '0';   -- VSync at the start of bank 1

   -- output pixel enable at twice the input rate
   signal ce_cnt    : natural range 0 to VIDEO_CE_PERIOD - 1 := 0;   -- clocks since ce_pix
   signal ce_mid    : std_logic;
   signal ce_out    : std_logic;

   -- read side
   signal rbank     : std_logic := '0';
   signal rpos      : pos_t := (others => '0');
   signal rlast     : pos_t := (others => '0');
   signal rhs_end   : pos_t := POS_MAX;
   signal rrepeat   : std_logic := '0';
   signal ractive   : std_logic := '0';
   signal rvs       : std_logic := '0';
   signal raddr     : unsigned(ADDR_BITS downto 0);
   signal rdata     : rgb_t := (others => '0');
   signal rvalid    : std_logic := '0';
   signal rhs       : std_logic := '0';
   signal ce_out_d  : std_logic := '0';

begin

   -- write side: line_new starts a line in the other bank at address 0

   wdata <= (others => '0') when i_hblank = '1' or i_vblank = '1' else
            i_r & i_g & i_b;

   line_new <= i_ce_pix and i_hsync and not hs_d;

   waddr <= (not wbank) & to_unsigned(0, ADDR_BITS) when line_new = '1' else
            wbank & wpos when wpos = POS_MAX else
            wbank & (wpos + 1);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_ce_pix = '1' then
            line_buf(to_integer(waddr)) <= wdata;
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_ce_pix = '1' then
            hs_d <= i_hsync;
            if line_new = '1' then
               wbank <= not wbank;
               wpos  <= (others => '0');
               if wbank = '1' then
                  hs_end0 <= POS_MAX;
                  vs0     <= i_vsync;
               else
                  hs_end1 <= POS_MAX;
                  vs1     <= i_vsync;
               end if;
            else
               if hs_d = '1' and i_hsync = '0' then
                  if wbank = '0' then
                     hs_end0 <= waddr(ADDR_BITS - 1 downto 0);
                  else
                     hs_end1 <= waddr(ADDR_BITS - 1 downto 0);
                  end if;
               end if;
               if wpos /= POS_MAX then
                  wpos <= wpos + 1;
               end if;
            end if;
         end if;
      end if;
   end process;

   -- ce_out: every input pixel, plus one half way to the next

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_ce_pix = '1' then
            ce_cnt <= 1 mod VIDEO_CE_PERIOD;
         elsif ce_cnt = VIDEO_CE_PERIOD - 1 then
            ce_cnt <= 0;
         else
            ce_cnt <= ce_cnt + 1;
         end if;
      end if;
   end process;

   ce_mid <= '1' when i_ce_pix = '0' and ce_cnt = VIDEO_CE_PERIOD / 2 else '0';
   ce_out <= i_ce_pix or ce_mid;

   -- read side: play the line in bank wbank twice while the next is written

   raddr <= wbank & to_unsigned(0, ADDR_BITS) when line_new = '1' else
            rbank & rpos;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         rdata <= line_buf(to_integer(raddr));
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         rvalid <= '0';
         rhs    <= '0';
         if line_new = '1' then
            rbank   <= wbank;
            rlast   <= wpos;
            rrepeat <= '0';
            ractive <= '1';
            rvalid  <= '1';
            rhs     <= '1';
            if wbank = '0' then
               rhs_end <= hs_end0;
               rvs     <= vs0;
            else
               rhs_end <= hs_end1;
               rvs     <= vs1;
            end if;
            if wpos = 0 then
               rpos    <= (others => '0');
               rrepeat <= '1';
            else
               rpos    <= to_unsigned(1, ADDR_BITS);
            end if;
         elsif ce_out = '1' and ractive = '1' then
            rvalid <= '1';
            if rpos < rhs_end then
               rhs <= '1';
            end if;
            if rpos = rlast then
               rpos <= (others => '0');
               if rrepeat = '1' then
                  ractive <= '0';
               else
                  rrepeat <= '1';
               end if;
            else
               rpos <= rpos + 1;
            end if;
         end if;
      end if;
   end process;

   -- rdata, rvalid and rhs belong to the pixel addressed one clock earlier

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         ce_out_d <= ce_out;
         if i_double = '0' then
            if i_ce_pix = '1' then
               o_r       <= wdata(8 downto 6);
               o_g       <= wdata(5 downto 3);
               o_b       <= wdata(2 downto 0);
               o_hsync_n <= not i_hsync;
               o_vsync_n <= not i_vsync;
            end if;
         elsif ce_out_d = '1' then
            if rvalid = '1' then
               o_r <= rdata(8 downto 6);
               o_g <= rdata(5 downto 3);
               o_b <= rdata(2 downto 0);
            else
               o_r <= (others => '0');
               o_g <= (others => '0');
               o_b <= (others => '0');
            end if;
            o_hsync_n <= not rhs;
            o_vsync_n <= not rvs;
         end if;
      end if;
   end process;

end architecture;
