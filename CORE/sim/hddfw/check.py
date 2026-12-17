#!/usr/bin/env python3
# Check the output of hddtest.asm (emulator log) against the image layout.
import json, re, struct, sys

lay = json.load(open(sys.argv[2]))
log = open(sys.argv[1], errors='replace').read()
img = open(sys.argv[3], 'rb').read()
spc, data_lba, clus = lay['spc'], lay['data_lba'], lay['hdf_clusters']
other = lay['other']
errors = []

def expect_block(s):
    return data_lba + (clus[s // spc] - 2) * spc + s % spc

def need(cond, msg):
    if not cond:
        errors.append(msg)

m = re.search(r'MOUNT (\w{4})', log);  need(m and m.group(1) == '0000', 'mount')
m = re.search(r'OPEN1 (\w{4})', log);  need(m and m.group(1) == '0000', 'open hdf')
m = re.search(r'OPEN2 (\w{4})', log);  need(m and m.group(1) == '0000', 'open txt')
m = re.search(r'PREP (\w{4}) N (\w{4}) S (\w{8}) A (\w{8}) R (\w{4})', log)
need(m is not None, 'prep line')
if m:
    need(m.group(1) == '0000', 'prep status ' + m.group(1))
    need(int(m.group(2), 16) == lay['extents'], 'extents %s' % m.group(2))
    need(int(m.group(3), 16) == lay['hdf_sectors'], 'size %s' % m.group(3))
    need(int(m.group(4), 16) == lay['hdf_sectors'] * 512, 'access %s' % m.group(4))
    need(m.group(5) != '0000', 'read after prep should be EOF, got %s' % m.group(5))

fbytes = []
n = 0
for line in log.splitlines():
    m = re.match(r'LBA (\w{8}) X (\w{4})(?: B (\w{8}) E (\w{4}) D (\w{4})(\w{4})(\w{4})(\w{4}))? F (\w{4})', line)
    if not m:
        continue
    n += 1
    s = int(m.group(1), 16)
    st = m.group(2)
    fbytes.append(int(m.group(9), 16))
    if s >= lay['hdf_sectors']:
        need(st == '0001', 'sector %d beyond end should fail' % s)
        continue
    need(st == '0000', 'sector %d status %s' % (s, st))
    blk = int(m.group(3), 16)
    need(blk == expect_block(s), 'sector %d -> block %d, expected %d' % (s, blk, expect_block(s)))
    need(m.group(4) == '0000', 'sector %d read error' % s)
    val = int(m.group(5)[2:] + m.group(6)[2:] + m.group(7)[2:] + m.group(8)[2:], 16)
    need(val == s, 'sector %d: data says %d' % (s, val))
need(n == 25, 'saw %d LBA lines' % n)

# interleaved library reads continue OTHER.TXT from byte 508
need(''.join(map(chr, fbytes)) == other[508:508 + len(fbytes)],
     'OTHER.TXT bytes %r' % ''.join(map(chr, fbytes)))

m = re.search(r'WRITEPOS (\w{4})', log)
pos = int(m.group(1), 16) if m else -1
need(pos == 508 + 25, 'write position %d' % pos)
m = re.search(r'HDDWRITE (\w{4})', log); need(m and m.group(1) == '0000', 'hdd write status')
after = [int(x, 16) for x in re.findall(r'^ F (\w{4})', log, re.M)]
need(''.join(map(chr, after)) == other[pos + 3:pos + 7], 'reads after write: %r' % after)

# on the card: "xyz" in OTHER.TXT, the pattern in image sector 777
oth_lba = data_lba + (4000 - 2) * spc
txt = img[oth_lba * 512:oth_lba * 512 + 5000]
need(txt[pos:pos + 3] == b'xyz', 'OTHER.TXT on card: %r' % txt[pos - 2:pos + 5])
need(txt[:pos] == other[:pos].encode() and txt[pos + 3:] == other[pos + 3:].encode(), 'OTHER.TXT rest')
b = expect_block(777)
need(img[b * 512:(b + 1) * 512] == bytes((i ^ 0xA5) & 0xFF for i in range(512)), 'sector 777 on card')
b2 = expect_block(776)
need(struct.unpack_from('<I', img, b2 * 512)[0] == 776, 'sector 776 untouched')
b3 = expect_block(778)
need(struct.unpack_from('<I', img, b3 * 512)[0] == 778, 'sector 778 untouched')
m = re.search(r'HANDLEIO (\w{4}) D (\w{16})', log)
need(m and m.group(1) == '0001' and m.group(2) == '0000000000020058', 'CORE_HANDLE_IO read')
m = re.search(r'HANDLEIOW (\w{4})', log); need(m and m.group(1) == '0001', 'CORE_HANDLE_IO write status')
b4 = expect_block(1000)
need(img[b4 * 512:(b4 + 1) * 512] == bytes((i ^ 0x5A) & 0xFF for i in range(512)), 'CORE_HANDLE_IO write on card')
need(struct.unpack_from('<I', img, expect_block(999) * 512)[0] == 999, 'sector 999 untouched')
need('DONE' in log, 'program finished')

for e in errors:
    print('FAIL:', e)
print('PASS' if not errors else 'FAILED (%d)' % len(errors))
