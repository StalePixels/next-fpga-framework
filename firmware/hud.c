/* StalePixels FPGA Framework: the HUD and its menu
 * SPDX-License-Identifier: MPL-2.0
 *
 * DRIVE opens and closes the menu. Up and down move, select (Enter, pad
 * fire) chooses, back (Esc, Space, the pad's second button) goes back. The
 * menu is a box in the middle of the HUD in the style of the ZX Spectrum 128K
 * menu: a black title bar with four colour stripes, then the items on
 * white, the chosen one on cyan. Every other cell is transparent.
 *
 * A list that is longer than the screen has a footer in the box's last row,
 * which says whether there are rows above and below the ones on the screen.
 * Left and right go through Games and Files a page at a time.
 *
 * The first item is Resume, which closes the menu, so Enter at once goes back
 * to the core.
 *
 * With the game list on (shell.cfg), Games comes next: the game
 * files in the core's folder, by the names inside them. Choosing one loads
 * it with the core held in reset. After an error the core stays in reset
 * until a load works, also after Reset core: it cannot tell a part of a file
 * from a whole one. When the core has the SD card, there is no game list.
 *
 * A program compiled with FILES has the file picker in the game list's
 * place, and no DIP switches. Files lists a folder of the card, the core's
 * own at first: its folders and its files with the extension from shell.cfg,
 * a page at a time. A chosen folder opens, and a chosen file loads as a game
 * does. The picker keeps its page and row when the menu closes.
 *
 * For a core with two refresh rates (shell.cfg), Speed comes before Reset
 * core, with the rate that the core sends now. Select, left and right ask the
 * core for the other one. A load lets the core decide again.
 *
 * A loaded game with DIP switch records adds DIP switches to the menu. Its
 * settings come from its settings file, or from the game's defaults when
 * there is none, and go to the core through the download port with
 * ioctl_index 254 when the game loads and whenever they are applied. The
 * shell does not reset the core for them. The DIP switch screen lists each
 * switch and its choice (left and right, or select, change it), then Save
 * (apply and write the settings file), Exit (apply for this session) and
 * Cancel (discard the changes).
 *
 * A program compiled with SAVE keeps a memory of the core in a file for each
 * game (save_read, save_write), for a core that asks for it (shell.cfg). The
 * file goes to the core after the game, before the core leaves reset. The
 * program writes it when the core's memory has changed and then not changed
 * for SAVE_QUIET, or after SAVE_LATEST when the changes do not stop. A change
 * that waits is written before the menu opens, and before a load, Reset core
 * and Exit to Next. An error shows over the running game for a time, and
 * again when the menu opens.
 */

#include "mcu.h"

/* SHELL_VERSION, the shell's version as a string, comes from VERSION
 * through firmware/build.py */

/* shell.cfg records, after the magic "SPSH" and the format version */
#define CFG_CORE_NAME    1
#define CFG_CORE_VERSION 2
#define CFG_GAMES        3
#define CFG_FILES        4       /* the extension, 3 bytes */
#define CFG_RATES        5       /* the core's two refresh rates in Hz */
#define CFG_SAVE         6       /* the size of the core's memory that is saved, 2 bytes */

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
#define UP      "^"         /* tile 0x5e is an up arrow, */
#define DOWN    "\002"      /* and tile 2 a down arrow */

#define BOX_X   4u          /* the box: 24 cells wide */
#define BOX_W   24u
#define MAX_GAMES 32
#define TEXT_MAX  24u       /* longest name kept from shell.cfg */

static const uint8_t stripe_attr[5] = {
    ATTR(RED, BLACK, 1), ATTR(YELLOW, RED, 1), ATTR(GREEN, YELLOW, 1),
    ATTR(CYAN, GREEN, 1), ATTR(BLACK, CYAN, 1)
};

#define PLAIN  ATTR(BLACK, WHITE, 1)
#define CHOSEN ATTR(BLACK, CYAN, 1)
#define FOOTER ATTR(BLACK, WHITE, 0)

#ifdef FILES
#define LIST_TITLE "Files"
#define DIP_TITLE  0
#else
#define LIST_TITLE "Games"
#define DIP_TITLE  "DIP switches"
#endif

/* The screens. The first ones are lists, with a chosen row. S_TEXT is any
 * other: select or back leaves it, to the screen behind it. */
#ifdef FILES
enum { S_MENU, S_LIST, LISTS, S_TEXT = LISTS };
#else
enum { S_MENU, S_LIST, S_DIPS, LISTS, S_TEXT = LISTS };
#endif
static uint32_t screen, behind;
static uint32_t sel[LISTS], top[LISTS];   /* the chosen row, and the first on the screen */

enum { ITEM_RESUME, ITEM_LIST, ITEM_DIPS, ITEM_SPEED, ITEM_RESET, ITEM_EXIT, ITEM_ABOUT };
/* Resume names the button that does the same, at the right of the box */
static const char *const item_text[7] = {
    "Resume           DRIVE", LIST_TITLE, DIP_TITLE,
    "Speed           ", "Reset core", "Exit to Next", "About"
};
static uint8_t items[7], nitems, with_list;

static uint8_t rates[2];            /* in Hz, 0 without the record */
static uint8_t rate_row, rate_now;  /* the rate on the screen, and its row */

static uint8_t name[TEXT_MAX], version[TEXT_MAX];
static uint32_t name_len, version_len;

#ifdef FILES
static struct part part;
static uint32_t rows;               /* in part, or 0 before it is read */
static uint32_t folder_now;         /* the folder that part is of */
static uint8_t before, after;       /* the folder has rows past part */
#else
static struct game games[MAX_GAMES];
static uint32_t rows;               /* in games */
static uint32_t folder_now;         /* the core's folder */

/* the loaded game and its DIP switches */
#define DIP_DEFAULTS 0
#define DIP_SWITCH   1
#define DIP_INDEX    254u
static struct game loaded;
static uint32_t dip_bytes, switches;
static uint8_t dip_cur[8], dip_edit[8];
static const char dip_actions[3][7] = { "Save", "Exit", "Cancel" };
#endif

static void wait(uint32_t time)
{
    uint32_t t = TIMER;
    while (TIMER - t < time)
        ;
}

static uint32_t box_at;             /* the first cell of the box's title */
static uint32_t at;                 /* the next cell to write, and its attribute */
static uint8_t ink;

static void put(uint8_t code)
{
    HUD_MAP[at] = code;
    HUD_ATTR[at++] = ink;
}

static void text(const char *s)
{
    while (*s)
        put((uint8_t)*s++);
}

static void codes(const uint8_t *s, uint32_t n, uint32_t max)
{
    for (; n && max; n--, max--)
        put(*s++);
}

/* fills row r of the box with spaces (0 = the title) and goes to its text */
static void line(uint32_t r, uint8_t attr)
{
    ink = attr;
    at = box_at + r * 32;
    codes((const uint8_t *)"                        ", BOX_W, BOX_W);
    at -= BOX_W - 1;
}

/* clears the HUD and draws an empty box with n rows under its title, with
 * one more row below them; then goes to the text of the first */
static void box(const char *title, uint32_t n)
{
    uint32_t i;
    for (i = 0; i < 768; i++)
        HUD_ATTR[i] = CLEAR;
    box_at = (22 - n) / 2 * 32 + BOX_X;
    line(0, ATTR(WHITE, BLACK, 1));
    if (title)
        text(title);
    else
        codes(name, name_len, 16);
    at = box_at + 18;
    for (i = 0; i < 5; i++) {
        ink = stripe_attr[i];
        put(STRIPE);
    }
    for (i = n + 1; i; i--)
        line(i, PLAIN);
}

/* a screen with one line of text */
static void message(const char *title, const char *t)
{
    box(title, 1);
    text(t);
    screen = S_TEXT;
}

#ifdef SAVE
#define SAVE_QUIET  MS(500)
#define SAVE_LATEST MS(30000)
#define NOTE_TIME   MS(4000)

static uint8_t open_file;           /* the loaded game's file can be written */
static uint8_t dirty;               /* the core's memory has changed since */
static uint8_t failed;              /* the last read or write did not work */
static uint8_t note;                /* the error is on the screen, without the menu */
static uint32_t dirty_first, dirty_last, note_at;

static void save_error(void)
{
    message(0, "Save error");
    behind = S_MENU;
}

/* writes a change that waits, or that did not work the last time */
static void save_now(void)
{
    if (open_file && (dirty || failed || save_changed())) {
        dirty = 0;
        failed = !save_write();
    }
}

/* the same before something that the game does not come back from. Returns 0
 * for a new error, which is then on the screen; the next time goes on. */
static int save_first(void)
{
    uint32_t was = failed;
    save_now();
    if (!failed || was)
        return 1;
    save_error();
    return 0;
}

/* after a load, with the core in reset: the memory of the game with that short
 * name, or of none */
static void save_open(uint32_t folder, const char *game)
{
    dirty = 0;
    open_file = game && save_size && save_read(folder, game);
    failed = game && save_size && !open_file;
}

/* Shows a new error over the game, which goes on: the menu does not open. */
static void save_note(void)
{
    save_error();
    note = 1;
    note_at = TIMER;
}

/* once in each round of the main loop, with whether the menu is open. Returns
 * DRIVE when it was pressed during a write. */
static uint32_t save_poll(uint32_t open)
{
    uint32_t was = failed;
    if (note && TIMER - note_at > NOTE_TIME)
        note = 0;
    if (!open_file)
        return 0;
    if (save_changed()) {
        save_clear();
        dirty_last = TIMER;
        if (!dirty)
            dirty_first = dirty_last;
        dirty = 1;
    }
    if (!dirty || (TIMER - dirty_last < SAVE_QUIET && TIMER - dirty_first < SAVE_LATEST))
        return 0;
    save_keys = 0;
    save_now();
    if (failed && !was && !open)
        save_note();
    return save_keys & IN_DRIVE;
}
#endif

#ifdef FILES
/* row i of part, in the order they show */
static const struct row *part_row(uint32_t i)
{
    return &part.row[part.order[part.up ? rows - 1 - i : i]];
}
#else
/* DIP switch records: the i-th switch record's data, or 0 */
static const uint8_t *switch_rec(uint32_t i)
{
    const uint8_t *p = dip_raw;
    uint32_t r;
    for (r = dip_records; r; r--, p += 1 + p[0])
        if (p[1] == DIP_SWITCH && i-- == 0)
            return p + 1;
    return 0;
}

/* a switch's choice k: its value byte, then its text's length and text */
static const uint8_t *choice(const uint8_t *rec, uint32_t k)
{
    const uint8_t *c = rec + 5 + rec[4];
    while (k--)
        c += 2 + c[1];
    return c;
}

/* the choice the switch's bits hold now, or its choice count for none */
static uint32_t current(const uint8_t *rec)
{
    uint32_t k, v = 0, i;
    for (i = rec[1] + rec[2]; i-- > rec[1];)
        v = v << 1 | (dip_edit[i >> 3] >> (i & 7) & 1);
    for (k = 0; k < rec[3]; k++)
        if (choice(rec, k)[0] == v)
            break;
    return k;
}
#endif

/* the rows of the present list */
static uint32_t count(void)
{
    if (screen == S_MENU)
        return nitems;
#ifndef FILES
    if (screen == S_DIPS)
        return switches + 3;
#endif
    return rows;
}

/* draws row i of the present list */
static void draw_row(uint32_t i)
{
    line(1 + i - top[screen], i == sel[screen] ? CHOSEN : PLAIN);
    if (screen == S_MENU) {
        text(item_text[items[i]]);
        if (items[i] == ITEM_SPEED) {
            uint32_t v, place;
            rate_row = (uint8_t)i;
            rate_now = RATE & 1u;
            v = rates[rate_now];
            for (place = 100; place; place = place == 100 ? 10 : place == 10) {
                uint8_t c = ' ';
                if (rates[rate_now] >= place)
                    for (c = '0'; v >= place; v -= place)
                        c++;
                put(c);
            }
            text(" Hz");
        }
    } else if (screen == S_LIST) {
#ifdef FILES
        const struct row *r = part_row(i);
        codes(r->name, r->len, r->kind == ROW_FOLDER ? BOX_W - 3 : BOX_W - 2);
        if (r->kind == ROW_FOLDER)
            put('/');
#else
        codes(games[i].name, games[i].name_len, BOX_W - 2);
    } else if (i < switches) {
        const uint8_t *rec = switch_rec(i), *c;
        uint32_t k = current(rec);
        codes(rec + 5, rec[4], 11);
        at = (at & ~31u) + BOX_X + 13;
        c = choice(rec, k);
        if (k < rec[3])
            codes(c + 2, c[1], 10);
        else
            put('?');
    } else {
        text(dip_actions[i - switches]);
#endif
    }
}

/* draws the present list, from row top on */
static void draw(void)
{
    static const char *const titles[LISTS] = {
        0, LIST_TITLE,
#ifndef FILES
        DIP_TITLE
#endif
    };
    uint32_t t = top[screen], n = count() - t, i, above = t, below = 0;
    if (n > LIST_ROWS) {
        n = LIST_ROWS;
        below = 1;
    }
#ifdef FILES
    if (screen == S_LIST) {
        above |= before;
        below |= after;
    }
#endif
    box(titles[screen], n ? n : 1);
    if (!n)
        text("Empty");
    for (i = 0; i < n; i++)
        draw_row(t + i);
    if (above || below) {
        line(n + 1, FOOTER);
        text(above ? UP " More" : "Start");
        at = (at & ~31u) + BOX_X + BOX_W - 7;
        text(below ? "More " DOWN : "   End");
    }
}

/* Chooses row s of the present list. When it is not on the screen, the rows
 * there change: by a page in Files, by a row elsewhere. */
static void choose(uint32_t s)
{
    uint32_t old = sel[screen], *t = &top[screen];
    sel[screen] = s;
    if (s - *t < LIST_ROWS) {
        draw_row(old);
        draw_row(s);
        return;
    }
#ifdef FILES
    *t = s < *t ? *t - LIST_ROWS : *t + LIST_ROWS;
#else
    *t = s < *t ? s : s - LIST_ROWS + 1;
#endif
    draw();
}

/* goes to a list, at its chosen row or at its first */
static void show(uint32_t s)
{
    screen = s;
    draw();
}

static void show_first(uint32_t s)
{
    sel[s] = top[s] = 0;
    show(s);
}

static void draw_about(void)
{
    box("About", 3);
    screen = S_TEXT;
    text("FPGA Framework " SHELL_VERSION);
    line(2, PLAIN);
    codes(name, name_len, 16);
    at++;
    codes(version, version_len, BOX_X + BOX_W - 1 - (at & 31));
    line(3, PLAIN);
    text("Issue ");
    put((uint8_t)('0' + BOARD));
}

#ifdef FILES
enum { PART_FIRST, PART_NEXT, PART_PREVIOUS };

/* Reads the folder's first part, or the one after or before the chosen row,
 * which is then the last or first of its part, and draws a page of it. A part
 * starts a whole number of parts from the folder's first row, so the one
 * before is always full. After a read error folder_now stays, and its first
 * part is read again the next time. */
static void show_part(uint32_t folder, uint32_t which)
{
    struct row edge;
    uint32_t s;
    int ok;
    if (which)
        edge = *part_row(sel[S_LIST]);
    message(LIST_TITLE, "Reading");
    behind = S_MENU;
    part.up = which == PART_PREVIOUS;
    ok = folder_part(folder, which ? &edge : 0, &part);
    rows = before = after = 0;
    if (!ok) {
        message(LIST_TITLE, "Read error");
        return;
    }
    before = part.up ? part.more : which == PART_NEXT;
    after = part.up || part.more;
    folder_now = folder;
    rows = part.n;
    s = part.up && rows ? rows - 1 : 0;
    sel[S_LIST] = s;
    top[S_LIST] = s < LIST_ROWS ? 0 : s - (LIST_ROWS - 1);
    show(S_LIST);
}
#else
static void dip_send(void)
{
    uint32_t i;
    DL_CTRL = DIP_INDEX << 8;
    DL_CTRL = DIP_INDEX << 8 | 1u;
    DL_ADDR = 0u - 1u;
    for (i = 0; i <= dip_bytes; i++) {
        while (DL_DATA & 1u)
            ;
        if (i < dip_bytes)
            DL_DATA = dip_cur[i];
    }
    DL_CTRL = DIP_INDEX << 8;
}

/* after a load: the DIP switches from the settings file or the defaults */
static void dip_setup(void)
{
    const uint8_t *p = dip_raw;
    uint32_t r;
    dip_bytes = 0;
    for (r = dip_records; r; r--, p += 1 + p[0]) {
        if (p[1] == DIP_DEFAULTS && p[2] <= 8) {
            dip_bytes = p[2];
            memcpy(dip_cur, p + 3, dip_bytes);
        } else if (p[1] == DIP_SWITCH) {
            switches++;
        }
    }
    if (!dip_bytes)
        return;
    dip_read(folder_now, &loaded, dip_cur, dip_bytes);
    dip_send();
}

/* a key on the DIP switch screen: changes a switch, or does Save, Exit or
 * Cancel */
static void dip_key(uint32_t pressed)
{
    uint32_t act = sel[S_DIPS] - switches, i;
    const uint8_t *rec = switch_rec(sel[S_DIPS]);
    if (sel[S_DIPS] < switches) {
        uint32_t k = current(rec), n = rec[3], v;
        if (pressed & IN_LEFT)
            k = k == 0 || k >= n ? n - 1 : k - 1;
        else
            k = k + 1 >= n ? 0 : k + 1;
        v = choice(rec, k)[0];
        for (i = rec[1]; i < rec[1] + rec[2]; i++, v >>= 1) {
            uint8_t *b = &dip_edit[i >> 3], m = (uint8_t)(1u << (i & 7));
            *b = (uint8_t)((*b & ~m) | (v & 1 ? m : 0));
        }
        draw_row(sel[S_DIPS]);
    } else if (pressed & IN_SELECT) {
        if (act < 2) {
            memcpy(dip_cur, dip_edit, 8);
            dip_send();
        }
        if (act == 0) {
            message(DIP_TITLE, "Saving");
            behind = S_MENU;
            if (!dip_write(folder_now, &loaded, dip_cur, dip_bytes)) {
                message(DIP_TITLE, "Save error");
                return;
            }
        }
        show(S_MENU);
    }
}
#endif

static void build_items(void)
{
    uint32_t i;
    nitems = 0;
    for (i = 0; i < 7; i++) {
        if ((i == ITEM_LIST && !with_list) || (i == ITEM_SPEED && !rates[0]))
            continue;
#ifdef FILES
        if (i == ITEM_DIPS)
#else
        if (i == ITEM_DIPS && !switches)
#endif
            continue;
        items[nitems++] = (uint8_t)i;
    }
}

static uint32_t copy(uint8_t *dst, const uint8_t *src, uint32_t n)
{
    if (n > TEXT_MAX)
        n = TEXT_MAX;
    memcpy(dst, src, n);
    return n;
}

void hud_cfg(const uint8_t *cfg, uint32_t len, uint32_t folder)
{
    uint32_t i = 5, n;
    folder_now = folder;
    name[0] = version[0] = '?';
    name_len = version_len = 1;
    if (len < 5 || cfg[0] != 'S' || cfg[1] != 'P' || cfg[2] != 'S' || cfg[3] != 'H')
        return;
    for (; i + 2 <= len && cfg[i] != 0 && i + 2 + cfg[i + 1] <= len; i += n) {
        const uint8_t *d = cfg + i + 2;
        n = cfg[i + 1];
        if (cfg[i] == CFG_CORE_NAME)
            name_len = copy(name, d, n);
        else if (cfg[i] == CFG_CORE_VERSION)
            version_len = copy(version, d, n);
        else if (cfg[i] == CFG_RATES && n == 2)
            copy(rates, d, 2);
#ifdef FILES
        else if (cfg[i] == CFG_FILES && n == 3)
            with_list = !(CONTROL & CTL_SD) && copy(file_ext, d, 3);
#else
        else if (cfg[i] == CFG_GAMES)
            with_list = !(CONTROL & CTL_SD);
#endif
#ifdef SAVE
        else if (cfg[i] == CFG_SAVE && n == 2)
            save_size = d[0] | (uint32_t)d[1] << 8;
#endif
        n += 2;
    }
}

static uint32_t open, hold;         /* the menu is open; a load failed, so the core
                                     * stays in reset until one works */

/* loads the chosen game, or the file at cluster */
#if defined(FILES) && defined(SAVE)
static void load(uint32_t cluster, uint32_t size, const char *game)   /* its short name */
#elif defined(FILES)
static void load(uint32_t cluster, uint32_t size)
#else
static void load(void)
#endif
{
    static const char errors[4][11] = { "", "Read error", "Bad file", "CRC error" };
    int result;
#ifdef SAVE
    if (!save_first())
        return;
#endif
    message(LIST_TITLE, "Loading");
    behind = S_LIST;
    CONTROL = CTL_OPEN | CTL_RESET;
#ifdef SAVE
    save_now();                     /* what the core did up to its reset */
    save_open(0, 0);
#endif
    RATE = 0;
#ifdef FILES
    result = file_load(cluster, size);
#ifdef SAVE
    if (result == LOAD_OK)
        save_open(folder_now, game);
#endif
#else
    switches = 0;
    result = ncr_load(&games[sel[S_LIST]]);
    if (result == LOAD_OK) {
        loaded = games[sel[S_LIST]];
        dip_setup();
#ifdef SAVE
        save_open(folder_now, loaded.dip);
#endif
    }
    build_items();
#endif
    open = hold = result != LOAD_OK;
    if (hold)
        message(LIST_TITLE, errors[result]);
#ifdef SAVE
    else if (failed)
        save_note();
#endif
}

/* reads the core's folder and shows the list */
static void show_list(void)
{
#ifdef FILES
    show_part(folder_now, PART_FIRST);
#else
    message(LIST_TITLE, "Reading");
    behind = S_MENU;
    rows = (uint32_t)ncr_list(folder_now, games, MAX_GAMES);
    show_first(S_LIST);
#endif
}

/* Left or right in Games or Files, which has rows: to the last row of the page
 * before, or the first of the page after. With no such page, to the first or
 * the last row. */
static void page_key(uint32_t pressed)
{
    uint32_t t = top[S_LIST], s = t + LIST_ROWS;
    if (pressed & IN_RIGHT ? s < rows : t) {
        if (pressed & IN_RIGHT) {
            t = s;
        } else {
            s = t - 1;
            t = t > LIST_ROWS ? t - LIST_ROWS : 0;
        }
        sel[S_LIST] = s;
        top[S_LIST] = t;
        draw();
        return;
    }
    choose(pressed & IN_RIGHT ? rows - 1 : 0);
#ifdef FILES
    if (pressed & IN_RIGHT ? after : before)
        show_part(folder_now, pressed & IN_RIGHT ? PART_NEXT : PART_PREVIOUS);
#endif
}

/* select, left or right in the menu */
static void menu_key(uint32_t pressed)
{
    uint32_t item = items[sel[S_MENU]];
    if (item == ITEM_SPEED) {
        RATE = RATE & 1u ? 1u : 2u;     /* the other one */
        return;
    }
    if (!(pressed & IN_SELECT))
        return;
    behind = S_MENU;
    if (item == ITEM_RESUME) {
        open = 0;
    } else if (item == ITEM_LIST) {
#ifdef FILES
        if (rows)
            show(S_LIST);
        else
#endif
            show_list();
#ifndef FILES
    } else if (item == ITEM_DIPS) {
        memcpy(dip_edit, dip_cur, 8);
        show_first(S_DIPS);
#endif
    } else if (item == ITEM_RESET) {
#ifdef SAVE
        if (!save_first())
            return;
#endif
        open = 0;
        CONTROL = CTL_RESET;
        wait(MS(20));
    } else if (item == ITEM_EXIT) {
#ifdef SAVE
        if (!save_first())
            return;
        CONTROL = CTL_OPEN | CTL_RESET;
        save_now();
#endif
        CONTROL = CTL_REBOOT;
        for (;;)
            ;
    } else {
        draw_about();
    }
}

void hud_run(void)
{
    uint32_t last = 0, held = 0, in, stable, pressed, s;

    build_items();
    /* A core with a list has nothing to run yet. The game that core.cfg names
     * loads, or the only one there is, and otherwise the list is open. */
    if (with_list) {
        char game[11];
        int named = default_game(folder_now, game);
        open = 1;
        CONTROL = CTL_OPEN;
        show_list();
#ifdef FILES
        uint32_t cluster, size;
        if (named && file_find(folder_now, game, &cluster, &size))
#ifdef SAVE
            load(cluster, size, game);
#else
            load(cluster, size);
#endif
#else
        for (s = 0; named && s < rows; s++) {
            for (in = 0; in < 8 && games[s].dip[in] == game[in]; in++)
                ;
            if (in == 8)
                break;
        }
        if (!named || s == rows)
            s = rows == 1 ? 0 : rows;
        if (s < rows) {
            sel[S_LIST] = s;
            top[S_LIST] = s < LIST_ROWS ? 0 : s - (LIST_ROWS - 1);
            load();
        }
#endif
    }
    for (;;) {
#ifdef SAVE
        uint32_t drive = save_poll(open);
        CONTROL = (open ? CTL_OPEN : 0) | (hold ? CTL_RESET : 0) | (note ? CTL_NOTE : 0);
#else
        CONTROL = (open ? CTL_OPEN : 0) | (hold ? CTL_RESET : 0);
#endif

        /* an input counts when it reads the same twice, 10 ms apart */
        wait(MS(10));
        in = INPUT;
        stable = in & last;
#ifdef SAVE
        stable |= drive;
#endif
        pressed = stable & ~held;
        held = stable;
        last = in;

        if (pressed & IN_DRIVE) {
            open = !open;
#ifdef SAVE
            note = 0;
            if (open) {
                save_now();
                show_first(S_MENU);
                if (failed)
                    save_error();
            }
#else
            if (open)
                show_first(S_MENU);
#endif
            continue;
        }
        if (!open)
            continue;
        if (screen == S_MENU && rates[0] && (RATE & 1u) != rate_now)
            draw_row(rate_row);
        if (!pressed)
            continue;

        if (screen == S_TEXT) {
            if (pressed & (IN_SELECT | IN_BACK))
                show(behind);
            continue;
        }
        s = sel[screen];
        if (pressed & IN_BACK) {
            if (screen == S_MENU)
                open = 0;
            else
                show(S_MENU);
        } else if (pressed & IN_UP) {
            if (s)
                choose(s - 1);
#ifdef FILES
            else if (screen == S_LIST && before)
                show_part(folder_now, PART_PREVIOUS);
#endif
        } else if (pressed & IN_DOWN) {
            if (s + 1 < count())
                choose(s + 1);
#ifdef FILES
            else if (screen == S_LIST && after)
                show_part(folder_now, PART_NEXT);
#endif
        } else if (screen == S_MENU) {
            menu_key(pressed);
#ifndef FILES
        } else if (screen == S_DIPS) {
            dip_key(pressed);
#endif
        } else if (!rows) {
            continue;
        } else if (pressed & (IN_LEFT | IN_RIGHT)) {
            page_key(pressed);
        } else if (pressed & IN_SELECT) {
#ifdef FILES
            const struct row *r = part_row(s);
            if (r->kind != ROW_FILE) {
                show_part(r->kind == ROW_PARENT ? parent : r->cluster, PART_FIRST);
                continue;
            }
#ifdef SAVE
            char game[8];
            if (!row_name(r, game)) {
                message(LIST_TITLE, "Read error");
                behind = S_LIST;
                continue;
            }
            load(r->cluster, r->size, game);
#else
            load(r->cluster, r->size);
#endif
#else
            load();
#endif
        }
    }
}
