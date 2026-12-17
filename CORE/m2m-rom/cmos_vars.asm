; ****************************************************************************
; Acorn Archimedes for MEGA65: CMOS RAM persistence variables (see cmos.asm)
; ****************************************************************************

CMOS_OK         .BLOCK 1                        ; 1 = load worked, save changes
CMOS_DEVSAVE    .BLOCK 2                        ; saved device selection
CMOS_FILE       .BLOCK FAT32$FDH_STRUCT_SIZE    ; /archie/archiecmos
