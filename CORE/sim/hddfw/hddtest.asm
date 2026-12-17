; ****************************************************************************
; Firmware test for hdd.asm: runs in the QNICE emulator (batch mode) with an
; attached SD card image made by mkimg.py. Output is checked by check.py.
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

                RSUB    HDD_INIT, 1

                ; mount, open both files
                MOVE    HANDLE_DEV, R8
                MOVE    1, R9
                SYSCALL(f32_mnt_sd, 1)
                MOVE    STR_M, R8
                SYSCALL(puts, 1)
                MOVE    R9, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                MOVE    HANDLE_DEV, R8
                MOVE    FH1, R9
                MOVE    NAME_HDF, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    STR_O1, R8
                SYSCALL(puts, 1)
                MOVE    R10, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                MOVE    HANDLE_DEV, R8
                MOVE    FH2, R9
                MOVE    NAME_TXT, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                MOVE    STR_O2, R8
                SYSCALL(puts, 1)
                MOVE    R10, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                ; read 508 bytes of OTHER.TXT, so that the interleaved reads
                ; below cross a sector boundary
                MOVE    508, R5
_T_SKIP         MOVE    FH2, R8
                SYSCALL(f32_fread, 1)
                SUB     1, R5
                RBRA    _T_SKIP, !Z

                ; build the extent table
                MOVE    FH1, R8
                XOR     R9, R9
                RSUB    HDD_PREP, 1
                MOVE    R8, R0
                MOVE    STR_P, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                MOVE    STR_N, R8
                SYSCALL(puts, 1)
                MOVE    HDD_NEXT, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    STR_S, R8
                SYSCALL(puts, 1)
                MOVE    HDD_SIZE_H, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    HDD_SIZE_L, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    STR_A, R8               ; access pointer = file size?
                SYSCALL(puts, 1)
                MOVE    FH1, R8
                ADD     FAT32$FDH_ACCESS_HI, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    FH1, R8
                ADD     FAT32$FDH_ACCESS_LO, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    STR_R, R8               ; and reading gives EOF?
                SYSCALL(puts, 1)
                MOVE    FH1, R8
                SYSCALL(f32_fread, 1)
                MOVE    R10, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                ; translate, read the block raw, then read one byte of
                ; OTHER.TXT through the FAT32 library
                MOVE    TEST_LBAS, R4
                MOVE    TEST_N, R5
_T_LOOP         MOVE    @R4++, R6               ; R6/R7: image sector
                MOVE    @R4++, R7
                MOVE    STR_L, R8
                SYSCALL(puts, 1)
                MOVE    R7, R8
                SYSCALL(puthex, 1)
                MOVE    R6, R8
                SYSCALL(puthex, 1)
                XOR     R8, R8
                MOVE    R6, R9
                MOVE    R7, R10
                RSUB    HDD_XLATE, 1
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                MOVE    STR_X, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                CMP     0, R0
                RBRA    _T_NEXT, !Z
                MOVE    STR_B, R8
                SYSCALL(puts, 1)
                MOVE    R2, R8
                SYSCALL(puthex, 1)
                MOVE    R1, R8
                SYSCALL(puthex, 1)
                RSUB    HDD_SDGRAB, 1
                MOVE    R8, R0
                MOVE    R1, R8
                MOVE    R2, R9
                MOVE    FAT32$DEV_BLOCK_READ, R10
                MOVE    HANDLE_DEV, R11
                RSUB    FAT32$CALL_DEV, 1
                OR      R8, R0
                MOVE    STR_E, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                MOVE    STR_D, R8
                SYSCALL(puts, 1)
                MOVE    3, R3
_T_BYTES        MOVE    R3, R8
                RSUB    SD$READ_BYTE, 1
                SYSCALL(puthex, 1)
                SUB     1, R3
                RBRA    _T_BYTES, !N
_T_NEXT         MOVE    STR_F, R8
                SYSCALL(puts, 1)
                MOVE    FH2, R8
                SYSCALL(f32_fread, 1)
                MOVE    R9, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                SUB     1, R5
                RBRA    _T_LOOP, !Z

                ; write "xyz" into OTHER.TXT (dirty library sector) ...
                MOVE    STR_W, R8
                SYSCALL(puts, 1)
                MOVE    FH2, R8
                ADD     FAT32$FDH_ACCESS_LO, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    FH2, R8
                MOVE    0x0078, R9
                SYSCALL(f32_fwrite, 1)
                MOVE    0x0079, R9
                SYSCALL(f32_fwrite, 1)
                MOVE    0x007A, R9
                SYSCALL(f32_fwrite, 1)

                ; ... then write image sector 777 (must flush "xyz" first)
                XOR     R8, R8
                MOVE    777, R9
                XOR     R10, R10
                RSUB    HDD_XLATE, 1
                MOVE    R9, R1
                MOVE    R10, R2
                RSUB    HDD_SDGRAB, 1
                MOVE    R8, R0
                XOR     R3, R3
_T_FILL         MOVE    R3, R8
                MOVE    R3, R9
                XOR     0x00A5, R9
                AND     0x00FF, R9
                RSUB    SD$WRITE_BYTE, 1
                ADD     1, R3
                CMP     512, R3
                RBRA    _T_FILL, !Z
                MOVE    R1, R8
                MOVE    R2, R9
                MOVE    FAT32$DEV_BLOCK_WRITE, R10
                MOVE    HANDLE_DEV, R11
                RSUB    FAT32$CALL_DEV, 1
                OR      R8, R0
                MOVE    STR_V, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                ; the library continues reading OTHER.TXT after "xyz"
                MOVE    4, R5
_T_AFTER        MOVE    STR_F, R8
                SYSCALL(puts, 1)
                MOVE    FH2, R8
                SYSCALL(f32_fread, 1)
                MOVE    R9, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                SUB     1, R5
                RBRA    _T_AFTER, !Z

                ; CORE_HANDLE_IO with a faked pending read request:
                ; disk 0, sector 600 (the sector port is plain RAM here, so
                ; the request stays "pending" and is served 64 times)
                MOVE    0x7200, R0
                MOVE    1, @R0++
                MOVE    600, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0
                RSUB    CORE_HANDLE_IO, 1
                MOVE    STR_HIO, R8
                SYSCALL(puts, 1)
                MOVE    0x7203, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    STR_D, R8
                SYSCALL(puts, 1)
                MOVE    0x7003, R0
_T_HIOB         MOVE    @R0, R8
                SYSCALL(puthex, 1)
                SUB     1, R0
                CMP     0x6FFF, R0
                RBRA    _T_HIOB, !Z
                SYSCALL(crlf, 1)

                ; faked write request: disk 0, sector 1000, data i ^ 0x5A
                MOVE    0x7000, R0
                XOR     R1, R1
_T_HIOW         MOVE    R1, R2
                XOR     0x5A, R2
                AND     0x00FF, R2
                MOVE    R2, @R0++
                ADD     1, R1
                CMP     512, R1
                RBRA    _T_HIOW, !Z
                MOVE    0x7200, R0
                MOVE    3, @R0++
                MOVE    1000, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0
                RSUB    CORE_HANDLE_IO, 1
                MOVE    STR_HIOW, R8
                SYSCALL(puts, 1)
                MOVE    0x7203, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)

                MOVE    STR_DONE, R8
                SYSCALL(puts, 1)
                HALT

; stubs for the Shell functions that hdd.asm uses
SAVE_DEVSEL     RET
RESTORE_DEVSEL  RET

#include "../../m2m-rom/hdd.asm"

NAME_HDF        .ASCII_W "TEST.HDF"
NAME_TXT        .ASCII_W "OTHER.TXT"
STR_M           .ASCII_W "MOUNT "
STR_O1          .ASCII_W "OPEN1 "
STR_O2          .ASCII_W "OPEN2 "
STR_P           .ASCII_W "PREP "
STR_N           .ASCII_W " N "
STR_S           .ASCII_W " S "
STR_A           .ASCII_W " A "
STR_R           .ASCII_W " R "
STR_L           .ASCII_W "LBA "
STR_X           .ASCII_W " X "
STR_B           .ASCII_W " B "
STR_E           .ASCII_W " E "
STR_D           .ASCII_W " D "
STR_F           .ASCII_W " F "
STR_W           .ASCII_W "WRITEPOS "
STR_V           .ASCII_W "HDDWRITE "
STR_HIO         .ASCII_W "HANDLEIO "
STR_HIOW        .ASCII_W "HANDLEIOW "
STR_DONE        .ASCII_W "DONE\n"

TEST_N          .EQU 25
TEST_LBAS       .DW 0x0000, 0x0000
                .DW 0x0001, 0x0000
                .DW 0x0003, 0x0000
                .DW 0x0004, 0x0000
                .DW 0x00C7, 0x0000      ; 199: last of extent 0
                .DW 0x00C8, 0x0000      ; 200: first of extent 1
                .DW 0x00C9, 0x0000
                .DW 0x0257, 0x0000      ; 599
                .DW 0x0258, 0x0000      ; 600: extent 2
                .DW 0x0283, 0x0000      ; 643
                .DW 0x0284, 0x0000      ; 644: extent 3 (single cluster)
                .DW 0x0287, 0x0000      ; 647
                .DW 0x0288, 0x0000      ; 648: extent 4
                .DW 0x03E9, 0x0000      ; 1001
                .DW 0x066F, 0x0000      ; 1647
                .DW 0x0670, 0x0000      ; 1648: extent 5
                .DW 0x075F, 0x0000      ; 1887
                .DW 0x0760, 0x0000      ; 1888: extent 6
                .DW 0x0787, 0x0000      ; 1927
                .DW 0x0788, 0x0000      ; 1928: extent 7
                .DW 0x07FE, 0x0000      ; 2046
                .DW 0x07FF, 0x0000      ; 2047: last sector
                .DW 0x0800, 0x0000      ; 2048: beyond the end
                .DW 0x0000, 0x0001      ; 65536: beyond the end
                .DW 0xFFFF, 0xFFFF

                .ORG    0x8000

HANDLE_DEV      .BLOCK  18                      ; FAT32$DEV_STRUCT_SIZE
CONFIG_DEVH     .BLOCK  18
FH1             .BLOCK  12                      ; FAT32$FDH_STRUCT_SIZE
FH2             .BLOCK  12
#include "../../m2m-rom/hdd_vars.asm"

                .ORG    0xFEE0
#include "../../../M2M/rom/main_vars.asm"
