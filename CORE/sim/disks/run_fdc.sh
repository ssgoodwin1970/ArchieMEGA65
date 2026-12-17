#!/bin/bash
# Fast floppy data-path test: fdc1772 + archie_sd_bridge + vdrives model (no CPU).
# Usage: ./run_fdc.sh   (needs iverilog; takes a few minutes)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
CORE=$(cd "$HERE/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
R=$CORE/Archie_MiSTer/rtl/fdc
# FPGA registers start at 0; plain simulation regs start at X
python3 "$HERE/zinit.py" "$R/fdc1772.sv" > "$W/fdc1772.sv"
python3 "$HERE/zinit.py" "$R/floppy.v"   > "$W/floppy.v"
iverilog -g2012 -s tb -o "$W/tb.vvp" "$HERE/tb_fdc.v" "$W/floppy.v" "$W/fdc1772.sv" "$CORE/rtl/archie_sd_bridge.v"
cd "$W" && vvp -n tb.vvp | grep -v " RATE \| poll "
