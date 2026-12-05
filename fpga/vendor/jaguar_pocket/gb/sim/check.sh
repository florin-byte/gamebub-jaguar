#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export GB292_OBJ
GB292_OBJ=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-gb292-check.XXXXXX")
start=$SECONDS
# Build once; validate pixel selection and protocol/EEPROM before long runs.
bash gb/sim/run.sh bios +video_only
bash gb/sim/run.sh bios +protocol_only
for scenario in bios game; do
    # The console bench's game reference was made with a load pace its queue cannot follow (see NOTES.md).
    golden=netsim/regress/golden/$scenario.fp
    [[ $scenario == game ]] && golden=gb/sim/golden/game.fp
    (bash gb/sim/run.sh "$scenario" &&
        python3 gb/sim/compare.py "$scenario" "gb/sim/out/$scenario.fp" \
            "$golden") &
    if [[ $scenario == bios ]]; then bios_pid=$!; else game_pid=$!; fi
done
rc=0
wait "$bios_pid" || rc=1
wait "$game_pid" || rc=1
echo "GB-292 check exit=$rc elapsed_seconds=$((SECONDS-start))"
exit "$rc"
