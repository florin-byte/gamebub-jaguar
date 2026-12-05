# Netlist / RTL comparison (GB-273)

Status: implementation draft; neither variant compiled successfully on the first
attempt. No equivalence or performance claim has been established.

Run from the repository root:

```sh
bash netsim/compare.sh 3000000
MONITORS=1 bash netsim/run-net.sh +cycles=200000
bash netsim/run-rtl.sh +bios=netsim/local/jagboot.rom +cycles=3000000 +trace=/tmp/bios.trace
bash netsim/run-net.sh +bios=netsim/local/jagboot.rom +cart=netsim/local/tempest2000.j64 +cycles=3000000 +trace=/tmp/cart.trace
```

Builds use unique directories under `${SCRATCH:-/tmp}`. Compiler output is in
`build.txt` in each build directory. Scripts stop if compilation fails.
Execution stays at the repository root for the CPU microcode paths. Plusarg
paths are relative to that root. No build cache is reused.

The common bench uses only DUT ports. The default stimulus sends the five-word
boot program through the BIOS loader. A real BIOS is preloaded into the SDRAM
model with the mapping from `sim/tb_jaguar_bios.sv`. Cartridge words are sent
through the cartridge loader with APF byte order. Loading consumes simulation
cycles: `+cycles` counts all cycles from startup, including the 50,000-cycle
initial wait and any loading. Allow approximately ten cycles per cartridge word
before expecting reset release.

The cumulative 64-bit FNV-1a checksum covers every requested output, including
the bidirectional SDRAM bus, sampled 1 ps after both clock edges. Each trace line
contains the completed clock cycle and checksum. Lines occur every 4096 cycles
and at the final cycle. Hash collisions are theoretically possible. Comparison
reports the first differing interval, not the exact cycle or signal.

All primitives currently use the supplied Xilinx UNISIM models; no custom models
have been written. `monitors.svh` is only a placeholder report task for the
MONITORS compile path.

Not verified: successful builds, primitive initialization and global-reset
semantics, SDRAM tristate equivalence, BIOS/cartridge operation, monitor inclusion,
and equivalence over three million cycles. No timing delays or timing violations
are compared by this functional netlist harness. No internal DUT state is compared.
Both variants use the existing behavioral SDRAM model and its limitations.

Performance: unavailable because both initial builds failed, before simulation.
Build diagnostics still require triage. The required local triage tool rejected
`/tmp/jaguar-net.8M8r9W/build.txt` as outside its allowed roots. The prescribed
Haiku / gpt-6-luna escalation is unavailable in the current session.
