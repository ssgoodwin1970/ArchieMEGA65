#!/usr/bin/env python3
# Small FAT32 SD card image for the cmos.asm firmware test:
#   /ARCHIE/archiecmos (long file name), 256 bytes.
# Usage: mkimg.py <image> good|bad|empty
# good: valid RISC OS checksum, bad: checksum off by one, empty: all 0xFF.
import struct, sys

SPC, PART_START, RESERVED, CLUSTERS = 1, 2048, 32, 70000
FAT_SECT = ((CLUSTERS + 2) * 4 + 511) // 512
FAT_LBA = PART_START + RESERVED
DATA_LBA = FAT_LBA + 2 * FAT_SECT
PART_SECT = RESERVED + 2 * FAT_SECT + CLUSTERS * SPC
img = bytearray((PART_START + PART_SECT) * 512)
fat = [0x0FFFFFF8, 0x0FFFFFFF] + [0] * CLUSTERS
def lba(c): return DATA_LBA + (c - 2) * SPC
for c in (2, 3, 4):
    fat[c] = 0x0FFFFFFF        # root, /ARCHIE, the file

def cmos(kind):
    if kind == 'empty':
        return bytes([0xFF] * 256)
    b = bytearray((i * 7 + 3) & 0xFF for i in range(256))
    b[0] = 0x00
    b[0x40] = 0x20
    b[0x3F] = (1 + sum(b[0x40:0x100]) + sum(b[0x10:0x3F])) & 0xFF
    if kind == 'bad':
        b[0x3F] = (b[0x3F] + 1) & 0xFF
    return bytes(b)

def dirent(name, attr, clus, size):
    e = bytearray(32); e[0:11] = name.encode(); e[11] = attr
    struct.pack_into('<H', e, 0x14, clus >> 16); struct.pack_into('<H', e, 0x1A, clus & 0xFFFF)
    struct.pack_into('<I', e, 0x1C, size); return e

def lfn(long, short):
    s = 0
    for ch in short.encode():
        s = (((s & 1) << 7) + (s >> 1) + ch) & 0xFF
    chars = [ord(c) for c in long] + [0]
    chars += [0xFFFF] * (13 - len(chars))
    e = bytearray(32); e[0] = 0x41; e[11] = 0x0F; e[13] = s
    for i, off in enumerate([1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30]):
        struct.pack_into('<H', e, off, chars[i])
    return e

root = lba(2) * 512
img[root:root + 32] = dirent('SDCARD     ', 0x08, 0, 0)
img[root + 32:root + 64] = dirent('ARCHIE     ', 0x10, 3, 0)
d = lba(3) * 512
img[d:d + 32] = dirent('.          ', 0x10, 3, 0)
img[d + 32:d + 64] = dirent('..         ', 0x10, 0, 0)
img[d + 64:d + 96] = lfn('archiecmos', 'ARCHIE~1   ')
img[d + 96:d + 128] = dirent('ARCHIE~1   ', 0x20, 4, 256)
img[lba(4) * 512:lba(4) * 512 + 256] = cmos(sys.argv[2])

fatb = bytearray(FAT_SECT * 512)
for i, v in enumerate(fat): struct.pack_into('<I', fatb, i * 4, v)
for f in range(2):
    o = (FAT_LBA + f * FAT_SECT) * 512; img[o:o + len(fatb)] = fatb
bs = bytearray(512); bs[0:3] = b'\xEB\x58\x90'; bs[3:11] = b'MSWIN4.1'
struct.pack_into('<H', bs, 0x0B, 512); bs[0x0D] = SPC
struct.pack_into('<H', bs, 0x0E, RESERVED); bs[0x10] = 2; bs[0x15] = 0xF8
struct.pack_into('<I', bs, 0x1C, PART_START); struct.pack_into('<I', bs, 0x20, PART_SECT)
struct.pack_into('<I', bs, 0x24, FAT_SECT); struct.pack_into('<I', bs, 0x2C, 2)
struct.pack_into('<H', bs, 0x30, 1); struct.pack_into('<H', bs, 0x32, 6)
bs[0x42] = 0x29; bs[0x47:0x52] = b'SDCARD     '; bs[0x52:0x5A] = b'FAT32   '
bs[510:512] = b'\x55\xAA'
img[PART_START * 512:(PART_START + 1) * 512] = bs
mbr = bytearray(512); pe = bytearray(16); pe[4] = 0x0C
struct.pack_into('<I', pe, 8, PART_START); struct.pack_into('<I', pe, 12, PART_SECT)
mbr[0x1BE:0x1CE] = pe; mbr[510:512] = b'\x55\xAA'; img[0:512] = mbr
open(sys.argv[1], 'wb').write(img)
open(sys.argv[1] + '.cmos', 'wb').write(cmos(sys.argv[2]))
print('FILE_LBA', lba(4))
