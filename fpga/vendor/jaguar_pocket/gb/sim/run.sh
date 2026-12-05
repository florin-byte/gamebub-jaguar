#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# -ge 1 && ( $1 == bios || $1 == game ) ]] || { echo "Usage: $0 <bios|game> [plusargs]" >&2; exit 2; }
scenario=$1
shift
out="$PWD/gb/sim/out"
mkdir -p "$out"
# check.sh shares this immutable executable between its two independent runs.
obj=${GB292_OBJ:-$(mktemp -d "${SCRATCH:-/tmp}/jaguar-gb292.XXXXXX")}
mkdir -p "$obj"
start=$SECONDS
if [[ ! -x "$obj/sim_gb" ]]; then
    if ! verilator --binary --timing -j 4 -Wno-fatal -Wno-BLKANDNBLK --error-limit 30000 \
        +incdir+netsim/regress \
    +define+NO_JAGUAR_CD+POCKET_JERRY_WDATA_V3+POCKET_DRAMINIT+FAST_CLOCK+GAMEBUB_BLIT_STROBE_P2+GAMEBUB_BLIT_WD_REG+GAMEBUB_CACHE_SLOTS=4+GAMEBUB_SPLIT_DQ+GAMEBUB_CACHE_SWITCH+GAMEBUB_FILL_TAG+GAMEBUB_HIT_ONTIME+GAMEBUB_REQ_LATCH+GAMEBUB_RD_HANDSHAKE+GAMEBUB_BLIT_NOHIT \
        -O3 --x-assign fast --x-initial fast -CFLAGS '-O3 -march=native' \
        +incdir+rtl/upstream --top-module tb_gb --Mdir "$obj" -o sim_gb \
        -f xilinx/files.f gb/jaguar_gb_top.sv gb/sim/tb_gb.sv \
        gb/sim/sdram_model_split.sv netsim/models/prims.sv >"$obj/build.txt" 2>&1; then
        awk '/^%Error/ {if (++n <= 20) print}' "$obj/build.txt" >&2
        echo "Build failed: $obj/build.txt" >&2
        exit 1
    fi
fi
args=(+bios=netsim/local/jagboot.rom +cycles=250000000)
if [[ $scenario == game ]]; then
    args+=(+cart=netsim/local/tempest2000.j64 +frames=65)
else
    args+=(+frames=71)
fi
# Remove overridden defaults: $value$plusargs may return the first match.
for arg in "$@"; do
    key=${arg%%=*}
    filtered=()
    for default in "${args[@]}"; do
        [[ ${default%%=*} == "$key" ]] || filtered+=("$default")
    done
    args=("${filtered[@]}")
done
if ! "$obj/sim_gb" "${args[@]}" "+scenario=$scenario" "+out=$out" "+fp=$out/$scenario.fp" "$@" \
    >"$out/$scenario.run.txt" 2>&1; then
    cat "$out/$scenario.run.txt" >&2
    exit 1
fi
cat "$out/$scenario.run.txt"
echo "$scenario elapsed_seconds=$((SECONDS-start)) executable=$obj/sim_gb"
