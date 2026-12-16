/* StalePixels FPGA Framework: microcontroller program
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Reads the Next's machine settings from /machines/next/config.ini on the
 * SD card (SPI, chip select 0, FAT32) and hands them to the shell, then
 * runs the HUD when the core's folder /machines/<dir>/ has a shell.cfg.
 */

#include "mcu.h"

#define S_SCANDOUBLER 0x01u
#define S_60HZ        0x02u
#define S_HDMISOUND   0x04u
#define S_SD          0x08u
#define S_FAT32       0x10u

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

static uint8_t buf[512];
static uint8_t hc;                 /* card takes block addresses */
static uint32_t fat_lba, data_lba, spc;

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

static uint8_t cmd(uint8_t n, uint32_t arg, uint8_t crc)
{
    uint8_t r;
    int i;
    deselect();
    SPI_CTRL |= 1u;
    spi(0xff);
    spi(0x40 | n);
    spi(arg >> 24);
    spi(arg >> 16);
    spi(arg >> 8);
    spi(arg);
    spi(crc);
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
    SPI_CTRL = 2u;
    return 1;
}

static int read_sector(uint32_t lba)
{
    uint32_t t;
    int i;
    if (cmd(17, hc ? lba : lba << 9, 0x01) != 0)
        goto fail;
    t = TIMER;
    while (spi(0xff) != 0xfe)
        if (TIMER - t > MS(200))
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
    data_lba = fat_lba + buf[16] * le32(buf + 36);
    return le32(buf + 44);
}

static uint32_t cluster_lba(uint32_t c) { return data_lba + (c - 2) * spc; }

/* Finds a short name in a directory, following the directory's cluster
 * chain. Returns its first cluster, or 0; *size gets its length. */
static uint32_t find(uint32_t dir, const char *name, uint32_t *size)
{
    uint32_t s, e;
    int i;
    while (dir >= 2 && dir < 0x0ffffff8u) {
        for (s = 0; s < spc; s++) {
            if (!read_sector(cluster_lba(dir) + s))
                return 0;
            for (e = 0; e < 512; e += 32) {
                uint8_t *d = buf + e;
                if (d[0] == 0)
                    return 0;
                if (d[0] == 0xe5 || d[11] == 0x0f)
                    continue;
                for (i = 0; i < 11 && d[i] == (uint8_t)name[i]; i++)
                    ;
                if (i == 11) {
                    *size = le32(d + 28);
                    return le16(d + 26) | le16(d + 20) << 16;
                }
            }
        }
        if (!read_sector(fat_lba + (dir >> 7)))
            return 0;
        dir = le32(buf + ((dir & 127) << 2)) & 0x0fffffffu;
    }
    return 0;
}

/* key=value line scan: a line that starts with one of the keys and '='
 * sets that setting from the digit after it. */
static const char *const keys[3] = { "scandoubler=", "50_60hz=", "hdmisound=" };

static uint32_t read_config(uint32_t c, uint32_t size, uint32_t set)
{
    uint32_t lba = cluster_lba(c), n;
    uint8_t m[3] = { 1, 1, 1 };   /* key still matching this line */
    uint32_t col = 0;
    int k;
    for (n = 0; n < size; n++) {
        uint8_t ch;
        if ((n & 511) == 0 && !read_sector(lba++))
            break;
        ch = buf[n & 511];
        if (ch == '\n' || ch == '\r') {
            col = 0;
            m[0] = m[1] = m[2] = 1;
            continue;
        }
        for (k = 0; k < 3; k++) {
            if (!m[k])
                continue;
            if (keys[k][col] == 0) {
                if (ch == '0')
                    set &= ~(1u << k);
                else if (ch == '1')
                    set |= 1u << k;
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
    uint32_t set = S_SCANDOUBLER | S_60HZ | S_HDMISOUND;
    uint32_t m = 0, c, size = 0, cfg = 0;
    char dir[12];
    int i;

    SETTINGS = set;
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
    SETTINGS = set;

    /* the core's folder, by the short name the shell holds for it */
    for (i = 0; i < 4; i++) {
        dir[i] = (char)(DIR_LO >> (8 * i));
        dir[i + 4] = (char)(DIR_HI >> (8 * i));
    }
    dir[8] = dir[9] = dir[10] = ' ';
    dir[11] = 0;
    if (m && (c = find(m, dir, &size)) && (c = find(c, "SHELL   CFG", &size)) &&
        read_sector(cluster_lba(c)))
        cfg = size < 512 ? size : 512;
    if (cfg)
        hud_run(buf, cfg);
    for (;;)
        ;
}
