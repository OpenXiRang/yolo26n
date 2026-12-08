#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
O=$(realpath -m "${1:-build/verify}")
rm -rf "$O"
mkdir -p "$O"

bits="${2:-8}"
port="${3:-2}"
wmode_str="${4:-sram}"
wmode=1
[ "$wmode_str" = "rom" ] && wmode=0

python3 sw/quantize.py --out "$O" --bits "$bits"
verilator --binary --assert -Wall -Wno-DECLFILENAME   -GQUANT_BITS=$bits -GPORT_MODE=$port -GWEIGHT_MODE=$wmode   -Mdir "$O/obj" --top-module yolo_tb   rtl/yolo26n_core.sv htest/yolo_tb.sv
(cd "$O" && ./obj/Vyolo_tb) | tee "$O/verify.log"
grep -q '^PASS yolo26n:' "$O/verify.log"
