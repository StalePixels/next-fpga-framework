/* StalePixels FPGA Framework: microcontroller program
 * SPDX-License-Identifier: MPL-2.0
 *
 * Reads the Next's machine settings from /machines/next/config.ini on the
 * SD card (SPI, chip select 0, FAT32) and hands them to the shell, then
 * runs the HUD when the core's folder /machines/<dir>/ has a shell.cfg.
 *
 * There are two programs. The one for the game list lists and loads game
 * files (.ncr), and reads and writes each game's DIP switch settings file.
 * The one for the file picker, compiled with FILES defined, lists the card's
 * folders and loads a plain file.
 *
 * In a build that gives the SD card to the core, the card goes to it after
 * shell.cfg, and the HUD has no list.
 */

#include "mcu.h"

/* The RAM is small: this is for code that runs once, or where the card does
 * most of the waiting. */
#define SMALL __attribute__((minsize))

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
static uint32_t fat_lba, data_lba, spc;
static uint32_t clusters;             /* the volume's size */
#ifdef FILES
static uint32_t root;                 /* the root folder */
static uint32_t buf_lba;              /* the sector that buf holds, or 0 */
#else
static uint32_t fat_size, fat_count, fsinfo_lba;
#endif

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

SMALL static int sd_init(void)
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

#ifdef FILES
/* A folder's sectors take most of the time that a scan takes. So there is no
 * wait for each byte: with the fast clock one takes 16 clocks, and the next
 * instruction reads it after 32 or more. */
static int read_into(uint8_t *p, uint32_t lba)
{
    uint8_t *end = p + 512;
    int ok = cmd(17, hc ? lba : lba << 9, 0x01) == 0 && block_start();
    while (ok && p != end) {
#define BYTE(i) SPI_DATA = 0xff; p[i] = (uint8_t)SPI_DATA
        BYTE(0);
        BYTE(1);
        BYTE(2);
        BYTE(3);
        BYTE(4);
        BYTE(5);
        BYTE(6);
        BYTE(7);
        p += 8;
    }
    if (ok) {
        spi(0xff);
        spi(0xff);
    }
    deselect();
    return ok;
}

static int read_sector(uint32_t lba)
{
    buf_lba = 0;
    if (!read_into(buf, lba))
        return 0;
    buf_lba = lba;
    return 1;
}
#else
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
#endif

SMALL static int is_fat32(void)
{
    static const char id[] = "FAT32   ";
    int i;
    for (i = 0; i < 8; i++)
        if (buf[82 + i] != id[i])
            return 0;
    return le16(buf + 510) == 0xaa55 && le16(buf + 11) == 512;
}

SMALL static int fat_init(void)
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
    data_lba = fat_lba + buf[16] * le32(buf + 36);
    clusters = le32(buf + 32) - (data_lba - part);
    for (uint32_t s = spc; s > 1; s >>= 1)
        clusters >>= 1;
#ifdef FILES
    root = le32(buf + 44);
#else
    fat_count = buf[16];
    fat_size = le32(buf + 36);
    fsinfo_lba = part + le16(buf + 48);
#endif
    return le32(buf + 44);
}

static uint32_t cluster_lba(uint32_t c) { return data_lba + (c - 2) * spc; }

/* A cluster chain. Its next cluster, or one of these, which are not valid
 * clusters: */
#define CHAIN_END   0u
#define CHAIN_BAD   1u                /* free, bad, off the volume, or a loop */
#define CHAIN_ERROR 0xffffffffu       /* the card does not answer */

/* A loop shows when the chain comes back to chain_mark, which moves to the
 * cluster after 1, 2, 4, 8... steps. In a chain with a loop among its first n
 * clusters, that is within 3 * n steps. */
static uint32_t chain_mark, chain_steps, chain_move;

static void chain_start(uint32_t c)
{
    chain_mark = c;
    chain_steps = 0;
    chain_move = 1;
}

static int valid(uint32_t c) { return c - 2 < clusters; }

static uint32_t chain_next(uint32_t c)
{
    uint32_t lba = fat_lba + (c >> 7);
#ifdef FILES
    if (buf_lba != lba)               /* else buf holds it already */
#endif
    if (!read_sector(lba))
        return CHAIN_ERROR;
    c = le32(buf + ((c & 127) << 2)) & 0x0fffffffu;
    if (c >= 0x0ffffff8u)
        return CHAIN_END;
    if (!valid(c) || c == chain_mark)
        return CHAIN_BAD;
    if (++chain_steps == chain_move) {
        chain_mark = c;
        chain_move <<= 1;
    }
    return c;
}

/* A walk through a folder's sectors. It ends in any case: at a loop, and
 * after the 65536 entries that a FAT32 folder can have. */
#define FOLDER_SECTORS 4096
static uint32_t walk_cluster, walk_sector, walk_left;

static void walk_start(uint32_t dir)
{
    walk_cluster = dir;
    walk_sector = 0;
    walk_left = FOLDER_SECTORS;
    chain_start(dir);
}

/* the folder's next sector, CHAIN_END after the last, or CHAIN_ERROR */
static uint32_t walk_next(void)
{
    if (walk_sector == spc) {
        walk_cluster = chain_next(walk_cluster);
        walk_sector = 0;
    }
    if (walk_cluster == CHAIN_ERROR)
        return CHAIN_ERROR;
    if (!valid(walk_cluster) || !walk_left--)
        return CHAIN_END;
    return cluster_lba(walk_cluster) + walk_sector++;
}

/* Calls fn for each entry of a directory whose short name matches pat
 * ('?' matches any character), until fn returns nonzero. */
typedef int (*entry_fn)(const uint8_t *d, void *ctx);

/* where the entry dir_scan last passed to its fn is */
static uint32_t scan_lba, scan_off;

SMALL static void dir_scan(uint32_t dir, const char *pat, entry_fn fn, void *ctx)
{
    uint32_t e;
    int i;
    walk_start(dir);
    while ((scan_lba = walk_next()) != CHAIN_END) {
        if (scan_lba == CHAIN_ERROR || !read_sector(scan_lba))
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
SMALL static uint32_t find(uint32_t dir, const char *name, uint32_t *size)
{
    struct found f = { 0, 0, 0, 0, 0 };
    dir_scan(dir, name, found_fn, &f);
    *size = f.size;
    return f.cluster;
}

#ifndef FILES
/* game files */

struct list { struct game *g; int n, max; };

static int list_fn(const uint8_t *d, void *ctx)
{
    struct list *l = ctx;
    if (d[11] & 0x18)                 /* a directory or the volume label */
        return 0;
    int i;
    for (i = 0; i < l->n; i++)
        if (l->g[i].cluster == entry_cluster(d))
            return 0;                 /* read twice, in a chain with a loop */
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
#endif

/* Loads a file through the download port. A game file is contiguous: one
 * read of many blocks takes its sectors in order from its first cluster. The
 * hardware takes the bytes from the card, so they are never in RAM, but for
 * a game file's header. */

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

#ifndef FILES
uint8_t dip_raw[NCR_HEADER];
uint32_t dip_records;

static int load(uint32_t size)
{
    const uint8_t *rec;
    uint32_t i, r, head, dips, total;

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
        if (!take(le32(rec + 8)))
            return LOAD_READ_ERROR;
        DL_CTRL = index;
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
    /* After an error the download is still on. It ends only when the card has
     * stopped: a run that waits for the core goes on at its end. */
    DL_CTRL = 0;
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
 * when there is no free cluster: the FAT can have entries past the volume's
 * last cluster, which are not taken. */
static uint32_t fat_alloc(void)
{
    uint32_t c = 2, last = clusters + 2, f, sec;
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
    if (!valid(c) && (c = fat_alloc()) == 0)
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

#else
/* the file picker */

uint8_t file_ext[3];
uint32_t parent;

/* The folder's last 64 entries. A long name comes before its entry in up to
 * 20 pieces, last piece first, and stays here until its entry comes. */
static uint8_t entries[64 * 32];

static uint8_t *entry_at(uint32_t n) { return entries + ((n & 63) << 5); }

/* The row for the entry being looked at, in the part's spare place. Its name
 * is decoded a character at a time, only as far as a comparison needs:
 * row->len characters up to now. */
static struct row *row;
static uint32_t row_n;                /* the entry's number in the folder */
static uint32_t row_pieces;           /* of its long name still to decode, or 0 */

/* where the characters are in a piece of a long name, two bytes each */
static const uint8_t lfn_at[13] = { 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30 };

/* a character of a name as a tile code */
static uint8_t tile(uint32_t c)
{
    return c < 32 || c > 126 || c == '^' || c == '`' ? '?' : (uint8_t)c;
}

static int upper(int c) { return c >= 'a' && c <= 'z' ? c - 32 : c; }

/* decodes the row's next character; returns 0 at the end of its name */
static int row_more(void)
{
    uint32_t i = row->len, piece = i < 13 ? 1 : 2, c = 0;
    if (i < GAME_NAME && piece <= row_pieces)
        c = le16(entry_at(row_n - piece) + lfn_at[i < 13 ? i : i - 13]);
    if (c == 0) {
        row_pieces = 0;
        return 0;
    }
    row->name[i] = tile(c);
    row->len++;
    return 1;
}

/* The order of the rows: less than 0 when row comes before b. The place on
 * the card is the last part, so that no two entries are equal. */
static int compare(const struct row *b)
{
    int i, c, d;
    if (row->kind != b->kind)
        return row->kind - b->kind;
    for (i = 0; i < row->len || row_more(); i++) {
        if (i == b->len)
            return 1;
        c = row->name[i];
        d = b->name[i];
        if (c != d && (d = upper(c) - upper(d)) != 0)
            return d;
    }
    if (i < b->len)
        return -1;
    if (row->lba != b->lba)
        return row->lba < b->lba ? -1 : 1;
    return row->entry - b->entry;
}

/* less than 0 when row comes before b in p, which up turns round */
static int part_compare(const struct part *p, const struct row *b)
{
    int d = compare(b);
    return p->up ? -d : d;
}

/* The place in p where row belongs, or -1. The first row past a full p has
 * place PART_ROWS, and add_row notes it. In a big folder most rows are past a
 * full p or before the edge, so these two come first. */
static int row_place(struct part *p, const struct row *edge)
{
    int low = 0, high = p->n, d;
    if (high == PART_ROWS) {
        d = part_compare(p, &p->row[p->order[high - 1]]);
        if (d > 0)
            return p->more ? -1 : high;
        if (d == 0)
            return -1;                /* read twice, in a chain with a loop */
        high--;
    }
    if (edge && part_compare(p, edge) <= 0)
        return -1;
    while (low < high) {
        int middle = (low + high) >> 1;
        d = part_compare(p, &p->row[p->order[middle]]);
        if (d == 0)
            return -1;
        if (d < 0)
            high = middle;
        else
            low = middle + 1;
    }
    return low;
}

/* puts row at place i, and takes the place of the row that drops out, or a
 * free one, for the next */
static void add_row(struct part *p, int i)
{
    int j;
    if (p->n == PART_ROWS)
        p->more = 1;
    else
        p->n++;
    if (i == PART_ROWS)
        return;
    for (j = PART_ROWS; j > i; j--)
        p->order[j] = p->order[j - 1];
    p->order[i] = (uint8_t)(row - p->row);
    row = &p->row[p->order[PART_ROWS]];
}

/* How many pieces the long name of entry d has: 0 when it has none. They
 * are in order, and each has the checksum of the short name. */
static uint32_t lfn_pieces(const uint8_t *d)
{
    const uint8_t *p;
    uint32_t i, sum = 0;
    if ((entry_at(row_n - 1)[11] & 0x3f) != 0x0f)
        return 0;
    for (i = 0; i < 11; i++)
        sum = ((sum << 7 | sum >> 1) + d[i]) & 0xff;
    for (i = 1; i <= 20; i++) {
        p = entry_at(row_n - i);
        if ((p[0] & 0xbf) != i || (p[11] & 0x3f) != 0x0f || p[13] != sum)
            return 0;
        if (p[0] & 0x40)
            return i;
    }
    return 0;
}

/* Whether a long name's extension is as long as file_ext. The short name has
 * a longer one cut to its first 3 characters. */
static int lfn_ext(uint32_t pieces)
{
    const uint8_t *p = entry_at(row_n - pieces);
    int dot = 0;
    while (dot < 13 && le16(p + lfn_at[dot]))
        dot++;
    dot -= file_ext[2] != ' ' ? 4 : file_ext[1] != ' ' ? 3 : 2;
    if (dot < 0) {                    /* in the piece before the last */
        if (pieces == 1)
            return 0;
        p = entry_at(row_n - pieces + 1);
        dot += 13;
    }
    return le16(p + lfn_at[dot]) == '.';
}

static void folder_entry(const uint8_t *d, struct part *p, const struct row *edge)
{
    uint32_t pieces, i;
    int place;

    if (d[0] == 0xe5 || (d[11] & 0x3f) == 0x0f)
        return;                       /* deleted, or a piece of a long name */
    if (d[0] == '.') {                /* . or .., which has its row already */
        if (d[1] == '.' && entry_cluster(d))
            parent = entry_cluster(d);
        return;
    }
    if (d[11] & 0x0e)                 /* hidden, system or the volume label */
        return;
    row->kind = ROW_FOLDER;
    if (!(d[11] & 0x10)) {
        row->kind = ROW_FILE;
        for (i = 0; i < 3; i++)
            if (d[8 + i] != file_ext[i])
                return;
    }
    row->len = 0;
    row_pieces = pieces = lfn_pieces(d);
    if (!row_more()) {
        pieces = 0;
        for (i = 0; i < 11; i++) {
            if (i == 8 && d[8] != ' ')
                row->name[row->len++] = '.';
            if (d[i] != ' ')
                row->name[row->len++] = tile(d[i]);
        }
    }
    place = row_place(p, edge);
    if (place < 0 || (pieces && row->kind == ROW_FILE && !lfn_ext(pieces)))
        return;
    while (row_more())
        ;
    row->cluster = entry_cluster(d);
    row->size = le32(d + 28);
    add_row(p, place);
}

int folder_part(uint32_t dir, const struct row *edge, struct part *p)
{
    uint32_t e, lba;
    uint8_t *d;
    int i;

    p->n = p->more = 0;
    for (i = 0; i <= PART_ROWS; i++)
        p->order[i] = (uint8_t)i;
    row = &p->row[PART_ROWS];
    row_n = 0;
    entry_at(63)[11] = 0;             /* no long name before the first entry */
    parent = root;                    /* the root is cluster 0 in a .. entry */
    if (dir != root) {
        row->kind = ROW_PARENT;
        row->name[0] = row->name[1] = '.';
        row->len = 2;
        row->lba = 0;
        row->entry = 0;
        row_pieces = 0;
        i = row_place(p, edge);
        if (i >= 0)
            add_row(p, i);
    }
    walk_start(dir);
    while ((lba = walk_next()) != CHAIN_END) {
        d = entry_at(row_n);
        if (lba == CHAIN_ERROR || !read_into(d, lba))
            return 0;
        for (e = 0; e < 16; e++, d += 32, row_n++) {
            if (d[0] == 0)
                return 1;
            row->lba = lba;
            row->entry = e & 15;
            folder_entry(d, p, edge);
        }
    }
    return 1;
}

/* one read of many blocks: the next n bytes of the file, from lba on */
static int take_piece(uint32_t lba, uint32_t n)
{
    uint32_t t;
    int ok = 0;
    if (cmd(18, hc ? lba : lba << 9, 0x01) == 0) {
        block_left = block_crc = 0;
        ok = take(n);
        cmd(STOP, 0, 0x01);
        t = TIMER;
        while (spi(0xff) != 0xff && TIMER - t < MS(500))
            ;                         /* busy while the card stops */
    }
    deselect();
    return ok;
}

/* The clusters that follow each other on the card are one piece. After the
 * last cluster the chain must end: one that does not is followed for as long
 * as it takes to know that it has no loop. */
SMALL static int load(uint32_t c, uint32_t size)
{
    uint32_t bytes = spc << 9, first, last, n, more;
    while (size) {
        if (!valid(c))
            return c == CHAIN_ERROR ? LOAD_READ_ERROR : LOAD_BAD_FILE;
        first = c;
        n = 0;
        do {
            uint32_t part = size < bytes ? size : bytes;
            n += part;
            size -= part;
            last = c;
            c = chain_next(c);
        } while (size && c == last + 1);
        if (!size) {
            for (more = 3 * chain_steps + 3; more && valid(c); more--)
                c = chain_next(c);
            if (c == CHAIN_BAD)
                return LOAD_BAD_FILE;
            if (c == CHAIN_ERROR)
                return LOAD_READ_ERROR;
        }
        if (!take_piece(cluster_lba(first), n))
            return LOAD_READ_ERROR;
    }
    return LOAD_OK;
}

SMALL int file_load(uint32_t cluster, uint32_t size)
{
    int result;
    if (!size)
        return LOAD_BAD_FILE;
    chain_start(cluster);
    DL_CTRL = 0;
    DL_CTRL = 1;
    DL_ADDR = 0u - 1u;
    result = load(cluster, size);
    DL_CTRL = 0;
    return result;
}
#endif

/* key=value line scan: a line that starts with one of the keys and '='
 * sets that setting from the digit after it. */
#define KEYS 4
static const char *const keys[KEYS] = { "scandoubler=", "50_60hz=", "hdmisound=", "ps2=" };
static const uint8_t key_bit[KEYS] = { S_SCANDOUBLER, S_60HZ, S_HDMISOUND, S_PS2 };

SMALL static uint32_t read_config(uint32_t c, uint32_t size, uint32_t set)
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

SMALL int main(void)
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
