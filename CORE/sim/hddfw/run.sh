#!/bin/bash
# Firmware test for hdd.asm in the QNICE emulator. Needs the emulator built with
# SD card support, e.g. in M2M/QNICE/emulator:
#   gcc -fcommon qnice.c uart.c sd.c timer.c -O2 -DUSE_SD -DUSE_UART -DUSE_TIMER -lpthread -lm -o qnice
# Usage: ./run.sh <path-to-qnice-emulator>
set -e
cd "$(dirname "$0")"
EMU=${1:-qnice}
T=$(mktemp -d)
python3 mkimg.py $T/sd.img $T/layout.json
../../../M2M/QNICE/assembler/asm hddtest.asm > /dev/null
$EMU -a $T/sd.img hddtest.out < /dev/null > $T/log.txt 2>&1 || true
tr -d '\r' < $T/log.txt > $T/log2.txt
python3 check.py $T/log2.txt $T/layout.json $T/sd.img
rm -rf $T hddtest.out hddtest.rom hddtest.def hddtest.lis
