; ****************************************************************************
; Acorn Archimedes for MEGA65: CMOS RAM persistence
;
; The 256 bytes of the Archimedes CMOS RAM (archie_cmos.v) are kept in the
; file /archie/archiecmos on the SD card that holds the settings file:
;
; - CMOS_LOAD (PREP_START, core still in reset): copy the file into the CMOS
;   RAM. A file that starts with 0xFF is "empty": the built-in defaults stay.
; - CMOS_HANDLE_IO (main loop): once RISC OS has changed a setting and then
;   left the CMOS alone for about a second, write all 256 bytes back.
;
; No file, a file that is not 256 bytes, or no settings file (CONFIG_FILE
; is 0, e.g. after switching SD cards) means: no persistence.
; ****************************************************************************

CMOS_DEV_ID     .EQU 0x0105                     ; C_DEV_ARCHIE_CMOS
CMOS_REG_DATA   .EQU 0x7000                     ; bytes 0..255
CMOS_REG_STAT   .EQU 0x7100                     ; 0: busy 1: save 2: changed
CMOS_REG_CLR    .EQU 0x7101                     ; write: clear "changed"
CMOS_REG_ID     .EQU 0x7102                     ; reads 0xC305
CMOS_ID         .EQU 0xC305

CMOS_FNAME      .ASCII_W "/archie/archiecmos"

; ----------------------------------------------------------------------------
; CMOS_SEL: select the CMOS device (window 0); remembers the old selection
; ----------------------------------------------------------------------------

CMOS_SEL        INCRB
                MOVE    R8, R0
                MOVE    CMOS_DEVSAVE, R8
                RSUB    SAVE_DEVSEL, 1
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    CMOS_DEV_ID, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                MOVE    R0, R8
                DECRB
                RET

CMOS_DEV        INCRB                           ; select the CMOS device again
                MOVE    M2M$RAMROM_DEV, R1      ; (without touching the saved
                MOVE    CMOS_DEV_ID, @R1        ; selection)
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                DECRB
                RET

; CMOS_ACC: RISC OS CMOS checksum, one byte at a time
; R1: physical address, R9: byte; R5: running sum (start with 1),
; R6: the stored checksum (byte 0x3F); R7 is used as scratch. These are the
; registers of the caller: this subroutine does not change the register bank.
CMOS_ACC        CMP     0x003F, R1
                RBRA    _CMOSA_SUM, !Z
                MOVE    R9, R6
                RET
_CMOSA_SUM      MOVE    R1, R7                  ; 0x00..0x0F: clock registers,
                AND     0xFFF0, R7              ; not in the checksum
                RBRA    _CMOSA_RET, Z
                ADD     R9, R5
_CMOSA_RET      RET

CMOS_UNSEL      INCRB
                MOVE    R8, R0
                MOVE    CMOS_DEVSAVE, R8
                RSUB    RESTORE_DEVSEL, 1
                MOVE    R0, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; CORE_HANDLE_IO: Shell callback (main loop, menu and file browser)
; ----------------------------------------------------------------------------

CORE_HANDLE_IO  RSUB    HDD_HANDLE_IO, 1        ; hard disk sectors first
                RSUB    CMOS_HANDLE_IO, 1
                RET

; ----------------------------------------------------------------------------
; CMOS_LOAD: called by PREP_START
; ----------------------------------------------------------------------------

CMOS_LOAD       SYSCALL(enter, 1)
                MOVE    CMOS_OK, R0             ; no persistence (yet)
                MOVE    0, @R0

                MOVE    CONFIG_FILE, R0         ; no settings file: no SD card
                CMP     0, @R0                  ; to remember things on
                RBRA    _CMOSL_RET, Z

                RSUB    CMOS_SEL, 1
                MOVE    CMOS_REG_ID, R0         ; does the core have the
                CMP     CMOS_ID, @R0            ; CMOS port?
                RBRA    _CMOSL_UNSEL, !Z

                RSUB    HDD_SDGRAB, 1           ; we use the SD buffer
                CMP     0, R8
                RBRA    _CMOSL_UNSEL, !Z

                MOVE    CONFIG_DEVH, R8
                MOVE    CMOS_FILE, R9
                MOVE    CMOS_FNAME, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _CMOSL_DONE, !Z         ; no file: no persistence

                MOVE    CMOS_FILE, R0           ; must be exactly 256 bytes
                ADD     FAT32$FDH_SIZE_HI, R0
                CMP     0, @R0
                RBRA    _CMOSL_DONE, !Z
                MOVE    CMOS_FILE, R0
                ADD     FAT32$FDH_SIZE_LO, R0
                CMP     256, @R0
                RBRA    _CMOSL_DONE, !Z

                MOVE    CMOS_FILE, R8           ; first byte 0xFF: empty file,
                SYSCALL(f32_fread, 1)           ; keep the built-in defaults
                CMP     0, R10                  ; (but save changes later)
                RBRA    _CMOSL_DONE, !Z
                CMP     0xFF, R9
                RBRA    _CMOSL_OK, Z

                ; pass 1: only load a file with a valid RISC OS checksum;
                ; anything else keeps the built-in defaults (and gets
                ; overwritten by the next save)
                XOR     R1, R1                  ; R1: byte index
                MOVE    1, R5                   ; R5: checksum seed
                XOR     R6, R6                  ; R6: stored checksum
_CMOSL_CHK      RSUB    CMOS_ACC, 1
                ADD     1, R1
                CMP     256, R1
                RBRA    _CMOSL_CHKD, Z
                SYSCALL(f32_fread, 1)
                CMP     0, R10
                RBRA    _CMOSL_CHK, Z
                RBRA    _CMOSL_DONE, 1
_CMOSL_CHKD     AND     0x00FF, R5
                CMP     R5, R6
                RBRA    _CMOSL_OK, !Z           ; bad: defaults, save later

                ; pass 2: load
                XOR     R9, R9                  ; back to byte 0
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _CMOSL_DONE, !Z
                SYSCALL(f32_fread, 1)
                CMP     0, R10
                RBRA    _CMOSL_DONE, !Z

                XOR     R1, R1                  ; R1: byte index
                MOVE    CMOS_REG_DATA, R2       ; R2: CMOS RAM
                MOVE    CMOS_REG_STAT, R3
_CMOSL_LOOP     MOVE    @R3, R4                 ; wait until the previous
                AND     1, R4                   ; byte arrived
                RBRA    _CMOSL_LOOP, !Z
                MOVE    R9, @R2++
                ADD     1, R1
                CMP     256, R1
                RBRA    _CMOSL_LAST, Z
                SYSCALL(f32_fread, 1)           ; R8 is still CMOS_FILE
                CMP     0, R10
                RBRA    _CMOSL_LOOP, Z
                RBRA    _CMOSL_DONE, 1          ; read error: half loaded;
                                                ; RISC OS checksum check
                                                ; will reset the CMOS
_CMOSL_LAST     MOVE    @R3, R4                 ; wait for the last byte
                AND     1, R4
                RBRA    _CMOSL_LAST, !Z

_CMOSL_OK       MOVE    CMOS_OK, R0             ; persistence on
                MOVE    1, @R0

_CMOSL_DONE     RSUB    HDD_SDGRAB, 1           ; release the SD buffer
_CMOSL_UNSEL    RSUB    CMOS_UNSEL, 1
_CMOSL_RET      SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; CMOS_HANDLE_IO: called by CORE_HANDLE_IO (main loop, menu, file browser)
; ----------------------------------------------------------------------------

CMOS_HANDLE_IO  SYSCALL(enter, 1)
                MOVE    CMOS_OK, R0
                CMP     0, @R0
                RBRA    _CMOSH_RET, Z

                MOVE    CONFIG_FILE, R1         ; SD card switched (the Shell
                CMP     0, @R1                  ; then stops remembering the
                RBRA    _CMOSH_OFF, Z           ; settings): stop, too

                RSUB    CMOS_SEL, 1
                MOVE    CMOS_REG_STAT, R0       ; time to save?
                MOVE    @R0, R0
                AND     2, R0
                RBRA    _CMOSH_UNSEL, Z

                ; like ROSM_SAVE: not while a virtual drive write cache is
                ; dirty (we will see the save request again later)
                RSUB    VD_ACTIVE, 1
                RBRA    _CMOSH_SAVE, !C
                MOVE    R8, R0                  ; R0: amount of vdrives
                XOR     R1, R1                  ; R1: vdrive id
_CMOSH_VD       MOVE    R1, R8
                MOVE    VD_CACHE_DIRTY, R9
                RSUB    VD_DRV_READ, 1
                CMP     0, R8
                RBRA    _CMOSH_UNSEL, !Z
                ADD     1, R1
                CMP     R0, R1
                RBRA    _CMOSH_VD, !Z

                ; VD_DRV_READ switched the device to the vdrives: back to ours
_CMOSH_SAVE     RSUB    CMOS_DEV, 1

                MOVE    CMOS_REG_CLR, R0        ; clear "changed" first: if
                MOVE    1, @R0                  ; RISC OS writes during the
                                                ; save, we save again later

                XOR     R1, R1                  ; only save a valid CMOS image
                MOVE    CMOS_REG_DATA, R2
                MOVE    1, R5
                XOR     R6, R6
_CMOSH_CHK      MOVE    @R2++, R9
                AND     0x00FF, R9
                RSUB    CMOS_ACC, 1
                ADD     1, R1
                CMP     256, R1
                RBRA    _CMOSH_CHK, !Z
                AND     0x00FF, R5
                CMP     R5, R6
                RBRA    _CMOSH_UNSEL, !Z        ; RISC OS mid-update: skip

                RSUB    HDD_SDGRAB, 1
                CMP     0, R8
                RBRA    _CMOSH_UNSEL, !Z
                MOVE    CMOS_FILE, R8
                XOR     R9, R9
                XOR     R10, R10
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _CMOSH_ERR, !Z

                XOR     R1, R1                  ; R1: byte index
                MOVE    CMOS_REG_DATA, R2
_CMOSH_LOOP     MOVE    @R2++, R9
                AND     0x00FF, R9
                SYSCALL(f32_fwrite, 1)          ; R8 is still CMOS_FILE
                CMP     0, R9
                RBRA    _CMOSH_ERR, !Z
                ADD     1, R1
                CMP     256, R1
                RBRA    _CMOSH_LOOP, !Z

                SYSCALL(f32_fflush, 1)
                CMP     0, R9
                RBRA    _CMOSH_ERR, !Z
                RSUB    HDD_SDGRAB, 1           ; release the SD buffer
                RBRA    _CMOSH_UNSEL, 1

_CMOSH_ERR      RSUB    HDD_SDGRAB, 1           ; SD card trouble: give up
                MOVE    CMOS_OK, R0             ; rather than risk writing
                MOVE    0, @R0                  ; garbage
_CMOSH_UNSEL    RSUB    CMOS_UNSEL, 1
                RBRA    _CMOSH_RET, 1

_CMOSH_OFF      MOVE    0, @R0
_CMOSH_RET      SYSCALL(leave, 1)
                RET
