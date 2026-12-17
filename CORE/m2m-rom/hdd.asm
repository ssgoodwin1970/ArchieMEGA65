; ****************************************************************************
; Acorn Archimedes for MEGA65: IDE hard disks
;
; A hard disk image (.hdf) is far too large for the HyperRAM, so unlike the
; floppies it is not loaded into a mount buffer. Instead:
;
; * When the image is mounted (HDD_PREP, called from PREP_LOAD_IMAGE), we walk
;   the FAT cluster chain once and remember its contiguous runs of
;   clusters ("extents"). A file copied onto a card is usually in one piece.
; * The hardware (archie_hdd.v) asks for one 512-byte sector at a time through
;   the sector port device C_DEV_ARCHIE_HDD. CORE_HANDLE_IO (called by the
;   Shell HANDLE_IO) maps the image sector to an SD card block with the
;   extent table and reads/writes that block directly.
;
; The SD controller has a single 512-byte buffer that the FAT32 library also
; uses, so before we touch it we flush the library dirty sector (if any) and
; mark the buffer as "owned by nobody", which makes the library re-read its
; sector the next time it needs it.
;
; Sector port (4k window 0 of device HDD_DEV_ID):
;   0x000..0x1FF  sector data (write for a read request, read for a write)
;   0x200         status: bit 0 = request pending, bit 1 = write, bit 2 = disk
;   0x201/0x202   LBA low / high word
;   0x203         write 1 = done, 3 = failed
; ****************************************************************************

HDD_DEV_ID      .EQU 0x0104                     ; C_DEV_ARCHIE_HDD (globals.vhd)
HDD_REG_STATUS  .EQU 0x7200                     ; M2M$RAMROM_DATA + 0x200
HDD_REG_LBA_LO  .EQU 0x7201
HDD_REG_LBA_HI  .EQU 0x7202
HDD_REG_DONE    .EQU 0x7203
HDD_EXT_MAX     .EQU 48                         ; extents per disk
HDD_EXT_DRVSIZE .EQU 192                        ; HDD_EXT_MAX * 4 words
HDD_POLL        .EQU 3000                       ; spins waiting for the next
                                                ; request of a transfer
HDD_BUDGET      .EQU 64                         ; max. sectors per HANDLE_IO

WRN_HDF_SIZE    .ASCII_P "\n\nThe hard disk image must be a multiple\n"
                .ASCII_P "of 512 bytes in size."
                .ASCII_W "\n\nPress SPACE to continue.\n"
WRN_HDF_FRAG    .ASCII_P "\n\nThe hard disk image is in too many\n"
                .ASCII_P "pieces on the SD card. Copy it to a\n"
                .ASCII_P "freshly formatted card."
                .ASCII_W "\n\nPress SPACE to continue.\n"
WRN_HDF_IO      .ASCII_P "\n\nSD card error while reading the\n"
                .ASCII_P "hard disk image's cluster chain."
                .ASCII_W "\n\nPress SPACE to continue.\n"

; ----------------------------------------------------------------------------
; HDD_INIT: forget all hard disk images (called once at startup)
; ----------------------------------------------------------------------------

HDD_INIT        INCRB
                MOVE    HDD_VALID, R0
                MOVE    0, @R0++
                MOVE    0, @R0
                DECRB
                RET

; ----------------------------------------------------------------------------
; HDD_PREP: build the extent table of a freshly opened hard disk image
;
; Input:  R8: file handle, R9: hard disk number (0 or 1)
; Output: R8: 0 = OK, 1 = error; R9: 0 or pointer to an error message
;
; On success the read pointer of the file is moved to its end, so that the Shell
; LOAD_IMAGE copies nothing into the (non-existent) mount buffer.
; ----------------------------------------------------------------------------

HDD_PREP        SYSCALL(enter, 1)
                MOVE    R8, R0                  ; R0: file handle
                MOVE    R9, R1                  ; R1: hard disk number

                MOVE    HDD_VALID, R2           ; forget the old table
                ADD     R1, R2
                MOVE    0, @R2

                ; the size must be a non-zero multiple of 512
                MOVE    R0, R2
                ADD     FAT32$FDH_SIZE_LO, R2
                MOVE    @R2, R2                 ; R2: size low
                MOVE    R0, R3
                ADD     FAT32$FDH_SIZE_HI, R3
                MOVE    @R3, R3                 ; R3: size high
                MOVE    R2, R4
                AND     0x01FF, R4
                RBRA    _HDDP_ESIZE, !Z
                MOVE    R2, R4
                OR      R3, R4
                RBRA    _HDDP_ESIZE, Z

                ; sectors = size / 512
                MOVE    R2, R4
                AND     0xFFFB, SR              ; C = 0: SHR shifts in zeros
                SHR     9, R4
                MOVE    R3, R5
                AND     0xFFFD, SR              ; X = 0: SHL shifts in zeros
                SHL     7, R5
                OR      R5, R4                  ; R4: sectors low
                MOVE    R3, R5
                AND     0xFFFB, SR
                SHR     9, R5                   ; R5: sectors high
                MOVE    HDD_SIZE_L, R6
                ADD     R1, R6
                MOVE    R4, @R6
                MOVE    HDD_SIZE_H, R6
                ADD     R1, R6
                MOVE    R5, @R6

                ; remember the SD card (internal/external) the image is on
                MOVE    M2M$CSR, R6
                MOVE    @R6, R6
                AND     M2M$CSR_SD_ACTIVE, R6
                MOVE    HDD_SDCARD, R7
                ADD     R1, R7
                MOVE    R6, @R7

                ; we are going to use the SD controller buffer
                RSUB    HDD_SDGRAB, 1
                CMP     0, R8
                RBRA    _HDDP_EIO, !Z
                MOVE    HDD_FATS_OK, R8         ; no FAT sector cached yet
                MOVE    0, @R8

                ; extent 0: file cluster 0 is the first cluster
                MOVE    R0, R2
                ADD     FAT32$FDH_START_CLUS_LO, R2
                MOVE    @R2, R2                 ; R2/R3: current cluster
                MOVE    R0, R3
                ADD     FAT32$FDH_START_CLUS_HI, R3
                MOVE    @R3, R3
                MOVE    HDD_EXTS, R7            ; R7: extent table of the disk
                CMP     0, R1
                RBRA    _HDDP_T0, Z
                ADD     HDD_EXT_DRVSIZE, R7
_HDDP_T0        MOVE    R7, R6
                MOVE    0, @R6++                ; file cluster index (lo, hi)
                MOVE    0, @R6++
                MOVE    R2, @R6++               ; SD card cluster (lo, hi)
                MOVE    R3, @R6++               ; R6: next free extent
                XOR     R4, R4                  ; R4/R5: file cluster index
                XOR     R5, R5

                ; follow the cluster chain
_HDDP_LOOP      MOVE    R2, R9
                MOVE    R3, R10
                RSUB    HDD_FATNEXT, 1          ; R9/R10: next cluster
                CMP     0, R8
                RBRA    _HDDP_EIO, !Z
                ADD     1, R4                   ; next file cluster index
                ADDC    0, R5
                CMP     0x0FFF, R10             ; end of chain: >= 0x0FFFFFF8
                RBRA    _HDDP_NOEND, !Z
                CMP     0xFFF8, R9              ; N: 0xFFF8 > R9
                RBRA    _HDDP_DONE, !N
_HDDP_NOEND     CMP     0, R10                  ; clusters 0 and 1 are invalid
                RBRA    _HDDP_CONT, !Z
                CMP     2, R9
                RBRA    _HDDP_EIO, N
_HDDP_CONT      ADD     1, R2                   ; contiguous with the current?
                ADDC    0, R3
                CMP     R2, R9
                RBRA    _HDDP_NEWEXT, !Z
                CMP     R3, R10
                RBRA    _HDDP_LOOP, Z           ; yes: same extent
_HDDP_NEWEXT    MOVE    R9, R2                  ; no: start a new extent
                MOVE    R10, R3
                MOVE    R7, R8                  ; table full?
                ADD     HDD_EXT_DRVSIZE, R8
                CMP     R8, R6
                RBRA    _HDDP_EFRAG, Z
                MOVE    R4, @R6++
                MOVE    R5, @R6++
                MOVE    R2, @R6++
                MOVE    R3, @R6++
                RBRA    _HDDP_LOOP, 1

_HDDP_DONE      SUB     R7, R6                  ; amount of extents
                AND     0xFFFB, SR
                SHR     2, R6
                MOVE    HDD_NEXT, R8
                ADD     R1, R8
                MOVE    R6, @R8
                MOVE    HDD_VALID, R8
                ADD     R1, R8
                MOVE    1, @R8

                ; nothing to load: pretend the whole file has been read
                MOVE    R0, R8
                ADD     FAT32$FDH_SIZE_LO, R8
                MOVE    R0, R9
                ADD     FAT32$FDH_ACCESS_LO, R9
                MOVE    @R8, @R9
                MOVE    R0, R8
                ADD     FAT32$FDH_SIZE_HI, R8
                MOVE    R0, R9
                ADD     FAT32$FDH_ACCESS_HI, R9
                MOVE    @R8, @R9

                XOR     R8, R8
                XOR     R9, R9
                RBRA    _HDDP_RET, 1

_HDDP_ESIZE     MOVE    WRN_HDF_SIZE, R9
                RBRA    _HDDP_ERR, 1
_HDDP_EFRAG     MOVE    WRN_HDF_FRAG, R9
                RBRA    _HDDP_ERR, 1
_HDDP_EIO       MOVE    WRN_HDF_IO, R9
_HDDP_ERR       MOVE    1, R8

_HDDP_RET       MOVE    R8, @--SP               ; lift R8/R9 over "leave"
                MOVE    R9, @--SP
                SYSCALL(leave, 1)
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

; ----------------------------------------------------------------------------
; HDD_FATNEXT: look up the next cluster in the FAT
;
; Input:  R9/R10: cluster (low/high)
; Output: R8: 0 = OK, otherwise SD card error; R9/R10: next cluster
;
; Uses the SD controller buffer as a one-sector FAT cache (HDD_FATS_*).
; ----------------------------------------------------------------------------

HDD_FATNEXT     SYSCALL(enter, 1)
                MOVE    R9, R0                  ; R0/R1: cluster
                MOVE    R10, R1

                ; FAT sector = FAT start + cluster / 128
                MOVE    R0, R2
                AND     0xFFFB, SR
                SHR     7, R2
                MOVE    R1, R3
                AND     0xFFFD, SR
                SHL     9, R3
                OR      R3, R2                  ; R2: (cluster / 128) low
                MOVE    R1, R3
                AND     0xFFFB, SR
                SHR     7, R3                   ; R3: (cluster / 128) high
                MOVE    HANDLE_DEV, R4
                ADD     FAT32$DEV_FAT_LO, R4
                MOVE    @R4++, R5               ; FAT start low
                MOVE    @R4, R6                 ; FAT start high
                ADD     R5, R2
                ADDC    R6, R3                  ; R2/R3: FAT sector (LBA)

                MOVE    HDD_FATS_OK, R4         ; already in the buffer?
                CMP     0, @R4
                RBRA    _HDDF_READ, Z
                MOVE    HDD_FATS_L, R4
                CMP     @R4, R2
                RBRA    _HDDF_READ, !Z
                MOVE    HDD_FATS_H, R4
                CMP     @R4, R3
                RBRA    _HDDF_HAVE, Z

_HDDF_READ      MOVE    HDD_FATS_OK, R4
                MOVE    0, @R4
                MOVE    R2, R8
                MOVE    R3, R9
                MOVE    FAT32$DEV_BLOCK_READ, R10
                MOVE    HANDLE_DEV, R11
                RSUB    FAT32$CALL_DEV, 1
                CMP     0, R8
                RBRA    _HDDF_RET, !Z           ; R8: error code
                MOVE    HDD_FATS_L, R4
                MOVE    R2, @R4
                MOVE    HDD_FATS_H, R4
                MOVE    R3, @R4
                MOVE    HDD_FATS_OK, R4
                MOVE    1, @R4

                ; byte offset in the sector = (cluster & 127) * 4
_HDDF_HAVE      MOVE    R0, R4
                AND     0x007F, R4
                AND     0xFFFD, SR
                SHL     2, R4
                MOVE    IO$SD_DATA_POS, R5
                MOVE    IO$SD_DATA, R6
                MOVE    R4, @R5                 ; byte 0
                MOVE    @R6, R9
                AND     0x00FF, R9
                ADD     1, R4                   ; byte 1
                MOVE    R4, @R5
                MOVE    @R6, R7
                AND     0x00FF, R7
                AND     0xFFFD, SR
                SHL     8, R7
                OR      R7, R9                  ; R9: next cluster low
                ADD     1, R4                   ; byte 2
                MOVE    R4, @R5
                MOVE    @R6, R10
                AND     0x00FF, R10
                ADD     1, R4                   ; byte 3
                MOVE    R4, @R5
                MOVE    @R6, R7
                AND     0x00FF, R7
                AND     0xFFFD, SR
                SHL     8, R7
                OR      R7, R10
                AND     0x0FFF, R10             ; R10: next cluster high
                XOR     R8, R8

_HDDF_RET       MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                SYSCALL(leave, 1)
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

; ----------------------------------------------------------------------------
; HDD_SDGRAB: take over the 512-byte SD controller buffer
;
; Writes back the FAT32 library sector if it is dirty and then marks the
; buffer as owned by nobody, so that the library re-reads it when needed.
; Output: R8: 0 = OK, otherwise error code of the write-back
; ----------------------------------------------------------------------------

HDD_SDGRAB      INCRB
                MOVE    R9, R1
                MOVE    HANDLE_DEV, R0
                ADD     FAT32$DEV_BUFFERED_FDH, R0
                MOVE    @R0, R8                 ; R8: owner (or 0)
                XOR     R9, R9
                RSUB    FAT32$FLUSH, 1          ; R9: 0 or error
                MOVE    R9, R8
                MOVE    0, @R0                  ; owned by nobody
                MOVE    CONFIG_DEVH, R0         ; the settings file has its
                ADD     FAT32$DEV_BUFFERED_FDH, R0 ; own device handle; it is
                MOVE    0, @R0                  ; never dirty (ROSM_SAVE
                MOVE    R1, R9                  ; flushes), so just forget it
                DECRB
                RET

; ----------------------------------------------------------------------------
; HDD_XLATE: image sector -> SD card block
;
; Input:  R8: hard disk number, R9/R10: sector (LBA) within the image
; Output: R8: 0 = OK, 1 = not possible; R9/R10: SD card block
; ----------------------------------------------------------------------------

HDD_XLATE       SYSCALL(enter, 1)
                MOVE    R8, R0                  ; R0: disk
                MOVE    R9, R1                  ; R1/R2: image sector
                MOVE    R10, R2
                MOVE    1, R8                   ; default: error

                MOVE    HDD_VALID, R3           ; image mounted?
                ADD     R0, R3
                CMP     0, @R3
                RBRA    _HDDX_RET, Z
                MOVE    M2M$CSR, R3             ; same SD card as at mount?
                MOVE    @R3, R3
                AND     M2M$CSR_SD_ACTIVE, R3
                MOVE    HDD_SDCARD, R4
                ADD     R0, R4
                CMP     @R4, R3
                RBRA    _HDDX_RET, !Z

                ; sector < size?
                MOVE    HDD_SIZE_H, R3
                ADD     R0, R3
                MOVE    @R3, R3
                CMP     R3, R2                  ; N: size high > sector high
                RBRA    _HDDX_OK, N
                RBRA    _HDDX_RET, !Z
                MOVE    HDD_SIZE_L, R3
                ADD     R0, R3
                MOVE    @R3, R3
                CMP     R3, R1                  ; N: size low > sector low
                RBRA    _HDDX_RET, !N

                ; cluster index and offset within the cluster
_HDDX_OK        MOVE    HANDLE_DEV, R3
                ADD     FAT32$DEV_SECT_PER_CLUS, R3
                MOVE    @R3, R3                 ; R3: sectors per cluster
                MOVE    R1, R8
                MOVE    R2, R9
                MOVE    R3, R10
                XOR     R11, R11
                SYSCALL(divu32, 1)
                MOVE    R10, R4                 ; R4: offset in the cluster
                MOVE    R8, R5                  ; R5/R6: file cluster index
                MOVE    R9, R6

                ; last extent whose first file cluster is <= the index
                MOVE    HDD_NEXT, R7
                ADD     R0, R7
                MOVE    @R7, R7
                SUB     1, R7
                MOVE    R7, R8
                AND     0xFFFD, SR
                SHL     2, R8
                ADD     HDD_EXTS, R8
                CMP     0, R0
                RBRA    _HDDX_SCAN, Z
                ADD     HDD_EXT_DRVSIZE, R8
_HDDX_SCAN      MOVE    R8, R9
                ADD     1, R9
                CMP     @R9, R6                 ; N: extent high > index high
                RBRA    _HDDX_PREV, N
                RBRA    _HDDX_FOUND, !Z         ; extent high < index high
                CMP     @R8, R5                 ; N: extent low > index low
                RBRA    _HDDX_FOUND, !N
_HDDX_PREV      SUB     4, R8                   ; extent 0 starts at 0, so
                RBRA    _HDDX_SCAN, 1           ; this always terminates

                ; SD cluster = extent cluster + (index - extent index) - 2
_HDDX_FOUND     SUB     @R8++, R5
                SUBC    @R8++, R6
                ADD     @R8++, R5
                ADDC    @R8, R6
                SUB     2, R5
                SUBC    0, R6

                ; block = cluster_begin_lba + cluster * spc + offset
                MOVE    R5, R8
                MOVE    R6, R9
                MOVE    R3, R10
                XOR     R11, R11
                SYSCALL(mulu32, 1)              ; R8/R9: low 32 bits
                MOVE    HANDLE_DEV, R3
                ADD     FAT32$DEV_CLUSTER_LO, R3
                MOVE    @R3++, R10
                MOVE    @R3, R11
                ADD     R4, R8
                ADDC    0, R9
                ADD     R10, R8
                ADDC    R11, R9
                MOVE    R8, R1
                MOVE    R9, R2
                XOR     R8, R8                  ; OK

_HDDX_RET       MOVE    R8, @--SP
                MOVE    R1, @--SP
                MOVE    R2, @--SP
                SYSCALL(leave, 1)
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RET

; ----------------------------------------------------------------------------
; HDD_HANDLE_IO: serve the sector requests of archie_hdd.v (CORE_HANDLE_IO,
; see cmos.asm)
;
; Called by the Shell HANDLE_IO (main loop, menu and file browser). Once a
; request has been served, we keep polling for a little while, because the
; next one of the same transfer follows within microseconds.
; ----------------------------------------------------------------------------

HDD_HANDLE_IO   SYSCALL(enter, 1)
                MOVE    HDD_DEVSAVE, R8
                RSUB    SAVE_DEVSEL, 1
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    HDD_DEV_ID, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0

                MOVE    HDD_BUDGET, R6          ; R6: sectors left this call
                MOVE    1, R7                   ; R7: polls left
_HDDIO_POLL     MOVE    HDD_REG_STATUS, R0
                MOVE    @R0, R0                 ; R0: status
                MOVE    R0, R1
                AND     1, R1
                RBRA    _HDDIO_REQ, !Z
                SUB     1, R7
                RBRA    _HDDIO_POLL, !Z
                RBRA    _HDDIO_RET, 1

_HDDIO_REQ      MOVE    R0, R1                  ; R1: write?
                AND     2, R1
                MOVE    R0, R8                  ; R8: disk
                AND     0xFFFB, SR
                SHR     2, R8
                AND     1, R8
                MOVE    HDD_REG_LBA_LO, R9
                MOVE    @R9, R9
                MOVE    HDD_REG_LBA_HI, R10
                MOVE    @R10, R10
                RSUB    HDD_XLATE, 1            ; R9/R10: SD card block
                CMP     0, R8
                RBRA    _HDDIO_FAIL, !Z
                RSUB    HDD_SDGRAB, 1
                CMP     0, R8
                RBRA    _HDDIO_FAIL, !Z
                MOVE    R9, R2                  ; R2/R3: SD card block
                MOVE    R10, R3
                MOVE    IO$SD_DATA_POS, R4
                MOVE    IO$SD_DATA, R5
                CMP     0, R1
                RBRA    _HDDIO_WRITE, !Z

                ; read: SD card -> sector port
                MOVE    R2, R8
                MOVE    R3, R9
                MOVE    FAT32$DEV_BLOCK_READ, R10
                MOVE    HANDLE_DEV, R11
                RSUB    FAT32$CALL_DEV, 1
                CMP     0, R8
                RBRA    _HDDIO_FAIL, !Z
                XOR     R8, R8                  ; R8: byte index
                MOVE    M2M$RAMROM_DATA, R9     ; R9: sector port
_HDDIO_RDLP     MOVE    R8, @R4
                MOVE    @R5, @R9++
                ADD     1, R8
                CMP     512, R8
                RBRA    _HDDIO_RDLP, !Z
                RBRA    _HDDIO_OK, 1

                ; write: sector port -> SD card
_HDDIO_WRITE    XOR     R8, R8
                MOVE    M2M$RAMROM_DATA, R9
_HDDIO_WRLP     MOVE    R8, @R4
                MOVE    @R9++, @R5
                ADD     1, R8
                CMP     512, R8
                RBRA    _HDDIO_WRLP, !Z
                MOVE    R2, R8
                MOVE    R3, R9
                MOVE    FAT32$DEV_BLOCK_WRITE, R10
                MOVE    HANDLE_DEV, R11
                RSUB    FAT32$CALL_DEV, 1
                CMP     0, R8
                RBRA    _HDDIO_FAIL, !Z

_HDDIO_OK       MOVE    HDD_REG_DONE, R8
                MOVE    1, @R8
                RBRA    _HDDIO_NEXT, 1
_HDDIO_FAIL     MOVE    HDD_REG_DONE, R8
                MOVE    3, @R8

_HDDIO_NEXT     SUB     1, R6
                RBRA    _HDDIO_RET, Z
                MOVE    HDD_POLL, R7
                RBRA    _HDDIO_POLL, 1

_HDDIO_RET      MOVE    HDD_DEVSAVE, R8
                RSUB    RESTORE_DEVSEL, 1
                SYSCALL(leave, 1)
                RET
