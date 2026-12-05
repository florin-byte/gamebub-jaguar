"""The complete proven multicycle constraint set for a Game Bub platform netlist: gen_xdc_full.py with the
platform's static registers declared (the wrapper's run/load state and the platform reset generator change only
when a core is started, stopped or loaded). Flip-flops with an asynchronous clear or preset (platform cells)
have no R/S pin; for them no capture edge is excluded, which is the conservative reading.
usage: plat_xdc.py <graph.tsv> <out.tcl>"""
import os
import runpy
import sys

T = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, T)
import phase_analysis as pa

pa.STATIC_CELLS = pa.STATIC_CELLS + [r'/shell/running_reg', r'/shell/downloading_reg', r'/shell/setup_complete_reg',
                                     r'/shell/sr_ext_reg', r'^sys_reset_gen/']


def relevant_edges(d, cell, pin):
    ref, init, cinv, pins = d.cells[cell]
    res = []
    for u in range(pa.NS):
        if (u % 2 == 1) != (cinv if ref.startswith('FD') else False):
            continue
        p = (u - 1) % pa.NS
        if ref.startswith('FD'):
            rpin = pins.get('R') or pins.get('S')
            ce = pins.get('CE')
            if pin == 'D' and ce is not None and ce.val[p] == 0:
                continue
            if pin in ('D', 'CE') and rpin is not None and rpin.val[p] == 1:
                continue
        elif ref.startswith('RAMB'):
            ens = pa.ram_enables(pins, pin)
            if ens and all(e is not None and e.val[p] == 0 for e in ens):
                continue
        res.append(u)
    return res


pa.relevant_edges = relevant_edges
runpy.run_path(os.path.join(T, 'gen_xdc_full.py'), run_name='__main__')
