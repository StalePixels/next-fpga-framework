# Video and audio

## Video

`core.ini` `[video]` `vga` and `hdmi` choose the outputs. Without VGA there is no scan doubler, the colour pins are black and both syncs are high. Without HDMI there is no line buffer, encoder, serialiser or HDMI clock, and the board top releases the HDMI pins.

The VGA port is RGB333: the shell takes the top three bits of each channel and sends black during HBlank and VBlank. Issue 2 and Issue 4 drive three resistor-ladder bits per channel. Issue 5 drives an ADV7125 DAC: the shell widens each channel to 8 bits by repeating its three bits.

### The kinds of output

`[video] timing` chooses how the core's picture reaches the display:

| | `adapted` | `direct` | `stored` |
|---|---|---|---|
| For | cores with one fixed timing, such as arcade cores, or two, such as consoles for 60 and 50 Hz | cores with timings made for a monitor, also when they change while the core runs, such as a PC with a VGA card | the same cores, for a display that does not take their timings, or with sound over HDMI |
| On the HDMI connector | HDMI: 720 × 480 or 720 × 576, the CEA-861 modes, at the core's frame rate | DVI: the core's own pixels, lines, syncs and pixel clock | HDMI: 640 × 480 at 60 Hz, a CEA-861 mode, always |
| On VGA | the core's picture, through the scan doubler when its lines are too slow for a monitor | the same timing as on DVI | the core's own timing |
| Core timings | one or two, given in `core.ini`, that the line buffer can hold | any, from a 25 MHz pixel rate up. VGA alone takes slower ones too. | any |
| Colours | 24 bits | 24 bits | 24 bits, of 256 numbers |
| Sound over the HDMI connector | yes, with `[audio] hdmi` | no: DVI has none | yes, with `[audio] hdmi` |
| SRAM | none | none | 640 KB, and part of its time |
| Size on the KS1 | 1,860 LUTs, 17 block RAMs, 2 PLLs, 1 DCM. With HDMI audio 2,320 LUTs. | 1,470 LUTs, 10 block RAMs, 1 PLL, no DCM | 3,500 LUTs, 18 block RAMs, 2 PLLs, 1 DCM. With HDMI audio 4,000 LUTs. |

The sizes are whole builds of one small core with a 640 × 480 picture, on both VGA and the HDMI connector. For `stored` the core has the ports it needs too. An `adapted` core of 512 visible pixels or fewer needs 3 block RAMs less ([Size on Issue 2](reference.md#size-on-issue-2)).

`direct` changes nothing in the core's timing, so the display must take it. If it cannot, it shows no picture, and the shell does not step in.

#### More than one kind in a release

A core can come in more than one kind, and the user takes the one that suits their display. Build the core once for each kind, with an overlay in the core's folder. For a `core.ini` with `timing = adapted`, `direct.ini` is:

```
[video]
timing = direct

[audio]
hdmi = no
```

```
python3 tools/shelltool.py prepare cores/mycore
xtclsh shell/boards/issue2/build.tcl cores/mycore
python3 tools/shelltool.py prepare cores/mycore direct.ini
xtclsh shell/boards/issue2/build.tcl cores/mycore
```

The names differ, so `build/out/` then has both bitstreams, `core.bit` and `core-direct.bit`. Everything else in the folder serves both. A `stored` build works in the same way: with `index = yes`, `frames` and `[sram]` in `core.ini`, its overlay is `timing = stored` alone.

The Next's firmware loads one name for each board from `/machines/<dir>/`: `core.bit` on the KS1, `core2.bit` on the KS2 and `core3.bit` on the KS3. To use another kind, the user renames the one that is there, for example to `core-adapted.bit`, and then renames `core-direct.bit` to `core.bit`, or the KS2 or KS3 file in the same way. The other names can stay in the folder.

### Direct

- **Any timing.** The shell counts no pixels and no lines for the output. A new timing goes out from its first pixel, and the pixel clock stays the same.
- **The core gives the sync polarity.** `HSync` and `VSync` go to VGA and DVI at the levels the core drives. A VGA monitor tells 350, 400 and 480 lines apart by the polarity: positive HSync and negative VSync for 350, the reverse for 400, both negative for 480. Outside a pulse the core holds the opposite level.
- **The `scandoubler` setting does nothing.** There is no scan doubler in the build. The core still gets the setting on `settings`.
- **`ce_pix` has to come at the same interval always**, also when the core changes its timing or is in reset: each pixel lasts one pixel clock.
- **The pixel rate is 25 MHz or more.** A DVI receiver has to lock to clocks from 25 MHz up, and may take a clock under 22.5 MHz as a link that is off (DVI 1.0, sections 3.3.1 and 2.3.1). HDMI has the same 25 MHz limit (HDMI 1.4, section 6.4). VGA has none.
- **Blanking of more than 128 pixels** has to come at least every 50 ms, for the receiver to find the start of each symbol (DVI 1.0, section 3.3.2). A vertical blanking of one whole line does that.
- **The coding is DVI 1.0.** Colour goes out at 8 bits a channel while the core shows a pixel, and the two syncs while it blanks. There are no data islands, so no audio and no InfoFrame. HDMI is backward compatible with DVI 1.0 (CEA-861-D, section 6).
- **The signal is the core's.** When the core stops its video, in reset for example, both outputs stop.

### Stored

The shell keeps the core's last frames in the SRAM. HDMI shows them at a rate of its own, 60 Hz, so the display never sees a change of timing.

- **Every picture on HDMI is one whole frame of the core**, with every pixel and colour that the core sent. When the core is faster than 60 Hz, some of its frames are left out. When it is slower, some show twice. During a change of timing the last whole frame stays.
- **The picture is in the middle of 640 × 480.** One of 320 pixels or fewer shows twice as wide, and one of 240 lines or fewer twice as high. Of a line of more than 640 pixels, or a frame of more than 480 lines, evenly spaced ones are left out.
- **VGA has the core's own timing**, as with `direct`: the same rules for `HSync`, `VSync` and `ce_pix`, and no scan doubler.
- **`pix_index` is the number of the pixel's colour**, 0 to 255, beside `R`, `G` and `B`. The shell stores the numbers, and learns the colour of each one from the pixels, so the core has no palette to send. A core can number its colours as it likes: numbers below 16 for a picture of 16 colours take half the SRAM time of larger ones.
- **A number has one colour in each line.** It can have another in the next line, so changes of the palette on the way down the picture are exact. When it changes inside a line, that line has the last colour on HDMI. VGA shows the change as it is.
- **`HBlank` is on every line, and lasts 10 pixels or more. `VBlank` lasts two lines or more.** The first clock is 2 or more times `pixel_rate`.
- **The first frame after a change of the line's width is left out**, and so is one in which it changes.

#### SRAM space

`stored` is for boards with 2 MB of SRAM or more. The frames take 640 KB, from `[video] frames`, and the core leaves that range alone. The tool cannot see how much SRAM is fitted: with a `frames` range that a board does not have, the picture is wrong on that board. A KS1 can have 1 MB.

#### SRAM time

The shell packs each line before it writes it. Parts that are the same as in the line above, areas of one colour and text take almost nothing, and pixels that the core shows twice are stored once. Frames that are not needed are not written: while the picture stands still only every 32nd, and only every second one of a picture that takes 192 KB or more.

The share of the port's time, at 100 MHz, for frames of 69 Hz with 400 lines and 59 Hz with 480:

| Picture | Reads | Writes | Together | While it stands still |
|---|---|---|---|---|
| 80-column text, half of the cells filled | 2% | 3% | 5% | 2% |
| 80-column text, every cell, in 15 colours | 6% | 8% | 15% | 7% |
| 320 × 200 in 256 colours, games | 2 to 5% | 3 to 6% | 6 to 10% | 3 to 5% |
| 320 × 200 in 256 colours, the most | 6% | 8% | 14% | 6% |
| 640 × 480 in 16 colours, a desktop | 1 to 3% | 1 to 4% | 2 to 7% | 1 to 3% |
| 640 × 480 in 16 colours, the most | 14% | 18% | 32% | 15% |
| 640 × 480 in 256 colours, a desktop | 1% | 2% | 3% | 1% |
| 640 × 480 in 256 colours, a photo | 23% | 15%, every second frame | 38% | 24% |
| 640 × 480 in 256 colours, the most | 28% | 18%, every second frame | 46% | 29% |

"The most" is a picture of random pixels, new in each frame. A frame that is written takes twice the 18% for as long as the core sends it.

#### The core's SRAM port

The port works as in [SRAM](memory-sd.md#sram), and waits longer:

- **A request waits for four accesses of the shell at most**, after the core's own that still runs. At 100 MHz that is 160 ns. Without a request of the core the shell uses the port as it needs it.
- HDMI gets its words first. It has them also when the core asks for the port in every clock.
- When there is not enough time to write a whole frame, the shell leaves that frame out, and HDMI shows the one before again. `clocks.txt` gives the accesses that the port has for the frames beside a core that always writes, and what the largest pictures need. At 100 MHz and 150 MHz new frames keep coming also beside such a core. When the port has fewer than the pictures need, as at 50 MHz, a large picture that keeps changing can stand still while the core uses the port all the time.
- The tool stops with an error when the `[sram]` clock is too slow for HDMI itself.

### Adapted on VGA

A core with a line rate, `pixel_rate` / `h_total`, of 30 kHz or more is ready for a VGA monitor, such as one that turns an upright game's picture. VGA carries it as it is, and there is no scan doubler in the build.

A slower core gets the scan doubler, which follows the Next's `scandoubler` setting (see [Machine settings](memory-sd.md#machine-settings)). When on, it stores each line and sends it twice at twice the pixel rate, so 15 kHz video leaves the VGA port at 31 kHz with the same frame rate. A line holds up to 1024 pixels, blanking included. When off, the VGA port carries the core's video at its own line rate. VGA syncs are active low.

### Adapted on HDMI

HDMI carries full 24-bit colour. It is in HDMI coding: each active line starts with a video preamble and guard band. With HDMI audio on, each line has a data island in its horizontal blanking. With HDMI audio off, each line has a shorter one, and the audio in it is silence. The output has the CEA-861 structure: 720 × 480 active in 858 × 525 total for cores of 55 Hz or more, and 720 × 576 in 864 × 625 for slower ones. Both modes have negative syncs.

- The core's visible pixels go into a line buffer in block RAM. It holds four lines of 512 pixels, or of 1024 for a core with a visible width above 512.
- **A core with a timing that four lines cannot hold** sets `[video] buffer_lines`. The tool refuses a number that is too small. An arcade board of 512 × 284 at 8 MHz, 55 Hz, with 256 visible lines, needs `hdmi_mode = 576p` and 26 lines: each of its lines lasts 2.2 HDMI lines and shows on two.
- With a `buffer_lines` other than 4, a line of the buffer has exactly `h_visible` pixels. The buffer comes in banks of 2048 pixels, and each bank takes one 18 Kbit block RAM for every 9 bits of a pixel. 26 lines of 384 pixels take 10 with `colour_bits = 5`, and 15 with 8.
- `colour_bits` drops the low bits of each colour on HDMI, and fills them again from the top ones, so black and full white stay. Set it to what the core's palette has. VGA does not change.
- Each core line shows on a whole number of HDMI lines, centred vertically.
- Across the 720 active pixels, each HDMI pixel shows the nearest core pixel to its left, so the picture fills the width. A core line of more than 720 pixels loses some of them.
- The HDMI frame waits in its back porch for each core frame. Its pixel clock runs a few parts per million fast, so the wait adds a few pixels to one blanking line, and each HDMI frame lasts exactly one core frame. The refresh rate is the core's frame rate.
- When the picture starts well down the HDMI frame, as 200 lines do in 480, the HDMI frame waits for a line before the core's first visible one. The shell counts HBlank to find it, so HBlank must come on every line, VBlank included. The tool picks the line, and `clocks.txt` and `shell_video_pkg.vhd` give the result.
- When a core frame starts away from the wait point, at power-on or after a core restarts its video, the next HDMI frame starts early and is then locked.
- When no core frame comes within 60 pixels of waiting, the HDMI frame carries on, so the display keeps a signal while a core is held in reset. The wait is short so that a core frame twice as long as it should be, which a CGA gives while a BIOS sets the mode, changes only the length of a blanking line. Each HDMI frame still has all its lines.

#### Two refresh rates

A core with a `[video2]` section in `core.ini` has two timings, and changes between them while it runs. A core of 342 × 262 and 342 × 313, for a console with 60 and 50 Hz games:

```
[video]
pixel_rate = 5.3572
h_total = 342
v_total = 262
h_visible = 288
v_visible = 240

[video2]
v_total = 313
```

`core_top` then has two more ports, on `clk(0)`:

- `video_2`: the core drives it to 1 while it sends the second timing. It changes at the start of VBlank. When it changes later in VBlank, the HDMI signal can take one more frame to follow.
- `rate_choice`: what the user asks for in the HUD menu. `00` leaves it to the core, `01` asks for the first timing and `10` for the second. A core that follows it changes when it can, and shows on `video_2` what it did.

What the core does at `00` is its own business. The Next's `50_60hz` setting ([Machine settings](memory-sd.md#machine-settings)) or a mark in a game file can decide it.

The menu gets the item **Speed**, with the present rate beside it. The tool writes the two rates to `shell.cfg` in whole Hz for it. Changing the rate there needs no reset. Loading a file or a game puts the choice back to `00`.

On HDMI, each timing has its own mode by its own frame rate, 480p from 55 Hz up and 576p below, with its own sync positions, picture place and AVI InfoFrame:

- The HDMI pixel clock is the one that the first timing needs, for both. It never changes, and neither does the rate of the HDMI audio. So give the timing that matters most as the first.
- The first timing has the standard line length. A line of the second has as many whole pixels as fit in the core's frame, and the first lines of the frame have one more pixel each until the frame is full. At 342 × 313 that is 861 pixels in place of 864, with 8 longer lines. `clocks.txt` gives the numbers.
- The display sees another mode after a change, and most need a moment for that. The first frame after it can be a short one. HDMI is locked to the core again by the second frame of the new timing.
- When a core frame comes at any other place than the end of the wait, the HDMI frame starts again after the data island or the preamble it is in. A line of the picture can be cut, but never a packet.

VGA and the scan doubler follow the core's timing by themselves, and the HUD stays where it is.

The tool stops with an error for a second timing that does not work:

- A line of the second timing needs 814 pixels or more of the HDMI clock, to have room for the picture, HSync, the data island and the video preamble. The error gives the number it would get.
- The line buffer has to hold each of the two timings. With four lines and a picture of 240 lines, each shown on two HDMI lines, that means 261 to 264 lines for a frame in 480p and 311 to 314 for one in 576p.
- With HDMI audio off, a long line leaves too little time for the packets of silence.
- Both timings have lines below 30 kHz, or both above. One scan doubler setting serves both.

### The packets of adapted HDMI

With HDMI audio on, each data island holds two packets. The first carries up to four audio samples, or is a null packet. The second carries audio clock regeneration (N and CTS) about once a millisecond, the AVI InfoFrame and the audio InfoFrame once a frame each, or a null packet. The AVI InfoFrame gives RGB, full range, 4:3 and the CEA video code (2 for 480p, 17 for 576p). The audio InfoFrame gives two channels.

With HDMI audio off, each data island holds one packet: an audio sample packet, audio clock regeneration, one of the two InfoFrames, or a null packet. A display then gets the same kinds of packet as with HDMI audio on. Every audio sample is zero, and nothing of the core's audio reaches HDMI. Each audio sample packet has four samples, and twelve of them go out every CTS pixel clocks, which is the 48 kHz that N and CTS describe.

Every packet in the second slot is constant for a build. The tool encodes each one, BCH parity included, into a 128-entry table in `shell_packets_pkg`, and the shell reads it out pixel by pixel. The four different audio sample packets of silence are in a second table. With HDMI audio on, the shell builds the audio sample packet itself, whose header, samples, channel status and parity depend on the samples.

## Audio

The analogue outputs carry the core's audio in every build. They come from a first-order delta-sigma DAC per channel, through the board's RC filter. The internal speaker pin stays at its idle level.

Without HDMI audio, the DACs take `AUDIO_L` and `AUDIO_R` on every `clk(0)`, at whatever rate the core changes them.

With HDMI audio, the shell sends the core's audio at 48 kHz to HDMI and to the DACs, which then run on the HDMI pixel clock.

- Each output sample is a request from the HDMI side to the core side, at the rate HDMI audio uses, f_pixel × N / (128 × CTS).
- Without the converter, the shell takes `AUDIO_L` and `AUDIO_R` once per core sample, at a fixed point in the core's own timing, into a four-sample queue kept two deep, and each request takes the next. This rate and a core's own 48 kHz differ by a few parts per million. When that difference adds up to a whole sample, one sample repeats (queue empty) or drops (queue full): for Kitchen Sink, about every 2 to 5 seconds.
- With the converter, the shell takes `AUDIO_L` and `AUDIO_R` at the core's sample rate and gives each request the straight line between the last two of those samples. The output runs one core sample behind.
- HDMI audio is 2-channel 16-bit PCM in IEC 60958 frames, with consumer channel status for 48 kHz.
- The Next's `hdmisound` setting 0 mutes HDMI audio: the samples sent are zero. The analogue outputs keep the audio.
