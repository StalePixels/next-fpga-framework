# StalePixels FPGA Framework: microcontroller start code
# SPDX-License-Identifier: MPL-2.0
#
# gp lets the linker reach the constants and the small variables with one
# instruction in place of two. The microcontroller starts here again, with the
# RAM as it was, when the clock module has lost its lock: so .bss is cleared.

    .section .text.start
    .globl _start
_start:
    .option push
    .option norelax
    la   gp, __global_pointer$
    .option pop
    la   sp, __stack_top
    la   a0, __bss_start
    la   a1, __bss_end
1:  sw   zero, 0(a0)
    addi a0, a0, 4
    bne  a0, a1, 1b
    call main
1:  j    1b

# The compiler calls these at the start and the end of a function that saves
# registers (-msave-restore). The number is how many of s0 to s11 it saves, and
# the frame has 16 bytes for each 4 registers. t0 holds the return address of
# a save, and a restore returns to the function's caller.
    .globl __riscv_save_12
__riscv_save_12:
    addi sp, sp, -64
    li   t1, 0
    sw   s11, 12(sp)
    j    1f
    .globl __riscv_save_11
__riscv_save_11:
    .globl __riscv_save_10
__riscv_save_10:
    .globl __riscv_save_9
__riscv_save_9:
    .globl __riscv_save_8
__riscv_save_8:
    addi sp, sp, -64
    li   t1, 16
1:  sw   s10, 16(sp)
    sw   s9, 20(sp)
    sw   s8, 24(sp)
    sw   s7, 28(sp)
    j    2f
    .globl __riscv_save_7
__riscv_save_7:
    .globl __riscv_save_6
__riscv_save_6:
    .globl __riscv_save_5
__riscv_save_5:
    .globl __riscv_save_4
__riscv_save_4:
    addi sp, sp, -64
    li   t1, 32
2:  sw   s6, 32(sp)
    sw   s5, 36(sp)
    sw   s4, 40(sp)
    sw   s3, 44(sp)
    j    3f
    .globl __riscv_save_3
__riscv_save_3:
    .globl __riscv_save_2
__riscv_save_2:
    .globl __riscv_save_1
__riscv_save_1:
    .globl __riscv_save_0
__riscv_save_0:
    addi sp, sp, -64
    li   t1, 48
3:  sw   s2, 48(sp)
    sw   s1, 52(sp)
    sw   s0, 56(sp)
    sw   ra, 60(sp)
    add  sp, sp, t1
    jr   t0

    .globl __riscv_restore_12
__riscv_restore_12:
    lw   s11, 12(sp)
    addi sp, sp, 16
    .globl __riscv_restore_11
__riscv_restore_11:
    .globl __riscv_restore_10
__riscv_restore_10:
    .globl __riscv_restore_9
__riscv_restore_9:
    .globl __riscv_restore_8
__riscv_restore_8:
    lw   s10, 0(sp)
    lw   s9, 4(sp)
    lw   s8, 8(sp)
    lw   s7, 12(sp)
    addi sp, sp, 16
    .globl __riscv_restore_7
__riscv_restore_7:
    .globl __riscv_restore_6
__riscv_restore_6:
    .globl __riscv_restore_5
__riscv_restore_5:
    .globl __riscv_restore_4
__riscv_restore_4:
    lw   s6, 0(sp)
    lw   s5, 4(sp)
    lw   s4, 8(sp)
    lw   s3, 12(sp)
    addi sp, sp, 16
    .globl __riscv_restore_3
__riscv_restore_3:
    .globl __riscv_restore_2
__riscv_restore_2:
    .globl __riscv_restore_1
__riscv_restore_1:
    .globl __riscv_restore_0
__riscv_restore_0:
    lw   s2, 0(sp)
    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret
