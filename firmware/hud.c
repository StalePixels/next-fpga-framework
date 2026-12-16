/* StalePixels FPGA Framework: the HUD and its menu
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * DRIVE opens and closes the menu. Up and down move, select (Enter, pad
 * fire) chooses, back (Space, the pad's second button) goes back. The menu
 * is a box in the middle of the HUD in the style of the ZX Spectrum 128K
 * menu: a black title bar with the core's name and four colour stripes,
 * then the items on white, the chosen one on cyan. Every other cell is
 * transparent.
 */

#include "mcu.h"

#define SHELL_VERSION "0.1.0"

/* shell.cfg records, after the magic "SPSH" and the format version */
#define CFG_CORE_NAME    1
#define CFG_CORE_VERSION 2

/* attributes: ink bits 2..0, paper bits 5..3, bright bit 6, transparent
 * bit 7; colours as on the Spectrum */
#define BLACK   0u
#define RED     2u
#define GREEN   4u
#define CYAN    5u
#define YELLOW  6u
#define WHITE   7u
#define ATTR(ink, paper, bright) ((ink) | (paper) << 3 | (bright) << 6)
#define CLEAR   0x80u

#define STRIPE  1u          /* tile 1: the lower right half filled with ink */

#define BOX_X   4u          /* the box: 24 cells wide, from row 9 */
#define BOX_W   24u
#define BOX_Y   9u

static const uint8_t stripe_tile[8] = { 0x01, 0x03, 0x07, 0x0f, 0x1f, 0x3f, 0x7f, 0xff };
static const uint8_t stripe_attr[5] = {
    ATTR(RED, BLACK, 1), ATTR(YELLOW, RED, 1), ATTR(GREEN, YELLOW, 1),
    ATTR(CYAN, GREEN, 1), ATTR(BLACK, CYAN, 1)
};

static const char *const items[3] = { "Reset core", "Exit to Next", "About" };

static const uint8_t *name, *version;
static uint32_t name_len, version_len;

static void wait_ms(uint32_t n)
{
    uint32_t t = TIMER;
    while (TIMER - t < MS(n))
        ;
}

static void put(uint32_t col, uint32_t row, uint8_t code, uint8_t attr)
{
    uint32_t i = row * 32 + col;
    HUD_MAP[i] = code;
    HUD_ATTR[i] = attr;
}

static uint32_t text(uint32_t col, uint32_t row, const char *s, uint8_t attr)
{
    for (; *s; s++)
        put(col++, row, (uint8_t)*s, attr);
    return col;
}

static uint32_t codes(uint32_t col, uint32_t row, const uint8_t *s, uint32_t n,
                      uint32_t max, uint8_t attr)
{
    for (; n && max; n--, max--)
        put(col++, row, *s++, attr);
    return col;
}

/* a row of the box filled with spaces */
static void row_fill(uint32_t row, uint8_t attr)
{
    uint32_t c;
    for (c = 0; c < BOX_W; c++)
        put(BOX_X + c, row, ' ', attr);
}

static void title(const uint8_t *s, uint32_t n)
{
    uint32_t i;
    row_fill(BOX_Y, ATTR(WHITE, BLACK, 1));
    codes(BOX_X + 1, BOX_Y, s, n, 16, ATTR(WHITE, BLACK, 1));
    for (i = 0; i < 5; i++)
        put(BOX_X + 18 + i, BOX_Y, STRIPE, stripe_attr[i]);
}

static void clear(void)
{
    uint32_t i;
    for (i = 0; i < 768; i++)
        HUD_ATTR[i] = CLEAR;
}

static void draw_menu(uint32_t sel)
{
    uint32_t i;
    clear();
    title(name, name_len);
    for (i = 0; i < 3; i++) {
        uint8_t a = i == sel ? ATTR(BLACK, CYAN, 1) : ATTR(BLACK, WHITE, 1);
        row_fill(BOX_Y + 1 + i, a);
        text(BOX_X + 1, BOX_Y + 1 + i, items[i], a);
    }
    row_fill(BOX_Y + 4, ATTR(BLACK, WHITE, 1));
}

static void draw_about(void)
{
    static const uint8_t about[5] = { 'A', 'b', 'o', 'u', 't' };
    const uint8_t a = ATTR(BLACK, WHITE, 1);
    uint32_t c, i;
    clear();
    title(about, 5);
    for (i = 1; i <= 4; i++)
        row_fill(BOX_Y + i, a);
    text(BOX_X + 1, BOX_Y + 1, "Shell " SHELL_VERSION, a);
    c = codes(BOX_X + 1, BOX_Y + 2, name, name_len, 16, a);
    codes(c + 1, BOX_Y + 2, version, version_len, BOX_X + BOX_W - 2 - c, a);
    c = text(BOX_X + 1, BOX_Y + 3, "Issue ", a);
    put(c, BOX_Y + 3, (uint8_t)('0' + BOARD), a);
}

static void load_font(void)
{
    uint32_t t, r;
    for (t = 0; t < 32; t++)
        for (r = 0; r < 8; r++)
            HUD_TILES[t * 8 + r] = t == STRIPE ? stripe_tile[r] : 0;
    for (t = 0; t < 96; t++)
        for (r = 0; r < 8; r++)
            HUD_TILES[(t + 32) * 8 + r] = font[t][r];
}

static void read_cfg(const uint8_t *cfg, uint32_t len)
{
    static const uint8_t none[1] = { '?' };
    uint32_t i = 5;
    name = version = none;
    name_len = version_len = 1;
    if (len < 5 || cfg[0] != 'S' || cfg[1] != 'P' || cfg[2] != 'S' || cfg[3] != 'H')
        return;
    while (i + 2 <= len && cfg[i] != 0 && i + 2 + cfg[i + 1] <= len) {
        if (cfg[i] == CFG_CORE_NAME) {
            name = cfg + i + 2;
            name_len = cfg[i + 1];
        } else if (cfg[i] == CFG_CORE_VERSION) {
            version = cfg + i + 2;
            version_len = cfg[i + 1];
        }
        i += 2 + cfg[i + 1];
    }
}

void hud_run(const uint8_t *cfg, uint32_t len)
{
    uint32_t last = 0, held = 0, in, stable, pressed;
    uint32_t open = 0, about = 0, sel = 0;

    read_cfg(cfg, len);
    load_font();
    for (;;) {
        /* an input counts when it reads the same twice, 10 ms apart */
        wait_ms(10);
        in = INPUT;
        stable = in & last;
        pressed = stable & ~held;
        held = stable;
        last = in;

        if (pressed & IN_DRIVE) {
            open = !open;
            about = 0;
            sel = 0;
            if (open)
                draw_menu(sel);
            CONTROL = open ? CTL_OPEN : 0;
            continue;
        }
        if (!open)
            continue;
        if (about) {
            if (pressed & (IN_SELECT | IN_BACK)) {
                about = 0;
                draw_menu(sel);
            }
        } else if (pressed & IN_BACK) {
            open = 0;
            CONTROL = 0;
        } else if (pressed & IN_UP && sel > 0) {
            draw_menu(--sel);
        } else if (pressed & IN_DOWN && sel < 2) {
            draw_menu(++sel);
        } else if (pressed & IN_SELECT) {
            if (sel == 0) {
                open = 0;
                CONTROL = CTL_RESET;
                wait_ms(20);
                CONTROL = 0;
            } else if (sel == 1) {
                CONTROL = CTL_REBOOT;
            } else {
                about = 1;
                draw_about();
            }
        }
    }
}
