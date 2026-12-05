#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
obj=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-rtl.XXXXXX")
verilator --binary --timing -j 4 -Wno-fatal -Wno-BLKANDNBLK --error-limit 30000 \
    ${MONITORS:+ +define+MONITORS +incdir+netsim/vidmon} +define+NO_JAGUAR_CD+POCKET_JERRY_WDATA_V3+POCKET_DRAMINIT+FAST_CLOCK+GAMEBUB_BLIT_STROBE_P2+GAMEBUB_BLIT_WD_REG+GAMEBUB_CACHE_SLOTS=4 -O3 --x-assign fast --x-initial fast -CFLAGS "-O3 -march=native" \
    +incdir+rtl/upstream --top-module tb_net --Mdir "$obj" -o sim_rtl \
    -f xilinx/files.f netsim/probe_top_rtl.sv netsim/tb_net.sv netsim/sdram_model_v5032.sv \
    netsim/models/prims.sv \
    >"$obj/build.txt" 2>&1 || { echo "Build failed: $obj/build.txt" >&2; exit 1; }
/usr/bin/time -f 'rtl elapsed_seconds=%e' "$obj/sim_rtl" "$@"
