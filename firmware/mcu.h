/* StalePixels FPGA Framework: the microcontroller's hardware
 * SPDX-License-Identifier: MPL-2.0
 *
 * Registers and memory as shell/common/shell_mcu.vhd gives them.
 */

#ifndef MCU_H
#define MCU_H

#include <stdint.h>

#define REG(n) (*(volatile uint32_t *)(0x80000000u + 4u * (n)))
#define SPI_DATA  REG(0)   /* write: send a byte; read: bits 7..0 received, bit 8 busy */
#define SPI_CTRL  REG(1)   /* bit 0: chip select 0 active, bit 1: fast clock */
#define TIMER     REG(2)   /* free-running count of microcontroller clocks */
#define SETTINGS  REG(3)   /* settings and status for the shell, S_* */
#define INPUT     REG(4)   /* menu input, 1 = pressed */
#define CONTROL   REG(5)   /* HUD open, core reset, reboot, SD card to the core */
#define DIR_LO    REG(6)   /* the core's folder name, characters 0 to 3 */
#define DIR_HI    REG(7)   /* characters 4 to 7 */
#define BOARD     REG(8)   /* 2, 4 or 5 */
#define DL_CTRL   REG(9)   /* bit 0 ioctl_download, bits 15..8 ioctl_index */
#define DL_ADDR   REG(10)  /* one less than the address of the next download byte */
#define DL_DATA   REG(11)  /* write: send a byte; read: bit 0 busy */
#define SPI_RUN   REG(12)  /* write: receive that many bytes, 1023 at most, into
                            * the CRC and, while ioctl_download is high, the
                            * download port; read: bit 0 busy, bit 1 CRC is 0.
                            * The CRC starts again when the card is selected */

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

#define SPI_FAST  0x02u
#define RUN_BUSY  0x01u
#define RUN_GOOD  0x02u

#define CLK_HZ    12500000u
#define MS(n)     ((n) * (CLK_HZ / 1000u))

/* tile codes 32 to 127 */
extern const uint8_t font[96][8];

/* the card sector buffer */
extern uint8_t buf[512];

/* a game file in the core's folder */
#define NCR_HEADER 512
#define GAME_NAME 22
struct game {
    uint32_t cluster, size;
    uint8_t name_len;
    uint8_t name[GAME_NAME];          /* tile codes */
    uint8_t sfn[8];                   /* the file's short name, without .NCR */
};

/* fills g with up to max game files from the folder at cluster dir;
 * returns how many */
int ncr_list(uint32_t dir, struct game *g, int max);

#define LOAD_OK         0
#define LOAD_READ_ERROR 1
#define LOAD_BAD_FILE   2
#define LOAD_CRC_ERROR  3

/* loads a game file through the download port; dip_raw then holds its DIP
 * switch records, dip_records of them */
int ncr_load(const struct game *g);
extern uint8_t dip_raw[NCR_HEADER];
extern uint32_t dip_records;

/* the game's DIP switch settings file in the core's folder: read n bytes
 * (0 when there is no file of that size), or write them, creating the file */
int dip_read(uint32_t folder, const struct game *g, uint8_t *bytes, uint32_t n);
int dip_write(uint32_t folder, const struct game *g, const uint8_t *bytes, uint32_t n);

/* runs the HUD with the core's shell.cfg (len bytes, in buf) and the
 * core's folder; does not return */
void hud_run(const uint8_t *cfg, uint32_t len, uint32_t folder);

#endif
