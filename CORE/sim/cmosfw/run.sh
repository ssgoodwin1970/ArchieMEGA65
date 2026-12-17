#!/bin/bash
# Firmware test for cmos.asm in the QNICE emulator (see ../hddfw/run.sh for building it).
# Usage: ./run.sh <path-to-qnice-emulator>
set -e
cd "$(dirname "$0")"
EMU=${1:-qnice}
T=$(mktemp -d)
python3 -c "
b=[(i*5+1)&255 for i in range(256)]; b[0x3F]=(1+sum(b[0x40:])+sum(b[0x10:0x3F]))&255
print('PREFILL')
for i in range(0,256,8): print('                .DW ' + ', '.join('0x%04X' % x for x in b[i:i+8]))" > prefill.asm
../../../M2M/QNICE/assembler/asm cmostest.asm > /dev/null
RC=0
for K in good bad empty; do
  L=$(python3 mkimg.py $T/sd.img $K | awk '{print $2}')
  $EMU -a $T/sd.img cmostest.out < /dev/null > $T/log.txt 2>&1 || true
  tr -d '\r' < $T/log.txt > $T/log2.txt
  python3 check.py $T/log2.txt $T/sd.img $K $L || RC=1
done
rm -rf $T cmostest.out cmostest.rom cmostest.def cmostest.lis prefill.asm
exit $RC
