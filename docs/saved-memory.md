# Saved memory

`[core] save = 512` makes the shell keep 512 bytes of the core's memory in a file on the SD card, one file for each game. It is for what the real machine keeps when it is off: an EEPROM or a battery RAM with high scores and settings, or a cartridge's saved games. The core sends and takes the bytes, and the shell does the rest. A core without the key has none of this: no ports, no logic, and a microcontroller program without the code.

## What the user sees

Saving needs no key and no menu. The game's memory comes back when the game loads, and the shell writes it to the card half a second after the last change.

- The file is in the folder of the game file, with the game file's short name and the extension `SAV`: `PACMAN.NCR` has `PACMAN.SAV`. With the file picker, `SONICT~1.SMS` in any folder has `SONICT~1.SAV` beside it.
- To start again with an empty memory, delete the file. To keep a copy, copy it.
- A change that waits is on the card before the menu opens, and before another game loads, Reset core and Exit to Next. RESET resets the core at once, and the core's memory and the change that waits stay.
- Wait a second after the last change before you turn the Next off, or four seconds for a memory of 32 KB. A game that never stops changing its memory is saved every 30 seconds.
- `Save error` shows over the game for four seconds when the card does not take the file. The game goes on and keeps its input. The menu then opens with the same message, and each later change, and each opening of the menu, tries again. The causes are a card that does not answer, a card with no free cluster, and a folder with no free entry. When the card is full, the shell does not look for a free cluster again until the core is loaded again. That one search reads the whole FAT. On a card of 32 GB it takes up to three minutes, in which the game runs and the menu does not open.
- `Save error` right after a game has loaded means that its file is there and cannot be read. The shell then leaves the file alone until the next load, so nothing writes over it.

A file with a long name has a short name that the system that wrote it made up, such as `SONICT~1.SMS`. A copy to another card can give the same file another number, and the `SAV` file then belongs to another game. Names of 8 characters and 3 more do not have this problem.

## In the core

Add the key to `core.ini`:

```
[core]
save = 512
```

and four ports to `core_top`, on `clk(0)` as the rest of the download port:

| Port | Meaning |
|---|---|
| `ioctl_upload_req` | From the core. 1 for one clock or more when a byte of the memory has changed, in the clock of the write or later. A game that says itself when to store, as with an X2212, gives it then. |
| `ioctl_upload` | 1 while the shell reads the memory |
| `ioctl_rd` | A one-clock pulse for each byte, with `ioctl_addr` valid. The bytes come in order from 0 to `save` - 1. |
| `ioctl_din` | From the core. The byte at `ioctl_addr`. It is valid 2 us after `ioctl_rd` at the latest, and stays until the next `ioctl_rd`. |

While the core holds `ioctl_wait` high, no `ioctl_rd` comes. A core that holds it for 500 ms gives a `Save error`. `ioctl_addr` stays between two `ioctl_rd`, so a memory that puts out the byte at `ioctl_addr` in each clock needs no more than that. An upload can come while the core runs and while it is in reset. The core does not stop for it.

**The file to the core.** After the game file, and after the DIP switches, the shell sends the file through the download port with `ioctl_index` 253, from address 0, while the core is still in reset. With no file, or one with another size than `save`, it sends nothing.

**The empty memory.** The shell does not clear the core's memory. So the core gives it its empty contents each time that a game file loads. Without that, the second game would start with the memory of the first, and the shell would save it in the second game's file. Do not do it for the indexes 253 and 254: 254 is the DIP switches, which also come while the game runs. A reset must leave the memory as it is.

`ioctl_index` 253 is then not for the core's own load records, and a loader that takes every index as ROM data must leave it out.

This is a 512-byte EEPROM that is all ones when it is empty. `cpu_we`, `cpu_addr`, `cpu_do` and `eeprom_q` are the core's side:

```vhdl
   type eeprom_t is array (0 to 511) of std_logic_vector(7 downto 0);
   signal eeprom : eeprom_t;
   signal clear  : unsigned(8 downto 0) := (others => '0');
   signal we     : std_logic;
   signal addr   : std_logic_vector(8 downto 0);
   signal data   : std_logic_vector(7 downto 0);
   ...
   process (ioctl_download, ioctl_index, ioctl_wr, ioctl_addr, ioctl_dout, clear, cpu_we, cpu_addr, cpu_do)
   begin
      we   <= cpu_we;                          -- the game
      addr <= cpu_addr;
      data <= cpu_do;
      if ioctl_download = '1' and unsigned(ioctl_index) < 253 then
         we   <= '1';                          -- a game file: empty the memory
         addr <= std_logic_vector(clear);
         data <= x"FF";
      elsif ioctl_download = '1' and unsigned(ioctl_index) = 253 then
         we   <= ioctl_wr;                     -- the game's SAV file
         addr <= ioctl_addr(8 downto 0);
         data <= ioctl_dout;
      end if;
   end process;

   process (clk(0))
   begin
      if rising_edge(clk(0)) then
         clear <= clear + 1;
         if we = '1' then
            eeprom(to_integer(unsigned(addr))) <= data;
         end if;
         eeprom_q  <= eeprom(to_integer(unsigned(addr)));
         ioctl_din <= eeprom(to_integer(unsigned(ioctl_addr(8 downto 0))));
      end if;
   end process;

   ioctl_upload_req <= cpu_we;
```

A memory with fewer than 8 bits a word gives 0 on the other bits of `ioctl_din`. Kitchen Sink has the same as a file to copy, `save_memory.vhd`.

## How the shell writes it

The microcontroller looks for a change 100 times a second. It writes when the memory has not changed for 500 ms, or 30 seconds after the first change that is not on the card. It compares the memory with each sector of the file and writes only the sectors that differ, so a game that stores the same bytes again writes nothing. A change that comes during a write counts as a new one, and the shell writes again.

A write of up to 512 bytes takes about 70 ms, and the menu does not react for that time. Each further 512 bytes add 45 ms, so 32 KB take about 3 seconds. A new file takes 0.3 seconds for 512 bytes and about 6 seconds for 32 KB, and up to 15 seconds for 32 KB on a card with clusters of 512 bytes. A press of DRIVE during a write opens the menu when it ends.

The writes go to the file's own sectors, and for a new file to free clusters, the FATs, FSInfo and the folder. The file does not have to be contiguous.

- **A file that is there** keeps its clusters. Only its data changes, not the FATs and not the folder.
- **A new file** gets its clusters in every FAT copy and FSInfo first, then its data, and its folder entry last.
- **A file of another size** makes way for a new one. The entry changes from the old file to the new one in one write, and the old clusters are free after that.

So a power cut during a write can do this, and nothing else on the card changes:

- During a write to a file that is there, some sectors are new and the others old. A file of 512 bytes or fewer is either the old one or the new one, as long as the card finishes the sector or leaves it.
- During a new file, there is no file yet, or it is whole. Clusters can stay taken that belong to no file, the two FAT copies can differ in them, and FSInfo's count of free clusters can be wrong. A check such as `chkdsk` or `fsck` gives the clusters back. The Next and other systems read the card without it.

A long hold of RESET during a write reboots when the write has ended.
