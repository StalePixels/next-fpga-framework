/* StalePixels FPGA Framework: microcontroller memory layout
 * SPDX-License-Identifier: MPL-2.0
 *
 * One RAM from address 0 holds the program, its data and the stack. The
 * bitstream loads the whole image, and start.S clears .bss.
 * .data must stay empty: a restart does not load it again.
 */
MEMORY { ram (rwx) : ORIGIN = 0, LENGTH = 16K }
ENTRY(_start)
SECTIONS
{
    .text : { *(.text.start) *(.text*) } > ram
    __global_pointer$ = ALIGN(4) + 0x800;
    .rodata : { *(.srodata*) *(.rodata*) } > ram
    .data : { *(.data*) *(.sdata*) } > ram
    .bss : ALIGN(4) { __bss_start = .; *(.sbss*) *(.bss*) *(COMMON) . = ALIGN(4); } > ram
    __bss_end = .;
    __stack_top = ORIGIN(ram) + LENGTH(ram);
    ASSERT(SIZEOF(.data) == 0, "data with a value at the start: a restart does not load it again")
    ASSERT(__stack_top - __bss_end >= 768, "less than 768 bytes of RAM left for the stack")
    /DISCARD/ : { *(.comment) *(.riscv.attributes) }
}
