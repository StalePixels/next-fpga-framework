/* StalePixels FPGA Framework: microcontroller program
 * SPDX-License-Identifier: MPL-2.0
 *
 * Finds the SD card (SPI, FAT32) with the Next's /machines/next/config.ini, on
 * either chip select, and hands the machine settings in it to the shell. Then
 * runs the HUD when the core's folder /machines/<dir>/ has a shell.cfg.
 *
 * There are two programs. The one for the game list lists and loads game
 * files (.ncr), and reads and writes each game's DIP switch settings file.
 * The one for the file picker, compiled with FILES defined, lists the card's
 * folders and loads a plain file. Each has a second build, with SAVE defined,
 * which also keeps a memory of the core in a file for each game.
 *
 * In a build that gives the SD card to the core, the card goes to it after
 * shell.cfg, and the HUD has no list.
 */

#include "mcu.h"

/* the programs that write to the card */
#if !defined(FILES) || defined(SAVE)
#define WRITES
#endif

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

/* the compiler calls this too, for structure copies */
void *memcpy(void *dst, const void *src, unsigned n)
{
    uint8_t *d = dst;
    const uint8_t *s = src;
    while (n--)
        *d++ = *s++;
    return dst;
}

ALIGNED uint8_t buf[512];
static uint32_t card;                 /* 0, or SPI_CARD1 */
static uint8_t hc;                    /* card takes block addresses */
static uint8_t spc;                   /* sectors in a cluster */
static uint32_t fat_lba, data_lba;
static uint32_t clusters;             /* the volume's size */
#ifdef FILES
static uint32_t root;                 /* the root folder */
static uint32_t buf_lba;              /* the sector that buf holds, or 0 */
#endif
#ifdef WRITES
static uint32_t fat_size, fsinfo_lba;
static uint8_t fat_count;
#endif

/* a number at an even place, or at a multiple of 4, in a buffer that is
 * aligned */
#define U16(p) (*(half *)(p))
#define U32(p) (*(word *)(p))
typedef uint16_t half __attribute__((may_alias));
typedef uint32_t word __attribute__((may_alias));

/* a number at any place */
static uint32_t le16(const uint8_t *p) { return p[0] | (uint32_t)p[1] << 8; }

static uint8_t spi(uint32_t b)
{
    uint32_t v;
    SPI_DATA = b;
    while ((v = SPI_DATA) & 0x100u)
        ;
    return (uint8_t)v;
}

/* receives n bytes and returns the last */
static uint8_t receive(int n)
{
    uint8_t b;
    do
        b = spi(0xff);
    while (--n);
    return b;
}

/* The same for one byte, with no wait, when the clock is fast: a byte takes 16
 * clocks then, and the next instruction reads it after 32 or more. */
static inline uint8_t receive_fast(void)
{
    SPI_DATA = 0xff;
    return (uint8_t)SPI_DATA;
}

/* receives bytes until one is v; returns 0 when none is in time */
static int wait_for(uint8_t v, uint32_t time)
{
    uint32_t t = TIMER;
    while (receive_fast() != v)
        if (TIMER - t > time)
            return 0;
    return 1;
}

static void deselect(void)
{
    SPI_CTRL &= ~1u;
    spi(0xff);
}

#define STOP 12                       /* ends a read of many blocks */

static uint8_t cmd(uint32_t n, uint32_t arg, uint32_t crc)
{
    uint8_t r;
    int i;
    if (n != STOP) {                  /* the card is sending when this comes */
        deselect();
        SPI_CTRL |= 1u;
        spi(0xff);
    }
    spi(0x40 | n);
    for (i = 24; i >= 0; i -= 8)
        spi(arg >> i);
    spi(crc);
    if (n == STOP)
        spi(0xff);                    /* what was on its way */
    for (i = 10; i; i--) {
        r = spi(0xff);
        if (!(r & 0x80))
            break;
    }
    return r;
}

/* a command for the block at lba; returns 0 when the card takes it */
static uint8_t block_cmd(uint32_t n, uint32_t lba)
{
    return cmd(n, hc ? lba : lba << 9, 0x01);
}

/* the card on the chip select in card, to SPI mode */
static int go_idle(void)
{
    int i;
    SPI_CTRL = card;
    receive(10);
    for (i = 11; cmd(0, 0, 0x95) != 0x01;)
        if (!--i)
            return 0;
    return 1;
}

static int sd_init(void)
{
    uint32_t t, v2 = 0;

    hc = 0;
#ifdef FILES
    buf_lba = 0;
#endif
    if (!go_idle())
        return 0;
    if (cmd(8, 0x1aa, 0x87) == 0x01) {
        if ((receive(3) & 0x0f) != 0x01 || spi(0xff) != 0xaa)
            return 0;
        v2 = 0x40000000u;
    }
    t = TIMER;
    for (;;) {
        cmd(55, 0, 0x01);
        if (cmd(41, v2, 0x01) == 0)
            break;
        if (TIMER - t > MS(1000))
            return 0;
    }
    if (v2) {
        if (cmd(58, 0, 0x01) != 0)
            return 0;
        hc = spi(0xff) & 0x40;
        receive(3);
    }
    if (!hc && cmd(16, 512, 0x01) != 0)
        return 0;
    deselect();
    SPI_CTRL = card | SPI_FAST;
    return 1;
}

static int read_into(uint8_t *p, uint32_t lba)
{
    uint8_t *end = p + 512;
    int ok = block_cmd(17, lba) == 0 && wait_for(0xfe, MS(200));
    if (ok) {
        do
            *p++ = receive_fast();
        while (p != end);
        receive(2);
    }
    deselect();
    return ok;
}

static int read_sector(uint32_t lba)
{
#ifdef FILES
    if (lba && lba == buf_lba)
        return 1;
    buf_lba = 0;
    if (!read_into(buf, lba))
        return 0;
    buf_lba = lba;
    return 1;
#else
    return read_into(buf, lba);
#endif
}

#ifdef WRITES
static int write_sector(uint32_t lba)
{
    int i, ok = 0;
#ifdef FILES
    buf_lba = 0;
#endif
    if (block_cmd(24, lba) == 0) {
        spi(0xff);
        spi(0xfe);
        for (i = 0; i < 512; i++)
            spi(buf[i]);
        ok = (receive(3) & 0x1f) == 0x05 && wait_for(0xff, MS(500));   /* busy while it writes */
    }
    deselect();
#ifdef FILES
    if (ok)
        buf_lba = lba;
#endif
    return ok;
}
#endif

static int is_fat32(void)
{
    return U16(buf + 82) == 0x4146 && U32(buf + 84) == 0x20323354u && U16(buf + 88) == 0x2020 &&   /* FAT32 */
           U16(buf + 510) == 0xaa55 && le16(buf + 11) == 512;
}

static uint32_t fat_init(void)
{
    uint32_t part = 0, i, size;
    if (!read_sector(0))
        return 0;
    if (!is_fat32()) {
        if (U16(buf + 510) != 0xaa55)
            return 0;
        part = U16(buf + 0x1c6) | (uint32_t)U16(buf + 0x1c8) << 16;
        if (!read_sector(part) || !is_fat32())
            return 0;
    }
    spc = buf[13];
    size = U32(buf + 36);
    fat_lba = part + U16(buf + 14);
    data_lba = fat_lba + buf[16] * size;
    clusters = U32(buf + 32) - (data_lba - part);
    for (i = spc; i > 1; i >>= 1)
        clusters >>= 1;
#ifdef FILES
    root = U32(buf + 44);
#endif
#ifdef WRITES
    fat_count = buf[16];
    fat_size = size;
    fsinfo_lba = part + U16(buf + 48);
#endif
    return U32(buf + 44);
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

/* the FAT's entry for cluster c, in buf; or 0 on a read error */
static word *fat_entry(uint32_t c)
{
    return read_sector(fat_lba + (c >> 7)) ? &U32(buf + ((c & 127) << 2)) : 0;
}

static uint32_t chain_next(uint32_t c)
{
    word *e = fat_entry(c);
    if (!e)
        return CHAIN_ERROR;
    c = *e & 0x0fffffffu;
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

/* A walk through a folder's entries. It ends in any case: at a loop, and
 * after the 65536 entries that a FAT32 folder can have. The sectors go to
 * walk_buf in turn, KEEP of them. */
#define FOLDER_SECTORS 4096
#ifdef FILES
#define KEEP 4u                       /* for long names, 64 entries */
ALIGNED static uint8_t walk_buf[KEEP * 512];
#else
#define KEEP 1u
#define walk_buf buf
#endif
static uint32_t walk_cluster;
static uint32_t walk_n;               /* entries up to now */
static uint32_t walk_lba;             /* the present entry's sector, or a CHAIN_ value */

static uint8_t *entry_at(uint32_t n) { return walk_buf + ((n & (KEEP * 16 - 1)) << 5); }

static void walk_start(uint32_t dir)
{
    walk_cluster = dir;
    walk_n = 0;
    chain_start(dir);
}

/* the folder's next entry; 0 after the last or on a read error */
static uint8_t *walk_next(void)
{
    uint8_t *d = entry_at(walk_n);
    uint32_t s = walk_n >> 4;
    if (!(walk_n & 15)) {
        s &= spc - 1u;
        if (!s && walk_n)
            walk_cluster = chain_next(walk_cluster);
        walk_lba = walk_cluster;
        if (!valid(walk_cluster) || walk_n == FOLDER_SECTORS * 16)
            return 0;
        walk_lba = cluster_lba(walk_cluster) + s;
        if (!read_into(d, walk_lba)) {
            walk_lba = CHAIN_ERROR;
            return 0;
        }
    }
    walk_n++;
    return d;
}

static uint32_t entry_cluster(const uint8_t *d) { return U16(d + 26) | (uint32_t)U16(d + 20) << 16; }

/* The walk's next entry with a short name that matches pat ('?' matches any
 * character), or 0. No pat finds a free entry. */
static uint8_t *find_next(const char *pat)
{
    uint8_t *d;
    int i;
    while ((d = walk_next()) != 0) {
        if (d[0] == 0 || d[0] == 0xe5) {
            if (!pat)
                return d;
            if (d[0] == 0)
                return 0;
            continue;
        }
        if (!pat || d[11] == 0x0f)
            continue;
        for (i = 0; pat[i] == '?' || d[i] == (uint8_t)pat[i]; i++)
            if (i == 10)
                return d;
    }
    return 0;
}

static uint8_t *find(uint32_t dir, const char *pat)
{
    walk_start(dir);
    return find_next(pat);
}

/* Loads a file through the download port. A game file is contiguous: one
 * read of many blocks takes its sectors in order from its first cluster. The
 * hardware takes the bytes from the card, so they are never in RAM, but for
 * a game file's header. */

static uint32_t block_left;           /* bytes of the card's block still to come */
static uint32_t block_crc;            /* bytes of its own CRC before the next */

/* starts a read of many blocks */
static int read_start(uint32_t lba)
{
    block_left = block_crc = 0;
    return block_cmd(18, lba) == 0;
}

/* ends it; returns 0 when the card does not answer */
static int read_stop(void)
{
    int ok = !(cmd(STOP, 0, 0x01) & 0x80);
    wait_for(0xff, MS(500));          /* busy while the card stops */
    return ok;
}

/* the next n bytes of the file, into the CRC and an open download */
static int take(uint32_t n)
{
    uint32_t part, t;
    while (n) {
        if (!block_left) {
            if (block_crc) {
                receive_fast();
                receive_fast();
            }
            if (!wait_for(0xfe, MS(200)))
                return 0;
            block_left = 512;
            block_crc = 1;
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
/* game files */

int ncr_list(uint32_t dir, struct game *g, int max)
{
    int i, j, n = 0, all = 0;
    uint8_t *d;
    walk_start(dir);
    while (all < max && (d = find_next("????????NCR")) != 0) {
        if (d[11] & 0x18)             /* a directory or the volume label */
            continue;
        g[all].cluster = entry_cluster(d);
        g[all].size = U32(d + 28);
        for (j = 0; j < 8; j++)
            g[all].dip[j] = (char)d[j];
        for (j = 0; g[j].cluster != g[all].cluster; j++)
            ;
        if (j == all)                 /* else read twice, in a chain with a loop */
            all++;
    }
    /* keep the files whose first sector is a game file header */
    for (i = 0; i < all; i++) {
        if (!valid(g[i].cluster) || g[i].size < 12 || !read_sector(cluster_lba(g[i].cluster)) ||
            U32(buf) != 0x434e5053u)  /* SPNC */
            continue;
        g[n] = g[i];
        g[n].name_len = buf[5] < GAME_NAME ? buf[5] : GAME_NAME;
        for (j = 0; j < GAME_NAME; j++)
            g[n].name[j] = buf[8 + j];
        g[n].dip[8] = 'D';
        g[n].dip[9] = 'I';
        g[n].dip[10] = 'P';
        n++;
    }
    return n;
}

static uint32_t le32(const uint8_t *p) { return le16(p) | le16(p + 2) << 16; }

uint8_t dip_raw[NCR_HEADER];
uint32_t dip_records;

static int load(uint32_t size)
{
    const uint8_t *rec;
    uint32_t i, r, head, total;

    /* the header, a byte at a time, for the program as well as the CRC */
    for (i = 0; i < NCR_HEADER; i++) {
        if (!take(1))
            return LOAD_READ_ERROR;
        buf[i] = (uint8_t)SPI_DATA;
    }
    rec = buf + 8 + buf[5];
    i = head = 8 + buf[5] + 12u * buf[6];
    for (r = buf[7]; r && head < NCR_HEADER; r--)
        head += 1 + buf[head];
    if (buf[4] != 1 || head > NCR_HEADER)
        return LOAD_BAD_FILE;
    for (r = 0; i < head; i++)
        dip_raw[r++] = buf[i];
    dip_records = buf[7];
    total = NCR_HEADER + 4;
    for (r = 0; r < buf[6]; r++)
        total += le32(rec + 12 * r + 8);
    if (total != size)
        return LOAD_BAD_FILE;

    for (r = buf[6]; r; r--, rec += 12) {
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
    int result = LOAD_READ_ERROR;

    if (read_start(cluster_lba(g->cluster))) {
        result = load(g->size);
        /* no answer: what looked like a bad file was a card that is gone */
        if (!read_stop() && result != LOAD_OK)
            result = LOAD_READ_ERROR;
    }
    /* After an error the download is still on. It ends only when the card has
     * stopped: a run that waits for the core goes on at its end. */
    DL_CTRL = 0;
    deselect();
    return result;
}

/* DIP switch settings files: <the game file's short name>.DIP in the core's
 * folder, holding the DIP switch bytes */

int dip_read(uint32_t folder, const struct game *g, uint8_t *bytes, uint32_t n)
{
    const uint8_t *d = find(folder, g->dip);
    if (!d || !valid(entry_cluster(d)) || U32(d + 28) != n || !read_sector(cluster_lba(entry_cluster(d))))
        return 0;
    memcpy(bytes, buf, n);
    return 1;
}

#endif

#ifdef WRITES
/* writes buf, the FAT's sector with the entry of cluster c, to every FAT copy:
 * copies of them, size sectors each */
static int fat_write(uint32_t c, uint32_t copies, uint32_t size)
{
    uint32_t lba = fat_lba + (c >> 7);
    for (; copies; copies--, lba += size)
        if (!write_sector(lba))
            return 0;
    return 1;
}

/* FSInfo, in buf; 0 when it is not valid */
static int read_fsinfo(void)
{
    return read_sector(fsinfo_lba) && U32(buf) == 0x41615252u && U32(buf + 484) == 0x61417272u;
}

#ifdef SAVE
static uint8_t card_full;             /* a search found no free cluster */
#endif

/* takes the first free cluster from the FSInfo hint on, and gives it the FAT
 * entry next in every FAT copy: FILE_END, or the cluster that comes after it in
 * the file. FSInfo then gets the free cluster count 0xFFFFFFFF (unknown) and
 * the hint moves past the cluster. Returns 0 when there is no free cluster: the
 * FAT can have entries past the volume's last cluster, which are not taken.
 * With SAVE the search goes on from the first cluster after the last one. */
#define FILE_END 0x0fffffffu
static uint32_t fat_alloc(uint32_t next)
{
    uint32_t c = 2;
    word *e;
    if (read_fsinfo() && valid(U32(buf + 492)))
        c = U32(buf + 492);
#ifdef SAVE
    uint32_t left;
    for (e = 0, left = clusters; left; left--, c++, e++) {
        if (!valid(c)) {
            c = 2;
            e = 0;
        }
#else
    for (e = 0; valid(c); c++, e++) {
#endif
        if ((!e || !(c & 127)) && !(e = fat_entry(c)))
            return 0;
        if ((*e & 0x0fffffffu) == 0) {
            *e = next;
            if (!fat_write(c, fat_count, fat_size))
                return 0;
            if (read_fsinfo()) {
                U32(buf + 488) = 0xffffffffu;
                U32(buf + 492) = c + 1;
                if (!write_sector(fsinfo_lba))
                    return 0;
            }
            return c;
        }
    }
#ifdef SAVE
    card_full = 1;
#endif
    return 0;
}

/* writes the folder entry d, in the sector at lba, for a file of n bytes in
 * the cluster chain from c on. d is in buf. */
static int entry_write(uint8_t *d, uint32_t lba, const char *name, uint32_t c, uint32_t n)
{
    int i;
    if (!read_sector(lba))
        return 0;
    for (i = 0; i < 32; i++)
        d[i] = i < 11 ? (uint8_t)name[i] : 0;
    d[11] = 0x20;                     /* archive */
    d[16] = d[18] = d[24] = 0x21;     /* created and written 1980-01-01 */
    U16(d + 20) = (uint16_t)(c >> 16);
    U16(d + 26) = (uint16_t)c;
#ifdef SAVE
    U32(d + 28) = n;
#else
    d[28] = (uint8_t)n;
#endif
    return write_sector(lba);
}
#endif

#ifndef FILES
int dip_write(uint32_t folder, const struct game *g, const uint8_t *bytes, uint32_t n)
{
    uint8_t *d = find(folder, g->dip);
    uint32_t c = 0, i, lba;
    if (d)
        c = entry_cluster(d);
    else if (!(d = find(folder, 0)))  /* no such file: a free entry for it */
        return 0;
    lba = walk_lba;
    if (!valid(c) && (c = fat_alloc(FILE_END)) == 0)
        return 0;
    for (i = 0; i < 512; i++)
        buf[i] = i < n ? bytes[i] : 0;
    return write_sector(cluster_lba(c)) && entry_write(d, lba, g->dip, c, n);
}

#else
/* the file picker */

uint8_t file_ext[3];
uint32_t parent;

/* The row for the entry being looked at, in the part's spare place. Its name
 * is decoded a character at a time, only as far as a comparison needs:
 * row->len characters up to now. A long name comes before its entry in up to
 * 20 pieces, last piece first, which are still in walk_buf then. */
static struct row *row;
static uint32_t row_n;                /* the entry's number in the folder */
static uint32_t row_pieces;           /* of its long name still to decode, or 0 */

/* character i of a piece of a long name; they are two bytes each */
static uint32_t lfn_char(uint32_t piece, uint32_t i)
{
    i = 2 * i + (i < 5 ? 1 : i < 11 ? 4 : 6);
    return le16(entry_at(row_n - piece) + i);
}

/* adds a character to the row's name, as a tile code */
static void row_add(uint32_t c)
{
    row->name[row->len++] = c < 32 || c > 126 || c == '^' || c == '`' ? '?' : (uint8_t)c;
}

static int upper(int c) { return c >= 'a' && c <= 'z' ? c - 32 : c; }

/* decodes the row's next character; returns 0 at the end of its name */
static int row_more(void)
{
    uint32_t i = row->len, piece = 1, c = 0;
    if (i >= 13) {
        i -= 13;
        piece = 2;
    }
    if (row->len < GAME_NAME && piece <= row_pieces)
        c = lfn_char(piece, i);
    if (c == 0) {
        row_pieces = 0;
        return 0;
    }
    row_add(c);
    return 1;
}

/* The order of the rows: less than 0 when row comes before b. The place on
 * the card is the last part, so that no two entries are equal. */
static int compare(const struct row *b)
{
    int i, d;
    if (row->kind != b->kind)
        return row->kind - b->kind;
    for (i = 0; i < row->len || row_more(); i++) {
        if (i == b->len)
            return 1;
        d = upper(row->name[i]) - upper(b->name[i]);
        if (d)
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

/* Puts row in its place in p, when it belongs there, and takes the place of
 * the row that drops out, or a free one, for the next. */
static void add_row(struct part *p, const struct row *edge)
{
    int low = 0, high = p->n, d;
    uint8_t spare = p->order[PART_ROWS];
    if (edge && part_compare(p, edge) <= 0)
        return;
    while (low < high) {
        int middle = (low + high) >> 1;
        d = part_compare(p, &p->row[p->order[middle]]);
        if (d == 0)
            return;                   /* read twice, in a chain with a loop */
        if (d < 0)
            high = middle;
        else
            low = middle + 1;
    }
    if (p->n == PART_ROWS)
        p->more = 1;
    else
        p->n++;
    if (low == PART_ROWS)
        return;
    while (row_more())
        ;
    for (d = PART_ROWS; d > low; d--)
        p->order[d] = p->order[d - 1];
    p->order[low] = spare;
    row = &p->row[p->order[PART_ROWS]];
}

/* How many pieces the long name of entry d has: 0 when it has none. They
 * are in order, and each has the checksum of the short name. */
static uint32_t lfn_pieces(const uint8_t *d)
{
    const uint8_t *p;
    uint32_t i, sum = 0;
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
    int dot = 0;
    while (dot < 13 && lfn_char(pieces, dot))
        dot++;
    dot -= file_ext[2] != ' ' ? 4 : file_ext[1] != ' ' ? 3 : 2;
    if (dot < 0) {                    /* in the piece before the last */
        dot += 13;
        if (!--pieces)
            return 0;
    }
    return lfn_char(pieces, dot) == '.';
}

static void folder_entry(const uint8_t *d, struct part *p, const struct row *edge)
{
    uint32_t i, a = d[11];

    if (d[0] == 0xe5 || (a & 0x3f) == 0x0f)
        return;                       /* deleted, or a piece of a long name */
    row->cluster = entry_cluster(d);
    if (d[0] == '.') {                /* . or .., which has its row already */
        if (d[1] == '.' && row->cluster)
            parent = row->cluster;
        return;
    }
    if (a & 0x0e)                     /* hidden, system or the volume label */
        return;
    row->kind = a & 0x10 ? ROW_FOLDER : ROW_FILE;
    for (i = 0; i < 3; i++)
        if (d[8 + i] != file_ext[i] && row->kind == ROW_FILE)
            return;
    row->size = U32(d + 28);
    row->len = 0;
    row_pieces = lfn_pieces(d);
    if (row->kind == ROW_FILE && row_pieces && !lfn_ext(row_pieces))
        return;
    if (!row_more()) {
        for (i = 0; i < 11; i++) {
            if (i == 8 && d[8] != ' ')
                row_add('.');
            if (d[i] != ' ')
                row_add(d[i]);
        }
    }
    add_row(p, edge);
}

int folder_part(uint32_t dir, const struct row *edge, struct part *p)
{
    uint8_t *d;
    int i;

    p->n = p->more = 0;
    for (i = 0; i <= PART_ROWS; i++)
        p->order[i] = (uint8_t)i;
    row = &p->row[PART_ROWS];
    entry_at(63)[11] = 0;             /* no long name before the first entry */
    parent = root;                    /* the root is cluster 0 in a .. entry */
    if (dir != root) {
        row->kind = ROW_PARENT;
        row->len = 0;
        row_add('.');
        row_add('.');
        row->lba = 0;
        row_pieces = 0;
        add_row(p, edge);
    }
    walk_start(dir);
    while ((d = walk_next()) != 0 && d[0]) {
        row_n = walk_n - 1;
        row->lba = walk_lba;
        row->entry = row_n & 15;
        folder_entry(d, p, edge);
    }
    return walk_lba != CHAIN_ERROR;
}
#endif

#if defined(FILES) || defined(SAVE)
/* The clusters that follow each other on the card are one piece, and one
 * read. After the last cluster the chain must end: one that does not is
 * followed for as long as it takes to know that it has no loop. */
static int chain_load(uint32_t c, uint32_t size)
{
    uint32_t bytes = spc << 9, first, last, n, more;
    int ok;
    while (size) {
        first = c;
        n = 0;
        do {
            uint32_t part = size < bytes ? size : bytes;
            if (!valid(c))
                break;
            n += part;
            size -= part;
            last = c;
            c = chain_next(c);
        } while (size && c == last + 1);
        if (!size)
            for (more = 3 * chain_steps + 3; more && valid(c); more--)
                c = chain_next(c);
        if (c == CHAIN_ERROR)
            return LOAD_READ_ERROR;
        if (c == CHAIN_BAD || !n)
            return LOAD_BAD_FILE;
        ok = read_start(cluster_lba(first));
        if (ok) {
            ok = take(n);
            read_stop();
        }
        deselect();
        if (!ok)
            return LOAD_READ_ERROR;
    }
    return LOAD_OK;
}

/* loads a file that need not be contiguous through the download port */
static int port_load(uint32_t index, uint32_t cluster, uint32_t size)
{
    int result = LOAD_BAD_FILE;
    if (size) {
        chain_start(cluster);
        DL_CTRL = index << 8;
        DL_CTRL = index << 8 | 1u;
        DL_ADDR = 0u - 1u;
        result = chain_load(cluster, size);
        DL_CTRL = index << 8;
    }
    return result;
}
#endif

#ifdef FILES
int file_load(uint32_t cluster, uint32_t size) { return port_load(0, cluster, size); }
#endif

#ifdef SAVE
/* The file with the core's memory: <the game file's short name>.SAV, in the
 * game file's folder. A file of the right size keeps its clusters, and only
 * its sectors that differ are written. A new file, or one in the place of a
 * file of another size, comes in this order:
 *
 *   its clusters in the FAT, then its data, then its folder entry, then the
 *   old file's clusters are free
 *
 * so the folder never has an entry for clusters that are free or that hold
 * other data. A power cut on the way leaves clusters that no file has. */

#define UPLOAD (SAVE_INDEX << 8 | DL_UP)

uint32_t save_size, save_keys;
static uint32_t save_folder, save_cluster;   /* the file's first cluster, or 0
                                              * with no file of the right size */
static char save_name[11];

int save_changed(void) { return DL_DATA & DL_CHANGED; }

/* the core side forgets its mark when an upload starts */
void save_clear(void)
{
    DL_CTRL = UPLOAD;
    DL_CTRL = UPLOAD | 1u;
    DL_CTRL = UPLOAD;
}

#ifdef FILES
int row_name(const struct row *r, char name[8])
{
    if (!read_sector(r->lba))
        return 0;
    memcpy(name, buf + (r->entry << 5), 8);
    return 1;
}
#endif

int save_read(uint32_t folder, const char *name)
{
    const uint8_t *d;
    save_folder = folder;
    save_cluster = 0;
    memcpy(save_name, name, 8);
    save_name[8] = 'S';
    save_name[9] = 'A';
    save_name[10] = 'V';
    save_clear();
    d = find(folder, save_name);
    if (!d)
        return walk_lba != CHAIN_ERROR;
    if (d[11] & 0x18)                 /* a directory or the volume label */
        return 0;
    if (U32(d + 28) == save_size) {
        uint32_t c = entry_cluster(d);
        if (port_load(SAVE_INDEX, c, save_size) != LOAD_OK)
            return 0;
        save_cluster = c;
    }
    return 1;
}

/* waits until the core takes a request that it did not take at once */
static int upload_wait(void)
{
    uint32_t t = TIMER;
    while (DL_DATA & DL_BUSY)
        if (TIMER - t > MS(500))
            return 0;
    return 1;
}

/* the core's memory to the sectors of the chain from c on that differ */
static int save_sectors(uint32_t c)
{
    uint32_t left = save_size, sector = 0, lba, differ;
    uint8_t *p, *end;
    chain_start(c);
    DL_ADDR = 0u - 1u;
    for (; left; left -= (uint32_t)(end - buf), sector++) {
        uint32_t s = sector & (spc - 1u);
        if (!s && sector)
            c = chain_next(c);
        lba = cluster_lba(c) + s;
        if (!valid(c) || !read_sector(lba))
            return 0;
        save_keys |= INPUT;
        differ = 0;
        p = buf;
        end = buf + (left < 512 ? left : 512);
        do {
            uint32_t v;
            DL_DATA = 0;
            if (DL_DATA & DL_BUSY && !upload_wait())
                return 0;
            v = DL_BYTE;
            differ |= v ^ *p;
            *p++ = (uint8_t)v;
        } while (p != end);
        if (differ && !write_sector(lba))
            return 0;
    }
    return 1;
}

static void chain_free(uint32_t c)
{
    word *e;
    uint32_t next;
    for (; valid(c) && (e = fat_entry(c)) != 0; c = next) {
        next = *e & 0x0fffffffu;
        *e = 0;
        if (!fat_write(c, fat_count, fat_size))
            return;
    }
}

/* a new file, its clusters taken from the last one to the first */
static int save_create(void)
{
    uint32_t c = FILE_END, old = 0, lba, n, at;
    const uint8_t *d;
    if (card_full)
        return 0;
    d = find(save_folder, save_name);
    if (d)
        old = entry_cluster(d);
    else if (walk_lba == CHAIN_ERROR || !find(save_folder, 0))
        return 0;
    lba = walk_lba;
    at = ((walk_n - 1) & 15) << 5;
    for (n = 0; n < save_size; n += spc << 9) {
        uint32_t next = c;
        c = fat_alloc(next);
        if (!c) {
            chain_free(next);
            return 0;
        }
    }
    if (!save_sectors(c)) {
        chain_free(c);
        return 0;
    }
    /* after an error here the entry can be on the card all the same, so the
     * clusters stay taken */
    if (!entry_write(buf + at, lba, save_name, c, save_size))
        return 0;
    save_cluster = c;
    chain_free(old);
    return 1;
}

int save_write(void)
{
    int ok;
    DL_CTRL = UPLOAD;
    DL_CTRL = UPLOAD | 1u;            /* a change from here on counts as a new one */
    ok = save_cluster ? save_sectors(save_cluster) : save_create();
    DL_CTRL = UPLOAD;
    return ok;
}
#endif

/* config.ini: a line that starts with one of the keys and '=' sets that
 * setting from the digit after it. */
#define KEYS 4
static const char keys[KEYS][13] = { "scandoubler=", "50_60hz=", "hdmisound=", "ps2=" };
static const uint8_t key_bit[KEYS] = { S_SCANDOUBLER, S_60HZ, S_HDMISOUND, S_PS2 };

static uint32_t read_config(uint32_t c, uint32_t size, uint32_t set)
{
    uint32_t lba = cluster_lba(c), n, k, i, col = 0;
    char line[13];                    /* the line's start, up to now */
    for (n = 0; n < size; n++) {
        char ch;
        if ((n & 511) == 0 && !read_sector(lba++))
            break;
        ch = (char)buf[n & 511];
        if (ch == '\n' || ch == '\r') {
            col = 0;
            continue;
        }
        for (k = 0; k < KEYS; k++) {
            for (i = 0; i < col && i < 12 && keys[k][i] == line[i]; i++)
                ;
            if (i && i == col && !keys[k][i]) {
                if (ch == '0')
                    set &= ~(uint32_t)key_bit[k];
                else if (ch == '1')
                    set |= key_bit[k];
            }
        }
        if (col < 13)
            line[col++] = ch;
    }
    return set;
}

/* core.cfg is the Next firmware's file, which people edit. The firmware skips
 * the line game=, and so does this program all others. */
int default_game(uint32_t folder, char name[11])
{
    static const char key[6] = "game=";
    const uint8_t *d = find(folder, "CORE    CFG");
    uint32_t lba, size, n, col = 0, at = 0;
    int found = 0;
    if (!d)
        return 0;
    size = U32(d + 28);
    lba = cluster_lba(entry_cluster(d));
    for (n = 0; n < size; n++) {
        char ch;
        if ((n & 511) == 0 && !read_sector(lba++))
            return 0;
        ch = (char)buf[n & 511];
        if (ch == '\n' || ch == '\r') {
            if (found)
                break;
            col = 0;
        } else if (col < 5) {
            col = ch == key[col] ? col + 1 : 99;
            if (col == 5)
                for (at = 0; at < 11; at++)
                    name[at] = ' ';
        } else if (col == 5) {
            if (!found)
                at = 0;
            found = 1;
            if (ch == '.')
                at = 8;
            else if (ch != ' ' && at < 11)
                name[at++] = ch >= 'a' && ch <= 'z' ? (char)(ch - 32) : ch;
        }
    }
    return found;
}

#ifdef FILES
int file_find(uint32_t folder, const char name[11], uint32_t *cluster, uint32_t *size)
{
    const uint8_t *d = find(folder, name);
    if (!d || (d[11] & 0x18))         /* a directory or the volume label */
        return 0;
    *cluster = entry_cluster(d);
    *size = U32(d + 28);
    return 1;
}
#endif

int main(void)
{
    uint32_t set, m, c, cfg = 0, folder = 0;
    const uint8_t *d;
    int i;
    ALIGNED char dir[12];

    /* A card that is not in SPI mode yet takes commands whatever its chip
     * select says, so the second card goes there before the first one gets
     * more than CMD0. */
    card = SPI_CARD1;
    go_idle();
    deselect();

    /* The Next starts from either card. The one with its config.ini is the one
     * to use: chip select 0, then 1, then 0 again when neither has it. */
    for (i = 0;; i++) {
        card = i & 1 ? SPI_CARD1 : 0;
        set = S_SCANDOUBLER | S_60HZ | S_HDMISOUND | S_PS2;
        m = 0;
        d = 0;
        if (sd_init()) {
            set |= S_SD;
            c = fat_init();
            if (c) {
                set |= S_FAT32;
                if ((d = find(c, "MACHINES   "))) {
                    m = entry_cluster(d);
                    if ((d = find(m, "NEXT       ")))
                        d = find(entry_cluster(d), "CONFIG  INI");
                }
            }
        }
        if (d)
            set = read_config(entry_cluster(d), U32(d + 28), set);
        if (d || i == 2)
            break;
    }
    /* the first write also tells the shell that it has the settings: the
     * PS/2 keyboard starts then, on the pins that S_PS2 gives */
    SETTINGS = set;

    /* the core's folder, by the short name the shell holds for it */
    U32(dir) = DIR_LO;
    U32(dir + 4) = DIR_HI;
    U32(dir + 8) = 0x202020u;
    if (m && (d = find(m, dir))) {
        folder = entry_cluster(d);
        d = find(folder, "SHELL   CFG");
        if (d) {
            cfg = U32(d + 28);
            if (cfg > 512)
                cfg = 512;
            if (!read_sector(cluster_lba(entry_cluster(d))))
                cfg = 0;
        }
    }

    /* the card to the core: deselected, whatever happened above, and with
     * eight clocks after that, so it has let go of its data pin */
    deselect();
    CONTROL = CTL_SD;

    if (cfg) {
        hud_cfg(buf, cfg, folder);
        hud_run();
    }
    for (;;)
        ;
}
