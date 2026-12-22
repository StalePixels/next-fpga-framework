# StalePixels FPGA Framework: microcontroller start code
# SPDX-License-Identifier: MPL-2.0

    .section .text.start
    .globl _start
_start:
    la   sp, __stack_top
    call main
1:  j    1b
