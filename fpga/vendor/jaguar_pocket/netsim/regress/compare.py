"""Validate frame coverage and compare complete, ordered fingerprint rows."""
import sys
from itertools import zip_longest
from pathlib import Path


def rows(path):
    result = Path(path).read_text().splitlines()
    for n, row in enumerate(result):
        fields = row.split(',')
        if len(fields) != 7 or int(fields[0]) != n:
            raise ValueError(f'{path}: malformed frame {n}')
        for i in (1, 3, 4, 6):
            int(fields[i])
        for i in (2, 5):
            int(fields[i], 16)
    return result


mode, scenario, actual, *rest = sys.argv[1:]
a = rows(actual)
if mode == 'summary':
    lit = [r for r in a if int(r.split(',')[4]) > 0]
    print(f'{scenario}: {len(a)} frames, {len(lit)} lit, elapsed_seconds={rest[0]}')
    if len(lit) < 30 or a[-1].split(',')[2] == lit[0].split(',')[2]:
        sys.exit('Insufficient coverage: need 30 lit frames and a changed final frame')
elif mode == 'compare':
    b = rows(rest[0])
    for n, (got, expected) in enumerate(zip_longest(a, b)):
        if got != expected:
            print(f'{scenario}: first differing frame {n}')
            print(f'golden: {expected if expected is not None else "<missing>"}')
            print(f'actual: {got if got is not None else "<missing>"}')
            sys.exit(1)
    print(f'{scenario}: {len(a)} frames, identical to golden')
else:
    raise ValueError(f'Unknown mode: {mode}')
