#!/usr/bin/env python3
# Build a small MBR + FAT32 SD card image for the hdd.asm firmware test.
#
# TEST.HDF (1 MB, 2048 sectors) is deliberately fragmented. Every sector starts
# with its own sector number (32 bit little-endian) followed by a pattern, so
# the test can check that each image sector maps to the right SD card block.
# OTHER.TXT is a small text file that the test reads byte by byte through the
# FAT32 library before and after raw block accesses (buffer sharing check).
#
# Writes the image and layout.json (what the checker needs).

import json, struct, sys

SPC        = 4                      # sectors per cluster
PART_START = 2048
RESERVED   = 32
CLUSTERS   = 20480
FAT_SECT   = ((CLUSTERS + 2) * 4 + 511) // 512
FAT_LBA    = PART_START + RESERVED
DATA_LBA   = FAT_LBA + 2 * FAT_SECT          # cluster 2
PART_SECT  = RESERVED + 2 * FAT_SECT + CLUSTERS * SPC
TOTAL      = PART_START + PART_SECT

img = bytearray(TOTAL * 512)
fat = [0] * (CLUSTERS + 2)
fat[0] = 0x0FFFFFF8
fat[1] = 0x0FFFFFFF

def clus_lba(c):
    return DATA_LBA + (c - 2) * SPC

def chain(clusters):
    for a, b in zip(clusters, clusters[1:]):
        fat[a] = b
    fat[clusters[-1]] = 0x0FFFFFFF

# root directory: cluster 2
chain([2])

# TEST.HDF: 2048 sectors = 512 clusters in fragments (incl. single clusters and
# fragments placed "backwards")
pieces = [(100, 50), (300, 100), (150, 11), (5000, 1), (5002, 250), (1000, 60),
          (90, 10), (18000, 30)]
hdf_clusters = []
for start, n in pieces:
    hdf_clusters += list(range(start, start + n))
assert len(hdf_clusters) == 512, len(hdf_clusters)
assert len(set(hdf_clusters)) == 512
chain(hdf_clusters)
HDF_SECTORS = 2048
for s in range(HDF_SECTORS):
    c = hdf_clusters[s // SPC]
    lba = clus_lba(c) + s % SPC
    data = bytearray(512)
    struct.pack_into('<I', data, 0, s)
    for i in range(4, 512):
        data[i] = (s * 3 + i) & 0xFF
    img[lba * 512:(lba + 1) * 512] = data

# OTHER.TXT: 5000 bytes in clusters 4000.. (contiguous)
other = bytes((ord('A') + (i % 26)) for i in range(5000))
oth_clusters = list(range(4000, 4000 + (len(other) + SPC * 512 - 1) // (SPC * 512)))
chain(oth_clusters)
for k, c in enumerate(oth_clusters):
    chunk = other[k * SPC * 512:(k + 1) * SPC * 512]
    img[clus_lba(c) * 512:clus_lba(c) * 512 + len(chunk)] = chunk

def dirent(name, attr, clus, size):
    e = bytearray(32)
    e[0:11] = name.encode()
    e[11] = attr
    struct.pack_into('<H', e, 0x14, clus >> 16)
    struct.pack_into('<H', e, 0x1A, clus & 0xFFFF)
    struct.pack_into('<I', e, 0x1C, size)
    return e

root = clus_lba(2) * 512
img[root:root + 32]      = dirent('SDCARD     ', 0x08, 0, 0)
img[root + 32:root + 64] = dirent('TEST    HDF', 0x20, hdf_clusters[0], HDF_SECTORS * 512)
img[root + 64:root + 96] = dirent('OTHER   TXT', 0x20, oth_clusters[0], len(other))

# FATs
fatb = bytearray(FAT_SECT * 512)
for i, v in enumerate(fat):
    struct.pack_into('<I', fatb, i * 4, v)
for f in range(2):
    off = (FAT_LBA + f * FAT_SECT) * 512
    img[off:off + len(fatb)] = fatb

# boot sector (volume id)
bs = bytearray(512)
bs[0:3] = b'\xEB\x58\x90'
bs[3:11] = b'MSWIN4.1'
struct.pack_into('<H', bs, 0x0B, 512)
bs[0x0D] = SPC
struct.pack_into('<H', bs, 0x0E, RESERVED)
bs[0x10] = 2
struct.pack_into('<H', bs, 0x11, 0)
struct.pack_into('<H', bs, 0x13, 0)
bs[0x15] = 0xF8
struct.pack_into('<H', bs, 0x16, 0)
struct.pack_into('<I', bs, 0x1C, PART_START)
struct.pack_into('<I', bs, 0x20, PART_SECT)
struct.pack_into('<I', bs, 0x24, FAT_SECT)
struct.pack_into('<I', bs, 0x2C, 2)
struct.pack_into('<H', bs, 0x30, 1)
struct.pack_into('<H', bs, 0x32, 6)
bs[0x42] = 0x29
bs[0x47:0x52] = b'SDCARD     '
bs[0x52:0x5A] = b'FAT32   '
bs[510:512] = b'\x55\xAA'
img[PART_START * 512:(PART_START + 1) * 512] = bs

# MBR
mbr = bytearray(512)
pe = bytearray(16)
pe[4] = 0x0C
struct.pack_into('<I', pe, 8, PART_START)
struct.pack_into('<I', pe, 12, PART_SECT)
mbr[0x1BE:0x1CE] = pe
mbr[510:512] = b'\x55\xAA'
img[0:512] = mbr

open(sys.argv[1], 'wb').write(img)
json.dump({'spc': SPC, 'data_lba': DATA_LBA, 'hdf_clusters': hdf_clusters,
           'hdf_sectors': HDF_SECTORS, 'other': other.decode(),
           'extents': len(pieces)},
          open(sys.argv[2], 'w'))
print('image: %d sectors, data at %d, %d extents' % (TOTAL, DATA_LBA, len(pieces)))
