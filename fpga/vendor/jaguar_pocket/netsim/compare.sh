#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 && $1 =~ ^[1-9][0-9]*$ ]] || { echo "Usage: $0 <positive cycles>" >&2; exit 2; }
traces=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-compare.XXXXXX")
bash netsim/run-net.sh "+cycles=$1" "+trace=$traces/net.trace"
bash netsim/run-rtl.sh "+cycles=$1" "+trace=$traces/rtl.trace"
python3 - "$traces/net.trace" "$traces/rtl.trace" <<'PY'
import sys
from itertools import zip_longest
from pathlib import Path
previous = 0
for a, b in zip_longest(*(Path(p).read_text().splitlines() for p in sys.argv[1:])):
    if a != b:
        end = (a or b).split()[0]
        print(f"First differing interval: cycles {previous + 1}..{end}")
        print(f"net: {a}\nrtl: {b}")
        sys.exit(1)
    previous = int(a.split()[0])
print(f"Identical traces through cycle {previous}")
PY
