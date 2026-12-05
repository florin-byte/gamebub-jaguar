"""Check the channel-1 boundary in Verilator's elaborated XML (GB-286).

Run from the repository root. --mutate-ch1-addr elaborates a temporary source
with the read address bypassing the boundary; it must fail. No RTL is overwritten.
Constants are allowed. Every other leaf must be a positive-edge clk_ram flop
in jaguar_top. Data, enables, reset and branch conditions of both address
latches are checked. Unknown drivers, cycles and other clocks fail closed.
This is a structural check of the default Xilinx configuration, not timing STA.
"""
import argparse
import re
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def refs(node):
    return {x.attrib['name'] for x in node.iter('varref')}


def assignments(node, controls=frozenset()):
    """Yield assignments and all enclosing data-dependent branch controls."""
    if node.tag in ('assign', 'assigndly', 'contassign'):
        rhs, lhs = list(node)
        yield node.tag, lhs, refs(rhs) | set(controls)
    elif node.tag == 'if':
        children = list(node)
        for branch in children[1:]:
            yield from assignments(branch, controls | refs(children[0]))
    elif node.tag in ('case', 'caseitem', 'while', 'for'):
        # Conservative: include every reference in unfamiliar control constructs.
        for child in node:
            yield from assignments(child, controls | refs(node))
    else:
        for child in node:
            if child.tag != 'sentree':
                yield from assignments(child, controls)


def check(xml):
    root = ET.parse(xml).getroot()
    top = next(x for x in root.iter('module') if x.get('name') == 'jaguar_top')
    instance = next(x for x in top.findall('instance') if x.get('name') == 'sdram')
    clocked = defaultdict(list)
    comb = defaultdict(list)
    latch_inputs = defaultdict(set)
    for node in top:
        if node.tag not in ('always', 'contassign'):
            continue
        sensitivity = node.find('sentree')
        clock = [] if sensitivity is None else [
            (s.get('edgeType'), tuple(sorted(refs(s)))) for s in sensitivity]
        for kind, lhs, sources in assignments(node):
            destinations = refs(lhs)
            for dest in destinations:
                if kind == 'assigndly':
                    clocked[dest].append(clock)
                else:
                    comb[dest].append(sources)
                if dest in ('cas_latch', 'ras_latch'):
                    if kind != 'assigndly' or clock != [('POS', ('clk_ram',))]:
                        raise ValueError(f'{dest}: not a positive-edge clk_ram register')
                    latch_inputs[dest].update(sources - {dest})

    def trace(name, path=()):
        if name in path:
            raise ValueError('combinational cycle: ' + ' -> '.join((*path, name)))
        if name in clocked:
            if name in comb or any(c != [('POS', ('clk_ram',))] for c in clocked[name]):
                raise ValueError(f'{name}: mixed drivers or clock other than clk_ram')
            return {name}
        if name not in comb:
            raise ValueError('unregistered path: ' + ' -> '.join((*path, name)))
        leaves = set()
        for sources in comb[name]:
            for source in sources:
                leaves.update(trace(source, (*path, name)))
        return leaves

    failures = []
    ports = [p for p in instance.findall('port')
             if p.get('direction') == 'in' and p.get('name', '').startswith('ch1_')]
    if len(ports) != 11:
        raise ValueError(f'expected 11 channel-1 inputs, found {len(ports)}')
    targets = [(f'sdram.{p.get("name")}', refs(p)) for p in ports]
    for latch in ('cas_latch', 'ras_latch'):
        if latch not in latch_inputs:
            raise ValueError(f'{latch}: no register assignments found')
        targets.append((latch + ' (data/enables/reset)', latch_inputs[latch]))
    for label, sources in targets:
        try:
            leaves = set()
            for source in sources:
                leaves.update(trace(source))
            print(f'{label}: ' + (', '.join(sorted(leaves)) + ' @posedge clk_ram'
                                   if leaves else 'constant'))
        except ValueError as exc:
            failures.append(f'{label}: {exc}')
    for error in failures:
        print('FAIL: ' + error, file=sys.stderr)
    return bool(failures)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mutate-ch1-addr', action='store_true')
    args = parser.parse_args()
    start = time.monotonic()
    with tempfile.TemporaryDirectory(prefix='gb286-boundary-') as tmp:
        tmp = Path(tmp)
        filelist = ROOT / 'xilinx/files.f'
        if args.mutate_ch1_addr:
            source = (ROOT / 'rtl/jaguar_top.sv').read_text()
            source, count = re.subn(r'(\.ch1_addr\s*\(\s*)ch1_addr_r(\s*\))',
                                    r'\1dram_addressp\2', source)
            if count != 1:
                raise ValueError('mutation requires exactly one registered ch1_addr connection')
            mutated = tmp / 'jaguar_top.sv'
            mutated.write_text(source)
            filelist = tmp / 'files.f'
            filelist.write_text((ROOT / 'xilinx/files.f').read_text().replace(
                'rtl/jaguar_top.sv', str(mutated)))
            print('MUTATION: sdram.ch1_addr <- dram_addressp (register bypass)')
        xml = tmp / 'boundary.xml'
        command = ['verilator', '--xml-only', '--xml-output', str(xml),
                   '--Mdir', str(tmp / 'obj'), '-Wno-fatal', '-Wno-BLKANDNBLK',
                   '--error-limit', '30000',
                   '+define+NO_JAGUAR_CD+POCKET_JERRY_WDATA_V3+POCKET_DRAMINIT+FAST_CLOCK+GAMEBUB_BLIT_STROBE_P2+GAMEBUB_BLIT_WD_REG+GAMEBUB_CACHE_SLOTS=4',
                   '+incdir+rtl/upstream', '--top-module', 'jaguar_top',
                   '-f', str(filelist), 'netsim/models/prims.sv']
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        if result.returncode:
            print('\n'.join(x for x in result.stderr.splitlines() if x.startswith('%Error')),
                  file=sys.stderr)
            return result.returncode
        failed = check(xml)
    print(f'boundary_check: {"FAIL" if failed else "PASS"}, {time.monotonic()-start:.2f} seconds')
    return int(failed)


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (ValueError, StopIteration, ET.ParseError) as error:
        sys.exit(f'boundary_check: FAIL: {error}')
