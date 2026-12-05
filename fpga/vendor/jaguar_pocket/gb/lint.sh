#!/usr/bin/env bash
# Real boundary plus the exact Jaguar synthesis source set; no testbench models.
set -euo pipefail
cd "$(dirname "$0")/.."
start=$SECONDS
read -r -a extra <<< "${EXTRA_VFLAGS:-}"
verilator --lint-only --timing -Wno-fatal --error-limit 2000 \
    +define+NO_JAGUAR_CD+POCKET_JERRY_WDATA_V3+POCKET_DRAMINIT+FAST_CLOCK+GAMEBUB_BLIT_STROBE_P2+GAMEBUB_BLIT_WD_REG+GAMEBUB_CACHE_SLOTS=4+GAMEBUB_SPLIT_DQ+GAMEBUB_SDRAM_CLK+GAMEBUB_CACHE_SWITCH+GAMEBUB_FILL_TAG+GAMEBUB_HIT_ONTIME+GAMEBUB_REQ_LATCH+GAMEBUB_RD_HANDSHAKE+GAMEBUB_BLIT_NOHIT \
    "${extra[@]}" +incdir+rtl/upstream --top-module jaguar_gb_top \
    -f xilinx/files.f gb/jaguar_gb_top.sv xilinx/oddr_lint_stub.sv
echo "PASS: GameBub Jaguar boundary lint ($((SECONDS-start)) s)"
