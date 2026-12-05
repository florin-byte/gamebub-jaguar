#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

command -v verilator >/dev/null || { echo "error: verilator not installed" >&2; exit 1; }
obj="$(mktemp -d "${SCRATCH:-/tmp}/jag-blkcache-scan.XXXXXX")"
sed 's/^module blkcache (/module blkcache_ref (/' rtl/blkcache.sv > "$obj/blkcache_ref.sv"

verilator --binary --timing -j 4 -Wno-fatal \
  -Wno-TIMESCALEMOD -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL \
  -Wno-PINCONNECTEMPTY -Wno-PINMISSING -Wno-UNDRIVEN -Wno-MULTIDRIVEN -Wno-BLKANDNBLK \
  --top-module tb_blkcache_scan --Mdir "$obj" -o tb_blkcache_scan \
  "$obj/blkcache_ref.sv" xilinx/blkcache.sv sim/tb_blkcache_scan.sv

"$obj/tb_blkcache_scan"
