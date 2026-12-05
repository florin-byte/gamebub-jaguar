#!/usr/bin/env bash
# Real Tom memory FSM + GB-286 + controller + SDRAM; independent model reference.
set -euo pipefail
cd "$(dirname "$0")/../.."
obj=$(mktemp -d /tmp/gb298.XXXXXX)
verilator --binary --timing -j 4 -Wno-fatal -Wno-BLKANDNBLK \
 +define+FAST_CLOCK+POCKET_DRAMINIT+GAMEBUB_FILL_TAG+GAMEBUB_REQ_LATCH+GAMEBUB_RD_HANDSHAKE \
 +incdir+rtl/upstream --top-module tb_rdhs --Mdir "$obj" -o sim \
 -f xilinx/files.f netsim/models/prims.sv netsim/sdram_model_v5032.sv \
 netsim/gb298/tb_rdhs.sv >"$obj/build.txt" 2>&1 || { grep -a '^%Error' "$obj/build.txt"; exit 1; }
for mh in "0 0" "1 0" "2 0" "2 1" "2 2"; do
 read -r mode hit <<< "$mh"
 for scenario in 0 1 2 3 4 5 6 7; do
  "$obj/sim" +mode="$mode" +hit="$hit" +case="$scenario" >"$obj/out.txt" 2>&1 || { grep -a -E "atal|ACCT|BAD" "$obj/out.txt"; echo "FAILED mode=$mode hit=$hit case=$scenario"; exit 1; }
  grep -a -E "PASS|BAD" "$obj/out.txt"
 done
done
