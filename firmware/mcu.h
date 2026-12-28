/* StalePixels FPGA Framework: the microcontroller's hardware
 * SPDX-License-Identifier: MPL-2.0
 *
 * Registers and memory as shell/common/shell_mcu.vhd gives them.
 */

#ifndef MCU_H
#define MCU_H

#include <stdint.h>

void *memcpy(void *dst, const void *src, unsigned n);

#define REG(n) (*(volatile uint32_t *)(0x80000000u + 4u * (n)))
#define SPI_DATA  REG(0)   /* write: send a byte; read: bits 7..0 received, bit 8 busy */
#define SPI_CTRL  REG(1)   /* bit 0: chip select active, bit 1: fast clock, bit 2: which
                            * one of the two chip selects. The core gets that card too */
#define TIMER     REG(2)   /* free-running count of microcontroller clocks */
#define SETTINGS  REG(3)   /* settings and status for the shell, S_* */
#define INPUT     REG(4)   /* menu input, 1 = pressed */
#define CONTROL   REG(5)   /* HUD open, core reset, reboot, SD card to the core */
#define DIR_LO    REG(6)   /* the core's folder name, characters 0 to 3 */
#define DIR_HI    REG(7)   /* characters 4 to 7 */
#define BOARD     REG(8)   /* 2, 4 or 5 */
#define DL_CTRL   REG(9)   /* bit 0 ioctl_download, bits 15..8 ioctl_index;
                            * with DL_UP, bit 0 is ioctl_upload */
#define DL_ADDR   REG(10)  /* one less than the address of the next download byte */
#define DL_DATA   REG(11)  /* write: send a byte, or in an upload ask for the
                            * next one; read: bit 0 busy, bit 1 the core's
                            * memory has changed since the last upload started,
                            * bits 15..8 the byte that was asked for */
#define SPI_RUN   REG(12)  /* write: receive that many bytes, 1023 at most, into
                            * the CRC and, while ioctl_download is high, the
                            * download port; read: bit 0 busy, bit 1 CRC is 0.
                            * The CRC starts again when the card is selected */

#define RATE      REG(13)  /* read: bit 0 the core sends its second timing;
                            * write: bits 1..0 the timing the user wants, 1 or
                            * 2, or 0 when the core decides. It reads 0 in a
                            * build with one timing */

/* HUD memory, byte stores only */
#define HUD       ((volatile uint8_t *)0x40000000u)
#define HUD_TILES (HUD + 0x000)
#define HUD_MAP   (HUD + 0x400)
#define HUD_ATTR  (HUD + 0x800)

#define IN_RIGHT  0x01u
#define IN_LEFT   0x02u
#define IN_DOWN   0x04u
#define IN_UP     0x08u
#define IN_SELECT 0x10u   /* Enter, pad fire */
#define IN_BACK   0x20u   /* Space, pad second button */
#define IN_DRIVE  0x40u

#define CTL_OPEN   0x01u  /* overlay shown, core input blocked */
#define CTL_RESET  0x02u  /* core held in reset */
#define CTL_REBOOT 0x04u  /* reboot from flash slot 0 */
#define CTL_SD     0x08u  /* the SD card is the core's: stays 1 once written,
                           * and reads 0 in a build that never gives it */

#define CTL_NOTE   0x10u  /* overlay shown, and the core keeps its input */

#define DL_UP      0x02u  /* the port reads the core's memory. It changes only
                           * while bit 0 is 0 */
#define DL_BYTE    (((volatile uint8_t *)&DL_DATA)[1])   /* the byte that was asked for */
#define DL_BUSY    0x01u
#define DL_CHANGED 0x02u

#define SPI_FAST  0x02u
#define SPI_CARD1 0x04u
#define RUN_BUSY  0x01u
#define RUN_GOOD  0x02u

#define CLK_HZ    12500000u
#define MS(n)     ((n) * (CLK_HZ / 1000u))

#define ALIGNED __attribute__((aligned(4)))

/* the card sector buffer */
extern uint8_t buf[512];

#define LIST_ROWS 12u                 /* a list's rows shown at once */
#define GAME_NAME 22                  /* the characters of a name in a row */

#define LOAD_OK         0
#define LOAD_READ_ERROR 1
#define LOAD_BAD_FILE   2
#define LOAD_CRC_ERROR  3

#ifndef FILES

/* a game file in the core's folder */
#define NCR_HEADER 512
struct game {
    uint32_t cluster, size;
    uint8_t name_len;
    uint8_t name[GAME_NAME];          /* tile codes */
    char dip[11];                     /* its settings file's short name */
};

/* fills g with up to max game files from the folder at cluster dir;
 * returns how many */
int ncr_list(uint32_t dir, struct game *g, int max);

/* loads a game file through the download port; dip_raw then holds its DIP
 * switch records, dip_records of them */
int ncr_load(const struct game *g);
extern uint8_t dip_raw[NCR_HEADER];
extern uint32_t dip_records;

/* the game's DIP switch settings file in the core's folder: read n bytes
 * (0 when there is no file of that size), or write them, creating the file */
int dip_read(uint32_t folder, const struct game *g, uint8_t *bytes, uint32_t n);
int dip_write(uint32_t folder, const struct game *g, const uint8_t *bytes, uint32_t n);

#else

/* the file picker: a row of a folder. The kinds are in the order they show */
enum { ROW_PARENT, ROW_FOLDER, ROW_FILE };
struct row {
    uint32_t cluster, size;
    uint32_t lba;                     /* the entry's sector, */
    uint8_t entry : 4;                /* and its number there */
    uint8_t kind : 4;
    uint8_t len;
    uint8_t name[GAME_NAME];          /* tile codes, cut to the row's width */
};

/* a part of a folder: the rows that one scan of it keeps, as many whole
 * pages of the screen as fit in the RAM */
#define PART_ROWS 48
struct part {
    struct row row[PART_ROWS + 1];    /* in no order, with one to spare */
    uint8_t order[PART_ROWS + 1];     /* the rows' places in row, from the edge
                                       * on: when up is set, the last row on
                                       * the screen comes first */
    uint8_t n;
    uint8_t up;                       /* the rows before the edge, not after */
    uint8_t more;                     /* there are rows past these */
};

/* the extension of the files that show, as in a short name */
extern uint8_t file_ext[3];

/* Reads the folder at cluster dir once and fills p with the rows next to
 * edge, on the side that p->up gives; with no edge, the folder's first rows.
 * parent then has the cluster of the folder's own folder. Returns 0 on a
 * read error. */
int folder_part(uint32_t dir, const struct row *edge, struct part *p);
extern uint32_t parent;

/* loads a file through the download port, with ioctl_index 0 */
int file_load(uint32_t cluster, uint32_t size);

#endif

/* the short name, as in a folder entry, that the line game= in the core's
 * core.cfg gives; returns 0 when it gives none */
int default_game(uint32_t folder, char name[11]);

#ifdef FILES
/* the first cluster and the size of the file with that short name in the
 * folder; returns 0 when there is none */
int file_find(uint32_t folder, const char name[11], uint32_t *cluster, uint32_t *size);
#endif

#ifdef SAVE
/* the file with the core's memory, for the game or file that is loaded */
#define SAVE_INDEX 253u
extern uint32_t save_size;            /* in bytes, or 0 when the core saves nothing */

/* Finds the file of the game with that short name (its first 8 characters)
 * in the folder, and sends it to the core through the download port. No file,
 * or one of another size, is no error: the core keeps its empty memory.
 * Returns 0 when there is a file and it cannot be read: it must stay as it is
 * then, and save_write must not be called. */
int save_read(uint32_t folder, const char *name);

/* 1 when the core's memory has changed since the last save_clear or
 * save_write started */
int save_changed(void);
void save_clear(void);

/* reads the core's memory and writes it to the file: the sectors that differ,
 * or a new file. Returns 0 on an error. */
int save_write(void);
extern uint32_t save_keys;            /* the inputs seen during save_write */

#ifdef FILES
/* the short name in the folder entry of a row; returns 0 on a read error */
int row_name(const struct row *r, char name[8]);
#endif
#endif

/* takes the core's shell.cfg (len bytes at cfg) and the core's folder */
void hud_cfg(const uint8_t *cfg, uint32_t len, uint32_t folder);

/* runs the HUD; does not return */
void hud_run(void);

#endif
