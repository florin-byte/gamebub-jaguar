#!/usr/bin/env bash
# GB-297: the three directed controller tests (real sdram_dual + GB-286 input registers + SDRAM model).
# Run from fpga/vendor/jaguar_pocket:  bash netsim/gb297/run.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
base=netsim/gb297
D="+define+POCKET_DRAMINIT+GAMEBUB_CACHE_SLOTS=4+GAMEBUB_FILL_TAG+GAMEBUB_REQ_LATCH"
C="xilinx/bram.sv xilinx/altddio_out.sv xilinx/upstream/mem/sdram_dual.sv netsim/models/prims.sv netsim/sdram_model_v5032.sv"
build() { verilator --binary --timing -j 4 -Wno-fatal -Wno-BLKANDNBLK $D --top-module "$1" --Mdir "$base/obj_$1" -o sim $C ${2:-} "$base/$1.sv" >"$base/$1.build.txt" 2>&1; }
build tb_r2
for b in 1 0; do for g in 2 3 4 5 6 7 8 9 10 12; do
  "$base/obj_tb_r2/sim" +raw=0 +busy=$b +gap=$g | grep -a "RESULT\|BAD\|ok:\|NOTE" | cut -c1-190 | tr '\n' ' '; echo
done; done
build tb_wdef
for h in 1 3 12; do for r in 1 0; do "$base/obj_tb_wdef/sim" +raw=$r +hold=$h | grep -a "RESULT\|PASS\|NOTE" | cut -c1-200; done; done
build tb_fill3 xilinx/blkcache.sv
for m in 2 0 1; do "$base/obj_tb_fill3/sim" +mode=$m | grep -a "PASS" | cut -c1-160; done
