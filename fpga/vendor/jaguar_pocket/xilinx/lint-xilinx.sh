#!/usr/bin/env bash
# Lint exactly the synthesis manifest plus an isolated Xilinx primitive stub.
set -uo pipefail
cd "$(dirname "$0")/.."
command -v verilator >/dev/null || { echo "error: verilator not installed" >&2; exit 1; }
rc=0
out=$(verilator --lint-only -Wno-fatal --error-limit 2000 --timing \
    -Wno-TIMESCALEMOD -Wno-PINMISSING -Wno-MISINDENT -Wno-IMPLICITSTATIC \
    +define+NO_JAGUAR_CD+POCKET_JERRY_WDATA_V3+POCKET_DRAMINIT+FAST_CLOCK+GAMEBUB_BLIT_STROBE_P2+GAMEBUB_BLIT_WD_REG+GAMEBUB_CACHE_SLOTS=4 \
    +incdir+rtl/upstream --top-module jaguar_top \
    -f xilinx/files.f xilinx/oddr_lint_stub.sv 2>&1) || rc=$?
printf '%s\n' "$out"
if [[ "$out" == *%Error* ]] || (( rc != 0 )); then
    echo "FAIL: Xilinx source lint"
    exit 1
fi
echo "PASS: Xilinx source lint (no errors)"
