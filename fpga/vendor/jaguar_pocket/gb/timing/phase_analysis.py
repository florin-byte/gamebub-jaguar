"""GB-274: phase-aware settling analysis of a clock-enable-oversampled netlist.

The console runs on one fast clock; four clock-enable phases rotate with period 4 cycles. Time is cut into
8 slots per period: slot 2c is the first half of cycle c (after the rising edge), slot 2c+1 the second half
(after the falling edge). For every net and every slot the analysis keeps
    val  in {0, 1, X}   the settled value in that slot (X = unknown)
    chg  in {0, 1}      1 = the net may change (or glitch) at the start of that slot
starting from "everything unknown, everything may change" except the phase registers, whose values are known
in every slot, and refining until nothing changes. Every refinement step is sound for a circuit that has been
running for at least one more period than the previous step, so the fixed point holds in steady state for any
program.

Assumptions (stated, not proven here):
  * the phase registers hold the rotating one-hot pattern (re-checked against their own logic cones below);
  * the ports named in STATIC_PORTS do not change during operation;
  * a LUT whose addressed cells all hold the same value does not glitch (true of 7-series LUTs).
"""
import csv, math, re, sys
from collections import defaultdict

X = 2
NS = 8
HALF = 4.701
STATIC_PORTS = {'reset', 'pll_locked'}
# configuration registers assumed not to change during operation (clock-divide selection)
STATIC_CELLS = [r'/jclk_inst/divide_reg', r'/xresetl_reg', r'/old_resetl_reg']
# configuration assumed to hold a fixed value: Jerry's processor-clock divider is off (pclk = vclk)
STATIC_VALUES = {r'/jclk_inst/divide_reg': 0}


class Net:
    __slots__ = ('name', 'val', 'chg', 'fixed')

    def __init__(self, name):
        self.name = name
        self.val = [X] * NS
        self.chg = [1] * NS
        self.fixed = False


class Design:
    def __init__(self):
        self.nets = {}
        self.cells = {}          # name -> (ref, init, cinv, {pin: net})
        self.force = {}          # id(Q net) -> {slot: True = value unknown, False = may change}
        self.comb = []           # (out_net, [in_nets], truth_table or None)
        self.seq = []            # (kind, name, out_nets, pins)
        self.const0 = self.net('CONST0'); self.const1 = self.net('CONST1')
        for n, v in ((self.const0, 0), (self.const1, 1)):
            n.val = [v] * NS; n.chg = [0] * NS; n.fixed = True

    def net(self, name):
        n = self.nets.get(name)
        if n is None:
            n = self.nets[name] = Net(name)
        return n

    def add_cell(self, name, ref, init, cinv, pins):
        self.cells[name] = (ref, init, cinv, pins)

    def load_tsv(self, path):
        cur = None
        with open(path, encoding='utf-8', errors='replace') as f:
            for line in f:
                p = line.rstrip('\n').split('\t')
                if p[0] == 'C':
                    cur = {}
                    self.add_cell(p[1], p[2], p[3], p[4].endswith('1'), cur)
                elif p[0] == 'P':
                    kind = p[2]
                    if kind == 'CONST0' or kind == 'OPEN':
                        cur[p[1]] = self.const0 if kind == 'CONST0' else self.net('OPEN')
                    elif kind == 'CONST1':
                        cur[p[1]] = self.const1
                    elif kind == 'D':
                        cur[p[1]] = self.net(p[3])
                    elif kind == 'PORT':
                        cur[p[1]] = self.net('PORT:' + p[3])
                    else:
                        cur[p[1]] = self.net('MULTI:' + p[3])

    def build(self):
        o = self.net('OPEN'); o.chg = [0] * NS; o.fixed = True      # unconnected: unknown, never changes
        for name, n in self.nets.items():
            if name.startswith('PORT:'):
                port = re.sub(r'\[\d+\]$', '', name[5:])
                if port in STATIC_PORTS:
                    n.chg = [0] * NS
                n.fixed = True
            elif name.startswith('MULTI:'):
                n.fixed = True
        for name, (ref, init, cinv, pins) in self.cells.items():
            m = re.match(r'LUT([1-6])$', ref)
            if m:
                k = int(m.group(1))
                tt = int(re.search(r"'h([0-9A-Fa-f]+)", init).group(1), 16)
                self.comb.append((self.net(name + '/O'), [pins['I%d' % i] for i in range(k)], tt))
            elif ref in ('MUXF7', 'MUXF8'):
                # inputs I0, I1, S -> address bits 0, 1, 2 ; O = S ? I1 : I0
                tt = sum(((a >> 1) & 1 if (a >> 2) & 1 else a & 1) << a for a in range(8))
                self.comb.append((self.net(name + '/O'), [pins['I0'], pins['I1'], pins['S']], tt))
            elif ref == 'CARRY4':
                c = self.net(name + '/$c0')
                self.comb.append((c, [pins['CI'], pins['CYINIT']], 0b1110))
                for i in range(4):
                    s, di = pins['S[%d]' % i], pins['DI[%d]' % i]
                    # inputs S, DI, c -> O = S ^ c ; CO = S ? c : DI
                    self.comb.append((self.net('%s/O[%d]' % (name, i)), [s, c], 0b0110))
                    co = self.net('%s/CO[%d]' % (name, i))
                    tt = sum((((a >> 2) & 1) if a & 1 else ((a >> 1) & 1)) << a for a in range(8))
                    self.comb.append((co, [s, di, c], tt))
                    c = co
            elif ref == 'DSP48E1':
                ins = [n for p, n in pins.items() if re.match(r'(A|B)\[', p)]
                for i in range(48):
                    self.comb.append((self.net('%s/P[%d]' % (name, i)), ins, None))
            elif ref in ('FDRE', 'FDSE'):
                self.seq.append(('ff', name, [self.net(name + '/Q')], pins))
            elif ref == 'SRL16E':
                self.seq.append(('srl', name, [self.net(name + '/Q')], pins))
            elif ref.startswith('RAMB'):
                w = 32 if ref == 'RAMB36E1' else 16
                a = [self.net('%s/DOADO[%d]' % (name, i)) for i in range(w)] + [self.net('%s/DOPADOP[%d]' % (name, i)) for i in range(w // 8)]
                b = [self.net('%s/DOBDO[%d]' % (name, i)) for i in range(w)] + [self.net('%s/DOPBDOP[%d]' % (name, i)) for i in range(w // 8)]
                if ref == 'RAMB36E1':
                    a.append(self.net(name + '/CASCADEOUTA')); b.append(self.net(name + '/CASCADEOUTB'))
                self.seq.append(('ram', name, a, {'EN': pins.get('ENARDEN', self.const1)}))
                self.seq.append(('ram', name, b, {'EN': pins.get('ENBWREN', self.const1)}))
        # topological order of the combinational nodes
        prod = {id(c[0]): c for c in self.comb}
        order, state = [], {}
        for c in self.comb:
            if id(c[0]) in state:
                continue
            stack = [(c, iter(c[1]))]
            state[id(c[0])] = 1
            while stack:
                node, it = stack[-1]
                for n in it:
                    d = prod.get(id(n))
                    if d is not None and id(n) not in state:
                        state[id(n)] = 1
                        stack.append((d, iter(d[1])))
                        break
                    if d is not None and state[id(n)] == 1 and d is not node:
                        raise SystemExit('combinational loop at ' + n.name)
                else:
                    state[id(node[0])] = 2
                    order.append(node)
                    stack.pop()
        self.comb = order
        self.prod = {id(c[0]): c for c in self.comb}
        # pure delay registers: always enabled, never reset -> Q is last cycle's D
        self.delay = {}
        for kind, name, outs, pins in self.seq:
            if kind == 'ff' and pins['CE'] is self.const1 and (pins.get('R') or pins.get('S')) is self.const0:
                self.delay[id(outs[0])] = (pins['D'], self.cells[name][2])
        self.eqp = {}
        for out, ins, tt in self.comb:
            if tt is None:
                continue
            pr = []
            for j, qn in enumerate(ins):
                dl = self.delay.get(id(qn))
                if dl is None:
                    continue
                dn = dl[0]
                if any(x is dn for x in ins):
                    # Q is last cycle's value of another input of this LUT
                    pr.append((j, (next(i for i, x in enumerate(ins) if x is dn),), 0b10, dn, dl[1]))
                else:
                    # Q is last cycle's value of a function g whose inputs are all inputs of this LUT
                    pd = self.prod.get(id(dn))
                    if pd is not None and pd[2] is not None and all(any(x is y for y in ins) for x in pd[1]):
                        idxs = tuple(next(i for i, y in enumerate(ins) if y is x) for x in pd[1])
                        if j not in idxs:
                            pr.append((j, idxs, pd[2], dn, dl[1]))
            if pr:
                self.eqp[id(out)] = pr
        for name, (ref, init, cinv, pins) in self.cells.items():
            if ref.startswith('FD') and any(re.search(s, name) for s in STATIC_CELLS):
                q = self.nets[name + '/Q']; q.chg = [0] * NS; q.fixed = True
                for s, v in STATIC_VALUES.items():
                    if re.search(s, name):
                        q.val = [v] * NS

    def fix_phases(self):
        """Phase register pN is 1 in cycle N; clkdiv counts the cycle. Replicas match by name."""
        self.phase_cells = []
        for name, (ref, init, cinv, pins) in self.cells.items():
            if not ref.startswith('FD'):
                continue
            q = self.nets.get(name + '/Q')
            if q is None:
                continue
            m = re.search(r'jaguar_inst/ce_26_6_p([0-3])_reg', name)
            if m:
                ph = int(m.group(1)); vals = [1 if t // 2 == ph else 0 for t in range(NS)]
            else:
                m = re.search(r'jaguar_inst/clkdiv_reg\[([01])\]', name)
                if not m:
                    continue
                bit = int(m.group(1)); vals = [((t // 2) >> bit) & 1 for t in range(NS)]
            q.val = vals
            q.chg = [1 if vals[t] != vals[(t - 1) % NS] else 0 for t in range(NS)]
            q.fixed = True
            self.phase_cells.append(name)


_lut_cache = {}


def lut_eval(tt, states, eqs=()):
    """states: tuple of val + 3*chg per input. Returns (val, chg)."""
    key = (tt, states, eqs)
    r = _lut_cache.get(key)
    if r is not None:
        return r
    k = len(states)
    outs = set(); groups = {}; anyc = False
    for st in states:
        if st >= 3:
            anyc = True
    for a in range(1 << k):
        ok_val = True; ok_chg = True; skey = 0
        for i in range(k):
            st = states[i]; v = st % 3; c = st >= 3; b = (a >> i) & 1
            if v != X and v != b:
                ok_val = False
                if not c:
                    ok_chg = False
            if not c and v == X:
                skey = (skey << 1) | b
        for j, idxs, ttg in eqs:
            ga = 0
            for n, i in enumerate(idxs):
                ga |= ((a >> i) & 1) << n
            if ((ttg >> ga) & 1) != ((a >> j) & 1):
                ok_val = False
                if states[j] < 3 and all(states[i] < 3 for i in idxs):
                    ok_chg = False
        o = (tt >> a) & 1
        if ok_val:
            outs.add(o)
        if ok_chg and anyc:
            groups.setdefault(skey, set()).add(o)
    val = outs.pop() if len(outs) == 1 else X
    chg = 1 if any(len(g) == 2 for g in groups.values()) else 0
    r = _lut_cache[key] = (val, chg)
    return r


_id_cache = {}


def lut_is_identity(tt, vals, idx, eqs=()):
    """True when, for every completion of the unknown inputs, the LUT output equals input idx."""
    key = (tt, vals, idx, eqs)
    r = _id_cache.get(key)
    if r is None:
        r = True
        for a in range(1 << len(vals)):
            if all(v == X or v == ((a >> i) & 1) for i, v in enumerate(vals) if i != idx):
                skip = False
                for j, idxs, ttg in eqs:
                    ga = 0
                    for n, i in enumerate(idxs):
                        ga |= ((a >> i) & 1) << n
                    if ((ttg >> ga) & 1) != ((a >> j) & 1):
                        skip = True
                if skip:
                    continue
                if ((tt >> a) & 1) != ((a >> idx) & 1):
                    r = False
                    break
        _id_cache[key] = r
    return r


def poss(v):
    return (0, 1) if v == X else (v,)


def active_eqs(d, out, t):
    """Equalities 'delay-register output == g(other inputs)' that hold in slot t: the registered net has not
    changed since the register captured it."""
    pr = d.eqp.get(id(out))
    if not pr:
        return ()
    act = []
    for j, idxs, ttg, dn, dinv in pr:
        te = t if (t % 2 == 1) == dinv else (t - 1) % NS
        if not dn.chg[t] and not dn.chg[te]:
            act.append((j, idxs, ttg))
    return tuple(act)


def run(d, max_sweeps=400, log=None):
    for sweep in range(max_sweeps):
        changed = 0
        for t in range(NS):
            p = (t - 1) % NS
            for kind, name, outs, pins in d.seq:
                if kind == 'ff':
                    ref, init, cinv, _ = d.cells[name]
                    q = outs[0]
                    if q.fixed:
                        continue
                    if (t % 2 == 1) != cinv:              # not this flop's edge: hold
                        nv, nc = q.val[p], 0
                    else:
                        rpin = pins.get('R') or pins.get('S')
                        rval = 0 if 'R' in pins else 1
                        R, CE, D = rpin.val[p], pins['CE'].val[p], pins['D'].val[p]
                        res = set()
                        for r in poss(R):
                            if r:
                                res.add(rval)
                            else:
                                for ce in poss(CE):
                                    res.update(poss(D) if ce else poss(q.val[p]))
                        nv = res.pop() if len(res) == 1 else X
                        if R == 0 and CE == 0:
                            nc = 0
                        elif nv != X and nv == q.val[p]:
                            nc = 0
                        else:
                            nc = 1
                        if nc and R == 0:
                            # Enable folded into the data path: D comes from a LUT that, with the values known
                            # in the sampled slot, simply returns this flop's own Q -> the flop holds.
                            pd = d.prod.get(id(pins['D']))
                            if pd is not None and pd[2] is not None and q in pd[1] and CE != X:
                                if CE == 0 or lut_is_identity(pd[2], tuple(n.val[p] for n in pd[1]), pd[1].index(q), active_eqs(d, pd[0], p)):
                                    nv, nc = q.val[p], 0
                        if nc:
                            # Re-capture rule: the flop sampled the same three pins one cycle ago (end of slot
                            # t-3). If none of them may have changed since (slots t-2 and t-1), this edge
                            # produces the value the flop already holds.
                            p2 = (t - 2) % NS
                            dn, cn = pins['D'], pins['CE']
                            if not (rpin.chg[p] or rpin.chg[p2] or cn.chg[p] or cn.chg[p2] or dn.chg[p] or dn.chg[p2]):
                                nc = 0
                    fx = d.force.get(id(q))
                    if fx is not None and t in fx:
                        # observability (observe.py): this edge may capture anything (fx[t] = True) or corrects it
                        nc = 1
                        if fx[t]:
                            nv = X
                    if nv != q.val[t] or nc != q.chg[t]:
                        q.val[t] = nv; q.chg[t] = nc; changed += 1
                else:
                    # SRL / block RAM output: value unknown; may change on a rising edge when enabled
                    en = pins['CE'].val[p] if kind == 'srl' else pins['EN'].val[p]
                    nc = 1 if (t % 2 == 0 and en != 0) else 0
                    for q in outs:
                        if q.chg[t] != nc:
                            q.chg[t] = nc; changed += 1
            for out, ins, tt in d.comb:
                if tt is None:
                    nv, nc = X, 1 if any(n.chg[t] for n in ins) else 0
                else:
                    nv, nc = lut_eval(tt, tuple(n.val[t] + 3 * n.chg[t] for n in ins), active_eqs(d, out, t))
                if nv != out.val[t] or nc != out.chg[t]:
                    out.val[t] = nv; out.chg[t] = nc; changed += 1
        if log:
            log('sweep %d: %d updates' % (sweep, changed))
        if changed == 0:
            return sweep
    raise SystemExit('no fixed point after %d sweeps' % max_sweeps)


def ram_enables(pins, pin):
    a, b = pins.get('ENARDEN'), pins.get('ENBWREN')
    if pin.startswith('ADDRARDADDR') or pin.startswith('REGCEA'):
        return [a]
    if pin.startswith('ADDRBWRADDR') or pin.startswith('WEBWE') or pin.startswith('REGCEB'):
        return [b]
    if pin.startswith('EN'):
        return []
    return [a, b]


def budgets(d, cell, pin):
    """Half-cycles a value on this pin has been settled when it is sampled: (from rising launches, from falling)."""
    ref, init, cinv, pins = d.cells[cell]
    net = pins[pin]
    best = [math.inf, math.inf]
    for u in range(NS):
        if (u % 2 == 1) != (cinv if ref.startswith('FD') else False):
            continue
        p = (u - 1) % NS
        if ref.startswith('FD'):
            rpin = pins.get('R') or pins.get('S')
            if pin == 'D' and pins['CE'].val[p] == 0:
                continue
            if pin in ('D', 'CE') and rpin.val[p] == 1:
                continue
        elif ref.startswith('RAMB'):
            ens = ram_enables(pins, pin)
            if ens and all(e is not None and e.val[p] == 0 for e in ens):
                continue
        for q in (0, 1):
            dist = math.inf
            for back in range(1, NS + 1):
                t = (u - back) % NS
                if t % 2 == q and net.chg[t]:
                    dist = back
                    break
            best[q] = min(best[q], dist)
    return best


def relevant_edges(d, cell, pin):
    """Capture edges (slot the cell updates into) at which a wrong value on this pin could matter."""
    ref, init, cinv, pins = d.cells[cell]
    res = []
    for u in range(NS):
        if (u % 2 == 1) != (cinv if ref.startswith('FD') else False):
            continue
        p = (u - 1) % NS
        if ref.startswith('FD'):
            rpin = pins.get('R') or pins.get('S')
            if pin == 'D' and pins['CE'].val[p] == 0:
                continue
            if pin in ('D', 'CE') and rpin.val[p] == 1:
                continue
        elif ref.startswith('RAMB'):
            ens = ram_enables(pins, pin)
            if ens and all(e is not None and e.val[p] == 0 for e in ens):
                continue
        res.append(u)
    return res


def pair_budget(d, cell, pin, lnets, edges):
    """Half-cycles between the last change of the launch that can have reached this pin and the capture.

    At a capture edge u the pin last changed (or glitched) at slot tP. A launch change after tP did not move the
    pin (masked, hazard-free), so it sets no requirement; the last launch change at or before tP had until u.
    Arrival-time semantics: every source is checked with its own pair, so the latest arrival is covered.
    """
    net = d.cells[cell][3][pin]
    best = math.inf
    for u in edges:
        bp = next((b for b in range(1, NS + 1) if net.chg[(u - b) % NS]), None)
        if bp is None:
            continue
        bl = next((b for b in range(bp, bp + NS) if any(n.chg[(u - b) % NS] for n in lnets)), None)
        if bl is not None and bl < best:
            best = bl
    return best


def launch_nets(d, cell):
    ref = d.cells[cell][0]
    if ref.startswith('FD') or ref == 'SRL16E':
        return [d.nets[cell + '/Q']]
    return [outs[0] for k, name, outs, pins in d.seq if name == cell]


def ref_to_name(ref):
    return '/'.join(p.strip().lstrip('\\').strip() for p in ref.split(' .'))


def main(graph, pairs, out):
    d = Design()
    d.load_tsv(graph)
    d.build()
    d.fix_phases()
    print('cells %d nets %d comb nodes %d seq %d phase registers %d' % (len(d.cells), len(d.nets), len(d.comb), len(d.seq), len(d.phase_cells)))
    sweeps = run(d, log=print)
    print('fixed point after %d sweeps' % sweeps)

    # do the phase registers' own inputs agree with the pattern assumed for them?
    bad = und = 0
    for name in d.phase_cells:
        ref, init, cinv, pins = d.cells[name]
        q = d.nets[name + '/Q']
        for t in range(0, NS, 2):
            pv = (t - 1) % NS
            dv, ce, r = pins['D'].val[pv], pins['CE'].val[pv], (pins.get('R') or pins.get('S')).val[pv]
            if ce == 1 and r == 0 and dv != X:
                bad += dv != q.val[t]
            else:
                und += 1
    print('phase-register self-check: %d contradictions, %d slot checks undecidable (reset or enable unknown)' % (bad, und))

    # how many flip-flops can only change in few slots
    hist = defaultdict(int)
    for kind, name, outs, pins in d.seq:
        if kind == 'ff':
            hist[sum(outs[0].chg)] += 1
    print('flip-flops by number of slots (of 8) in which they may change:', dict(sorted(hist.items())))

    cache = {}; ecache = {}; lcache = {}
    tot = ok = 0
    rem = defaultdict(lambda: [0, 0.0])
    remp = defaultdict(int)
    binh = defaultdict(int)
    with open(pairs, newline='') as f, open(out, 'w', newline='\n') as g:
        g.write('launch_cell,end_cell,end_pin,budget_hc\n')
        for r in csv.DictReader(f):
            cell = ref_to_name(r['end_ref']); pin = r['end_pin']
            key = (cell, pin)
            if key not in ecache:
                ecache[key] = relevant_edges(d, cell, pin)
            lc = ref_to_name(r['launch_ref'])
            if lc not in lcache:
                lcache[lc] = launch_nets(d, lc)
            pk = (lc, cell, pin)
            if pk not in cache:
                cache[pk] = pair_budget(d, cell, pin, lcache[lc], ecache[key])
                g.write('%s,%s,%s,%s\n' % (lc, cell, pin, cache[pk]))
            b = cache[pk]
            tot += 1
            need = float(r['needed_ns'])
            if need <= b * HALF:
                ok += 1
            else:
                parts = cell.split('/')
                blk = '/'.join(parts[1:4]) if len(parts) > 3 and parts[1] == 'jaguar_inst' else parts[1] if len(parts) > 1 else cell
                if blk.startswith('jaguar_inst/m68k'):
                    blk = 'jaguar_inst/m68k_inst'
                e = rem[blk]; e[0] += 1; e[1] = max(e[1], need - b * HALF)
                remp[key] += 1
            binh[b if b != math.inf else 99] += 1
    print('failing pairs %d: covered by a proven budget %d, still failing %d (on %d endpoint pins of %d)' % (tot, ok, tot - ok, len(remp), len(ecache)))
    print('pairs by proven budget (half-cycles; 99 = never sampled/never changes):', dict(sorted(binh.items())))
    print('still failing, by block (pairs, worst shortfall ns):')
    for blk, (n, w) in sorted(rem.items(), key=lambda kv: -kv[1][0]):
        print('  %7d  %6.3f  %s' % (n, w, blk))


if __name__ == '__main__':
    main(*sys.argv[1:4])
