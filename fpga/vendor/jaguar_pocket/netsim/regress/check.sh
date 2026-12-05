#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-check.XXXXXX")
# Each scenario owns one build (4 workers) and one simulation process.
for scenario in bios game; do
    (bash netsim/regress/run.sh "$scenario" "$out/$scenario.fp" >"$out/$scenario.status" &&
        python3 netsim/regress/compare.py compare "$scenario" "$out/$scenario.fp" \
            "netsim/regress/golden/$scenario.fp") &
    if [[ $scenario == bios ]]; then bios_pid=$!; else game_pid=$!; fi
done
rc=0
wait "$bios_pid" || rc=1
wait "$game_pid" || rc=1
exit "$rc"
