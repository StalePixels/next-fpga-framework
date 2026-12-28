# Input

### Pads

`shell_pads` reads both pad ports, into `joystick_0` (left port) and `joystick_1` (right port). It reads 3-button and 6-button Megadrive pads, and Atari-style joysticks with one or two buttons (Kempston and Sinclair type) as directions and fire. Each port is read once in about 6 ms. One bit per button, '1' = pressed:

| Bit | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Megadrive | right | left | down | up | B | C | A | Start | Y | Z | X | Mode |
| Atari | right | left | down | up | fire | second fire | | | | | | |

Bits 31 to 12 are 0.

### Keyboard

The matrix keyboard and a PS/2 keyboard feed one key-state table. A key is numbered by its PS/2 scan code set 2 code, plus 256 for codes after E0: bits 8 to 0 of MiSTer's `ps2_key`. A key is down while it is down on either keyboard. Each matrix position has the number of the PS/2 key the ZX Spectrum Next core pairs it with: CAPS SHIFT is left Shift, SYMBOL SHIFT left Ctrl, EXTEND left Alt, GRAPH right Alt (`symbols = yes` changes these three), TRUE VIDEO Tab, INV VIDEO `\`, BREAK Esc, EDIT `` ` ``, DELETE Backspace, and the cursor keys, CAPS LOCK and `;` `"` `,` `.` their PS/2 keys. `shell/common/shell_keys_pkg.vhd` has the full map.

Combos: with NMI held, the digits 1 to 9 and 0 on the matrix give F1 to F10. While NMI is held as the modifier, neither NMI nor the digit reaches the table; the function key goes up when either key is released, whichever is first.

`core.ini` `[input] nmi`: with `core`, NMI pressed and released alone gives `nmi_press`, high for 20 ms. With `shell`, the shell keeps it and `nmi_press` stays 0.

The matrix is scanned every 5 ms, and a key changes when two scans agree. The Next's `ps2` setting gives the PS/2 keyboard's pins ([PS/2 ports](#ps2-ports)).

The keyboard path is in every bitstream, whatever views the core uses: the HUD menu reads the arrow keys, Enter, Space and Esc from the table.

### Views

`core.ini` `[input] views` lists the views the core uses. A view that is not listed is not in the bitstream.

- `matrix`: the Next's 8 × 7 matrix, as the core reads a keyboard. The core drives `keyb_row` low for the rows it reads; `keyb_col` reads low for each column with a key down in a selected row. Columns 0 to 4 are the Spectrum keys, 5 and 6 the Next's extra keys. Without the view, `keyb_col` reads all 1.
- `event`: `ps2_key` in MiSTer's format: bit 10 changes at each event, bit 9 is 1 for down, bits 8 to 0 are the key number. Without the view, `ps2_key` is 0.
- `pad`: keyboard keys merged into `joystick_0`: the arrow keys (the Next's own and PS/2) on bits 0 to 3, Space on bit 4.

### PC symbols

With `core.ini` `[input] symbols = yes`, the matrix keyboard gives the `event` view the keys of a PC with a US layout, so that a PC core types what the Next's keys have printed on them. It changes the matrix alone: a PS/2 keyboard keeps its own layout. The pad view and the HUD menu work as without it.

SYMBOL SHIFT with a key gives:

| Keys | With SYMBOL SHIFT |
|---|---|
| `1` `2` `3` `4` `5` `6` `7` `8` `9` `0` | `!` `@` `#` `$` `%` `&` `'` `(` `)` `_` |
| `Q` `W` `E` `R` `T` `Y` `U` `I` `O` `P` | nothing, nothing, nothing, `<` `>` `[` `]`, nothing, `;` `"` |
| `A` `S` `D` `F` `G` `H` `J` `K` `L` | `~` `\|` `\` `{` `}` `^` `-` `+` `=` |
| `Z` `X` `C` `V` `B` `N` `M` | `:`, nothing, `?` `/` `*` `,` `.` |
| DELETE | the PC's Delete key |

`Q`, `W` and `E` have the two-character symbols `<=`, `<>` and `>=`, and `X` has the pound sign. A US layout has no key for them.

| Keys | PC key |
|---|---|
| CAPS SHIFT | left Shift |
| SYMBOL SHIFT alone | nothing |
| EXTEND | left Ctrl |
| GRAPH | left Alt |
| DELETE | Backspace |
| EXTEND + GRAPH + DELETE | Ctrl + Alt + Delete |
| NMI + `1` to `9`, `0` | F1 to F10 |
| NMI + SYMBOL SHIFT + `1`, `2` | F11, F12 |
| the other extra keys | as without the option. The `"` key gives the PC's `'` key, so CAPS SHIFT with it gives `"`. |

- A symbol has the Shift that it needs, whatever CAPS SHIFT does: the shell sends Shift down or up before the symbol's key. Shift stays that way while the key is down, because a held key repeats, and goes back when the key goes up or another key goes down.
- The key that goes up is the one that went down, in whatever order SYMBOL SHIFT and the key are released.
- The Shift events are left Shift, key 0x12.
- Two events are at least two clocks of `clk(0)` apart.

### PS/2 ports

The Next's PS/2 socket carries two ports, on two pairs of pins. The Next's `ps2` setting says which pair has the keyboard and which the mouse, as on the ZX Spectrum Next core:

| `ps2` | First pair (clock, data) | Second pair (pin 6, pin 2) |
|---|---|---|
| 0 | keyboard | mouse |
| 1 | mouse | keyboard |

The shell follows the setting in every build. A core never sees it, and never exchanges the ports itself.

- The setting is 1 until the shell has read the machine settings, and stays 1 when the file or the key is missing. 1 is also the default of the Next's firmware.
- The shell takes no PS/2 key before it has read the setting, and then waits for the keyboard's clock to rest for 16 ms. So a change of pair gives no false key. The matrix keyboard works from the start.
- The shell only listens to the keyboard.

### Mouse port

`core.ini` `[input] mouse = yes` gives the core the port that the keyboard does not use.

- `ps2_b_clk_i` and `ps2_b_dat_i` are the levels at the pins. They are asynchronous, so the core synchronises them.
- `ps2_b_clk_low` and `ps2_b_dat_low` at 1 pull their pin low, and at 0 release it. The board has pull-ups.
- The port can change pins once, a moment after the core starts, when the shell has read the setting. A mouse that the core set up before that has to be set up again. A core that has the SD card can wait for `sd_grant`, which comes later.
