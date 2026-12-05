#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d "${SCRATCH:-/tmp}/jaguar-selftest.XXXXXX")
EXTRA_VFLAGS="${EXTRA_VFLAGS:-} +define+INJECT +incdir+netsim/regress/inject_probe" \
    bash netsim/regress/run.sh bios "$out/bios.fp" >"$out/bios.status"
set +e
python3 netsim/regress/compare.py compare bios "$out/bios.fp" netsim/regress/golden/bios.fp >"$out/result.txt"
rc=$?
set -e
if [[ $rc == 1 ]] && grep -Eq '^bios: first differing frame [0-9]+$' "$out/result.txt"; then
    cat "$out/result.txt"
else
    echo "selftest: expected a BIOS frame mismatch; $out/result.txt" >&2
    exit 1
fi
