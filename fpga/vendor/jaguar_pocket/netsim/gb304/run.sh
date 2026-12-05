#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
obj=${GB304_OUT:-$(mktemp -d /tmp/jaguar-gb304.XXXXXX)}
mkdir -p "$obj"
echo "GB304 artifacts: $obj"
python3 netsim/gb304/program.py "$obj/program.bin"
verilator --binary --timing -j 8 -Wno-fatal -Wno-BLKANDNBLK --error-limit 30000 \
 +define+REGRESS +incdir+netsim/regress +incdir+netsim +define+GB304+GAMEBUB_BLIT_NOHIT \
 +define+GAMEBUB_CACHE_SWITCH+GAMEBUB_FILL_TAG+GAMEBUB_HIT_ONTIME+GAMEBUB_REQ_LATCH+GAMEBUB_RD_HANDSHAKE+GB_CHK+GB_CONS \
 +define+NO_JAGUAR_CD+POCKET_JERRY_WDATA_V3+POCKET_DRAMINIT+FAST_CLOCK+GAMEBUB_BLIT_STROBE_P2+GAMEBUB_BLIT_WD_REG+GAMEBUB_CACHE_SLOTS=4 \
 -O3 --x-assign fast --x-initial fast -CFLAGS '-O3 -march=native' +incdir+rtl/upstream \
 --top-module tb_net --Mdir "$obj/build" -o sim_rtl -f xilinx/files.f \
 netsim/probe_top_rtl.sv netsim/tb_net.sv netsim/sdram_model_v5032.sv netsim/models/prims.sv \
 >"$obj/build.txt" 2>&1 || { echo "Build failed: $obj/build.txt"; exit 1; }
for mode in 0 2; do
 for ideal in 0 1; do
  name="m${mode}i${ideal}"
  args=()
  if [[ $ideal == 1 ]]; then args+=(+ideal=1); fi
  "$obj/build/sim_rtl" +cycles=21000000 ${GB304_ARGS:-} +rd_hs="$mode" +prog="$obj/program.bin" \
   +fp="$obj/$name.fp" +trace="$obj/$name.trace" +cons="$obj/$name.cons" +memory="$obj/$name.mem" \
   +timing="$obj/$name.timing" "${args[@]}" >"$obj/$name.txt" 2>&1 &
 done
done
wait
grep -a -h "GB304 cycle" "$obj/m2i0.txt" | tail -4
for n in m0i0 m2i0; do echo "=== $n: blitter reads, (go to rd_start, go to S, hit fast, hit old): count"
  awk '!/^#/ { c[$3 " " $4 " " $5 " " $6]++ } END { for (x in c) print "  " x ": " c[x] }' "$obj/$n.timing" | sort; done
python3 netsim/gb304/check.py "$obj"
