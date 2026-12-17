#!/usr/bin/env python3
# Check the output of cmostest.asm. Usage: check.py <log> <image> <kind> <file_lba>
import re, sys
log = open(sys.argv[1], errors='replace').read()
img = open(sys.argv[2], 'rb').read()
kind, flba = sys.argv[3], int(sys.argv[4])
orig = open(sys.argv[2] + '.cmos', 'rb').read()
errors = []
def need(c, m):
    if not c: errors.append(m)
def csum(b): return (1 + sum(b[0x40:0x100]) + sum(b[0x10:0x3F])) & 0xFF
pre = bytearray((i * 5 + 1) & 0xFF for i in range(256)); pre[0x3F] = csum(pre)

m = re.search(r'MOUNT (\w{4})', log); need(m and m.group(1) == '0000', 'mount')
m = re.search(r'CMOSOK (\w{4})', log); need(m and m.group(1) == '0001', 'CMOS_OK %s' % (m and m.group(1)))
m = re.search(r'MEM (\w{1024})', log)
mem = bytes(int(m.group(1)[i*4:i*4+4], 16) & 0xFF for i in range(256)) if m else b''
loaded = orig if kind == 'good' else bytes(pre)
need(mem == loaded, 'CMOS after load (%s)' % kind)
exp = bytearray(loaded)
exp[0x40] = (exp[0x40] + 1) & 0xFF; exp[0x3F] = (exp[0x3F] + 1) & 0xFF
need(csum(exp) == exp[0x3F], 'test setup')
onfile = img[flba*512:flba*512+256]
need(onfile == bytes(exp), 'file after saves (%s): %s' % (kind, onfile[:8].hex()))
need(img[flba*512+256:flba*512+512] == bytes(256), 'rest of the sector')
for k, v in (('CLR1', '0001'), ('CLR2', '0001'), ('CLR3', '0000')):
    m = re.search(k + r' (\w{4})', log); need(m and m.group(1) == v, '%s %s' % (k, m and m.group(1)))
need('DONE' in log, 'program finished')
print('PASS (%s)' % kind if not errors else '\n'.join('FAIL: ' + e for e in errors))
sys.exit(1 if errors else 0)
