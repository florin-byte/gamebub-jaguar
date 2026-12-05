#!/usr/bin/env bash
# GB-297: request spacing in the real Tom memory FSM (no game or forced state).
set -euo pipefail
cd "$(dirname "$0")/../.."
obj=$(mktemp -d /tmp/gb297-tom-gap.XXXXXX)
verilator --binary --timing -j 4 -Wno-fatal -Wno-BLKANDNBLK \
    +define+FAST_CLOCK +incdir+rtl/upstream --top-module tb_tom_gap \
    --Mdir "$obj" -o sim -f xilinx/files.f netsim/gb297/tb_tom_gap.sv \
    >"$obj/build.txt" 2>&1
for mode in 0 1 2; do
    "$obj/sim" +stall="$mode" | grep -a TOM_GAP
done
