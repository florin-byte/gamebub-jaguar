"""Compare all complete frames except startup, preserving relative frame timing."""
import csv
import sys
from itertools import zip_longest
from pathlib import Path


def rows(path):
    result = Path(path).read_text().splitlines()
    if len(result) < 2:
        raise ValueError(f'{path}: fewer than two frames')
    for n, row in enumerate(result):
        f = row.split(',')
        if len(f) != 7 or int(f[0]) != n:
            raise ValueError(f'{path}: malformed frame {n}')
        for i in (1, 3, 4, 6):
            int(f[i])
        for i in (2, 5):
            int(f[i], 16)
    return result


def compare(scenario, actual, golden):
    a, b = rows(actual), rows(golden)
    # Never align by searching for matching hashes or discard another frame.
    for n, (got, expected) in enumerate(zip_longest(a[1:], b[1:]), 1):
        different = got is None or expected is None
        if not different:
            gf, ef = got.split(','), expected.split(',')
            delta_g = int(gf[1]) - int(a[n-1].split(',')[1])
            delta_e = int(ef[1]) - int(b[n-1].split(',')[1])
            different = gf[:1] + gf[2:] != ef[:1] + ef[2:] or delta_g != delta_e
        if different:
            print(f'{scenario}: first differing frame {n}')
            print(f'golden: {expected or "<missing>"}')
            print(f'actual: {got or "<missing>"}')
            if got is not None and expected is not None:
                print(f'frame interval: golden={delta_e} actual={delta_g}')
            return False
    print(f'{scenario}: {len(a)-1} complete frames identical; inter-frame cycles identical')
    return True


def validate(scenario, actual):
    a = rows(actual)
    lit = sum(int(r.split(',')[4]) > 0 for r in a)
    if lit < 30:
        raise ValueError(f'{scenario}: only {lit} lit frames, need 30')
    evidence = Path(actual).with_suffix('.run.txt').read_text()
    for required in ('EEPROM PASS 2048 bytes', 'HOST BOOT PASS',
                     'dbg_os_seen=1 dbg_lq_ovf=0', 'host_ready=1'):
        if required not in evidence:
            raise ValueError(f'{scenario}: missing {required!r}')
    raster = list(csv.DictReader(Path(actual).with_suffix('.raster.csv').open()))
    geometries = sorted({tuple(r[k] for k in ('native_min', 'native_max', 'native_lines',
                         'shell_min', 'shell_max', 'shell_lines', 'shell_pixels', 'video_mode'))
                         for r in raster[1:]})
    print(f'{scenario}: {len(a)} frames, {lit} lit; EEPROM/boot/debug PASS')
    print('native_min,max,lines / shell_min,max,lines,pixels / video_mode:')
    for g in geometries:
        print(','.join(g))
    for r in raster[1:]:
        if int(r['discarded_lit']) or (int(r['video_mode']) == 1 and int(r['bottom224_lit'])):
            raise ValueError(f'{scenario}: lit pixels cropped in raster frame {r["frame"]}: {r}')
    images = [45] if scenario == 'bios' else [45, 60]
    for frame in images:
        p = Path(actual).parent / f'{scenario}-frame-{frame}.ppm'
        if not p.is_file() or p.stat().st_size != len(b'P6\n320 240\n255\n') + 320*240*3:
            raise ValueError(f'Missing or incomplete image: {p}')


if __name__ == '__main__':
    scenario, actual, golden = sys.argv[1:]
    # Report the first exact differing rows even when coverage later fails.
    matched = compare(scenario, actual, golden)
    validate(scenario, actual)
    sys.exit(0 if matched else 1)
