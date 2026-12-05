#!/usr/bin/env bash
# Long RTL run with the register claims of the phase analysis: BIOS + cartridge. Output in netsim/local/long/.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p netsim/local/long
export SCRATCH=/tmp MONITORS=1
bash netsim/run-rtl.sh "+cycles=${1:-900000000}" +trace=netsim/local/long/trace.txt \
    +bios=netsim/local/jagboot.rom +cart=netsim/local/tempest2000.j64 > netsim/local/long/console.txt 2>&1
