#!/usr/bin/env python3
# ARM test program for tb_archie_disks.v: does what ADFS and IDEFS do at the
# register level and leaves the results in RAM (0x02000000 = lowram[0]).
# Writes prog.mem (one byte per line, hex) for the testbench ROM loader.
import keystone, sys
SRC = r'''
    mov  r0, #0x3800000            @ leave the reset ROM overlay: run from 0x3800000
    add  pc, r0, #0xC
    mov  r0, r0
    mov  r10, #0x2000000          @ results
    mov  r11, #0x2000000
    add  r11, r11, #0x3F00         @ r11: phase marker at lowram[0xFC0]
    mov  r0, #1
    str  r0, [r11]

    @ ---------------- IDE (podule 0, slow speed, registers at +0x2800)
    mov  r9, #0x3200000
    orr  r9, r9, #0x40000
    orr  r9, r9, #0x2800
    mov  r8, #0
w0: ldrb r0, [r9, #0x1c]
    add  r8, r8, #1
    tst  r0, #0x80
    bne  w0
    str  r0, [r10, #0x00]          @ status after reset (expect 50)
    str  r8, [r10, #0x04]
    mov  r0, #0xA0
    strb r0, [r9, #0x18]
    ldrb r0, [r9, #0x18]
    str  r0, [r10, #0x08]          @ drive/head readback (expect A0)
    mov  r0, #2
    str  r0, [r11]
    mov  r0, #0xEC                 @ IDENTIFY
    strb r0, [r9, #0x1c]
w1: ldrb r0, [r9, #0x1c]
    tst  r0, #0x80
    bne  w1
    str  r0, [r10, #0x0C]          @ expect 58
    ldr  r1, [r9]
    str  r1, [r10, #0x10]          @ word 0 (0040)
    ldr  r1, [r9]
    str  r1, [r10, #0x14]          @ word 1: cylinders
    mov  r5, #2
w2: ldrb r0, [r9, #0x1c]
    tst  r0, #8
    beq  w2e
    ldr  r1, [r9]
    add  r5, r5, #1
    b    w2
w2e:str  r0, [r10, #0x18]          @ status after the data (expect 50)
    str  r5, [r10, #0x1C]          @ words read (expect 256)
    mov  r0, #3
    str  r0, [r11]
    mov  r0, #1                    @ READ: CHS 0/0/1, 1 sector
    strb r0, [r9, #0x08]
    strb r0, [r9, #0x0C]
    mov  r0, #0
    strb r0, [r9, #0x10]
    strb r0, [r9, #0x14]
    mov  r0, #0xA0
    strb r0, [r9, #0x18]
    mov  r0, #0x20
    strb r0, [r9, #0x1c]
w3: ldrb r0, [r9, #0x1c]
    tst  r0, #0x80
    bne  w3
    str  r0, [r10, #0x20]          @ expect 58
    add  r3, r10, #0x100           @ sector data at lowram[0x40..0x13F]
    mov  r4, #256
w4: ldr  r1, [r9]
    str  r1, [r3], #4
    subs r4, r4, #1
    bne  w4
    ldrb r0, [r9, #0x1c]
    str  r0, [r10, #0x24]          @ expect 50

    @ ---------------- floppy: latch A (drive 0, motor on), FDC 1772
    mov  r0, #4
    str  r0, [r11]
    mov  r9, #0x3300000
    orr  r9, r9, #0x50000
    orr  r9, r9, #0x40
    mov  r0, #0x5E
    strb r0, [r9]
    mov  r0, #0xF7                 @ latch B (0x3350018): pulse the FDC reset (bit 3, active low)
    strb r0, [r9, #-0x28]
    mov  r0, #0xFF
    strb r0, [r9, #-0x28]
    mov  r9, #0x3200000
    orr  r9, r9, #0x10000          @ FDC: bank 1 (status/cmd, track, sector, data)
    mov  r0, #0
    strb r0, [r9, #0x04]
    mov  r0, #1                    @ sector 1 of track 0
    strb r0, [r9, #0x08]
    mov  r0, #0x80                 @ READ SECTOR
    strb r0, [r9]
    add  r3, r10, #0x800           @ data at lowram[0x200..]
    mov  r5, #0
    mov  r6, #0
f1: ldrb r0, [r9]
    add  r6, r6, #1
    tst  r0, #2
    beq  f2
    ldrb r1, [r9, #0x0C]
    strb r1, [r3], #1
    add  r5, r5, #1
f2: str  r5, [r10, #0x30]          @ bytes so far
    str  r0, [r10, #0x34]          @ last status
    str  r6, [r10, #0x38]
    tst  r0, #1
    bne  f1
    cmp  r6, #8                    @ BUSY may not be set yet on the very first reads
    blo  f1
    mov  r0, #5
    str  r0, [r11]
done: b done
'''
ks = keystone.Ks(keystone.KS_ARCH_ARM, keystone.KS_MODE_ARM)
code, _ = ks.asm(SRC, 0)
open(sys.argv[1], 'w').write(''.join('%02x\n' % b for b in code))
print(len(code), 'bytes')
