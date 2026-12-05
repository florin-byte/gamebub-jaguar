# Atari Jaguar core, vendored

- Origin: `mmnbass/openfpga-Jaguar` (Analogue Pocket port of the MiSTer Jaguar core), commit `99d73a6`,
  GPL-2.0-or-later.
- Changed for Vivado and for GameBub in GB-271 .. GB-291; see `xilinx/NOTES.md`. `xilinx/files.f` is the
  source list and names the defines the build needs.
- `gb/` is the GameBub boundary (`jaguar_gb_top.sv`); the Chisel side is
  `fpga/src/main/scala/net/gamebub/core/jaguar`.
- `netsim/local/` (BIOS and game images for the benches) is not part of the repository.
