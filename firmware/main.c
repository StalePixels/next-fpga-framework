/* StalePixels FPGA Framework: microcontroller program
 * SPDX-License-Identifier: MPL-2.0
 *
 * Reads the Next's machine settings from /machines/next/config.ini on the
 * SD card (SPI, chip select 0, FAT32) and hands them to the shell, then
 * runs the HUD when the core's folder /machines/<dir>/ has a shell.cfg.
 * Lists and loads game files (.ncr) for the HUD's game list, and reads and
 * writes each game's DIP switch settings file.
 *
 * In a build that gives the SD card to the core, the card goes to it after
 * shell.cfg, and the game list is off.
 */

#include "mcu.h"

#define S_SCANDOUBLER 0x01u
#define S_60HZ        0x02u
#define S_HDMISOUND   0x04u
#define S_SD          0x08u
#define S_FAT32       0x10u
#define S_PS2         0x20u   /* mouse on the first PS/2 port, keyboard on the second */

/* rv32i has no multiply instruction; the compiler calls this instead */
uint32_t __mulsi3(uint32_t a, uint32_t b);
uint32_t __mulsi3(uint32_t a, uint32_t b)
{
    uint32_t r = 0;
    for (; b; b >>= 1, a <<= 1)
        if (b & 1)
            r += a;
    return r;
}

/* the compiler calls these for structure copies and clears */
void *memcpy(void *dst, const void *src, unsigned n);
void *memcpy(void *dst, const void *src, unsigned n)
{
    uint8_t *d = dst;
    const uint8_t *s = src;
    while (n--)
        *d++ = *s++;
    return dst;
}

void *memset(void *dst, int c, unsigned n);
void *memset(void *dst, int c, unsigned n)
{
    uint8_t *d = dst;
    while (n--)
        *d++ = (uint8_t)c;
    return dst;
}

uint8_t buf[512];
static uint8_t hc;                 /* card takes block addresses */
static uint32_t fat_lba, data_lba, spc, fat_size, fat_count, fsinfo_lba;

static uint32_t le16(const uint8_t *p) { return p[0] | (uint32_t)p[1] << 8; }
static uint32_t le32(const uint8_t *p) { return le16(p) | le16(p + 2) << 16; }

static uint8_t spi(uint8_t b)
{
    uint32_t v;
    SPI_DATA = b;
    while ((v = SPI_DATA) & 0x100u)
        ;
    return (uint8_t)v;
}

static void deselect(void)
{
    SPI_CTRL &= ~1u;
    spi(0xff);
}

#define STOP 12                       /* ends a read of many blocks */

static uint8_t cmd(uint8_t n, uint32_t arg, uint8_t crc)
{
    uint8_t r;
    int i;
    if (n != STOP) {                  /* the card is sending when this comes */
        deselect();
        SPI_CTRL |= 1u;
        spi(0xff);
    }
    spi(0x40 | n);
    spi(arg >> 24);
    spi(arg >> 16);
    spi(arg >> 8);
    spi(arg);
    spi(crc);
    if (n == STOP)
        spi(0xff);                    /* what was on its way */
    for (i = 0; i < 10; i++) {
        r = spi(0xff);
        if (!(r & 0x80))
            break;
    }
    return r;
}

static int sd_init(void)
{
    uint32_t t;
    uint8_t r, v2 = 0;
    int i;

    SPI_CTRL = 0;
    for (i = 0; i < 10; i++)
        spi(0xff);
    for (i = 0; cmd(0, 0, 0x95) != 0x01; i++)
        if (i == 10)
            return 0;
    if (cmd(8, 0x1aa, 0x87) == 0x01) {
        spi(0xff);
        spi(0xff);
        if ((spi(0xff) & 0x0f) != 0x01 || spi(0xff) != 0xaa)
            return 0;
        v2 = 1;
    }
    t = TIMER;
    do {
        cmd(55, 0, 0x01);
        r = cmd(41, v2 ? 0x40000000u : 0, 0x01);
        if (TIMER - t > MS(1000))
            return 0;
    } while (r != 0);
    hc = 0;
    if (v2) {
        if (cmd(58, 0, 0x01) != 0)
            return 0;
        hc = (spi(0xff) & 0x40) != 0;
        spi(0xff);
        spi(0xff);
        spi(0xff);
    }
    if (!hc && cmd(16, 512, 0x01) != 0)
        return 0;
    deselect();
    SPI_CTRL = SPI_FAST;
    return 1;
}

/* waits for a block of data from the card */
static int block_start(void)
{
    uint32_t t = TIMER;
    while (spi(0xff) != 0xfe)
        if (TIMER - t > MS(200))
            return 0;
    return 1;
}

static int read_sector(uint32_t lba)
{
    int i;
    if (cmd(17, hc ? lba : lba << 9, 0x01) != 0 || !block_start())
        goto fail;
    for (i = 0; i < 512; i++)
        buf[i] = spi(0xff);
    spi(0xff);
    spi(0xff);
    deselect();
    return 1;
fail:
    deselect();
    return 0;
}

static int write_sector(uint32_t lba)
{
    uint32_t t;
    int i;
    if (cmd(24, hc ? lba : lba << 9, 0x01) != 0)
        goto fail;
    spi(0xff);
    spi(0xfe);
    for (i = 0; i < 512; i++)
        spi(buf[i]);
    spi(0xff);
    spi(0xff);
    if ((spi(0xff) & 0x1f) != 0x05)
        goto fail;
    t = TIMER;
    while (spi(0xff) == 0)                /* busy while the card writes */
        if (TIMER - t > MS(500))
            goto fail;
    deselect();
    return 1;
fail:
    deselect();
    return 0;
}

static int is_fat32(void)
{
    static const char id[] = "FAT32   ";
    int i;
    for (i = 0; i < 8; i++)
        if (buf[82 + i] != id[i])
            return 0;
    return le16(buf + 510) == 0xaa55 && le16(buf + 11) == 512;
}

static int fat_init(void)
{
    uint32_t part = 0;
    if (!read_sector(0))
        return 0;
    if (!is_fat32()) {
        if (le16(buf + 510) != 0xaa55)
            return 0;
        part = le32(buf + 0x1c6);
        if (!read_sector(part) || !is_fat32())
            return 0;
    }
    spc = buf[13];
    fat_lba = part + le16(buf + 14);
    fat_count = buf[16];
    fat_size = le32(buf + 36);
    fsinfo_lba = part + le16(buf + 48);
    data_lba = fat_lba + fat_count * fat_size;
    return le32(buf + 44);
}

static uint32_t cluster_lba(uint32_t c) { return data_lba + (c - 2) * spc; }

/* Calls fn for each entry of a directory whose short name matches pat
 * ('?' matches any character), following the directory's cluster chain,
 * until fn returns nonzero. */
typedef int (*entry_fn)(const uint8_t *d, void *ctx);

/* where the entry dir_scan last passed to its fn is */
static uint32_t scan_lba, scan_off;

static void dir_scan(uint32_t dir, const char *pat, entry_fn fn, void *ctx)
{
    uint32_t s, e;
    int i;
    while (dir >= 2 && dir < 0x0ffffff8u) {
        for (s = 0; s < spc; s++) {
            scan_lba = cluster_lba(dir) + s;
            if (!read_sector(scan_lba))
                return;
            for (e = 0; e < 512; e += 32) {
                const uint8_t *d = buf + e;
                if (pat == 0 && (d[0] == 0 || d[0] == 0xe5)) {
                    scan_off = e;         /* a free entry */
                    fn(d, ctx);
                    return;
                }
                if (d[0] == 0)
                    return;
                if (pat == 0 || d[0] == 0xe5 || d[11] == 0x0f)
                    continue;
                for (i = 0; i < 11 && (pat[i] == '?' || d[i] == (uint8_t)pat[i]); i++)
                    ;
                scan_off = e;
                if (i == 11 && fn(d, ctx))
                    return;
            }
        }
        if (!read_sector(fat_lba + (dir >> 7)))
            return;
        dir = le32(buf + ((dir & 127) << 2)) & 0x0fffffffu;
    }
}

static uint32_t entry_cluster(const uint8_t *d) { return le16(d + 26) | le16(d + 20) << 16; }

struct found { uint32_t cluster, size, hit, lba, off; };

static int found_fn(const uint8_t *d, void *ctx)
{
    struct found *f = ctx;
    f->cluster = entry_cluster(d);
    f->size = le32(d + 28);
    f->hit = 1;
    f->lba = scan_lba;
    f->off = scan_off;
    return 1;
}

/* Finds a short name in a directory. Returns its first cluster, or 0;
 * *size gets its length. */
static uint32_t find(uint32_t dir, const char *name, uint32_t *size)
{
    struct found f = { 0, 0, 0, 0, 0 };
    dir_scan(dir, name, found_fn, &f);
    *size = f.size;
    return f.cluster;
}

/* game files */

struct list { struct game *g; int n, max; };

static int list_fn(const uint8_t *d, void *ctx)
{
    struct list *l = ctx;
    if (d[11] & 0x18)                 /* a directory or the volume label */
        return 0;
    int i;
    l->g[l->n].cluster = entry_cluster(d);
    l->g[l->n].size = le32(d + 28);
    for (i = 0; i < 8; i++)
        l->g[l->n].sfn[i] = d[i];
    return ++l->n == l->max;
}

int ncr_list(uint32_t dir, struct game *g, int max)
{
    struct list l = { g, 0, max };
    int i, j, n = 0;
    dir_scan(dir, "????????NCR", list_fn, &l);
    /* keep the files whose first sector is a game file header */
    for (i = 0; i < l.n; i++) {
        if (g[i].cluster < 2 || g[i].size < 12 || !read_sector(cluster_lba(g[i].cluster)) ||
            buf[0] != 'S' || buf[1] != 'P' || buf[2] != 'N' || buf[3] != 'C')
            continue;
        g[n] = g[i];
        g[n].name_len = buf[5] < GAME_NAME ? buf[5] : GAME_NAME;
        for (j = 0; j < g[n].name_len; j++)
            g[n].name[j] = buf[8 + j];
        n++;
    }
    return n;
}

/* Loads a game file through the download port. The file is contiguous: one
 * read of many blocks takes its sectors in order from its first cluster. The
 * hardware takes the bytes from the card, so they are never in RAM, but for
 * the header's. */

static uint32_t block_left;           /* bytes of the card's block still to come */
static uint32_t block_crc;            /* bytes of its own CRC after them */

/* the next n bytes of the file, into the CRC and an open download */
static int take(uint32_t n)
{
    uint32_t part, t;
    while (n) {
        if (!block_left) {
            for (; block_crc; block_crc--)
                spi(0xff);
            if (!block_start())
                return 0;
            block_left = 512;
            block_crc = 2;
        }
        part = n < block_left ? n : block_left;
        SPI_RUN = part;
        t = TIMER;
        while (SPI_RUN & RUN_BUSY)
            if (TIMER - t > MS(500))  /* the core does not take them */
                return 0;
        n -= part;
        block_left -= part;
    }
    return 1;
}

uint8_t dip_raw[NCR_HEADER];
uint32_t dip_records;

static int load(uint32_t size)
{
    const uint8_t *rec;
    uint32_t i, r, head, dips, total;
    int ok;

    /* the header, a byte at a time, for the program as well as the CRC */
    for (i = 0; i < NCR_HEADER; i++) {
        if (!take(1))
            return LOAD_READ_ERROR;
        buf[i] = (uint8_t)SPI_DATA;
    }
    rec = buf + 8 + buf[5];
    head = 8 + buf[5] + 12u * buf[6];
    dips = head;
    for (r = 0; r < buf[7] && head < NCR_HEADER; r++)
        head += 1 + buf[head];
    if (buf[4] != 1 || head > NCR_HEADER)
        return LOAD_BAD_FILE;
    for (i = dips; i < head; i++)
        dip_raw[i - dips] = buf[i];
    dip_records = buf[7];
    total = NCR_HEADER + 4;
    for (r = 0; r < buf[6]; r++)
        total += le32(rec + 12 * r + 8);
    if (total != size)
        return LOAD_BAD_FILE;

    for (r = 0; r < buf[6]; r++, rec += 12) {
        uint32_t index = (uint32_t)rec[0] << 8;
        DL_CTRL = index;
        DL_CTRL = index | 1u;
        DL_ADDR = le32(rec + 4) - 1;
        ok = take(le32(rec + 8));
        DL_CTRL = index;
        if (!ok)
            return LOAD_READ_ERROR;
    }
    if (!take(4))
        return LOAD_READ_ERROR;
    return SPI_RUN & RUN_GOOD ? LOAD_OK : LOAD_CRC_ERROR;
}

int ncr_load(const struct game *g)
{
    uint32_t lba = cluster_lba(g->cluster), t;
    int result = LOAD_READ_ERROR;

    if (cmd(18, hc ? lba : lba << 9, 0x01) == 0) {
        block_left = block_crc = 0;
        result = load(g->size);
        /* no answer: what looked like a bad file was a card that is gone */
        if (cmd(STOP, 0, 0x01) & 0x80 && result != LOAD_OK)
            result = LOAD_READ_ERROR;
        t = TIMER;
        while (spi(0xff) != 0xff && TIMER - t < MS(500))
            ;                         /* busy while the card stops */
    }
    deselect();
    return result;
}

/* DIP switch settings files: <the game file's short name>.DIP in the core's
 * folder, holding the DIP switch bytes */

static void settings_name(const struct game *g, char *name)
{
    int i;
    for (i = 0; i < 8; i++)
        name[i] = (char)g->sfn[i];
    name[8] = 'D';
    name[9] = 'I';
    name[10] = 'P';
    name[11] = 0;
}

int dip_read(uint32_t folder, const struct game *g, uint8_t *bytes, uint32_t n)
{
    char name[12];
    uint32_t c, size, i;
    settings_name(g, name);
    c = find(folder, name, &size);
    if (c < 2 || size != n || !read_sector(cluster_lba(c)))
        return 0;
    for (i = 0; i < n; i++)
        bytes[i] = buf[i];
    return 1;
}

static void put16(uint8_t *p, uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void put32(uint8_t *p, uint32_t v) { put16(p, v); put16(p + 2, v >> 16); }

static int fsinfo_valid(void)
{
    return le32(buf) == 0x41615252u && le32(buf + 484) == 0x61417272u;
}

/* takes the first free cluster from the FSInfo hint on, and marks it as a
 * one-cluster file in every FAT copy. FSInfo then gets the free cluster
 * count 0xFFFFFFFF (unknown) and the hint moves past the cluster. Returns 0
 * when there is no free cluster. */
static uint32_t fat_alloc(void)
{
    uint32_t c = 2, last = fat_size * 128, f, sec;
    if (read_sector(fsinfo_lba) && fsinfo_valid() && le32(buf + 492) >= 2 && le32(buf + 492) < last)
        c = le32(buf + 492);
    for (sec = 0xffffffffu; c < last; c++) {
        if (c >> 7 != sec) {
            sec = c >> 7;
            if (!read_sector(fat_lba + sec))
                return 0;
        }
        if ((le32(buf + ((c & 127) << 2)) & 0x0fffffffu) == 0) {
            put32(buf + ((c & 127) << 2), 0x0fffffffu);
            for (f = 0; f < fat_count; f++)
                if (!write_sector(fat_lba + f * fat_size + sec))
                    return 0;
            if (read_sector(fsinfo_lba) && fsinfo_valid()) {
                put32(buf + 488, 0xffffffffu);
                put32(buf + 492, c + 1);
                if (!write_sector(fsinfo_lba))
                    return 0;
            }
            return c;
        }
    }
    return 0;
}

int dip_write(uint32_t folder, const struct game *g, const uint8_t *bytes, uint32_t n)
{
    char name[12];
    struct found f = { 0, 0, 0, 0, 0 };
    uint32_t c, i, lba, off;
    settings_name(g, name);
    dir_scan(folder, name, found_fn, &f);
    if (!f.hit) {
        /* no such file: a free directory entry for it */
        dir_scan(folder, 0, found_fn, &f);
        if (!f.hit)
            return 0;
        f.cluster = 0;
    }
    lba = f.lba;
    off = f.off;
    c = f.cluster;
    if (c < 2 && (c = fat_alloc()) == 0)
        return 0;
    for (i = 0; i < 512; i++)
        buf[i] = i < n ? bytes[i] : 0;
    if (!write_sector(cluster_lba(c)) || !read_sector(lba))
        return 0;
    for (i = 0; i < 11; i++)
        buf[off + i] = (uint8_t)name[i];
    buf[off + 11] = 0x20;                 /* archive */
    for (i = 12; i < 32; i++)
        buf[off + i] = 0;
    put16(buf + off + 16, 0x0021);        /* created and written 1980-01-01 */
    put16(buf + off + 18, 0x0021);
    put16(buf + off + 24, 0x0021);
    put16(buf + off + 20, c >> 16);
    put16(buf + off + 26, c);
    put32(buf + off + 28, n);
    return write_sector(lba);
}

/* key=value line scan: a line that starts with one of the keys and '='
 * sets that setting from the digit after it. */
#define KEYS 4
static const char *const keys[KEYS] = { "scandoubler=", "50_60hz=", "hdmisound=", "ps2=" };
static const uint8_t key_bit[KEYS] = { S_SCANDOUBLER, S_60HZ, S_HDMISOUND, S_PS2 };

static uint32_t read_config(uint32_t c, uint32_t size, uint32_t set)
{
    uint32_t lba = cluster_lba(c), n;
    uint8_t m[KEYS];              /* key still matching this line */
    uint32_t col = 0;
    int k;
    for (k = 0; k < KEYS; k++)
        m[k] = 1;
    for (n = 0; n < size; n++) {
        uint8_t ch;
        if ((n & 511) == 0 && !read_sector(lba++))
            break;
        ch = buf[n & 511];
        if (ch == '\n' || ch == '\r') {
            col = 0;
            for (k = 0; k < KEYS; k++)
                m[k] = 1;
            continue;
        }
        for (k = 0; k < KEYS; k++) {
            if (!m[k])
                continue;
            if (keys[k][col] == 0) {
                if (ch == '0')
                    set &= ~(uint32_t)key_bit[k];
                else if (ch == '1')
                    set |= key_bit[k];
                m[k] = 0;
            } else if ((uint8_t)keys[k][col] != ch) {
                m[k] = 0;
            }
        }
        col++;
    }
    return set;
}

int main(void)
{
    uint32_t set = S_SCANDOUBLER | S_60HZ | S_HDMISOUND | S_PS2;
    uint32_t m = 0, c, size = 0, cfg = 0, folder = 0;
    char dir[12];
    int i;

    if (sd_init()) {
        set |= S_SD;
        c = fat_init();
        if (c) {
            set |= S_FAT32;
            m = find(c, "MACHINES   ", &size);
            if (m && (c = find(m, "NEXT       ", &size)) &&
                (c = find(c, "CONFIG  INI", &size)))
                set = read_config(c, size, set);
        }
    }
    /* the first write also tells the shell that it has the settings: the
     * PS/2 keyboard starts then, on the pins that S_PS2 gives */
    SETTINGS = set;

    /* the core's folder, by the short name the shell holds for it */
    for (i = 0; i < 4; i++) {
        dir[i] = (char)(DIR_LO >> (8 * i));
        dir[i + 4] = (char)(DIR_HI >> (8 * i));
    }
    dir[8] = dir[9] = dir[10] = ' ';
    dir[11] = 0;
    if (m && (folder = find(m, dir, &size)) && (c = find(folder, "SHELL   CFG", &size)) &&
        read_sector(cluster_lba(c)))
        cfg = size < 512 ? size : 512;

    /* the card to the core: deselected, whatever happened above, and with
     * eight clocks after that, so it has let go of its data pin */
    deselect();
    CONTROL = CTL_SD;

    if (cfg)
        hud_run(buf, cfg, folder);
    for (;;)
        ;
}
