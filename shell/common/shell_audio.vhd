-- StalePixels FPGA Framework
-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- Audio from the core to 48 kHz samples on the HDMI pixel clock.
--
-- The HDMI side makes one sample request per output sample, at
-- f_hdmi * HDMI_AUDIO_N / (128 * HDMI_AUDIO_CTS), the rate the display
-- rebuilds from the audio clock regeneration packets. A four-phase
-- handshake carries each request to the core clock and the stereo answer
-- back:
--
--   HDMI raises req; the core sets the answer, then raises ack; the HDMI
--   side loads the answer while it sees ack high, and drops req; the core
--   drops ack; the HDMI side raises req again only after it sees ack low.
--
-- The answer passes its own two-register synchroniser to the HDMI side.
-- The core sets the answer at least one clock before it raises ack, and
-- holds it until it sees req low, so both registers hold the new answer by
-- the time the HDMI side, one clock after it sees ack, takes it. Each
-- answer leaves on o_valid, o_l and o_r.
--
-- AUDIO_L and AUDIO_R are 16 bits; AUDIO_S = 1 means signed, 0 unsigned.
-- Samples leave signed.
--
-- Without the converter (AUDIO_CONVERTER false) the core gives 48 kHz
-- samples. The shell takes AUDIO_L and AUDIO_R once every
-- AUDIO_CORE_PERIOD clocks of clk(0), into a short queue in the core clock
-- domain, and each request takes the next. The HDMI audio rate and the
-- core's 48 kHz differ by a few parts per million; when that adds up to a
-- whole sample, one sample repeats or drops.
--
-- With the converter, the shell takes AUDIO_L and AUDIO_R once every
-- AUDIO_CORE_PERIOD clocks of clk(0), the core's own sample rate, and each
-- request takes the straight line between the last two of those samples at
-- the time of the request. The output runs one core sample behind. The
-- step along the line is a 12-clock shift-and-add multiply: the next
-- request is hundreds of clocks away.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_audio_pkg.all;
use work.shell_clocks_pkg.all;

entity shell_audio is
   port (
      -- core side
      i_clk      : in  std_logic;
      i_audio_l  : in  std_logic_vector(15 downto 0);
      i_audio_r  : in  std_logic_vector(15 downto 0);
      i_audio_s  : in  std_logic;

      -- HDMI side
      i_clk_hdmi : in  std_logic;
      o_valid    : out std_logic;
      o_l        : out std_logic_vector(15 downto 0);
      o_r        : out std_logic_vector(15 downto 0)
   );
end entity;

architecture rtl of shell_audio is

   function gcd(a, b : positive) return positive is
      variable x : natural := a;
      variable y : natural := b;
      variable t : natural;
   begin
      while y /= 0 loop
         t := x mod y;
         x := y;
         y := t;
      end loop;
      return x;
   end function;

   -- requests at f_hdmi * N / (128 * CTS): add N each clock, wrap at
   -- 128 * CTS, both divided by their common factor
   constant TICK_GCD  : positive := gcd(HDMI_AUDIO_N, 128 * HDMI_AUDIO_CTS);
   constant TICK_STEP : positive := HDMI_AUDIO_N / TICK_GCD;
   constant TICK_WRAP : positive := 128 * HDMI_AUDIO_CTS / TICK_GCD;

   -- HDMI side
   signal tick_acc  : natural range 0 to TICK_WRAP - 1 := 0;
   signal pending   : std_logic := '0';
   signal req       : std_logic := '0';
   signal ack_sync  : std_logic;
   signal ack_d     : std_logic := '0';
   signal ack_d2    : std_logic := '0';
   signal valid     : std_logic := '0';
   signal cdc_meta_sample : std_logic_vector(31 downto 0) := (others => '0');
   signal sample_sync     : std_logic_vector(31 downto 0) := (others => '0');
   signal sample          : std_logic_vector(31 downto 0) := (others => '0');

   attribute ASYNC_REG : string;
   attribute ASYNC_REG of cdc_meta_sample : signal is "TRUE";
   attribute ASYNC_REG of sample_sync     : signal is "TRUE";

   -- core side
   signal req_sync  : std_logic;
   signal req_d     : std_logic := '0';
   signal request   : std_logic;
   signal in_l      : signed(15 downto 0);
   signal in_r      : signed(15 downto 0);
   signal answer    : std_logic_vector(31 downto 0) := (others => '0');
   signal ready     : std_logic;   -- answer set for the current request
   signal ack       : std_logic := '0';

begin

   ------------------------------------------------------------------
   -- HDMI side
   ------------------------------------------------------------------

   process (i_clk_hdmi)
   begin
      if rising_edge(i_clk_hdmi) then
         if tick_acc >= TICK_WRAP - TICK_STEP then
            tick_acc <= tick_acc + TICK_STEP - TICK_WRAP;
            pending  <= '1';
         else
            tick_acc <= tick_acc + TICK_STEP;
         end if;

         if req = '0' and ack_sync = '0' and pending = '1' then
            req     <= '1';
            pending <= '0';
         elsif req = '1' and ack_sync = '1' then
            req <= '0';
         end if;

         cdc_meta_sample <= answer;
         sample_sync     <= cdc_meta_sample;
         ack_d  <= ack_sync;
         ack_d2 <= ack_d;
         valid  <= ack_d and not ack_d2;
         if ack_d = '1' and ack_d2 = '0' then
            sample <= sample_sync;
         end if;
      end if;
   end process;

   ack_sync_i : entity work.shell_sync
   port map (i_clk => i_clk_hdmi, i_level => ack, o_level => ack_sync);

   o_valid <= valid;
   o_l     <= sample(15 downto 0);
   o_r     <= sample(31 downto 16);

   ------------------------------------------------------------------
   -- core side
   ------------------------------------------------------------------

   req_sync_i : entity work.shell_sync
   port map (i_clk => i_clk, i_level => req, o_level => req_sync);

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         req_d <= req_sync;
         if ready = '1' then
            ack <= '1';
         elsif req_sync = '0' then
            ack <= '0';
         end if;
      end if;
   end process;

   request <= req_sync and not req_d;

   in_l <= signed((not i_audio_s xor i_audio_l(15)) & i_audio_l(14 downto 0));
   in_r <= signed((not i_audio_s xor i_audio_r(15)) & i_audio_r(14 downto 0));

   gen_direct : if not AUDIO_CONVERTER generate

      -- The core's samples, taken once every AUDIO_CORE_PERIOD clocks, so
      -- once per core sample at a fixed point in the core's own timing.
      -- Each request takes the oldest from a queue of four kept two deep.
      -- A queue that runs empty gives the last sample again; a full queue
      -- drops the new sample. Requests that arrive a clock earlier or
      -- later move the queue level by one either way and back, so only the
      -- slow difference between the HDMI audio rate and the core's rate
      -- reaches an empty or full queue: then one sample repeats or drops.
      type queue_t is array (0 to 3) of std_logic_vector(31 downto 0);
      signal queue   : queue_t := (others => (others => '0'));
      signal count   : natural range 0 to 4 := 0;
      signal started : std_logic := '0';   -- the queue has reached two
      signal period  : natural range 0 to AUDIO_CORE_PERIOD - 1 := 0;

   begin

      process (i_clk)
         variable q : queue_t;
         variable n : natural range 0 to 4;
      begin
         if rising_edge(i_clk) then
            q := queue;
            n := count;
            if request = '1' and started = '1' and n > 0 then
               answer <= q(0);
               q(0 to 2) := q(1 to 3);
               n := n - 1;
            end if;
            if period = AUDIO_CORE_PERIOD - 1 then
               period <= 0;
               if n < 4 then
                  q(n) := std_logic_vector(in_r) & std_logic_vector(in_l);
                  n := n + 1;
               end if;
               if n >= 2 then
                  started <= '1';
               end if;
            else
               period <= period + 1;
            end if;
            queue <= q;
            count <= n;
            ready <= request;
         end if;
      end process;

   end generate;

   gen_converter : if AUDIO_CONVERTER generate

      -- frac_acc counts up by RECIP every clock after a core sample, so
      -- frac_acc / 2**16 is the position between samples in 1/4096ths
      constant RECIP : positive := 2 ** 28 / AUDIO_CORE_PERIOD;

      signal period   : natural range 0 to AUDIO_CORE_PERIOD - 1 := 0;
      signal frac_acc : natural range 0 to 2 ** 28 - 1 := 0;
      signal s0_l, s1_l, s0_r, s1_r : signed(15 downto 0) := (others => '0');

      -- multiply: step = (s1 - s0) * frac / 4096, low 16 bits, worked
      -- modulo 2**28 (the low 16 bits of the result need nothing above)
      signal busy     : std_logic := '0';
      signal bit_n    : natural range 0 to 11 := 0;
      signal frac_sh  : unsigned(11 downto 0) := (others => '0');
      signal diff_l   : unsigned(27 downto 0) := (others => '0');
      signal diff_r   : unsigned(27 downto 0) := (others => '0');
      signal acc_l    : unsigned(27 downto 0) := (others => '0');
      signal acc_r    : unsigned(27 downto 0) := (others => '0');
      signal base_l   : unsigned(15 downto 0) := (others => '0');
      signal base_r   : unsigned(15 downto 0) := (others => '0');

   begin

      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if period = AUDIO_CORE_PERIOD - 1 then
               period   <= 0;
               frac_acc <= 0;
               s0_l     <= s1_l;
               s0_r     <= s1_r;
               s1_l     <= in_l;
               s1_r     <= in_r;
            else
               period   <= period + 1;
               frac_acc <= frac_acc + RECIP;
            end if;
         end if;
      end process;

      process (i_clk)
      begin
         if rising_edge(i_clk) then
            ready <= '0';
            if request = '1' then
               busy    <= '1';
               bit_n   <= 0;
               frac_sh <= to_unsigned(frac_acc / 2 ** 16, 12);
               diff_l  <= unsigned(resize(resize(s1_l, 17) - resize(s0_l, 17), 28));
               diff_r  <= unsigned(resize(resize(s1_r, 17) - resize(s0_r, 17), 28));
               acc_l   <= (others => '0');
               acc_r   <= (others => '0');
               base_l  <= unsigned(s0_l);
               base_r  <= unsigned(s0_r);
            elsif busy = '1' then
               if frac_sh(0) = '1' then
                  acc_l <= acc_l + diff_l;
                  acc_r <= acc_r + diff_r;
               end if;
               frac_sh <= '0' & frac_sh(11 downto 1);
               diff_l  <= diff_l(26 downto 0) & '0';
               diff_r  <= diff_r(26 downto 0) & '0';
               if bit_n = 11 then
                  busy <= '0';
               else
                  bit_n <= bit_n + 1;
               end if;
            elsif bit_n = 11 then
               -- the line between the samples: 16-bit arithmetic is exact
               answer <= std_logic_vector(base_r + acc_r(27 downto 12)) &
                         std_logic_vector(base_l + acc_l(27 downto 12));
               ready  <= '1';
               bit_n  <= 0;
            end if;
         end if;
      end process;

   end generate;

end architecture;
