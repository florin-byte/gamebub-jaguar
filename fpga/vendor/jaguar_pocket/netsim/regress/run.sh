#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -ge 2 && ( $1 == bios || $1 == game ) ]] || { echo "Usage: $0 <bios|game> <output> [plusargs]" >&2; exit 2; }
scenario=$1
output=$2
shift 2
obj=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-regress.XXXXXX")
# EXTRA_VFLAGS is a whitespace-separated list of Verilator arguments, not shell code.
read -r -a extra <<< "${EXTRA_VFLAGS:-}"
start=$SECONDS
if ! verilator --binary --timing -j 4 -Wno-fatal -Wno-BLKANDNBLK --error-limit 30000 \
    +define+REGRESS +incdir+netsim/regress "${extra[@]}" \
    +define+NO_JAGUAR_CD+POCKET_JERRY_WDATA_V3+POCKET_DRAMINIT+FAST_CLOCK+GAMEBUB_BLIT_STROBE_P2+GAMEBUB_BLIT_WD_REG+GAMEBUB_CACHE_SLOTS=4 \
    -O3 --x-assign fast --x-initial fast -CFLAGS '-O3 -march=native' \
    +incdir+rtl/upstream --top-module tb_net --Mdir "$obj" -o sim_rtl \
    -f xilinx/files.f netsim/probe_top_rtl.sv netsim/tb_net.sv \
    netsim/sdram_model_v5032.sv netsim/models/prims.sv >"$obj/build.txt" 2>&1; then
    awk '/^%Error/ {if (++n <= 20) print}' "$obj/build.txt" >&2
    echo "Build failed: $obj/build.txt" >&2
    exit 1
fi
args=(+bios=netsim/local/jagboot.rom +cycles=150000000)
if [[ $scenario == game ]]; then args+=(+cart=netsim/local/tempest2000.j64); fi
if ! "$obj/sim_rtl" "${args[@]}" "$@" "+fp=$output" "+trace=$obj/legacy.trace" >"$obj/run.txt" 2>&1; then
    echo "$scenario: simulation failed; $obj/run.txt" >&2
    exit 1
fi
python3 netsim/regress/compare.py summary "$scenario" "$output" "$((SECONDS-start))"
