-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The shell's microcontroller: SERV (RISC-V RV32I, bit-serial, no CSRs) with
-- its register file in LUT RAM, a 16 KB RAM for program and data, an SPI
-- port for the two SD card slots, a counter, a settings register,
-- the HUD's menu input and control, the HUD memory's write port, and the
-- microcontroller side of the download port (shell_ioctl).
--
-- The SPI port sends and receives one byte at a time for the program, or
-- receives a run of up to 1023 bytes by itself. Each byte of a run goes into
-- a CRC-32, bit by bit as it arrives, and, while a download is on, to the
-- download port. When a byte of a run is complete and the core has not taken
-- the one before it, the SPI clock stops until it has. So the program only
-- starts a run for each part of a card sector and waits for its end.
--
-- The RAM is four 4096 x 8 byte lanes in block RAM, loaded with the
-- program (shell_mcu_program_pkg) by the bitstream. SERV fetches on one
-- port and loads and stores on the other. Lanes of 2048 or more bytes keep
-- the Spartan-6 off its 9 Kbit block RAMs, whose initial contents are not
-- reliable.
--
-- Memory map (bytes):
--   0x00000000  RAM
--   0x80000000  SPI data: a write sends bits 7..0; a read gives the byte
--               received last in bits 7..0 and busy in bit 8
--   0x80000004  SPI control: bit 0 chip select active, bit 1 fast clock
--               (i_clk / 2; otherwise i_clk / 32), bit 2 to o_sd_card. Bit 2
--               changes only while bit 0 is 0.
--   0x80000008  counter: i_clk cycles, read only
--   0x8000000C  settings: bits 4..0 to o_settings, bit 5 to o_ps2_mode. The
--               first write raises o_settings_read.
--   0x80000010  menu input, read only: i_input
--   0x80000014  control: bits 2..0 to o_control (the HUD), bit 3 to o_sd_give.
--               Bit 3 stays 1 once written, and reads 0 in a build that
--               does not give the SD card to the core (SD_TO_CORE). Bit 4, in
--               a build with SAVE_PORT, shows the HUD without the menu's hold
--               on the core's input (o_note).
--   0x80000018  the core's folder name, characters 0 to 3 (CORE_DIR), read
--               only
--   0x8000001C  the core's folder name, characters 4 to 7, read only
--   0x80000020  the board: 2, 4 or 5, read only
--   0x80000024  download: bit 0 ioctl_download, bits 15..8 ioctl_index. In a
--               build with SAVE_PORT, bit 1 turns the port round for an upload,
--               and is set while bit 0 is 0
--   0x80000028  download address: one less than the address of the next byte
--   0x8000002C  download data: a write moves the address on by one and
--               sends bits 7..0 to it; a read gives busy in bit 0, high
--               until the core side has taken the byte. In an upload a
--               write moves the address on by one and asks the core for that
--               byte, which a read gives in bits 15..8 once busy has gone.
--               Bit 1 is i_save_changed
--   0x80000030  SPI run: a write receives as many bytes as bits 9..0 say,
--               with MOSI high; a read gives busy in bit 0, high until the
--               last byte is there and the core side has taken it, and in
--               bit 1 whether the CRC is 0. The CRC-32 has the polynomial
--               0x04C11DB7, starts from all ones when a chip select goes
--               active and takes the high bit of each byte first, so it is
--               0 after data that ends with its own CRC, high byte first.
--   0x80000034  refresh rate: a read gives i_video_2 in bit 0; a write puts
--               bits 1..0 on o_rate_choice, in a build with two core timings
--               (CORE_RATES)
--   0x40000000  HUD memory, 4 KB, byte stores only (o_hud_*); reads give
--               nothing useful
--
-- Everything is on i_clk. i_reset holds SERV at its reset address.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.shell_mcu_program_pkg.all;
use work.shell_hud_pkg.all;
use work.shell_parts_pkg.all;

entity shell_mcu is
   generic (
      BOARD      : natural
   );
   port (
      i_clk      : in  std_logic;
      i_reset    : in  std_logic;

      o_sd_cs_n  : out std_logic;
      o_sd_card  : out std_logic;   -- the chip select that o_sd_cs_n is for, 0
                                    -- or 1. It stays when the core has the card
      o_sd_sclk  : out std_logic;
      o_sd_mosi  : out std_logic;
      i_sd_miso  : in  std_logic;

      o_settings : out std_logic_vector(4 downto 0);
      o_ps2_mode : out std_logic;   -- the Next's ps2 setting
      o_settings_read : out std_logic;   -- the settings are what the card gave
      o_sd_give  : out std_logic;   -- the core can have the SD card

      i_input    : in  std_logic_vector(6 downto 0);
      o_control  : out std_logic_vector(2 downto 0);

      i_video_2     : in  std_logic;   -- the core sends its second timing
      o_rate_choice : out std_logic_vector(1 downto 0);   -- the menu's: 00 the
                                       -- core decides, 01 the first, 10 the second

      o_hud_we   : out std_logic := '0';
      o_hud_addr : out std_logic_vector(11 downto 0) := (others => '0');
      o_hud_data : out std_logic_vector(7 downto 0) := (others => '0');

      -- download port, to shell_ioctl: a byte is o_dl_addr and o_dl_data,
      -- sent by a change of o_dl_req and taken when i_dl_ack (synchronised
      -- to i_clk) equals it again
      o_dl_on    : out std_logic;
      o_dl_index : out std_logic_vector(7 downto 0);
      o_dl_addr  : out std_logic_vector(26 downto 0);
      o_dl_data  : out std_logic_vector(7 downto 0);
      o_dl_req   : out std_logic;
      i_dl_ack   : in  std_logic;

      -- the core's memory that is saved, to shell_upload. All 0 in a build
      -- without SAVE_PORT
      o_dl_up    : out std_logic;   -- the port runs the other way, from the core
      o_note     : out std_logic;   -- show the HUD, and leave the core its input
      i_save_changed : in  std_logic;
      i_save_data    : in  std_logic_vector(7 downto 0)
   );
end entity;

architecture rtl of shell_mcu is

   component serv_top is
      generic (
         WITH_CSR : integer := 1
      );
      port (
         clk          : in  std_logic;
         i_rst        : in  std_logic;
         i_timer_irq  : in  std_logic;
         o_rf_rreq    : out std_logic;
         o_rf_wreq    : out std_logic;
         i_rf_ready   : in  std_logic;
         o_wreg0      : out std_logic_vector(4 downto 0);
         o_wreg1      : out std_logic_vector(4 downto 0);
         o_wen0       : out std_logic;
         o_wen1       : out std_logic;
         o_wdata0     : out std_logic_vector(0 downto 0);
         o_wdata1     : out std_logic_vector(0 downto 0);
         o_rreg0      : out std_logic_vector(4 downto 0);
         o_rreg1      : out std_logic_vector(4 downto 0);
         i_rdata0     : in  std_logic_vector(0 downto 0);
         i_rdata1     : in  std_logic_vector(0 downto 0);
         o_ibus_adr   : out std_logic_vector(31 downto 0);
         o_ibus_cyc   : out std_logic;
         i_ibus_rdt   : in  std_logic_vector(31 downto 0);
         i_ibus_ack   : in  std_logic;
         o_dbus_adr   : out std_logic_vector(31 downto 0);
         o_dbus_dat   : out std_logic_vector(31 downto 0);
         o_dbus_sel   : out std_logic_vector(3 downto 0);
         o_dbus_we    : out std_logic;
         o_dbus_cyc   : out std_logic;
         i_dbus_rdt   : in  std_logic_vector(31 downto 0);
         i_dbus_ack   : in  std_logic;
         o_ext_funct3 : out std_logic_vector(2 downto 0);
         i_ext_ready  : in  std_logic;
         i_ext_rd     : in  std_logic_vector(31 downto 0);
         o_ext_rs1    : out std_logic_vector(31 downto 0);
         o_ext_rs2    : out std_logic_vector(31 downto 0);
         o_mdu_valid  : out std_logic
      );
   end component;

   component serv_rf_ram_if is
      generic (
         width    : integer := 8;
         csr_regs : integer := 4
      );
      port (
         i_clk    : in  std_logic;
         i_rst    : in  std_logic;
         i_wreq   : in  std_logic;
         i_rreq   : in  std_logic;
         o_ready  : out std_logic;
         i_wreg0  : in  std_logic_vector(4 downto 0);
         i_wreg1  : in  std_logic_vector(4 downto 0);
         i_wen0   : in  std_logic;
         i_wen1   : in  std_logic;
         i_wdata0 : in  std_logic_vector(0 downto 0);
         i_wdata1 : in  std_logic_vector(0 downto 0);
         i_rreg0  : in  std_logic_vector(4 downto 0);
         i_rreg1  : in  std_logic_vector(4 downto 0);
         o_rdata0 : out std_logic_vector(0 downto 0);
         o_rdata1 : out std_logic_vector(0 downto 0);
         o_waddr  : out std_logic_vector(8 downto 0);
         o_wdata  : out std_logic_vector(1 downto 0);
         o_wen    : out std_logic;
         o_raddr  : out std_logic_vector(8 downto 0);
         o_ren    : out std_logic;
         i_rdata  : in  std_logic_vector(1 downto 0)
      );
   end component;

   function lane_init(lane : natural) return mcu_lane_t is
   begin
      case lane is
         when 0      => return MCU_LANE0;
         when 1      => return MCU_LANE1;
         when 2      => return MCU_LANE2;
         when others => return MCU_LANE3;
      end case;
   end function;

   constant CRC_POLY : std_logic_vector(31 downto 0) := x"04C11DB7";

   -- register file
   signal rf_rreq, rf_wreq, rf_ready : std_logic;
   signal wreg0, wreg1, rreg0, rreg1 : std_logic_vector(4 downto 0);
   signal wen0, wen1                 : std_logic;
   signal wdata0, wdata1             : std_logic_vector(0 downto 0);
   signal rdata0, rdata1             : std_logic_vector(0 downto 0);
   signal rf_waddr, rf_raddr         : std_logic_vector(8 downto 0);
   signal rf_wdata                   : std_logic_vector(1 downto 0);
   signal rf_wen, rf_ren             : std_logic;
   signal rf_rdata                   : std_logic_vector(1 downto 0) := (others => '0');
   signal rf_rdata_mem               : std_logic_vector(1 downto 0) := (others => '0');
   signal rf_regzero                 : std_logic := '0';

   type rf_t is array (0 to 511) of std_logic_vector(1 downto 0);
   signal rf : rf_t := (others => (others => '0'));
   attribute ram_style : string;
   attribute ram_style of rf : signal is "distributed";

   -- buses
   signal ibus_adr  : std_logic_vector(31 downto 0);
   signal ibus_cyc  : std_logic;
   signal ibus_rdt  : std_logic_vector(31 downto 0);
   signal ibus_ack  : std_logic := '0';
   signal dbus_adr  : std_logic_vector(31 downto 0);
   signal dbus_dat  : std_logic_vector(31 downto 0);
   signal dbus_sel  : std_logic_vector(3 downto 0);
   signal dbus_we   : std_logic;
   signal dbus_cyc  : std_logic;
   signal dbus_rdt  : std_logic_vector(31 downto 0);
   signal dbus_ack  : std_logic := '0';
   signal ram_rdt   : std_logic_vector(31 downto 0);
   signal io_rdt    : std_logic_vector(31 downto 0) := (others => '0');
   signal io_sel    : std_logic := '0';

   -- peripherals
   signal io_we     : std_logic;
   signal send_byte : std_logic;
   signal send_run  : std_logic;
   signal spi_shift : std_logic_vector(7 downto 0) := (others => '1');
   signal spi_left  : unsigned(12 downto 0) := (others => '0');   -- bits still to come
   signal spi_busy  : std_logic;
   signal spi_fall  : std_logic;
   signal spi_run   : std_logic := '0';
   signal spi_hold  : std_logic;
   signal spi_tick  : std_logic;   -- the SPI clock can change
   signal crc       : std_logic_vector(31 downto 0) := (others => '1');
   signal crc_step  : std_logic := '0';
   signal crc_zero  : std_logic;
   signal spi_div   : unsigned(3 downto 0) := (others => '0');
   signal spi_sclk  : std_logic := '0';
   signal spi_in    : std_logic := '0';
   signal spi_cs    : std_logic := '0';
   signal spi_fast  : std_logic := '0';
   signal spi_card  : std_logic := '0';
   signal counter   : unsigned(31 downto 0) := (others => '0');
   signal settings  : std_logic_vector(4 downto 0) := "00111";
   signal ps2_mode  : std_logic := '1';
   signal set_read  : std_logic := '0';
   signal control   : std_logic_vector(2 downto 0) := "000";
   signal sd_give   : std_logic;
   signal dl_on     : std_logic := '0';
   signal dl_index  : std_logic_vector(7 downto 0) := (others => '0');
   signal dl_addr   : unsigned(26 downto 0) := (others => '0');
   signal dl_data   : std_logic_vector(7 downto 0) := (others => '0');
   signal dl_req    : std_logic := '0';
   signal dl_busy   : std_logic;
   signal dl_load   : std_logic;
   signal dl_store  : std_logic;
   signal dl_run    : std_logic;

begin

   cpu : serv_top
   generic map (
      WITH_CSR => 0
   )
   port map (
      clk          => i_clk,
      i_rst        => i_reset,
      i_timer_irq  => '0',
      o_rf_rreq    => rf_rreq,
      o_rf_wreq    => rf_wreq,
      i_rf_ready   => rf_ready,
      o_wreg0      => wreg0,
      o_wreg1      => wreg1,
      o_wen0       => wen0,
      o_wen1       => wen1,
      o_wdata0     => wdata0,
      o_wdata1     => wdata1,
      o_rreg0      => rreg0,
      o_rreg1      => rreg1,
      i_rdata0     => rdata0,
      i_rdata1     => rdata1,
      o_ibus_adr   => ibus_adr,
      o_ibus_cyc   => ibus_cyc,
      i_ibus_rdt   => ibus_rdt,
      i_ibus_ack   => ibus_ack,
      o_dbus_adr   => dbus_adr,
      o_dbus_dat   => dbus_dat,
      o_dbus_sel   => dbus_sel,
      o_dbus_we    => dbus_we,
      o_dbus_cyc   => dbus_cyc,
      i_dbus_rdt   => dbus_rdt,
      i_dbus_ack   => dbus_ack,
      o_ext_funct3 => open,
      i_ext_ready  => '0',
      i_ext_rd     => (others => '0'),
      o_ext_rs1    => open,
      o_ext_rs2    => open,
      o_mdu_valid  => open
   );

   rf_if : serv_rf_ram_if
   generic map (
      width    => 2,
      csr_regs => 0
   )
   port map (
      i_clk    => i_clk,
      i_rst    => i_reset,
      i_wreq   => rf_wreq,
      i_rreq   => rf_rreq,
      o_ready  => rf_ready,
      i_wreg0  => wreg0,
      i_wreg1  => wreg1,
      i_wen0   => wen0,
      i_wen1   => wen1,
      i_wdata0 => wdata0,
      i_wdata1 => wdata1,
      i_rreg0  => rreg0,
      i_rreg1  => rreg1,
      o_rdata0 => rdata0,
      o_rdata1 => rdata1,
      o_waddr  => rf_waddr,
      o_wdata  => rf_wdata,
      o_wen    => rf_wen,
      o_raddr  => rf_raddr,
      o_ren    => rf_ren,
      i_rdata  => rf_rdata
   );

   -- register file: 32 registers of 32 bits, two bits per entry. Register
   -- x0 reads as zero.
   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if rf_wen = '1' then
            rf(to_integer(unsigned(rf_waddr))) <= rf_wdata;
         end if;
         if rf_ren = '1' then
            rf_rdata_mem <= rf(to_integer(unsigned(rf_raddr)));
         end if;
         if rf_raddr(8 downto 4) = "00000" then
            rf_regzero <= '1';
         else
            rf_regzero <= '0';
         end if;
      end if;
   end process;

   rf_rdata <= "00" when rf_regzero = '1' else rf_rdata_mem;

   -- RAM: fetches on port A, loads and stores on port B, one cycle each
   gen_lane : for lane in 0 to 3 generate
      signal mem  : mcu_lane_t := lane_init(lane);
      signal we   : std_logic;
      signal a_ad : natural range 0 to MCU_RAM_WORDS - 1;
      signal b_ad : natural range 0 to MCU_RAM_WORDS - 1;
   begin
      we   <= dbus_cyc and dbus_we and dbus_sel(lane) and not dbus_adr(31) and not dbus_adr(30) and not dbus_ack;
      a_ad <= to_integer(unsigned(ibus_adr(13 downto 2)));
      b_ad <= to_integer(unsigned(dbus_adr(13 downto 2)));
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if we = '1' then
               mem(b_ad) <= dbus_dat(8 * lane + 7 downto 8 * lane);
            end if;
            ram_rdt(8 * lane + 7 downto 8 * lane) <= mem(b_ad);
            -- all eight bits, though SERV does not read instruction bits
            -- 1..0: ISE puts a lane with fewer output bits in LUT RAM
            ibus_rdt(8 * lane + 7 downto 8 * lane) <= mem(a_ad);
         end if;
      end process;
   end generate;

   dbus_rdt <= io_rdt when io_sel = '1' else ram_rdt;

   -- HUD memory: the byte lane a store selects
   process (i_clk)
   begin
      if rising_edge(i_clk) then
         o_hud_we <= dbus_cyc and dbus_we and dbus_adr(30) and not dbus_adr(31) and not dbus_ack;
         o_hud_addr(11 downto 2) <= dbus_adr(11 downto 2);
         if dbus_sel(1) = '1' then
            o_hud_addr(1 downto 0) <= "01";
            o_hud_data <= dbus_dat(15 downto 8);
         elsif dbus_sel(2) = '1' then
            o_hud_addr(1 downto 0) <= "10";
            o_hud_data <= dbus_dat(23 downto 16);
         elsif dbus_sel(3) = '1' then
            o_hud_addr(1 downto 0) <= "11";
            o_hud_data <= dbus_dat(31 downto 24);
         else
            o_hud_addr(1 downto 0) <= "00";
            o_hud_data <= dbus_dat(7 downto 0);
         end if;
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         ibus_ack <= ibus_cyc and not ibus_ack;
         dbus_ack <= dbus_cyc and not dbus_ack;
         io_sel   <= dbus_adr(31);
         if i_reset = '1' then
            ibus_ack <= '0';
            dbus_ack <= '0';
         end if;
      end if;
   end process;

   ------------------------------------------------------------------
   -- peripherals
   ------------------------------------------------------------------

   spi_busy <= '1' when spi_left /= 0 else '0';
   dl_busy  <= dl_req xor i_dl_ack;
   crc_zero <= '1' when unsigned(crc) = 0 else '0';

   spi_tick <= '1' when spi_fast = '1' or spi_div = 15 else '0';

   -- a run's byte is complete with the next edge, and has no place to go. The
   -- clock then stays stopped until the core takes the byte before it or the
   -- program sends a byte, so the card always sees whole bytes.
   spi_hold <= '1' when spi_run = '1' and dl_busy = '1' and
                        spi_sclk = '1' and spi_left(2 downto 0) = 1 else '0';

   io_we     <= dbus_cyc and dbus_we and dbus_adr(31) and not dbus_ack;
   send_byte <= '1' when io_we = '1' and dbus_adr(5 downto 2) = "0000" else '0';
   send_run  <= '1' when io_we = '1' and dbus_adr(5 downto 2) = "1100" else '0';
   dl_load   <= '1' when io_we = '1' and dbus_adr(5 downto 2) = "1010" else '0';
   dl_store  <= '1' when io_we = '1' and dbus_adr(5 downto 2) = "1011" else '0';

   -- the falling edge of the SPI clock, which ends a bit
   spi_fall <= spi_busy and spi_tick and spi_sclk and not spi_hold;
   dl_run   <= '1' when spi_fall = '1' and spi_run = '1' and dl_on = '1' and spi_left(2 downto 0) = 1 else '0';

   -- the bits still to come, and the download port's byte. Each counter has
   -- one place that loads it and one that counts, which ISE needs to put both
   -- in one LUT a bit.

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         if i_reset = '1' then
            spi_left <= (others => '0');
         elsif send_byte = '1' or send_run = '1' then
            spi_left <= (others => '0');
            if send_byte = '1' then
               spi_left(3) <= '1';
            else
               spi_left(12 downto 3) <= unsigned(dbus_dat(9 downto 0));
            end if;
         elsif spi_fall = '1' then
            spi_left <= spi_left - 1;
         end if;

         if dl_load = '1' then
            dl_addr <= unsigned(dbus_dat(26 downto 0));
         elsif dl_store = '1' or dl_run = '1' then
            dl_addr <= dl_addr + 1;
         end if;
         if dl_run = '1' then
            dl_data <= spi_shift(6 downto 0) & spi_in;
         elsif dl_store = '1' then
            dl_data <= dbus_dat(7 downto 0);
         end if;
         dl_req <= dl_req xor (dl_store or dl_run);
      end if;
   end process;

   process (i_clk)
   begin
      if rising_edge(i_clk) then
         counter <= counter + 1;

         io_rdt <= (others => '0');
         case dbus_adr(5 downto 2) is
            when "0000" =>
               io_rdt(7 downto 0) <= spi_shift;
               io_rdt(8) <= spi_busy;
            when "0001" =>
               io_rdt(2 downto 0) <= spi_card & spi_fast & spi_cs;
            when "0010" =>
               io_rdt <= std_logic_vector(counter);
            when "0011" =>
               io_rdt(4 downto 0) <= settings;
            when "0100" =>
               io_rdt(6 downto 0) <= i_input;
            when "0101" =>
               io_rdt(2 downto 0) <= control;
               if SD_TO_CORE then
                  io_rdt(3) <= sd_give;
               end if;
            when "0110" =>
               io_rdt <= CORE_DIR(31 downto 0);
            when "0111" =>
               io_rdt <= CORE_DIR(63 downto 32);
            when "1000" =>
               io_rdt(3 downto 0) <= std_logic_vector(to_unsigned(BOARD, 4));
            when "1011" =>
               io_rdt(15 downto 8) <= i_save_data;
               io_rdt(1 downto 0)  <= i_save_changed & dl_busy;
            when "1100" =>
               io_rdt(1 downto 0) <= crc_zero & (spi_busy or dl_busy);
            when "1101" =>
               io_rdt(0) <= i_video_2;
            when others =>
               null;
         end case;

         -- SPI mode 0, MSB first: MISO is taken on the rising edge of
         -- SCLK, and the shift register moves on the falling edge, which
         -- puts out the next MOSI bit
         if spi_busy = '1' and spi_hold = '0' then
            if spi_tick = '1' then
               spi_div  <= (others => '0');
               spi_sclk <= not spi_sclk;
               if spi_sclk = '0' then
                  spi_in <= i_sd_miso;
               else
                  spi_shift <= spi_shift(6 downto 0) & spi_in;
               end if;
            else
               spi_div <= spi_div + 1;
            end if;
         end if;

         if io_we = '1' then
            case dbus_adr(5 downto 2) is
               when "0000" =>
                  spi_shift <= dbus_dat(7 downto 0);
                  spi_run   <= '0';
                  spi_div   <= (others => '0');
                  spi_sclk  <= '0';   -- it is high after a run that was held
               when "0001" =>
                  spi_cs   <= dbus_dat(0);
                  spi_fast <= dbus_dat(1);
                  spi_card <= dbus_dat(2);
               when "0011" =>
                  settings <= dbus_dat(4 downto 0);
                  ps2_mode <= dbus_dat(5);
                  set_read <= '1';
               when "0101" =>
                  control <= dbus_dat(2 downto 0);
               when "1001" =>
                  dl_on    <= dbus_dat(0);
                  dl_index <= dbus_dat(15 downto 8);
               when "1100" =>
                  spi_run  <= '1';
               when others =>
                  null;
            end case;
         end if;

         if i_reset = '1' then
            spi_run  <= '0';
            spi_sclk <= '0';
            spi_cs   <= '0';
            spi_fast <= '0';
            spi_card <= '0';
            settings <= "00111";
            ps2_mode <= '1';
            set_read <= '0';
            control  <= "000";
            dl_on    <= '0';
         end if;
      end if;
   end process;

   -- the CRC takes a bit of a run a clock after the shift register does

   process (i_clk)
      variable turn : std_logic;
   begin
      if rising_edge(i_clk) then
         crc_step <= spi_fall and spi_run;
         if spi_cs = '0' then
            crc <= (others => '1');
         elsif crc_step = '1' then
            turn := crc(31) xor spi_shift(0);
            crc  <= crc(30 downto 0) & '0';
            for i in 0 to 31 loop
               if CRC_POLY(i) = '1' then
                  crc(i) <= turn;
                  if i /= 0 then
                     crc(i) <= turn xor crc(i - 1);
                  end if;
               end if;
            end loop;
         end if;
      end if;
   end process;

   -- the control bit that gives the SD card to the core

   gen_sd_give : if SD_TO_CORE generate
      signal give : std_logic := '0';
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if i_reset = '1' then
               give <= '0';
            elsif dbus_cyc = '1' and dbus_we = '1' and dbus_adr(31) = '1' and dbus_ack = '0' and
                  dbus_adr(5 downto 2) = "0101" and dbus_dat(3) = '1' then
               give <= '1';
            end if;
         end if;
      end process;
      sd_give <= give;
   end generate;

   gen_no_sd_give : if not SD_TO_CORE generate
      sd_give <= '0';
   end generate;

   -- the user's choice of the core's two timings

   gen_rate : if CORE_RATES = 2 generate
      signal choice : std_logic_vector(1 downto 0) := "00";
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if i_reset = '1' then
               choice <= "00";
            elsif io_we = '1' and dbus_adr(5 downto 2) = "1101" then
               choice <= dbus_dat(1 downto 0);
            end if;
         end if;
      end process;
      o_rate_choice <= choice;
   end generate;

   gen_no_rate : if CORE_RATES /= 2 generate
      o_rate_choice <= "00";
   end generate;

   -- the upload of the core's memory

   gen_save : if SAVE_PORT generate
      signal up   : std_logic := '0';
      signal note : std_logic := '0';
   begin
      process (i_clk)
      begin
         if rising_edge(i_clk) then
            if i_reset = '1' then
               up   <= '0';
               note <= '0';
            elsif io_we = '1' then
               if dbus_adr(5 downto 2) = "1001" then
                  up <= dbus_dat(1);
               end if;
               if dbus_adr(5 downto 2) = "0101" then
                  note <= dbus_dat(4);
               end if;
            end if;
         end if;
      end process;
      o_dl_up <= up;
      o_note  <= note;
   end generate;

   gen_no_save : if not SAVE_PORT generate
      o_dl_up <= '0';
      o_note  <= '0';
   end generate;

   o_sd_cs_n  <= not spi_cs;
   o_sd_card  <= spi_card;
   o_sd_sclk  <= spi_sclk;
   o_sd_mosi  <= spi_shift(7) or spi_run;
   o_settings <= settings;
   o_ps2_mode <= ps2_mode;
   o_settings_read <= set_read;
   o_control  <= control;
   o_sd_give  <= sd_give;
   o_dl_on    <= dl_on;
   o_dl_index <= dl_index;
   o_dl_addr  <= std_logic_vector(dl_addr);
   o_dl_data  <= dl_data;
   o_dl_req   <= dl_req;

end architecture;
