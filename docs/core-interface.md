# Core interface

## The core interface

The shell instantiates an entity called `core_top`:

```vhdl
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
      AUDIO_S : out std_logic;

      joystick_0 : in  std_logic_vector(31 downto 0);
      joystick_1 : in  std_logic_vector(31 downto 0);
      ps2_key    : in  std_logic_vector(10 downto 0);
      keyb_row   : out std_logic_vector(7 downto 0);
      keyb_col   : in  std_logic_vector(6 downto 0);
      nmi_press  : in  std_logic;
      settings   : in  std_logic_vector(4 downto 0);

      ioctl_download : in  std_logic;
      ioctl_index    : in  std_logic_vector(7 downto 0);
      ioctl_addr     : in  std_logic_vector(26 downto 0);
      ioctl_dout     : in  std_logic_vector(7 downto 0);
      ioctl_wr       : in  std_logic;
      ioctl_wait     : out std_logic
   );
end entity;
```

Every core has these ports. All are synchronous to `clk(0)`, whatever other clocks the core has.

| Port | Meaning |
|---|---|
| `clk` | The clocks of `[clocks]`, in order. They run before `reset` goes low. |
| `reset` | 1 while the clocks start, for 2 ms after a short press of RESET, for 20 ms after the HUD's Reset core, while a game file or a picked file loads, and after a load that failed until one works |
| `ce_pix` | 1 for one clock in every (`clk(0)` rate / `pixel_rate`) |
| `R`, `G`, `B` | Colour. A core with fewer bits ties the low bits to 0. |
| `HSync`, `VSync` | Active high. With `timing = direct` or `stored`, the levels the display gets. |
| `HBlank`, `VBlank` | 1 outside the visible part, which `core.ini` gives for `adapted`. The first visible line after VBlank starts the core's frame for HDMI. |
| `AUDIO_L`, `AUDIO_R` | The audio, signed when `AUDIO_S` is 1 and unsigned when it is 0 |
| `joystick_0`, `joystick_1` | The left and right pad ([Pads](input.md#pads)) |
| `ps2_key` | The `event` view |
| `keyb_row`, `keyb_col` | The `matrix` view |
| `nmi_press` | 1 for 20 ms after NMI alone, with `nmi = core` |
| `settings` | The Next's machine settings ([Machine settings](memory-sd.md#machine-settings)) |
| `ioctl_*` | The download port ([Game files](hud-files.md#game-files), [File picker](hud-files.md#file-picker)) |

The core does not wait for the SD card: `reset` goes low as soon as the clocks run, and the machine settings come later.

A core that asks for a part has the part's ports too. A core that does not ask for it leaves them out:

```vhdl
      -- [core] save, on clk(0)
      ioctl_upload     : in  std_logic;
      ioctl_rd         : in  std_logic;
      ioctl_din        : out std_logic_vector(7 downto 0);
      ioctl_upload_req : out std_logic;

      -- [video] index = yes, on clk(0), with R, G and B
      pix_index  : out std_logic_vector(7 downto 0);

      -- [video2], on clk(0)
      video_2     : out std_logic;
      rate_choice : in  std_logic_vector(1 downto 0);

      -- [sram], on the clock it names
      sram_ready : in  std_logic;
      sram_req   : out std_logic;
      sram_we    : out std_logic;
      sram_addr  : out std_logic_vector(20 downto 0);
      sram_be    : out std_logic_vector(1 downto 0);
      sram_din   : out std_logic_vector(15 downto 0);
      sram_done  : in  std_logic;
      sram_dout  : in  std_logic_vector(15 downto 0);

      -- [sd] core = yes
      sd_grant : in  std_logic;
      sd_cs_n  : out std_logic;
      sd_sclk  : out std_logic;
      sd_mosi  : out std_logic;
      sd_miso  : in  std_logic;

      -- [input] mouse = yes
      ps2_b_clk_i   : in  std_logic;
      ps2_b_dat_i   : in  std_logic;
      ps2_b_clk_low : out std_logic;
      ps2_b_dat_low : out std_logic
```

[Saved memory](saved-memory.md) has `ioctl_upload` to `ioctl_upload_req`. `pix_index` is like `R`, `G` and `B` ([Stored](video-audio.md#stored)), and [Two refresh rates](video-audio.md#two-refresh-rates) has `video_2` and `rate_choice`. The ports of the other parts have their own clock and their own reset behaviour:

| Ports | Clock | On a core reset |
|---|---|---|
| `sram_*` | the clock `[sram]` names | An access that has started finishes |
| `sd_grant` | `clk(0)` | Does not change |
| `sd_cs_n`, `sd_sclk`, `sd_mosi` | the core's choice | The core's own |
| `sd_miso`, `ps2_b_clk_i`, `ps2_b_dat_i` | none: straight from the pins | |
| `ps2_b_clk_low`, `ps2_b_dat_low` | the core's choice | The core's own |

See [SRAM](memory-sd.md#sram), [SD card](memory-sd.md#sd-card) and [Mouse port](input.md#mouse-port).

## Board pins

Every pin of each board is a port of its board top, with the name it has in the pin file, and reaches the inner shell. Inputs, and the input side of each bidirectional pin, go in through one record (`board_in_t`). Outputs come out through another (`board_out_t`), both in `shell_pins_pkg.vhd`. The board tops map the records onto each board's pins. An input a board does not have reads as 0. An output the shell does not use yet sits at the level it has when its function is inactive: chip selects and strobes high, shared and open-drain lines released to high-Z.

On Issue 4 and 5, `XADC_VP` and `XADC_VN` are not ports: they are dedicated analogue pins that only an XADC primitive can use.

`ps2_clk_io` and `ps2_data_io` have an explicit `IOBUF` each in the board tops, and on Issue 2 the second PS/2 pair has too. The shell reads them and may never drive them: with the output held off, ISE cannot find the pad net of an inferred buffer by name. The other bidirectional pins are inferred, so an input side nothing reads is trimmed.

## RESET

The HUD menu's Reset core and Exit to Next do the same as these.

- A press of under one second resets the core when the button is released.
- A hold of one second or more reboots the FPGA from flash slot 0, the anti-brick core, when the button is released.

The button passes a debounce filter, so an action follows release by about 80 ms. The reboot sends the FPGA's IPROG command with flash address 0, through `ICAP_SPARTAN6` on Issue 2 (`shell_reboot_s6`) and `ICAPE2` on Issue 4 and 5 (`shell_reboot_a7`).
