/* StalePixels FPGA Framework: microcontroller memory layout
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * One RAM from address 0 holds the program, its data and the stack. The
 * bitstream loads the whole image, so .data needs no copy and .bss is zero.
 */
MEMORY { ram (rwx) : ORIGIN = 0, LENGTH = 16K }
ENTRY(_start)
SECTIONS
{
    .text : { *(.text.start) *(.text*) } > ram
    .rodata : { *(.rodata*) *(.srodata*) } > ram
    .data : { *(.data*) *(.sdata*) } > ram
    .bss : { *(.bss*) *(.sbss*) *(COMMON) } > ram
    __bss_end = .;
    __stack_top = ORIGIN(ram) + LENGTH(ram);
    ASSERT(__stack_top - __bss_end >= 768, "less than 768 bytes of RAM left for the stack")
    /DISCARD/ : { *(.comment) *(.riscv.attributes) }
}
