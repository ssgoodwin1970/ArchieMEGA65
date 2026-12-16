; ****************************************************************************
; Acorn Archimedes for MEGA65: IDE hard disk variables (see hdd.asm)
; ****************************************************************************

HDD_VALID       .BLOCK 2                        ; per disk: 1 = table valid
HDD_NEXT        .BLOCK 2                        ; per disk: amount of extents
HDD_SIZE_L      .BLOCK 2                        ; per disk: sectors (low)
HDD_SIZE_H      .BLOCK 2                        ; per disk: sectors (high)
HDD_SDCARD      .BLOCK 2                        ; per disk: SD card at mount
HDD_EXTS        .BLOCK 384                      ; 2 x HDD_EXT_MAX x 4 words:
                                                ; file cluster index lo/hi,
                                                ; SD card cluster lo/hi
HDD_FATS_OK     .BLOCK 1                        ; FAT sector cache valid
HDD_FATS_L      .BLOCK 1                        ; cached FAT sector (LBA)
HDD_FATS_H      .BLOCK 1
HDD_DEVSAVE     .BLOCK 2                        ; saved device selection
