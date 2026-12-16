/* StalePixels FPGA Framework: the HUD and its menu
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * DRIVE opens and closes the menu. Up and down move, select (Enter, pad
 * fire) chooses, back (Space, the pad's second button) goes back. The menu
 * is a box in the middle of the HUD in the style of the ZX Spectrum 128K
 * menu: a black title bar with four colour stripes, then the items on
 * white, the chosen one on cyan. Every other cell is transparent.
 *
 * With the game list on (shell.cfg), the menu starts with Games: the game
 * files in the core's folder, by the names inside them. Choosing one loads
 * it with the core held in reset. After an error the core stays in reset
 * until a load works or Reset core.
 */

#include "mcu.h"

#define SHELL_VERSION "0.1.0"

/* shell.cfg records, after the magic "SPSH" and the format version */
#define CFG_CORE_NAME    1
#define CFG_CORE_VERSION 2
#define CFG_GAMES        3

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

#define BOX_X   4u          /* the box: 24 cells wide */
#define BOX_W   24u
#define LIST_ROWS 12u       /* game list rows shown at once */
#define MAX_GAMES 32
#define TEXT_MAX  24u       /* longest name kept from shell.cfg */

static const uint8_t stripe_tile[8] = { 0x01, 0x03, 0x07, 0x0f, 0x1f, 0x3f, 0x7f, 0xff };
static const uint8_t stripe_attr[5] = {
    ATTR(RED, BLACK, 1), ATTR(YELLOW, RED, 1), ATTR(GREEN, YELLOW, 1),
    ATTR(CYAN, GREEN, 1), ATTR(BLACK, CYAN, 1)
};

enum { ITEM_GAMES, ITEM_RESET, ITEM_EXIT, ITEM_ABOUT };
static const char *const item_text[4] = { "Games", "Reset core", "Exit to Next", "About" };
static uint8_t items[4], nitems;

static uint8_t name[TEXT_MAX], version[TEXT_MAX];
static uint32_t name_len, version_len;
static uint32_t box_y;              /* the box's title row */

static struct game games[MAX_GAMES];
static int ngames;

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

static void text(uint32_t col, uint32_t row, const char *s, uint8_t attr)
{
    for (; *s; s++)
        put(col++, row, (uint8_t)*s, attr);
}

static uint32_t codes(uint32_t col, uint32_t row, const uint8_t *s, uint32_t n,
                      uint32_t max, uint8_t attr)
{
    for (; n && max; n--, max--)
        put(col++, row, *s++, attr);
    return col;
}

/* row r of the box (1 = the first under the title), filled with spaces */
static uint32_t row_fill(uint32_t r, uint8_t attr)
{
    uint32_t c;
    for (c = 0; c < BOX_W; c++)
        put(BOX_X + c, box_y + r, ' ', attr);
    return box_y + r;
}

/* clears the HUD and draws an empty box with rows rows under its title,
 * with one more row below them */
static void box(const char *t, uint32_t rows)
{
    uint32_t i;
    for (i = 0; i < 768; i++)
        HUD_ATTR[i] = CLEAR;
    box_y = (24 - (rows + 2)) / 2;
    row_fill(0, ATTR(WHITE, BLACK, 1));
    if (t)
        text(BOX_X + 1, box_y, t, ATTR(WHITE, BLACK, 1));
    else
        codes(BOX_X + 1, box_y, name, name_len, 16, ATTR(WHITE, BLACK, 1));
    for (i = 0; i < 5; i++)
        put(BOX_X + 18 + i, box_y, STRIPE, stripe_attr[i]);
    for (i = 1; i <= rows + 1; i++)
        row_fill(i, ATTR(BLACK, WHITE, 1));
}

static uint8_t row_attr(int chosen)
{
    return chosen ? ATTR(BLACK, CYAN, 1) : ATTR(BLACK, WHITE, 1);
}

static void draw_menu(uint32_t sel)
{
    uint32_t i;
    box(0, nitems);
    for (i = 0; i < nitems; i++)
        text(BOX_X + 1, row_fill(1 + i, row_attr(i == sel)), item_text[items[i]], row_attr(i == sel));
}

static void draw_about(void)
{
    const uint8_t a = ATTR(BLACK, WHITE, 1);
    uint32_t c;
    box("About", 3);
    text(BOX_X + 1, box_y + 1, "Shell " SHELL_VERSION, a);
    c = codes(BOX_X + 1, box_y + 2, name, name_len, 16, a);
    codes(c + 1, box_y + 2, version, version_len, BOX_X + BOX_W - 2 - c, a);
    text(BOX_X + 1, box_y + 3, "Issue ", a);
    put(BOX_X + 7, box_y + 3, (uint8_t)('0' + BOARD), a);
}

static void draw_games(uint32_t sel, uint32_t top)
{
    uint32_t i, rows = ngames < (int)LIST_ROWS ? (uint32_t)ngames : LIST_ROWS;
    box("Games", rows ? rows : 1);
    if (!ngames)
        text(BOX_X + 1, box_y + 1, "Empty", ATTR(BLACK, WHITE, 1));
    for (i = 0; i < rows; i++) {
        const struct game *g = &games[top + i];
        uint8_t a = row_attr(top + i == sel);
        codes(BOX_X + 1, row_fill(1 + i, a), g->name, g->name_len, BOX_W - 2, a);
    }
}

static void message(const char *t)
{
    box("Games", 1);
    text(BOX_X + 1, box_y + 1, t, ATTR(BLACK, WHITE, 1));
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

static uint32_t copy(uint8_t *dst, const uint8_t *src, uint32_t n)
{
    uint32_t i;
    if (n > TEXT_MAX)
        n = TEXT_MAX;
    for (i = 0; i < n; i++)
        dst[i] = src[i];
    return n;
}

static void read_cfg(const uint8_t *cfg, uint32_t len)
{
    uint32_t i = 5, with_games = 0;
    name[0] = version[0] = '?';
    name_len = version_len = 1;
    if (len >= 5 && cfg[0] == 'S' && cfg[1] == 'P' && cfg[2] == 'S' && cfg[3] == 'H') {
        while (i + 2 <= len && cfg[i] != 0 && i + 2 + cfg[i + 1] <= len) {
            if (cfg[i] == CFG_CORE_NAME)
                name_len = copy(name, cfg + i + 2, cfg[i + 1]);
            else if (cfg[i] == CFG_CORE_VERSION)
                version_len = copy(version, cfg + i + 2, cfg[i + 1]);
            else if (cfg[i] == CFG_GAMES)
                with_games = 1;
            i += 2 + cfg[i + 1];
        }
    }
    nitems = 0;
    if (with_games)
        items[nitems++] = ITEM_GAMES;
    items[nitems++] = ITEM_RESET;
    items[nitems++] = ITEM_EXIT;
    items[nitems++] = ITEM_ABOUT;
}

enum { S_MENU, S_ABOUT, S_GAMES, S_MESSAGE };

void hud_run(const uint8_t *cfg, uint32_t len, uint32_t folder)
{
    static const char *const errors[4] = { "", "Read error", "Bad file", "CRC error" };
    uint32_t last = 0, held = 0, in, stable, pressed;
    uint32_t open = 0, hold = 0, screen = S_MENU, sel = 0, gsel = 0, gtop = 0;
    int result;

    read_cfg(cfg, len);
    load_font();
    for (;;) {
        CONTROL = (open ? CTL_OPEN : 0) | (hold ? CTL_RESET : 0);

        /* an input counts when it reads the same twice, 10 ms apart */
        wait_ms(10);
        in = INPUT;
        stable = in & last;
        pressed = stable & ~held;
        held = stable;
        last = in;

        if (pressed & IN_DRIVE) {
            open = !open;
            screen = S_MENU;
            sel = 0;
            if (open)
                draw_menu(sel);
            continue;
        }
        if (!open || !pressed)
            continue;

        switch (screen) {
        case S_MENU:
            if (pressed & IN_BACK) {
                open = 0;
            } else if (pressed & IN_UP && sel > 0) {
                draw_menu(--sel);
            } else if (pressed & IN_DOWN && sel + 1 < nitems) {
                draw_menu(++sel);
            } else if (pressed & IN_SELECT) {
                switch (items[sel]) {
                case ITEM_GAMES:
                    message("Reading");
                    ngames = ncr_list(folder, games, MAX_GAMES);
                    gsel = gtop = 0;
                    screen = S_GAMES;
                    draw_games(gsel, gtop);
                    break;
                case ITEM_RESET:
                    open = hold = 0;
                    CONTROL = CTL_RESET;
                    wait_ms(20);
                    break;
                case ITEM_EXIT:
                    CONTROL = CTL_REBOOT;
                    for (;;)
                        ;
                default:
                    screen = S_ABOUT;
                    draw_about();
                }
            }
            break;
        case S_ABOUT:
            if (pressed & (IN_SELECT | IN_BACK)) {
                screen = S_MENU;
                draw_menu(sel);
            }
            break;
        case S_GAMES:
            if (pressed & IN_BACK) {
                screen = S_MENU;
                draw_menu(sel);
            } else if (pressed & IN_UP && gsel > 0) {
                if (--gsel < gtop)
                    gtop = gsel;
                draw_games(gsel, gtop);
            } else if (pressed & IN_DOWN && (int)gsel + 1 < ngames) {
                if (++gsel >= gtop + LIST_ROWS)
                    gtop = gsel - LIST_ROWS + 1;
                draw_games(gsel, gtop);
            } else if (pressed & IN_SELECT && ngames) {
                message("Loading");
                CONTROL = CTL_OPEN | CTL_RESET;
                result = ncr_load(&games[gsel]);
                if (result == LOAD_OK) {
                    open = hold = 0;
                } else {
                    hold = 1;
                    screen = S_MESSAGE;
                    message(errors[result]);
                }
            }
            break;
        default:
            if (pressed & (IN_SELECT | IN_BACK)) {
                screen = S_GAMES;
                draw_games(gsel, gtop);
            }
        }
    }
}
