#!/usr/bin/env python3
"""Generate a big-endian 68000 ROM without an external assembler."""
import pathlib
import struct
import sys
rom = bytearray(131072)
# The code starts at 0x2000: the core patches the 68000's reads of the BIOS checksum branches at 0x136E and
# 0x19C6 (rtl/jaguar_top.sv, "K BIOS checksum branch"), which changed an opcode of this program.
pc = 0x2000

def emit(*words):
    global pc
    for w in words:
        struct.pack_into('>H', rom, pc, w & 0xffff)
        pc += 2

def lw(v):
    return v >> 16, v & 0xffff

def write(a, v):
    emit(0x23fc, *lw(v), *lw(a))  # MOVE.L #imm,(abs).L

def read(a):
    emit(0x2239, *lw(a))  # MOVE.L (abs).L,D1

def loop(n, body):
    emit(0x203c, *lw(n))  # MOVE.L #n,D0
    start = pc
    body()
    emit(0x5380, 0x6600)  # SUBQ.L #1,D0; BNE.W
    emit(start - pc)

def blit(base, z):
    for off, v in ((0, base), (4, 0x3028 | (0x40 if z else 0)),
                   (12, 0), (16, 0), (20, 0), (24, 0), (60, 0x10040),
                   (56, 0x01400008 | (0x10 if z else 0))):
        write(0xf02200 + off, v)
    # A blit of 32 phrases takes about 900 fast clocks; 2,000 empty iterations are a few hundred thousand.
    # The bench (probe.svh) reports a blit started while the previous one was still running.
    loop(2000, lambda: None)

struct.pack_into('>II', rom, 0, 0x2000, 0xe02000)
emit(0x46fc, 0x2700)  # mask interrupts
# MEMCON1 enables normal decoding (abus.mset); ROM high, reset ROM width,
# 16-bit CPU, DRAM speed 3. MEMCON2 selects 64-bit DRAM, 256 columns,
# big endian and high-word first, with refresh enabled.
emit(0x33fc, 0x1861, 0x00f0, 0x0000)
emit(0x33fc, 0x35cc, 0x00f0, 0x0002)
for base in (0x10000, 0x11000, 0x50000, 0x51000):
    for i in range(34):
        write(base + 8*i, 0x12340000 | (i*0x101 + 0x51))
        write(base + 8*i + 4, 0x56780000 | (i*0x103 + 0x29))
write(0x60000, 1)
# Measured at 2,414 CAS requests per million clocks (two per MOVE.L).
# 20,000 iterations keep this block hot beyond the 2**23-clock scan window.
loop(20000, lambda: read(0x10000))
for _ in range(2):
    for base in (0x10000, 0x11000):
        for i in range(34):
            read(base + 8*i)
write(0x60000, 2)
for base, z in ((0x10000, False), (0x11000, True), (0x50000, False), (0x51000, True)):
    blit(base, z)
write(0x60000, 3)
emit(0x60fe)
pathlib.Path(sys.argv[1]).write_bytes(rom)
print(f'GB304 ROM: {pc - 0x2000} bytes of code')
