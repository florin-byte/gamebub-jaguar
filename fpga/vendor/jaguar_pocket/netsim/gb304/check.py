#!/usr/bin/env python3
"""Summarize real loads and compare normal/ideal runs."""
import collections
import pathlib
import sys
root = pathlib.Path(sys.argv[1])
failed = False
print('mode ideal register hit k loads differing_sample differing_taken')
for mode in (0, 2):
    for ideal in (0, 1):
        name = f'm{mode}i{ideal}'
        counts = collections.defaultdict(lambda: [0, 0, 0])
        for line in (root / f'{name}.cons').read_text().splitlines():
            if line.startswith('#'):
                continue
            c, who, k, a, oe, bus, truth, taken, hit, info = line.split()
            if who != '0' or int(oe, 16) == 0:
                continue
            reg = {'1': 'dstd', '2': 'dstz', '4': 'srcd1', '8': 'srcz1', 'c': 'patd'}.get(info[0], info)
            mask = ((0xffffffff00000000 if int(oe, 16) & 4 else 0) |
                    (0xffff0000 if int(oe, 16) & 2 else 0) | (0xffff if int(oe, 16) & 1 else 0))
            n = counts[reg, int(hit), int(k)]
            n[0] += 1
            n[1] += bool((int(bus,16) ^ int(truth,16)) & mask)
            n[2] += bool((int(taken,16) ^ int(truth,16)) & mask)
        for (reg, hit, k), n in sorted(counts.items()):
            print(mode, ideal, reg, hit, k, *n)
        for reg in ('dstd', 'dstz'):
            total = sum(v[0] for (r, h, k), v in counts.items() if r == reg)
            stale = sum(v[2] for (r, h, k), v in counts.items() if r == reg)
            if total < 64:
                print(f'FAIL {name}: {reg}: only {total} loads from DRAM')
                failed = True
            if stale:
                print(f'FAIL {name}: {reg}: {stale} loads took a value that is not the memory content')
                failed = True
        stage = (root / f'{name}.mem').read_text().splitlines()[-1]
        if stage != 'stage 0000000300000000':
            print(f'FAIL {name}: incomplete program: {stage}')
            failed = True
    for suffix in ('cons', 'trace', 'mem'):
        a = (root / f'm{mode}i0.{suffix}').read_bytes()
        b = (root / f'm{mode}i1.{suffix}').read_bytes()
        print(f'mode={mode} normal/ideal {suffix}: {"identical" if a == b else "DIFFERENT"}')
sys.exit(1 if failed else 0)
