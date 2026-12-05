# Jaguar synthesis trial sources (GB-271)

Target: Vivado 2025.2, `xc7a100tcsg324-2`, top `jaguar_top`.
This is a cartridge-only synthesis trial, not a GameBub integration.

## Source set

Read the paths in `xilinx/files.f` in order, from the repository root. Read
`.sv` files as SystemVerilog and `.v` files as Verilog. Set the include directory
`rtl/upstream` and the defines `NO_JAGUAR_CD`, `POCKET_JERRY_WDATA_V3`,
`POCKET_DRAMINIT`, and `FAST_CLOCK`. Do not define `SIMULATION` or `verilator3`.

`FAST_CLOCK` selects the rising-edge variants of the 54 `sys_clk` blocks in Tom,
Jerry, and `jaguar_common` that otherwise use the falling edge (half-cycle paths).
MiSTer defines it in `Jaguar.sv`; the Pocket project does not. With it, the frame
regression and the rising-edge pin trace (`+trace_posedge`) are identical for the
BIOS and Tempest 2000 over 150M cycles, and the trial build goes from 7647 to 336
failing endpoints (GB-288). Not tested on hardware.

`GAMEBUB_BLIT_STROBE_P2` and `GAMEBUB_BLIT_WD_REG` (GB-289, both in `Tom/blit.v`) deal with the
paths that stayed single-cycle after `FAST_CLOCK`. The first loads the blitter's
transparent-latch models (`srcd2`, `dstd`, the address, flag and mask registers) in the
third quarter of the console cycle instead of the last one, so the console-clock
registers that read them (`stdata`, `addressi`, `blita`) have two fast clocks instead of
one; `tlw` itself is unchanged (moving it globally stops the console). The second puts one
fast-clock register on the blitter's write data before it is merged into Tom's data bus;
`d5` keeps loading on every fast clock (gating it by quarter breaks the console). With
both, frames and the rising-edge pin trace are identical for the BIOS and Tempest 2000
over 150M cycles, and the phase analysis of the trial build leaves 131 single-cycle pairs
on 32 endpoints, at most 0.282 ns short (before: 2296 pairs on 120 endpoints, 0.652 ns).
Blits that read the destination are barely exercised by these two runs. Not tested on
hardware.

The manifest expands `rtl/jaguar_pocket.qip` and its nested console QIPs,
replaces the VHDL memory implementation, drops the Butch/CD sources, and adds
the three fx68k files required by `jaguar.v` (also listed in
`tools/lint-jaguar.sh`). There are no target/platform files or simulation
models. The top source is `rtl/jaguar_top.sv`.

`bash xilinx/lint-xilinx.sh` uses this exact manifest, plus
`xilinx/oddr_lint_stub.sv`. The latter is an intentionally empty black box for
lint only: NEVER add it to Vivado; Vivado must resolve its own UNISIM `ODDR`.
Verilator lint does not prove synthesis, BRAM mapping, timing, or hardware
behavior. Vivado is deliberately not run by this task.

## Replacements

| Original | Xilinx source | Change |
| --- | --- | --- |
| Altera `altsyncram` instances | `xilinx/altsyncram.sv` | Synchronous inferred block RAM; one write process per port; optional additional output register. |
| `rtl/upstream/mem/bram.vhd` | `xilinx/bram.sv` | SV `spram`, `spram_sz`, `dpram`, `dpram_dif`, `dpram_n`, `dpram_difclk`, preserving generic and positional port order. |
| `altddio_out` in SDRAM | `xilinx/altddio_out.sv` | 7-series `ODDR`, SAME_EDGE, D1=0 / D2=1 for the live instance; inverted forwarded SDRAM clock. |
| `rtl/blkcache.sv` | `xilinx/blkcache.sv` | Explicit `enable_a/b` and `cs_a/b` tied high on both RAM instances. |
| `rtl/upstream/mem/sdram_dual.sv` | `xilinx/upstream/mem/sdram_dual.sv` | Same explicit control connections on four RAM instances. |
| `rtl/upstream/nuked-68k/68k.v` | `xilinx/upstream/nuked-68k/68k.v` | `ramstyle="M10K"` becomes `ram_style="block"`; microcode filenames become root-relative paths. |

The original sources remain unchanged. The SV wrappers have explicit inputs;
the live callers supply all inputs, avoiding reliance on VHDL defaults.
`spram_sz.enable` remains intentionally unused, matching its VHDL implementation
(which selects BYPASS rather than connecting enable).

## Memory behavior and limits

The `altsyncram` replacement implements the configurations actually used here:
equal-width whole-word single/true dual-port RAM, clocks selected by
`address_reg_b`, input clock enables, and unregistered or clocked outputs.
Unregistered output means one synchronous array read; CLOCK0/CLOCK1 output
registers add a second stage. Writes occur on the input clock edge. Thus
`aba032a`, `ab8016a`, `ab8616a`, and `rd64x32` retain their extra output stage;
the EEPROM backing RAM and VHDL replacement RAMs have one read stage.
The simulation-only models are not a latency reference for synthesis.

The live single-port line/CLUT RAMs explicitly request same-port new data.
The EEPROM RAM and VHDL wrappers are also write-first. The generic Altera
replacement uses read-first storage plus registered same-port forwarding so
that mixed-port OLD_DATA (the register file `rd64x32`) returns pre-write data
on the reading port while the writing port returns its own new data. The
register-file caller already suppresses duplicate same-address port-A writes.

Mixed-port DONT_CARE results remain unspecified: RTL may show old data, while
hardware may show unknown data. Simultaneous writes to the same address are
undefined and must be avoided by the caller. Independent-clock read/write
collisions are also undefined. No collision priority is invented.

The VHDL replacement true-dual-port RAMs preserve same-port write-first
behavior, enable holds, zero power-up array contents, and asynchronous `cs`
output masking to all ones. Mixed-width wrappers use narrow lanes with the
low lane at the low address; only power-of-two integral width ratios and
equal total capacities are supported. All live instances have equal widths.
`dpram_n.size` must be set to a positive depth when instantiated.
Initialization filenames in these replacements denote hexadecimal readmemh
files, not Altera MIF syntax; no live RAM supplies an initialization filename.

The Altera replacement is a design-specific subset, not a full megafunction
emulator. Async clear, address stalls, ECC, partial byte enables, and other
uninstantiated parameter combinations are not implemented. All live clears
and stalls are tied inactive, enables are full-word, and read enables are high.
The DDR wrapper supports the live constant data/OE/reset configuration;
synchronous set/clear and registered OE configurations are not emulated.

Actual BRAM inference, the read-first/forwarding mapping and resource use
still require inspection in Claude's Vivado trial. No post-synthesis memory
collision or timing equivalence has been established.

## ROM contents

The MIF references found by text search are inside block comments, not live
ROM megafunctions. No ROM is left without content:

| ROM | Live source | Initialized addresses |
| --- | --- | --- |
| GPU/DSP microcode (`mcode.mif`) | `rtl/upstream/jaguar_common/ra6032a.v` | 0..63; JERRY selects DSP-specific words. |
| Jerry waveform (`sinerom.mif`) | `rtl/upstream/Jerry/raa016a.v` | 0..1023. |
| CRY red (`cry_r.mif`) | `rtl/upstream/Tom/ra8008a.v` | 0..255. |
| CRY green (`cry_g.mif`) | `rtl/upstream/Tom/ra8008b.v` | 0..255, including whitespace in the first 16 address literals. |
| CRY blue (`cry_b.mif`) | `rtl/upstream/Tom/ra8008c.v` | 0..255. |

These are active inline initializers and synchronous reads, independent of
SIMULATION. WARNING defaults to zero; retain that default to keep the ROMs
read-only. Nuked-68k additionally loads the existing `68k_ucode.txt` and
`68k_ncode.txt` binary text files from `rtl/upstream/nuked-68k/`; the Xilinx copy
fixes the original basename-only paths. Run synthesis from the repository
root so those paths resolve.

## Verilog-2001 review

Manual/static inspection of the manifest's `.v` sources found no functions
without begin/end, parameters without defaults, or single-number unpacked
array declarations (`ram[1024]`) of the kinds highlighted in the brief.
Do not change original files merely to address these hypothetical issues.
This is not a Vivado parser certification. Specific review points:

- `rtl/upstream/jaguar_common/ra6032a.v:107`: unpacked ROM word followed by
  a bit select, `rom_blk[a_r][26:0]`; retain unless Vivado rejects it.
- `rtl/upstream/Jerry/raa016a.v:1070`: same pattern on the waveform ROM.
- `rtl/upstream/Tom/ra8008a.v:280`, `rtl/upstream/Tom/ra8008b.v:278`,
  `rtl/upstream/Tom/ra8008c.v:278`: same pattern on CRY ROM reads.
- `rtl/upstream/Tom/ra8008b.v:18`: legal whitespace in an unsized based
  address literal (`'h 0`); do not mistake this for missing ROM content.
- `rtl/upstream/nuked-68k/68k.v:575` and `:576`: Altera-only RAM attributes;
  the manifest uses the Xilinx copy with corrected attributes.
- `rtl/upstream/nuked-68k/68k.v:1108` and `:1109`: basename-only ROM paths;
  the manifest uses the Xilinx copy with corrected paths.

## Top ports and clocks

The following inventory is for the three required defines, including
POCKET_DRAMINIT (`sr_ext` exists). Width 1 means a scalar.

| Port | Direction | Width |
| --- | --- | --- |
| `clk_sys` | input | 1 |
| `clk_ram` | input | 1 |
| `pll_locked` | input | 1 |
| `reset` | input | 1 |
| `sr_ext` | input | 1 |
| `cart_wr` | input | 1 |
| `cart_addr` | input | [24:0] |
| `cart_data` | input | [15:0] |
| `bios_wr` | input | 1 |
| `bios_addr` | input | [24:0] |
| `bios_data` | input | [15:0] |
| `download_active` | input | 1 |
| `dram_a` | output | [12:0] |
| `dram_ba` | output | [1:0] |
| `dram_dq` | inout | [15:0] |
| `dram_dqm` | output | [1:0] |
| `dram_clk` | output | 1 |
| `dram_cke` | output | 1 |
| `dram_ras_n` | output | 1 |
| `dram_cas_n` | output | 1 |
| `dram_we_n` | output | 1 |
| `vga_r` | output | [7:0] |
| `vga_g` | output | [7:0] |
| `vga_b` | output | [7:0] |
| `vga_hs` | output | 1 |
| `vga_vs` | output | 1 |
| `hblank` | output | 1 |
| `vblank` | output | 1 |
| `vid_ce` | output | 1 |
| `interlaced` | output | 1 |
| `aud_l` | output | [15:0] |
| `aud_r` | output | [15:0] |
| `joystick_0` | input | [31:0] |
| `joystick_1` | input | [31:0] |
| `cache_a_sel` | input | [2:0] |
| `cache_b_sel` | input | [2:0] |
| `cache_c_sel` | input | [2:0] |
| `cache_d_sel` | input | [2:0] |
| `sram_cache_en` | input | 1 |
| `sram_bist_en` | input | 1 |
| `sram_a` | output | [16:0] |
| `sram_dq` | inout | [15:0] |
| `sram_oe_n` | output | 1 |
| `sram_we_n` | output | 1 |
| `sram_ub_n` | output | 1 |
| `sram_lb_n` | output | 1 |
| `save_wr` | input | 1 |
| `save_waddr` | input | [9:0] |
| `save_wdata` | input | [15:0] |
| `save_raddr` | input | [9:0] |
| `save_rdata` | output | [15:0] |
| `dbg_os_seen` | output | 1 |
| `dbg_vf_done` | output | 1 |
| `dbg_bios_diff` | output | [15:0] |
| `dbg_cart_diff` | output | [15:0] |
| `dbg_lq_ovf` | output | 1 |
| `dbg_rom_maxlat` | output | [7:0] |
| `dbg_rom_mincyc` | output | [7:0] |
| `dbg_rom_late` | output | [15:0] |
| `dbg_rd` | output | 1 |
| `dbg_rd_region` | output | [4:0] |
| `dbg_stall` | output | 1 |
| `dbg_cache_a` | output | [2:0] |
| `dbg_cache_b` | output | [2:0] |
| `dbg_cached_blocks` | output | [31:0] |
| `dbg_reassign` | output | [7:0] |
| `dbg_cache_c` | output | [2:0] |
| `dbg_cache_d` | output | [2:0] |
| `dbg_sram_disabled` | output | 1 |
| `dbg_sram_hits` | output | [15:0] |
| `dbg_sram_fallbacks` | output | [15:0] |
| `dbg_sram_qmax` | output | [3:0] |
| `dbg_sram_bist_done` | output | 1 |
| `dbg_sram_bist_err` | output | [15:0] |
| `dbg_sram_bist_w2` | output | [15:0] |

`clk_sys` and `clk_ram` are the two external clocks. The top source documents
both as 106.363636 MHz, with clk_ram the same net exposed separately for
clarity. No PLL or clock generator is supplied here. `pll_locked` qualifies
reset; `sr_ext` is a clk_ram-domain SDRAM self-refresh request, not a clock.
The SDRAM ODDR uses clk_ram and drives `dram_clk`. Console video/audio and
save RAM are in clk_sys or its clock-enable domains. Additional CPU/internal
clock nets already present in the console RTL are not new top-level inputs.
Do not assume asynchronous clk_sys/clk_ram operation is validated. Timing and
I/O constraints are outside GB-271.

References for the implementation style:
[AMD UG901 memory inference](https://docs.amd.com/r/2025.2-English/ug901-vivado-synthesis/Memory-Inference-Capabilities),
[AMD UG953 ODDR](https://docs.amd.com/r/2023.2-English/ug953-vivado-7series-libraries/ODDR),
and [Altera embedded memory parameter documentation](https://docs.altera.com/r/docs/849316/25.1/embedded-memory-user-guide-agilextm-3-fpgas-and-socs/ram-and-rom-manual-parameter-settings).

`GAMEBUB_CACHE_SLOTS` (GB-289, `xilinx/blkcache.sv`) is the number of 64 KB slots of the block cache:
8 as upstream, 4 or 2; the memories shrink with it. The build uses 4, because the GameBub platform
keeps two frame memories in block RAM (about 83 tiles at 352x240 in the Saturn build) and the core
with 8 slots takes 85.5 on its own; with 4 it takes 52.5. On the BIOS and Tempest 2000 start, 28 % of
Tom's reads stall with 4 slots against 12-13 % with 8, and every frame is identical. Heavy games are
not measured.
