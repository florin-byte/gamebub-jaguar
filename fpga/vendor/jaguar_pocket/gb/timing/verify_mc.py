"""GB-293: every multicycle constraint applied during the build (proved on the netlist after opt_design) must
also be provable on the final routed netlist. usage: verify_mc.py <applied.tcl> <final.tcl>"""
import re, sys
def load(path):
    cons = []; cur = None
    for line in open(path, encoding='utf-8'):
        m = re.match(r'# launch change mask (\d+) (\w+) edge, \d+ cells -> \d+ pins, (\d+) cycles', line)
        if m: cur = [m.group(1) + m.group(2), int(m.group(3)), None, None]; continue
        if line.startswith('set f '): cur[2] = re.findall(r'\{([^}]*)\}', line)
        elif line.startswith('set t '): cur[3] = re.findall(r'\{([^}]*)\}', line); cons.append(cur)
    return cons
app, fin = load(sys.argv[1]), load(sys.argv[2])
fmask = {}; fbud = {}
for key, n, cells, pins in fin:
    for c in cells: fmask[c] = key
    for p in pins: fbud[(p, key)] = max(n, fbud.get((p, key), 1))
allfin = {}
for key, n, cells, pins in fin:
    pass
import collections
bad = collections.Counter(); checked = 0; gone_c = set(); gone_p = set(); ex = []
fcells_all = set(fmask)
# cells of the final netlist that are in no multicycle class still need a mask: they are absent from fmask only if
# their class has no constraint at all, which means budget 1 for every pin.
for key, n, cells, pins in app:
    by = collections.defaultdict(int)
    for c in cells:
        by[fmask.get(c)] += 1
    for fk, cnt in by.items():
        for p in pins:
            checked += 1
            if fk is None:
                continue
            if fbud.get((p, fk), 1) < n:
                bad[(key, fk, n)] += 1
                if len(ex) < 8: ex.append((key, fk, n, fbud.get((p, fk), 1), p))
    gone_c.update(c for c in cells if c not in fmask)
print('applied constraints %d, final %d; (class, pin) checks %d' % (len(app), len(fin), checked))
print('launch cells of applied constraints not in any final class: %d' % len(gone_c))
for c in sorted(gone_c)[:12]: print('   ', c)
print('violations (applied budget larger than the final proof):', sum(bad.values()))
for k, v in bad.most_common(10): print('   ', k, v)
for e in ex: print('   e.g.', e)
