#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
obj=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-net.XXXXXX")
extra=()
if [[ ${MONITORS:-0} == 1 ]]; then extra+=(+define+MONITORS +incdir+netsim); fi
verilator --binary --timing -j 4 -Wno-fatal --error-limit 30 -O3 --x-assign fast --x-initial fast -CFLAGS "-O3 -march=native" ${VTHREADS:+--threads $VTHREADS} \
    --top-module tb_net --Mdir "$obj" -o sim_net \
    "${extra[@]}" netsim/tb_net.sv netsim/sdram_model_v5032.sv \
    netsim/probe_top_funcsim.v netsim/models/prims.sv \
    >"$obj/build.txt" 2>&1 || { echo "Build failed: $obj/build.txt" >&2; exit 1; }
/usr/bin/time -f 'net elapsed_seconds=%e' "$obj/sim_net" "$@"
