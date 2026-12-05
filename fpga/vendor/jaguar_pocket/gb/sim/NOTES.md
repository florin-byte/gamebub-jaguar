# GameBub shell regression (GB-292)

Run from the worktree root:

```sh
bash fpga/vendor/jaguar_pocket/gb/sim/check.sh
bash fpga/vendor/jaguar_pocket/gb/sim/run.sh bios +cycles=5000000
bash fpga/vendor/jaguar_pocket/gb/sim/run.sh bios +protocol_only
bash fpga/vendor/jaguar_pocket/gb/sim/run.sh bios +video_only
bash fpga/vendor/jaguar_pocket/gb/sim/run.sh game +load_bytes=16384 +cycles=5500000
```

Requires the same Linux tools and local BIOS/Tempest files as `netsim/regress`.
No BIOS or cartridge is preloaded or copied. The host writes file bytes through
`jaguar_gb_top`'s HostV0 interface, as quickly as `done` permits. The 16 KiB
chunk size, little-endian 32-bit file words and command sequence are taken
from the firmware sources cited in `tb_gb.sv`. SPI wire serialization itself is
outside this bench. Command completion remains asserted during response reads;
memory enable is removed combinationally on done.

The DUT is the real `jaguar_gb_top`, instantiated directly in `tb_gb`, with the
exact manifest defines plus `GAMEBUB_SPLIT_DQ`. The split model is a copy of
`netsim/sdram_model_v5032.sv` with independent write/read data and OE, eliminating
bidirectional bus resolution. Its SDRAM pipeline, memory addressing, masks and
protocol checks are unchanged. Every SDRAM write requires OE; overlap with the
model's read driver is fatal. All loaded halfwords are checked in the physical
SDRAM array against the input file before boot; checks never write that array.

The unmodified `netsim/regress/fingerprint.svh` observes the console's video
and audio outputs inside the shell, including sync/interlace outputs omitted
from the shell port list. `compare.py` ignores only absolute cycles and row 0;
frame numbers, video/audio hashes, counts and successive frame cycle deltas
(including the interval from row 0 to row 1) must match. It reports both full
rows on the first mismatch. There is no search, time warping or hash alignment.
Coverage requires 30 lit frames, successful host/EEPROM tests, OS seen, no queue
overflow, no lit pixels cropped, and three complete PPM captures across both scenarios.

The synthetic video test forces only console CE/blanking, with constant forces
for compatibility with Verilator 5.032. It checks all selected pixel positions
over a 5144-clock active line for CE periods 4 and 8. Normal regressions never
activate these forces. `+load_bytes=N` limits only the cartridge for short
loader calibration; acceptance always loads the complete local file.

Default runs stop at the reference frame count (BIOS 71, game 65), with a
250M-cycle watchdog. Loading through HostV0 takes longer than the old bench,
so a fixed 150M-cycle run would truncate coverage. `+cycles=N` provides short
bring-up runs; `+frames=N` overrides the stop count. The short runs intentionally
do not invoke the full acceptance comparator. Each invocation writes its
fingerprint, raster table and transcript in ignored `out/`. `check.sh` builds
once and runs both long scenarios concurrently. Generated builds stay in a
unique `/tmp/jaguar-gb292*` directory. `GB292_OBJ` can reuse a known current
binary during bring-up; remove/unset it after source changes.

EEPROM testing writes and reads all 2048 bytes using a nonuniform pattern,
then restores zeros to reproduce the golden bench's initial save contents.
It covers HostV0 save-file I/O, not console-initiated serial EEPROM writes or
firmware filesystem persistence. The protocol-only test also exercises all
four statuses, invalid commands/file IDs, run-before-setup, run-during-download,
load-while-running, halt, focus and a zero-length non-save read.

Raster measurements and PPM captures sample the shell outputs as the platform
does, before rising-edge updates. Fingerprints retain the legacy post-edge
sampling. `*.raster.csv` records native active widths/lines, shell active
widths/lines/pixel counts, selected mode and lit bounds for every frame.
PPMs contain the actual 320x240 `video_de` stream; unused pixels remain black.
The default capture frames are BIOS 45, game 45 and 60. These are boot-window
captures from the named scenarios; a cartridge scenario does not by itself
prove that the BIOS has handed control to the game. No scaler, LCD or 48 kHz
platform audio sampling is modeled; the hashes prove native audio events only.

## Controller table review

`JaguarCore.scala:55-68` builds `normal` from MSB to LSB. Both active slots use
the same mapping; inactive slots send zero. The actual consumer is
`rtl/upstream/jaguar.v:1008-1028` (right=0, left=1, down=2, up=3).

| Jaguar input | Bit | GameBub input |
| --- | ---: | --- |
| Right | 0 | Right or left analog X > 64 |
| Left | 1 | Left or left analog X < -64 |
| Down | 2 | Down or left analog Y > 64 |
| Up | 3 | Up or left analog Y < -64 |
| A | 4 | A |
| B | 5 | B |
| C | 6 | Y |
| Option | 7 | X or R2 |
| Pause | 8 | Start |
| 1, 2, 3 | 9, 10, 11 | Select + Up, X, Right |
| 4, 5, 6 | 12, 13, 14 | Select + Left, Y, A |
| 7, 8, 9 | 15, 16, 17 | Select + Down, B, R1 |
| 0, star, hash | 18, 19, 20 | Select + L1, Start, L2 |

Select suppresses the normal buttons while held. Bits 21..31 are zero.
Compared with `docs/07-input.md`, A/B/C/Pause and the keypad bit order agree.
The document's D-pad line says Up,Right,Left,Down; the live RTL says
Up,Down,Left,Right, agreeing with the Chisel code. The document's Option=Select
and proposed L/R keypad modifiers describe a Pocket mapping proposal; this
GameBub implementation uses Option=X/R2 and a Select layer. Hash requires L2
(external controller); it is unavailable on built-in handheld buttons. This
is a mapping limitation, not a swapped bit. The reference document is outside
GB-292's editable scope and remains unchanged.

## Shell correction

The original eight-clock minimum pixel spacing preserved all 643 native
CE events per line in the BIOS /2 mode, then cropped at pixel 320. Frame 45
showed only the left part of the logo at the right edge, with 1296 selected
lit pixels discarded. `jaguar.v:175-189` clamps its CE divider to /1 or /2
even when Tom programs slower pixels; the BIOS picture repeats at that CE.
The shell now spaces pixels by sixteen system clocks (quarter /1, halve /2),
covering the whole active window. The line's first pixel stays selected.

The loader calibration also corrected a bench address assumption: the SDRAM
controller's `ch2_add_ext` is CAS column bit 9 (`sdram_dual.sv:459`). BIOS uses
column bit 9 = 1; cartridge uses 0. Both file regions are compared in their
actual physical locations, without changing file bytes or memory contents.

## Cartridge reference

`netsim/regress/golden/game.fp` was recorded by the console bench (`netsim/tb_net.sv`), which sends one
halfword every 10 clocks while the load queue in `rtl/jaguar_top.sv` issues one every 32 (`LQ_GAP`) and holds
63: most of the cartridge is lost, and the bench does not look at `dbg_lq_ovf`. The picture is the same for
the 65 frames compared (the BIOS logo), the sound is not, from frame 29 on.

`gb/sim/golden/game.fp` is the same console bench run with a pace the queue follows (`+load_gap=34`, an option
added to `tb_net.sv` in the core's own repository), first 65 frames. The run through the shell, which loads
every byte and checks it in the SDRAM model, matches it in every frame: picture, sound, counts and frame
intervals. `check.sh` compares the cartridge scenario with this file.

Neither run reaches the game: all 65 frames are the BIOS logo with a cartridge present.
