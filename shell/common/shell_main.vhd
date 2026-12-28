-- StalePixels FPGA Framework
-- SPDX-License-Identifier: MPL-2.0
--
-- The board-independent part of the shell: resets, the RESET button, the
-- core, the VGA, HDMI and audio paths, and the idle levels of the board
-- pins the shell does not use yet. VGA takes the top three bits of each of
-- the core's colour channels (RGB333). HDMI takes all 24 bits. A build has
-- VGA, HDMI or both (VGA_OUT, HDMI_OUT). Audio goes to the analogue outputs
-- through a delta-sigma DAC per channel. With HDMI_AUDIO set, the 48 kHz
-- samples for HDMI go to the DACs too, on the HDMI pixel clock. Without it
-- HDMI carries silence, and the DACs take the core's audio as it comes, on
-- i_clk_core(0). Each board top wraps this with its clock module, its ICAP
-- reboot logic and its pins.
--
-- With VIDEO_DIRECT set, both outputs carry the core's own timing: no scan
-- doubler and no line buffer. The syncs keep the levels the core gives
-- them. The HDMI pins then carry DVI (shell_dvi), which has no audio.
--
-- With FRAME_STORE set, VGA carries the core's own timing too, and HDMI shows
-- whole frames from the SRAM at a rate of its own (shell_store). The store
-- shares the SRAM port with the core (shell_sram_share).
--
-- The microcontroller (shell_mcu, on i_clk_shell) reads the Next's machine
-- settings from the SD card at start. There are two card slots, and it takes
-- the card that has the Next's config.ini. The core gets the settings on
-- its settings port: bit 0 scandoubler, bit 1 50_60hz, bit 2 hdmisound,
-- bit 3 SD card found, bit 4 FAT32 found. Until the microcontroller has
-- read them, and when it cannot, the three settings are 1. The VGA scan
-- doubler, where there is one, follows scandoubler, and hdmisound 0 mutes HDMI audio.
--
-- The microcontroller also runs the HUD (shell_hud), which mixes into the
-- core's picture before the VGA and HDMI paths. While the HUD is open the
-- core gets no pad or keyboard input. The menu reads the arrow keys, Enter,
-- Space and DRIVE, and both pads. The menu's Reset core and Exit to Next
-- act as a short press and a long hold of RESET. The menu's game list loads
-- a game file through the download port (shell_ioctl), with the core held
-- in reset.
--
-- Input: both pad sockets into joystick_0 and joystick_1 (shell_pads), and
-- the matrix and PS/2 keyboards into the key-state table and its views
-- (shell_input_pkg), with NMI as the combo modifier. The Next's ps2 setting
-- gives the PS/2 keyboard's pins (shell_ps2_ports).
--
-- Parts a core asks for in core.ini (shell_parts_pkg, shell_input_pkg), each
-- built only then:
--   SRAM_PORT      the SRAM port (shell_sram), on i_clk_core(SRAM_CLOCK)
--   SD_TO_CORE     the SD card goes to the core when the microcontroller has
--                  read its files (shell_sd)
--   CORE_RATES     2 for a core with a second timing: video_2 says which one
--                  the core sends, and rate_choice what the menu asks for
--   SAVE_PORT      the microcontroller reads the core's memory over the
--                  download port and keeps it in a file (shell_upload)
--   MOUSE_TO_CORE  the PS/2 port that the keyboard does not use goes to the
--                  core for a mouse
-- The core sits in shell_core, which the tool writes: it has every port here
-- and connects the ones this core_top has.
--
-- i_board brings in every input pin. ISE reports each field the shell does
-- not read (Xst:647) and has no way to silence one message; Vivado's
-- report of the same (Synth 8-7129) is lowered to a note in
-- shell/boards/vivado_build.tcl for i_board only.
--
-- The core is held in reset until the clock module locks, for
-- RESET_PULSE_MS after a short press of RESET, and while the menu's Reset
-- core holds it. o_reboot rises after a long press, or from the menu's Exit
-- to Next; the board top then reboots the FPGA from flash slot 0.

library ieee;
use ieee.std_logic_1164.all;

use work.core_build_pkg.all;
use work.shell_pins_pkg.all;
use work.shell_video_pkg.all;
use work.shell_audio_pkg.all;
use work.shell_input_pkg.all;
use work.shell_keys_pkg.all;
use work.shell_parts_pkg.all;

entity shell_main is
   generic (
      SHELL_CLK_HZ  : positive;
      BOARD         : natural          -- 2, 4 or 5
   );
   port (
      i_clk_core    : in  std_logic_vector(CORE_CLOCKS - 1 downto 0);
      i_clk_shell   : in  std_logic;
      i_clk_hdmi    : in  std_logic;
      i_locked      : in  std_logic;

      -- every input pin, and the input side of every bidirectional pin
      i_board       : in  board_in_t;

      o_shell_reset : out std_logic;   -- on i_clk_shell
      o_reboot      : out std_logic;   -- on i_clk_shell

      -- VGA, on i_clk_core(0). The syncs are active low, or have the core's
      -- own levels with VIDEO_DIRECT.
      o_vga_r       : out std_logic_vector(2 downto 0);
      o_vga_g       : out std_logic_vector(2 downto 0);
      o_vga_b       : out std_logic_vector(2 downto 0);
      o_vga_hsync_n : out std_logic;
      o_vga_vsync_n : out std_logic;

      -- HDMI TMDS symbols, on i_clk_hdmi, for the board's serialiser
      o_tmds_r      : out std_logic_vector(9 downto 0);
      o_tmds_g      : out std_logic_vector(9 downto 0);
      o_tmds_b      : out std_logic_vector(9 downto 0);

      -- every other output and bidirectional board pin
      o_board       : out board_out_t
   );
end entity;

architecture rtl of shell_main is

   -- the pad reader's tick: 128 / 28 us, which is 4.57 us
   constant PAD_TICKS : positive := (CORE_CLOCK_HZ(0) / 1000 * 128 + 14_000) / 28_000;

   signal not_locked     : std_logic;
   signal shell_reset    : std_logic;
   signal button_reset   : std_logic;
   signal core_reset_req : std_logic := '1';
   signal core_reset     : std_logic;

   signal ce_pix         : std_logic;
   signal r, g, b        : std_logic_vector(7 downto 0);
   signal audio_l        : std_logic_vector(15 downto 0);
   signal audio_r        : std_logic_vector(15 downto 0);
   signal audio_s        : std_logic;
   signal pin_l, pin_r   : std_logic;

   signal pad_tick       : std_logic := '0';
   signal pad_count      : natural range 0 to PAD_TICKS - 1 := 0;
   signal joy_left       : std_logic_vector(11 downto 0);
   signal joy_right      : std_logic_vector(11 downto 0);
   signal joysel         : std_logic;
   signal joyp7          : std_logic;
   signal joystick_0     : std_logic_vector(31 downto 0);
   signal joystick_1     : std_logic_vector(31 downto 0);
   signal rows_oe        : std_logic_vector(MATRIX_ROWS - 1 downto 0);
   signal ps2_key        : std_logic_vector(10 downto 0) := (others => '0');
   signal keyb_row       : std_logic_vector(MATRIX_ROWS - 1 downto 0);
   signal keyb_col       : std_logic_vector(MATRIX_COLS - 1 downto 0);
   signal nmi_press      : std_logic;
   signal hsync, vsync   : std_logic;
   signal hblank, vblank : std_logic;
   signal pix_index      : std_logic_vector(7 downto 0);
   signal video_2        : std_logic;                      -- from the core
   signal rate_2         : std_logic;                      -- the same, from a register
   signal mcu_video_2    : std_logic;                      -- on i_clk_shell
   signal mcu_choice     : std_logic_vector(1 downto 0);   -- on i_clk_shell
   signal rate_choice    : std_logic_vector(1 downto 0);

   constant SETTINGS_INIT : std_logic_vector(4 downto 0) := "00111";
   signal mcu_settings   : std_logic_vector(4 downto 0);
   signal settings       : std_logic_vector(4 downto 0);   -- on i_clk_core(0)
   signal sd_cs_n        : std_logic;
   signal sd_card        : std_logic;   -- the chip select of the card in use
   signal sd_sclk        : std_logic;
   signal sd_mosi        : std_logic;
   signal mcu_control    : std_logic_vector(2 downto 0);
   signal button_reboot  : std_logic;

   -- SD card lines, from the microcontroller or the core
   signal mcu_sd_give    : std_logic;
   signal card_cs_n      : std_logic;
   signal card_sclk      : std_logic;
   signal card_mosi      : std_logic;
   signal sd_grant       : std_logic;
   signal core_sd_cs_n   : std_logic;
   signal core_sd_sclk   : std_logic;
   signal core_sd_mosi   : std_logic;

   -- PS/2 ports
   signal mcu_ps2_mode   : std_logic;
   signal mcu_set_read   : std_logic;
   signal kbd_clk        : std_logic;
   signal kbd_data       : std_logic;
   signal mouse_clk      : std_logic;
   signal mouse_data     : std_logic;
   signal mouse_clk_low  : std_logic;
   signal mouse_data_low : std_logic;
   signal ps2_low        : std_logic_vector(3 downto 0);   -- clk, data, pin 6, pin 2

   -- SRAM port, on i_clk_core(SRAM_CLOCK), and its pins
   signal sram_ready     : std_logic;
   signal sram_req       : std_logic;
   signal sram_we        : std_logic;
   signal sram_addr      : std_logic_vector(20 downto 0);
   signal sram_be        : std_logic_vector(1 downto 0);
   signal sram_din       : std_logic_vector(15 downto 0);
   signal sram_done      : std_logic;
   signal sram_dout      : std_logic_vector(15 downto 0);
   signal ram_a          : std_logic_vector(20 downto 0);
   signal ram_d          : std_logic_vector(15 downto 0);
   signal ram_d_oe       : std_logic;
   signal ram_ce_n       : std_logic_vector(3 downto 0);
   signal ram_lb_n       : std_logic;
   signal ram_ub_n       : std_logic;
   signal ram_oe_n       : std_logic;
   signal ram_we_n       : std_logic;

   -- keyboard
   signal matrix_state   : std_logic_vector(MATRIX_KEYS + COMBOS - 1 downto 0);
   signal nmi_alone      : std_logic;
   signal ps2_valid      : std_logic;
   signal ps2_k          : key_t;
   signal ps2_down       : std_logic;
   signal ps2_key_t      : std_logic_vector(10 downto 0);
   signal matrix_v       : std_logic_vector(MATRIX_KEYS - 1 downto 0);
   signal pad_v          : std_logic_vector(4 downto 0);
   signal hud_keys       : std_logic_vector(6 downto 0);

   -- HUD
   signal menu_core      : std_logic_vector(6 downto 0) := (others => '0');
   signal menu_input     : std_logic_vector(6 downto 0);   -- on i_clk_shell
   signal hud_open       : std_logic;                      -- on i_clk_core(0)
   signal hud_we         : std_logic;
   signal hud_addr       : std_logic_vector(11 downto 0);
   signal hud_data       : std_logic_vector(7 downto 0);
   signal mix_r          : std_logic_vector(7 downto 0);
   signal mix_g          : std_logic_vector(7 downto 0);
   signal mix_b          : std_logic_vector(7 downto 0);

   -- download port
   signal dl_on          : std_logic;
   signal dl_index       : std_logic_vector(7 downto 0);
   signal dl_addr        : std_logic_vector(26 downto 0);
   signal dl_data        : std_logic_vector(7 downto 0);
   signal dl_req         : std_logic;
   signal dl_ack_core    : std_logic;
   signal dl_ack         : std_logic;   -- on i_clk_shell
   signal ioctl_download : std_logic;
   signal ioctl_index    : std_logic_vector(7 downto 0);
   signal ioctl_addr     : std_logic_vector(26 downto 0);
   signal ioctl_dout     : std_logic_vector(7 downto 0);
   signal ioctl_wr       : std_logic;
   signal ioctl_wait     : std_logic;
   signal ioctl_upload   : std_logic;
   signal ioctl_rd       : std_logic;
   signal ioctl_din      : std_logic_vector(7 downto 0);
   signal ioctl_upload_req : std_logic;
   signal port_on        : std_logic;                      -- a download or an upload
   signal port_byte      : std_logic;                      -- and a byte of it
   signal dl_up          : std_logic;                      -- on i_clk_shell
   signal save_changed   : std_logic;                      -- on i_clk_shell
   signal save_data      : std_logic_vector(7 downto 0);   -- on i_clk_shell
   signal mcu_note       : std_logic;
   signal hud_note       : std_logic;
   signal hud_show       : std_logic;

begin

   not_locked <= not i_locked;

   shell_reset_sync : entity work.shell_sync
   generic map (INIT => '1')
   port map (
      i_clk   => i_clk_shell,
      i_level => not_locked,
      o_level => shell_reset
   );

   o_shell_reset <= shell_reset;

   reset_button : entity work.shell_reset_button
   generic map (CLK_HZ => SHELL_CLK_HZ)
   port map (
      i_clk        => i_clk_shell,
      i_reset      => shell_reset,
      i_button_n   => i_board.btn_reset_n,
      o_core_reset => button_reset,
      o_reboot     => button_reboot
   );

   -- the button waits for the end of an upload, so a reboot never cuts a write
   -- of the core's memory. dl_up is 0 in a build without SAVE_PORT
   o_reboot <= (button_reboot and not (dl_up and dl_on)) or mcu_control(2);

   -- one register in the shell clock domain, so the synchroniser below
   -- takes a register output and nothing else
   process (i_clk_shell)
   begin
      if rising_edge(i_clk_shell) then
         core_reset_req <= shell_reset or button_reset or mcu_control(1);
      end if;
   end process;

   core_reset_sync : entity work.shell_sync
   generic map (INIT => '1')
   port map (
      i_clk   => i_clk_core(0),
      i_level => core_reset_req,
      o_level => core_reset
   );

   core : entity work.shell_core
   port map (
      clk    => i_clk_core,
      reset  => core_reset,
      ce_pix => ce_pix,
      R      => r,
      G      => g,
      B      => b,
      HSync  => hsync,
      VSync  => vsync,
      HBlank => hblank,
      VBlank => vblank,
      pix_index => pix_index,
      video_2     => video_2,
      rate_choice => rate_choice,
      AUDIO_L => audio_l,
      AUDIO_R => audio_r,
      AUDIO_S => audio_s,
      joystick_0 => joystick_0,
      joystick_1 => joystick_1,
      ps2_key    => ps2_key,
      keyb_row   => keyb_row,
      keyb_col   => keyb_col,
      nmi_press  => nmi_press,
      settings   => settings,
      ioctl_download => ioctl_download,
      ioctl_index    => ioctl_index,
      ioctl_addr     => ioctl_addr,
      ioctl_dout     => ioctl_dout,
      ioctl_wr       => ioctl_wr,
      ioctl_wait     => ioctl_wait,
      ioctl_upload     => ioctl_upload,
      ioctl_rd         => ioctl_rd,
      ioctl_din        => ioctl_din,
      ioctl_upload_req => ioctl_upload_req,
      sram_ready     => sram_ready,
      sram_req       => sram_req,
      sram_we        => sram_we,
      sram_addr      => sram_addr,
      sram_be        => sram_be,
      sram_din       => sram_din,
      sram_done      => sram_done,
      sram_dout      => sram_dout,
      sd_grant       => sd_grant,
      sd_cs_n        => core_sd_cs_n,
      sd_sclk        => core_sd_sclk,
      sd_mosi        => core_sd_mosi,
      sd_miso        => i_board.sd_miso,
      ps2_b_clk_i    => mouse_clk,
      ps2_b_dat_i    => mouse_data,
      ps2_b_clk_low  => mouse_clk_low,
      ps2_b_dat_low  => mouse_data_low
   );

   ioctl : entity work.shell_ioctl
   port map (
      i_clk          => i_clk_core(0),
      i_on           => dl_on,
      i_index        => dl_index,
      i_addr         => dl_addr,
      i_data         => dl_data,
      i_req          => dl_req,
      o_ack          => dl_ack_core,
      ioctl_download => port_on,
      ioctl_index    => ioctl_index,
      ioctl_addr     => ioctl_addr,
      ioctl_dout     => ioctl_dout,
      ioctl_wr       => port_byte,
      ioctl_wait     => ioctl_wait
   );

   gen_save : if SAVE_PORT generate
      signal save_async    : std_logic_vector(7 downto 0) := (others => '0');
      signal changed       : std_logic;
   begin
      upload : entity work.shell_upload
      port map (
         i_clk            => i_clk_core(0),
         i_up             => dl_up,
         i_on             => port_on,
         i_byte           => port_byte,
         o_changed        => changed,
         ioctl_download   => ioctl_download,
         ioctl_wr         => ioctl_wr,
         ioctl_upload     => ioctl_upload,
         ioctl_rd         => ioctl_rd,
         ioctl_upload_req => ioctl_upload_req
      );

      changed_sync : entity work.shell_sync
      port map (i_clk => i_clk_shell, i_level => changed, o_level => save_changed);

      note_sync : entity work.shell_sync
      port map (i_clk => i_clk_core(0), i_level => mcu_note, o_level => hud_note);

      -- the program reads the byte long after the core has put it there. The
      -- boards' parts/save files take the timing check off the path
      process (i_clk_shell)
      begin
         if rising_edge(i_clk_shell) then
            save_async <= ioctl_din;
         end if;
      end process;
      save_data <= save_async;
   end generate;

   -- downloads only: all of the upload's signals are 0
   gen_no_save : if not SAVE_PORT generate
      ioctl_download <= port_on;
      ioctl_wr       <= port_byte;
      ioctl_upload   <= dl_up;
      ioctl_rd       <= dl_up;
      save_changed   <= ioctl_upload_req;
      save_data      <= ioctl_din;
      hud_note       <= mcu_note;
   end generate;

   dl_ack_sync : entity work.shell_sync
   port map (i_clk => i_clk_shell, i_level => dl_ack_core, o_level => dl_ack);

   ------------------------------------------------------------------
   -- microcontroller: the Next's machine settings from the SD card, and
   -- the HUD
   ------------------------------------------------------------------

   mcu : entity work.shell_mcu
   generic map (BOARD => BOARD)
   port map (
      i_clk      => i_clk_shell,
      i_reset    => shell_reset,
      o_sd_cs_n  => sd_cs_n,
      o_sd_card  => sd_card,
      o_sd_sclk  => sd_sclk,
      o_sd_mosi  => sd_mosi,
      i_sd_miso  => i_board.sd_miso,
      o_settings => mcu_settings,
      o_ps2_mode => mcu_ps2_mode,
      o_settings_read => mcu_set_read,
      o_sd_give  => mcu_sd_give,
      i_input    => menu_input,
      o_control  => mcu_control,
      i_video_2     => mcu_video_2,
      o_rate_choice => mcu_choice,
      o_hud_we   => hud_we,
      o_hud_addr => hud_addr,
      o_hud_data => hud_data,
      o_dl_on    => dl_on,
      o_dl_index => dl_index,
      o_dl_addr  => dl_addr,
      o_dl_data  => dl_data,
      o_dl_req   => dl_req,
      i_dl_ack   => dl_ack,
      o_dl_up    => dl_up,
      o_note     => mcu_note,
      i_save_changed => save_changed,
      i_save_data    => save_data
   );

   -- each bit is a level that changes once, after the settings are read
   gen_settings : for i in 0 to 4 generate
      settings_sync : entity work.shell_sync
      generic map (INIT => SETTINGS_INIT(i))
      port map (
         i_clk   => i_clk_core(0),
         i_level => mcu_settings(i),
         o_level => settings(i)
      );
   end generate;

   ------------------------------------------------------------------
   -- the core's two timings: which one it sends, and the menu's choice
   ------------------------------------------------------------------

   gen_two_rates : if CORE_RATES = 2 generate
      signal choice_core : std_logic_vector(1 downto 0);
      signal choice_d    : std_logic_vector(1 downto 0) := "00";
      signal choice      : std_logic_vector(1 downto 0) := "00";
      signal video_2_d   : std_logic := '0';
      signal video_2_mcu : std_logic := '0';
   begin
      process (i_clk_core(0))
      begin
         if rising_edge(i_clk_core(0)) then
            video_2_d <= video_2;
            -- a register of its own, so the two synchronisers do not share
            -- their input
            video_2_mcu <= video_2_d;
            -- the two bits can arrive a clock apart: the core gets them when
            -- they have been the same for two clocks
            choice_d <= choice_core;
            if choice_d = choice_core then
               choice <= choice_core;
            end if;
         end if;
      end process;

      rate_2      <= video_2_d;
      rate_choice <= choice;

      video_2_sync : entity work.shell_sync
      port map (i_clk => i_clk_shell, i_level => video_2_mcu, o_level => mcu_video_2);

      gen_choice : for i in 0 to 1 generate
         choice_sync : entity work.shell_sync
         port map (i_clk => i_clk_core(0), i_level => mcu_choice(i), o_level => choice_core(i));
      end generate;
   end generate;

   -- one timing: all of these are 0
   gen_one_rate : if CORE_RATES = 1 generate
      rate_2      <= video_2;
      mcu_video_2 <= video_2;
      rate_choice <= mcu_choice;
   end generate;

   ------------------------------------------------------------------
   -- SRAM port
   ------------------------------------------------------------------

   gen_sram : if SRAM_PORT and not FRAME_STORE generate
      sram : entity work.shell_sram
      generic map (BOARD => BOARD)
      port map (
         i_clk   => i_clk_core(SRAM_CLOCK),
         o_ready => sram_ready,
         i_req   => sram_req,
         i_we    => sram_we,
         i_addr  => sram_addr,
         i_be    => sram_be,
         i_din   => sram_din,
         o_done  => sram_done,
         o_dout  => sram_dout,
         o_a     => ram_a,
         o_d     => ram_d,
         o_d_oe  => ram_d_oe,
         i_d     => i_board.ram_data_i,
         o_ce_n  => ram_ce_n,
         o_lb_n  => ram_lb_n,
         o_ub_n  => ram_ub_n,
         o_oe_n  => ram_oe_n,
         o_we_n  => ram_we_n
      );
   end generate;

   gen_no_sram : if not SRAM_PORT generate
      sram_ready <= '0';
      sram_done  <= '0';
      sram_dout  <= (others => '0');
      ram_a      <= BOARD_OUT_IDLE.ram_addr;
      ram_d      <= BOARD_OUT_IDLE.ram_data_o;
      ram_d_oe   <= BOARD_OUT_IDLE.ram_data_oe;
      ram_ce_n   <= BOARD_OUT_IDLE.ram_ce_n;
      ram_lb_n   <= BOARD_OUT_IDLE.ram_lb_n;
      ram_ub_n   <= BOARD_OUT_IDLE.ram_ub_n;
      ram_oe_n   <= BOARD_OUT_IDLE.ram_oe_n;
      ram_we_n   <= BOARD_OUT_IDLE.ram_we_n;
   end generate;

   ------------------------------------------------------------------
   -- SD card: to the microcontroller, then to the core. sd_card says on which
   -- of the two chip selects, and changes only while the card is deselected
   ------------------------------------------------------------------

   gen_sd : if SD_TO_CORE generate
      signal owns : std_logic;
   begin
      sd : entity work.shell_sd
      port map (
         i_clk       => i_clk_shell,
         i_reset     => shell_reset,
         i_give      => mcu_sd_give,
         o_core_owns => owns,
         i_mcu_cs_n  => sd_cs_n,
         i_mcu_sclk  => sd_sclk,
         i_mcu_mosi  => sd_mosi,
         i_core_cs_n => core_sd_cs_n,
         i_core_sclk => core_sd_sclk,
         i_core_mosi => core_sd_mosi,
         o_cs_n      => card_cs_n,
         o_sclk      => card_sclk,
         o_mosi      => card_mosi
      );

      grant_sync : entity work.shell_sync
      port map (i_clk => i_clk_core(0), i_level => owns, o_level => sd_grant);
   end generate;

   gen_no_sd : if not SD_TO_CORE generate
      sd_grant  <= '0';
      card_cs_n <= sd_cs_n;
      card_sclk <= sd_sclk;
      card_mosi <= sd_mosi;
   end generate;

   ------------------------------------------------------------------
   -- PS/2 ports: the Next's ps2 setting gives the keyboard's pins and the
   -- mouse's
   ------------------------------------------------------------------

   ps2_ports : entity work.shell_ps2_ports
   port map (
      i_clk             => i_clk_core(0),
      i_mode            => mcu_ps2_mode,
      i_first_clk       => i_board.ps2_clk_i,
      i_first_data      => i_board.ps2_data_i,
      i_second_clk      => i_board.ps2_pin6_i,
      i_second_data     => i_board.ps2_pin2_i,
      o_first_clk_low   => ps2_low(3),
      o_first_data_low  => ps2_low(2),
      o_second_clk_low  => ps2_low(1),
      o_second_data_low => ps2_low(0),
      o_kbd_clk         => kbd_clk,
      o_kbd_data        => kbd_data,
      o_mouse_clk       => mouse_clk,
      o_mouse_data      => mouse_data,
      i_mouse_clk_low   => mouse_clk_low,
      i_mouse_data_low  => mouse_data_low
   );

   ------------------------------------------------------------------
   -- pads: both sockets through one reader, with a tick every 4.57 us
   ------------------------------------------------------------------

   process (i_clk_core(0))
   begin
      if rising_edge(i_clk_core(0)) then
         pad_tick <= '0';
         if pad_count = PAD_TICKS - 1 then
            pad_count <= 0;
            pad_tick  <= '1';
         else
            pad_count <= pad_count + 1;
         end if;
      end if;
   end process;

   pads : entity work.shell_pads
   port map (
      i_clk    => i_clk_core(0),
      i_reset  => core_reset,
      i_tick   => pad_tick,
      i_pin1   => i_board.joyp1,
      i_pin2   => i_board.joyp2,
      i_pin3   => i_board.joyp3,
      i_pin4   => i_board.joyp4,
      i_pin6   => i_board.joyp6,
      i_pin9   => i_board.joyp9,
      o_select => joyp7,
      o_socket => joysel,
      o_left   => joy_left,
      o_right  => joy_right
   );

   ------------------------------------------------------------------
   -- keyboard
   ------------------------------------------------------------------

   -- the keyboard path is always built: the HUD menu reads the arrow keys,
   -- Enter and Space from the table whatever views the core uses

   matrix : entity work.shell_matrix_keys
   generic map (CLK_HZ => CORE_CLOCK_HZ(0))
   port map (
      i_clk       => i_clk_core(0),
      i_cols      => i_board.keyb_col,
      i_nmi_n     => i_board.btn_multiface_n,
      o_rows_oe   => rows_oe,
      o_keys      => matrix_state,
      o_nmi_alone => nmi_alone
   );

   ps2 : entity work.shell_ps2_keys
   generic map (CLK_HZ => CORE_CLOCK_HZ(0))
   port map (
      i_clk      => i_clk_core(0),
      i_run      => mcu_set_read,
      i_ps2_clk  => kbd_clk,
      i_ps2_data => kbd_data,
      o_valid    => ps2_valid,
      o_key      => ps2_k,
      o_down     => ps2_down
   );

   table : entity work.shell_key_table
   port map (
      i_clk       => i_clk_core(0),
      i_ps2_valid => ps2_valid,
      i_ps2_key   => ps2_k,
      i_ps2_down  => ps2_down,
      i_matrix    => matrix_state,
      o_ps2_key   => ps2_key_t,
      o_matrix    => matrix_v,
      o_pad       => pad_v,
      o_hud       => hud_keys
   );

   -- matrix view: a column reads low when any selected row has a key down
   -- in it. While the HUD is open the core sees no key down.
   process (keyb_row, matrix_v, hud_open)
      variable col : std_logic_vector(MATRIX_COLS - 1 downto 0);
   begin
      col := (others => '1');
      for r in 0 to MATRIX_ROWS - 1 loop
         if keyb_row(r) = '0' then
            for c in 0 to MATRIX_COLS - 1 loop
               if matrix_v(r * MATRIX_COLS + c) = '1' then
                  col(c) := '0';
               end if;
            end loop;
         end if;
      end loop;
      if hud_open = '1' then
         col := (others => '1');
      end if;
      keyb_col <= col;
   end process;

   -- event view: while the HUD is open, only keys that go up reach the core
   event_gate : entity work.shell_event_gate
   port map (
      i_clk      => i_clk_core(0),
      i_hud_open => hud_open,
      i_event    => ps2_key_t,
      o_event    => ps2_key
   );

   -- pads, with the pad view merged into joystick_0; nothing while the HUD
   -- is open
   joystick_0 <= (others => '0') when hud_open = '1' else
                 x"00000" & (joy_left or ("0000000" & pad_v));
   joystick_1 <= (others => '0') when hud_open = '1' else
                 x"00000" & joy_right;

   -- NMI pressed and released alone: nmi_press high for 20 ms
   gen_nmi : if NMI_TO_CORE generate
      constant NMI_TICKS : positive := CORE_CLOCK_HZ(0) / 50;
      signal nmi_count : natural range 0 to NMI_TICKS := 0;
   begin
      process (i_clk_core(0))
      begin
         if rising_edge(i_clk_core(0)) then
            if nmi_alone = '1' then
               nmi_count <= NMI_TICKS;
            elsif nmi_count /= 0 then
               nmi_count <= nmi_count - 1;
            end if;
         end if;
      end process;
      nmi_press <= '1' when nmi_count /= 0 else '0';
   end generate;

   gen_no_nmi : if not NMI_TO_CORE generate
      nmi_press <= '0';
   end generate;

   ------------------------------------------------------------------
   -- HUD: menu input to the microcontroller, the overlay
   ------------------------------------------------------------------

   -- right, left, down, up, select, back, DRIVE: from the keyboard and
   -- both pads (fire selects, the second button goes back), registered
   -- before the synchronisers
   process (i_clk_core(0))
   begin
      if rising_edge(i_clk_core(0)) then
         menu_core(3 downto 0) <= hud_keys(3 downto 0) or joy_left(3 downto 0) or joy_right(3 downto 0);
         menu_core(4) <= hud_keys(4) or joy_left(4) or joy_right(4);
         menu_core(5) <= hud_keys(5) or hud_keys(6) or joy_left(5) or joy_right(5);
         menu_core(6) <= not i_board.btn_divmmc_n;
      end if;
   end process;

   gen_menu_sync : for i in 0 to 6 generate
      menu_sync : entity work.shell_sync
      port map (
         i_clk   => i_clk_shell,
         i_level => menu_core(i),
         o_level => menu_input(i)
      );
   end generate;

   hud_open_sync : entity work.shell_sync
   port map (
      i_clk   => i_clk_core(0),
      i_level => mcu_control(0),
      o_level => hud_open
   );

   hud_show <= hud_open or hud_note;

   hud : entity work.shell_hud
   port map (
      i_clk      => i_clk_core(0),
      i_ce_pix   => ce_pix,
      i_r        => r,
      i_g        => g,
      i_b        => b,
      i_hblank   => hblank,
      i_vblank   => vblank,
      i_show     => hud_show,
      i_mcu_clk  => i_clk_shell,
      i_mcu_we   => hud_we,
      i_mcu_addr => hud_addr,
      i_mcu_data => hud_data,
      o_r        => mix_r,
      o_g        => mix_g,
      o_b        => mix_b
   );


   ------------------------------------------------------------------
   -- VGA
   ------------------------------------------------------------------

   gen_vga : if VGA_DOUBLER generate
      vga : entity work.shell_vga
      port map (
         i_clk     => i_clk_core(0),
         i_ce_pix  => ce_pix,
         i_r       => mix_r(7 downto 5),
         i_g       => mix_g(7 downto 5),
         i_b       => mix_b(7 downto 5),
         i_hsync   => hsync,
         i_vsync   => vsync,
         i_hblank  => hblank,
         i_vblank  => vblank,
         i_double  => settings(0),
         o_r       => o_vga_r,
         o_g       => o_vga_g,
         o_b       => o_vga_b,
         o_hsync_n => o_vga_hsync_n,
         o_vsync_n => o_vga_vsync_n
      );
   end generate;

   -- the core's own timing: its pixels and syncs, black while it blanks. A
   -- core with VIDEO_DIRECT or FRAME_STORE gives the syncs' polarity. The
   -- others give them active high, and VGA has them active low.
   gen_vga_direct : if VGA_OUT and not VGA_DOUBLER generate
      process (i_clk_core(0))
      begin
         if rising_edge(i_clk_core(0)) then
            if ce_pix = '1' then
               if hblank = '1' or vblank = '1' then
                  o_vga_r <= (others => '0');
                  o_vga_g <= (others => '0');
                  o_vga_b <= (others => '0');
               else
                  o_vga_r <= mix_r(7 downto 5);
                  o_vga_g <= mix_g(7 downto 5);
                  o_vga_b <= mix_b(7 downto 5);
               end if;
               if VIDEO_DIRECT or FRAME_STORE then
                  o_vga_hsync_n <= hsync;
                  o_vga_vsync_n <= vsync;
               else
                  o_vga_hsync_n <= not hsync;
                  o_vga_vsync_n <= not vsync;
               end if;
            end if;
         end if;
      end process;
   end generate;

   -- no VGA: black, syncs at rest
   gen_no_vga : if not VGA_OUT generate
      o_vga_r       <= (others => '0');
      o_vga_g       <= (others => '0');
      o_vga_b       <= (others => '0');
      o_vga_hsync_n <= '1';
      o_vga_vsync_n <= '1';
   end generate;

   ------------------------------------------------------------------
   -- HDMI and audio
   ------------------------------------------------------------------

   gen_hdmi : if HDMI_OUT and not (VIDEO_DIRECT or FRAME_STORE) generate
      signal hdmi_h     : natural range 0 to HDMI_H_TOTAL - 1;
      signal hdmi_v     : natural range 0 to HDMI_V_TOTAL - 1;
      signal hdmi_hs_0  : std_logic;
      signal hdmi_vs_0  : std_logic;
      signal hdmi_rate  : std_logic;
      signal hdmi_rgb_1 : std_logic_vector(23 downto 0);
      signal hdmi_de_1  : std_logic;
      signal hdmi_hs_1  : std_logic;
      signal hdmi_vs_1  : std_logic;
   begin

      hdmi : entity work.shell_hdmi
      port map (
         i_clk      => i_clk_core(0),
         i_ce_pix   => ce_pix,
         i_r        => mix_r,
         i_g        => mix_g,
         i_b        => mix_b,
         i_hblank   => hblank,
         i_vblank   => vblank,
         i_video_2  => rate_2,
         i_clk_hdmi => i_clk_hdmi,
         o_rate     => hdmi_rate,
         o_h        => hdmi_h,
         o_v        => hdmi_v,
         o_hs_0     => hdmi_hs_0,
         o_vs_0     => hdmi_vs_0,
         o_rgb_1    => hdmi_rgb_1,
         o_de_1     => hdmi_de_1,
         o_hs_1     => hdmi_hs_1,
         o_vs_1     => hdmi_vs_1
      );

      gen_hdmi_audio : if HDMI_AUDIO generate
         signal sound_req    : std_logic := '1';
         signal hdmi_sound   : std_logic;
         signal hdmi_l       : std_logic_vector(15 downto 0);
         signal hdmi_r       : std_logic_vector(15 downto 0);
         signal sample_valid : std_logic;
         signal sample_l     : std_logic_vector(15 downto 0);
         signal sample_r     : std_logic_vector(15 downto 0);
         signal dac_l        : std_logic_vector(15 downto 0) := (others => '0');
         signal dac_r        : std_logic_vector(15 downto 0) := (others => '0');
      begin
         -- a register of its own, so this synchroniser does not share its
         -- input with the core's
         process (i_clk_shell)
         begin
            if rising_edge(i_clk_shell) then
               sound_req <= mcu_settings(2);
            end if;
         end process;

         sound_sync : entity work.shell_sync
         generic map (INIT => '1')
         port map (
            i_clk   => i_clk_hdmi,
            i_level => sound_req,
            o_level => hdmi_sound
         );

         hdmi_l <= sample_l when hdmi_sound = '1' else (others => '0');
         hdmi_r <= sample_r when hdmi_sound = '1' else (others => '0');

         hdmi_out : entity work.shell_hdmi_out
         port map (
            i_clk          => i_clk_hdmi,
            i_h            => hdmi_h,
            i_v            => hdmi_v,
            i_hs_0         => hdmi_hs_0,
            i_vs_0         => hdmi_vs_0,
            i_rate         => hdmi_rate,
            i_rgb_1        => hdmi_rgb_1,
            i_de_1         => hdmi_de_1,
            i_hs_1         => hdmi_hs_1,
            i_vs_1         => hdmi_vs_1,
            i_sample_valid => sample_valid,
            i_sample_l     => hdmi_l,
            i_sample_r     => hdmi_r,
            o_tmds_r       => o_tmds_r,
            o_tmds_g       => o_tmds_g,
            o_tmds_b       => o_tmds_b
         );

         audio : entity work.shell_audio
         port map (
            i_clk      => i_clk_core(0),
            i_audio_l  => audio_l,
            i_audio_r  => audio_r,
            i_audio_s  => audio_s,
            i_clk_hdmi => i_clk_hdmi,
            o_valid    => sample_valid,
            o_l        => sample_l,
            o_r        => sample_r
         );

         process (i_clk_hdmi)
         begin
            if rising_edge(i_clk_hdmi) then
               if sample_valid = '1' then
                  dac_l <= sample_l;
                  dac_r <= sample_r;
               end if;
            end if;
         end process;

         dac_left : entity work.shell_audio_dac
         port map (i_clk => i_clk_hdmi, i_sample => dac_l, o_pin => pin_l);

         dac_right : entity work.shell_audio_dac
         port map (i_clk => i_clk_hdmi, i_sample => dac_r, o_pin => pin_r);
      end generate;

      gen_hdmi_video : if not HDMI_AUDIO generate
         hdmi_out : entity work.shell_hdmi_video_out
         port map (
            i_clk    => i_clk_hdmi,
            i_h      => hdmi_h,
            i_v      => hdmi_v,
            i_rate   => hdmi_rate,
            i_rgb_1  => hdmi_rgb_1,
            i_de_1   => hdmi_de_1,
            i_hs_1   => hdmi_hs_1,
            i_vs_1   => hdmi_vs_1,
            o_tmds_r => o_tmds_r,
            o_tmds_g => o_tmds_g,
            o_tmds_b => o_tmds_b
         );
      end generate;

   end generate;

   gen_dvi : if HDMI_OUT and VIDEO_DIRECT generate
      dvi : entity work.shell_dvi
      port map (
         i_clk       => i_clk_core(0),
         i_ce_pix    => ce_pix,
         i_r         => mix_r,
         i_g         => mix_g,
         i_b         => mix_b,
         i_hsync     => hsync,
         i_vsync     => vsync,
         i_hblank    => hblank,
         i_vblank    => vblank,
         i_clk_pixel => i_clk_hdmi,
         o_tmds_r    => o_tmds_r,
         o_tmds_g    => o_tmds_g,
         o_tmds_b    => o_tmds_b
      );
   end generate;

   -- whole frames in the SRAM, which the core has a share of. The label ends as
   -- the one of the port alone, for the constraint files.
   store_gen_sram : if FRAME_STORE generate
      signal rgb       : std_logic_vector(23 downto 0);
      signal menu_req  : std_logic := '0';
      signal hdmi_h    : natural range 0 to HDMI_H_TOTAL - 1;
      signal hdmi_v    : natural range 0 to HDMI_V_TOTAL - 1;
      signal hdmi_hs_0 : std_logic;
      signal hdmi_vs_0 : std_logic;
      signal hdmi_rgb  : std_logic_vector(23 downto 0);
      signal hdmi_de   : std_logic;
      signal hdmi_hs_1 : std_logic;
      signal hdmi_vs_1 : std_logic;
      signal st_req    : std_logic;
      signal st_urgent : std_logic;
      signal st_we     : std_logic;
      signal st_addr   : std_logic_vector(20 downto 0);
      signal st_din    : std_logic_vector(15 downto 0);
      signal st_start  : std_logic;
      signal st_read   : std_logic;
      signal p_ready   : std_logic;
      signal p_req     : std_logic;
      signal p_we      : std_logic;
      signal p_addr    : std_logic_vector(20 downto 0);
      signal p_be      : std_logic_vector(1 downto 0);
      signal p_din     : std_logic_vector(15 downto 0);
      signal p_done    : std_logic;
      signal p_dout    : std_logic_vector(15 downto 0);
   begin
      rgb <= r & g & b;

      -- a register of its own, so this synchroniser does not share its input
      -- with the core's
      process (i_clk_shell)
      begin
         if rising_edge(i_clk_shell) then
            menu_req <= mcu_control(0) or mcu_note;
         end if;
      end process;

      store : entity work.shell_store
      port map (
         i_clk      => i_clk_core(0),
         i_ce_pix   => ce_pix,
         i_index    => pix_index,
         i_rgb      => rgb,
         i_hblank   => hblank,
         i_vblank   => vblank,
         i_clk_ram  => i_clk_core(SRAM_CLOCK),
         o_req      => st_req,
         o_urgent   => st_urgent,
         o_we       => st_we,
         o_addr     => st_addr,
         o_din      => st_din,
         i_start    => st_start,
         i_read     => st_read,
         i_dout     => p_dout,
         i_hud_open => menu_req,
         i_mcu_clk  => i_clk_shell,
         i_mcu_we   => hud_we,
         i_mcu_addr => hud_addr,
         i_mcu_data => hud_data,
         i_clk_hdmi => i_clk_hdmi,
         o_h        => hdmi_h,
         o_v        => hdmi_v,
         o_hs_0     => hdmi_hs_0,
         o_vs_0     => hdmi_vs_0,
         o_rgb_1    => hdmi_rgb,
         o_de_1     => hdmi_de,
         o_hs_1     => hdmi_hs_1,
         o_vs_1     => hdmi_vs_1
      );

      share : entity work.shell_sram_share
      port map (
         i_clk        => i_clk_core(SRAM_CLOCK),
         o_core_ready => sram_ready,
         i_core_req   => sram_req,
         i_core_we    => sram_we,
         i_core_addr  => sram_addr,
         i_core_be    => sram_be,
         i_core_din   => sram_din,
         o_core_done  => sram_done,
         o_core_dout  => sram_dout,
         i_req        => st_req,
         i_urgent     => st_urgent,
         i_we         => st_we,
         i_addr       => st_addr,
         i_din        => st_din,
         o_start      => st_start,
         o_read       => st_read,
         i_ram_ready  => p_ready,
         o_ram_req    => p_req,
         o_ram_we     => p_we,
         o_ram_addr   => p_addr,
         o_ram_be     => p_be,
         o_ram_din    => p_din,
         i_ram_done   => p_done,
         i_ram_dout   => p_dout
      );

      sram : entity work.shell_sram
      generic map (BOARD => BOARD)
      port map (
         i_clk   => i_clk_core(SRAM_CLOCK),
         o_ready => p_ready,
         i_req   => p_req,
         i_we    => p_we,
         i_addr  => p_addr,
         i_be    => p_be,
         i_din   => p_din,
         o_done  => p_done,
         o_dout  => p_dout,
         o_a     => ram_a,
         o_d     => ram_d,
         o_d_oe  => ram_d_oe,
         i_d     => i_board.ram_data_i,
         o_ce_n  => ram_ce_n,
         o_lb_n  => ram_lb_n,
         o_ub_n  => ram_ub_n,
         o_oe_n  => ram_oe_n,
         o_we_n  => ram_we_n
      );

      -- the same sound and coding as in gen_hdmi
      gen_audio : if HDMI_AUDIO generate
         signal sound_req    : std_logic := '1';
         signal sound        : std_logic;
         signal hdmi_l       : std_logic_vector(15 downto 0);
         signal hdmi_r       : std_logic_vector(15 downto 0);
         signal sample_valid : std_logic;
         signal sample_l     : std_logic_vector(15 downto 0);
         signal sample_r     : std_logic_vector(15 downto 0);
         signal dac_l        : std_logic_vector(15 downto 0) := (others => '0');
         signal dac_r        : std_logic_vector(15 downto 0) := (others => '0');
      begin
         process (i_clk_shell)
         begin
            if rising_edge(i_clk_shell) then
               sound_req <= mcu_settings(2);
            end if;
         end process;

         sound_sync : entity work.shell_sync
         generic map (INIT => '1')
         port map (i_clk => i_clk_hdmi, i_level => sound_req, o_level => sound);

         hdmi_l <= sample_l when sound = '1' else (others => '0');
         hdmi_r <= sample_r when sound = '1' else (others => '0');

         hdmi_out : entity work.shell_hdmi_out
         port map (
            i_clk          => i_clk_hdmi,
            i_h            => hdmi_h,
            i_v            => hdmi_v,
            i_hs_0         => hdmi_hs_0,
            i_vs_0         => hdmi_vs_0,
            i_rate         => rate_2,
            i_rgb_1        => hdmi_rgb,
            i_de_1         => hdmi_de,
            i_hs_1         => hdmi_hs_1,
            i_vs_1         => hdmi_vs_1,
            i_sample_valid => sample_valid,
            i_sample_l     => hdmi_l,
            i_sample_r     => hdmi_r,
            o_tmds_r       => o_tmds_r,
            o_tmds_g       => o_tmds_g,
            o_tmds_b       => o_tmds_b
         );

         audio : entity work.shell_audio
         port map (
            i_clk      => i_clk_core(0),
            i_audio_l  => audio_l,
            i_audio_r  => audio_r,
            i_audio_s  => audio_s,
            i_clk_hdmi => i_clk_hdmi,
            o_valid    => sample_valid,
            o_l        => sample_l,
            o_r        => sample_r
         );

         process (i_clk_hdmi)
         begin
            if rising_edge(i_clk_hdmi) then
               if sample_valid = '1' then
                  dac_l <= sample_l;
                  dac_r <= sample_r;
               end if;
            end if;
         end process;

         dac_left : entity work.shell_audio_dac
         port map (i_clk => i_clk_hdmi, i_sample => dac_l, o_pin => pin_l);

         dac_right : entity work.shell_audio_dac
         port map (i_clk => i_clk_hdmi, i_sample => dac_r, o_pin => pin_r);
      end generate;

      gen_video : if not HDMI_AUDIO generate
         hdmi_out : entity work.shell_hdmi_video_out
         port map (
            i_clk    => i_clk_hdmi,
            i_h      => hdmi_h,
            i_v      => hdmi_v,
            i_rate   => rate_2,
            i_rgb_1  => hdmi_rgb,
            i_de_1   => hdmi_de,
            i_hs_1   => hdmi_hs_1,
            i_vs_1   => hdmi_vs_1,
            o_tmds_r => o_tmds_r,
            o_tmds_g => o_tmds_g,
            o_tmds_b => o_tmds_b
         );
      end generate;
   end generate;

   gen_no_hdmi : if not HDMI_OUT generate
      o_tmds_r <= (others => '0');
      o_tmds_g <= (others => '0');
      o_tmds_b <= (others => '0');
   end generate;

   -- without HDMI audio the DACs take the core's audio, on its own clock
   gen_core_dac : if not HDMI_AUDIO generate
      signal dac_l : std_logic_vector(15 downto 0) := (others => '0');
      signal dac_r : std_logic_vector(15 downto 0) := (others => '0');
   begin
      -- signed, as shell_audio_dac takes it: AUDIO_S = 0 is unsigned
      process (i_clk_core(0))
      begin
         if rising_edge(i_clk_core(0)) then
            dac_l <= (not audio_s xor audio_l(15)) & audio_l(14 downto 0);
            dac_r <= (not audio_s xor audio_r(15)) & audio_r(14 downto 0);
         end if;
      end process;

      dac_left : entity work.shell_audio_dac
      port map (i_clk => i_clk_core(0), i_sample => dac_l, o_pin => pin_l);

      dac_right : entity work.shell_audio_dac
      port map (i_clk => i_clk_core(0), i_sample => dac_r, o_pin => pin_r);
   end generate;

   ------------------------------------------------------------------
   -- pins
   ------------------------------------------------------------------

   process (pin_l, pin_r, joysel, joyp7, rows_oe, card_cs_n, sd_card, card_sclk, card_mosi,
            ps2_low, ram_a, ram_d, ram_d_oe, ram_ce_n, ram_lb_n, ram_ub_n, ram_oe_n, ram_we_n)
   begin
      o_board             <= BOARD_OUT_IDLE;
      o_board.ram_addr    <= ram_a;
      o_board.ram_data_o  <= ram_d;
      o_board.ram_data_oe <= ram_d_oe;
      o_board.ram_ce_n    <= ram_ce_n;
      o_board.ram_lb_n    <= ram_lb_n;
      o_board.ram_ub_n    <= ram_ub_n;
      o_board.ram_oe_n    <= ram_oe_n;
      o_board.ram_we_n    <= ram_we_n;
      o_board.ps2_clk_oe  <= ps2_low(3);   -- open drain: the level is always 0
      o_board.ps2_data_oe <= ps2_low(2);
      o_board.ps2_pin6_oe <= ps2_low(1);
      o_board.ps2_pin2_oe <= ps2_low(0);
      o_board.sd_cs0_n    <= card_cs_n or sd_card;
      o_board.sd_cs1_n    <= card_cs_n or not sd_card;
      o_board.sd_sclk     <= card_sclk;
      o_board.sd_mosi     <= card_mosi;
      o_board.audioext_l  <= pin_l;
      o_board.audioext_r  <= pin_r;
      o_board.joysel      <= joysel;
      o_board.joyp7       <= joyp7;
      o_board.keyb_row_o  <= (others => '0');
      o_board.keyb_row_oe <= rows_oe;
   end process;

end architecture;
