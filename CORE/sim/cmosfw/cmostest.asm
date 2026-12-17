; ****************************************************************************
; Firmware test for cmos.asm: runs in the QNICE emulator (batch mode) with an
; SD card image made by mkimg.py. In the emulator, the CMOS device window at
; 0x7000 is plain RAM: 0x7000..0x70FF the bytes, 0x7100 status, 0x7101 clear,
; 0x7102 id. Output is checked by check.py.
; ****************************************************************************

#define RELEASE
#include "../../../M2M/QNICE/dist_kit/sysdef.asm"
#include "../../../M2M/rom/sysdef.asm"

                .ORG    0x0000

#include "../../../M2M/rom/monitor/qmon_m2m.asm"
#include "../../../M2M/rom/monitor/io_library_m2m.asm"
#include "../../../M2M/QNICE/monitor/string_library.asm"
#include "../../../M2M/QNICE/monitor/mem_library.asm"
#include "../../../M2M/QNICE/monitor/debug_library.asm"
#include "../../../M2M/QNICE/monitor/misc_library.asm"
#include "../../../M2M/QNICE/monitor/uart_library.asm"
#include "../../../M2M/QNICE/monitor/usb_keyboard_library.asm"
#include "../../../M2M/QNICE/monitor/vga_library.asm"
#include "../../../M2M/QNICE/monitor/math_library.asm"
#include "../../../M2M/QNICE/monitor/sd_library.asm"
#include "../../../M2M/QNICE/monitor/fat32_library.asm"

QMON$LAST_ADDR  HALT

INIT_FIRMWARE   AND     0x00FF, SR
                MOVE    VAR$STACK_START, SP
                MOVE    _SD$DEVICEHANDLE, R8
                XOR     @R8, @R8
                MOVE    HANDLE_DEV, R8
                MOVE    0, @R8

                ; fake CMOS device: RISC OS defaults in RAM, id, idle status
                MOVE    PREFILL, R0
                MOVE    0x7000, R1
                MOVE    256, R2
_T_PF           MOVE    @R0++, @R1++
                SUB     1, R2
                RBRA    _T_PF, !Z
                MOVE    0x7100, R0
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0xC305, @R0

                MOVE    CONFIG_DEVH, R8         ; the Shell has mounted the
                MOVE    1, R9                   ; card and opened archiecfg
                SYSCALL(f32_mnt_sd, 1)
                MOVE    STR_M, R8
                SYSCALL(puts, 1)
                MOVE    R9, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    CONFIG_FILE, R8
                MOVE    CONFIG_DEVH, @R8

                RSUB    CMOS_LOAD, 1
                MOVE    STR_OK, R8
                SYSCALL(puts, 1)
                MOVE    CMOS_OK, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    STR_MEM, R8
                RSUB    DUMP, 1

                ; RISC OS changes byte 0x40 (and the checksum)
                MOVE    0x7040, R0
                ADD     1, @R0
                AND     0x00FF, @R0
                MOVE    0x703F, R0
                ADD     1, @R0
                AND     0x00FF, @R0
                MOVE    0x7100, R0              ; "save request"
                MOVE    6, @R0
                RSUB    CORE_HANDLE_IO, 1
                MOVE    STR_C1, R8
                SYSCALL(puts, 1)
                MOVE    0x7101, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                ; mid-update image (bad checksum): must not be saved
                MOVE    0x7041, R0
                ADD     1, @R0
                AND     0x00FF, @R0
                MOVE    0x7101, R0
                MOVE    0, @R0
                RSUB    CORE_HANDLE_IO, 1
                MOVE    STR_C2, R8
                SYSCALL(puts, 1)
                MOVE    0x7101, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                ; no save request: nothing happens
                MOVE    0x7100, R0
                MOVE    0, @R0
                MOVE    0x7101, R0
                MOVE    0, @R0
                RSUB    CORE_HANDLE_IO, 1
                MOVE    STR_C3, R8
                SYSCALL(puts, 1)
                MOVE    0x7101, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                MOVE    STR_DONE, R8
                SYSCALL(puts, 1)
                HALT

DUMP            SYSCALL(puts, 1)
                MOVE    0x7000, R0
                MOVE    256, R1
_DUMP_L         MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                SUB     1, R1
                RBRA    _DUMP_L, !Z
                SYSCALL(crlf, 1)
                RET

; stubs for the Shell functions that hdd.asm and cmos.asm use
SAVE_DEVSEL     RET
RESTORE_DEVSEL  RET
VD_ACTIVE       MOVE    2, R8                   ; two clean vdrives
                OR      0x0004, SR
                RET
VD_DRV_READ     XOR     R8, R8
                RET

#include "../../m2m-rom/hdd.asm"
#include "../../m2m-rom/cmos.asm"
#include "prefill.asm"

STR_M           .ASCII_W "MOUNT "
STR_OK          .ASCII_W "CMOSOK "
STR_MEM         .ASCII_W "MEM "
STR_C1          .ASCII_W "CLR1 "
STR_C2          .ASCII_W "CLR2 "
STR_C3          .ASCII_W "CLR3 "
STR_DONE        .ASCII_W "DONE\n"

                .ORG    0x8000

HANDLE_DEV      .BLOCK  18                      ; FAT32$DEV_STRUCT_SIZE
CONFIG_DEVH     .BLOCK  18
CONFIG_FILE     .BLOCK  12                      ; FAT32$FDH_STRUCT_SIZE
#include "../../m2m-rom/hdd_vars.asm"
#include "../../m2m-rom/cmos_vars.asm"

                .ORG    0xFEE0
#include "../../../M2M/rom/main_vars.asm"
