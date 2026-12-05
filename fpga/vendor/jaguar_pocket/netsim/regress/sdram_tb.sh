#!/usr/bin/env bash
# SDRAM controller benches against the Vivado copy of the controller (xilinx/upstream/mem/sdram_dual.sv):
#   tb_sdram_ch1  sustained command spacing (sim/tb_sdram_ch1.sv, the table in docs/04-memory.md)
#   tb_sdram_lat  read latency from the request: idle, after ch1_act, after ch2 (netsim/regress/tb_sdram_lat.sv)
# Extra arguments are plusargs for tb_sdram_lat, e.g. +exp_idle=8 +exp_act=10.
# Warnings are not fatal (as in run.sh): tb_sdram_ch1 leaves three Pocket-port outputs unconnected.
set -euo pipefail
cd "$(dirname "$0")/../.."
obj=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-sdram-tb.XXXXXX")
start=$SECONDS
build() {  # <top> <bench source>
    if ! verilator --binary --timing -j 4 -Wno-fatal +define+POCKET_DRAMINIT \
        --top-module "$1" --Mdir "$obj/$1" -o "$1" \
        xilinx/upstream/mem/sdram_dual.sv sim/stubs.sv netsim/sdram_model_v5032.sv "$2" \
        >"$obj/$1.build.txt" 2>&1; then
        awk '/^%Error/ {if (++n <= 20) print}' "$obj/$1.build.txt" >&2
        echo "Build failed: $obj/$1.build.txt" >&2
        exit 1
    fi
}
build tb_sdram_ch1 sim/tb_sdram_ch1.sv
build tb_sdram_lat netsim/regress/tb_sdram_lat.sv
"$obj/tb_sdram_ch1/tb_sdram_ch1" >"$obj/ch1.txt" 2>&1 || { tail -20 "$obj/ch1.txt" >&2; exit 1; }
grep -E "predicted|measured|RESULT" "$obj/ch1.txt"
grep -q "RESULT: table CONFIRMED" "$obj/ch1.txt" || { echo "tb_sdram_ch1: table not confirmed; $obj/ch1.txt" >&2; exit 1; }
"$obj/tb_sdram_lat/tb_sdram_lat" "$@" >"$obj/lat.txt" 2>&1 || { grep -E "ERROR|RESULT|visible" "$obj/lat.txt" >&2; exit 1; }
grep -E "latency|visible|LATENCY|ERROR|RESULT" "$obj/lat.txt"
grep -q "RESULT: PASS" "$obj/lat.txt" || { echo "tb_sdram_lat: no PASS; $obj/lat.txt" >&2; exit 1; }
echo "sdram_tb: $((SECONDS-start)) seconds; output: $obj"
