# RTL frame regression

Run from the repository root with Verilator, a C++ toolchain, Python 3 and Bash:

```sh
bash netsim/regress/run.sh bios /tmp/bios.fp
bash netsim/regress/run.sh game /tmp/game.fp
bash netsim/regress/check.sh
bash netsim/regress/selftest.sh
EXTRA_VFLAGS='+define+INJECT +incdir+netsim/regress/inject_probe' \
  bash netsim/regress/run.sh bios /tmp/injected.fp
```

The BIOS and cartridge remain in `netsim/local/` and are never copied or embedded.
Each invocation builds once in a unique `${SCRATCH:-/tmp}` directory, using four
build workers. `check.sh` runs two scenarios concurrently, with at most eight
build workers in total. Build and simulation output stay in `build.txt` and
`run.txt` there; failures print the build path and at most 20 `%Error` lines.
Extra arguments after the output path are simulator plusargs; later arguments
can override the default cycle count. `EXTRA_VFLAGS` is split on whitespace;
paths containing whitespace are not supported in this variable. Deterministic
Verilator `--x-initial fast --x-assign fast` is used, without random stimulus.

## Fingerprint encoding

CSV, no header: `frame,cycle,video,active_pixels,lit_pixels,audio,audio_samples`.
Frames start at zero; cycles start at one. Hashes are 16 hexadecimal digits;
other columns are decimal. Sampling occurs 2 ps after each rising system clock.
Each rising `vblank` emits the preceding interval and starts a new one. Row zero
includes startup; the unfinished final interval is omitted. Blank frames are
retained. Only DUT ports are observed by the monitor.

Both hashes use unsigned 64-bit FNV-1a (offset `cbf29ce484222325`, prime
`100000001b3`, arithmetic modulo 2^64). Integers use little-endian byte order.
Video events encode byte `53`, the 8-byte count of `vid_ce` cycles since the
previous sync event, and one packed byte `{0,0,0,hblank,vblank,hs,vs,interlaced}`.
Every change of that packed state is recorded, even without `vid_ce`. Active
pixels encode byte `50`, then R, G, B, when `vid_ce && !hblank && !vblank`.
A lit pixel has at least one nonzero RGB component.
Audio events encode an 8-byte system-cycle delta then the two bytes of left
and two bytes of right. Changes on either channel create one stereo event.
Each interval also seeds both streams with their current sync/audio state;
`audio_samples` therefore includes one initial state event, even for silence.
Hashes, counts and timing origins restart every frame. At a boundary, the new
sync state and any simultaneous audio change belong to the new interval.

Comparison includes every column and row, including missing/extra rows. It
prints the first differing frame and both complete rows. The same comparator
is used by `check.sh` and `selftest.sh`; build/runtime failures cannot satisfy
the expected injected mismatch. Coverage requires at least 30 lit frames and
a final video hash different from the first lit frame.

## Injection probe

The probe forces `dut.jaguar_top.jaguar_inst.tom_inst.pix_inst.pd6`, the 24-bit
final RGB pipeline register, to `24'h123456` for one system-clock interval at
the first active lit pixel. This directly exercises a register in the video
path without changing RTL. Force starts 1 ps after a rising edge, before the
monitor samples, and releases at the same phase on the next rising edge.
The probe is compiled only with `INJECT`; the monitor has no internal references.

## Scope and limitations

These are RTL behavioral regressions, not hardware correctness or timing proofs.
They cover fixed boot sequences with no controller input, one local BIOS
and Tempest 2000, using the existing SDRAM model. They do not cover Jaguar CD,
all games, saves, interactive gameplay, routed netlists or analog audio quality.
Audio is observed as output changes, not at an assumed DAC rate. Unknown-state
hardware behavior is not modeled by deterministic two-state initialization.
FNV collisions remain theoretically possible; no image or sound is reconstructed.

## Measured coverage and runtime

Selected duration: 150,000,000 system cycles per scenario, including cartridge
loading. Initial 100,000,000-cycle calibration runs were insufficient:

| Scenario | Frames | Lit frames | First lit frame / end cycle | Build + run seconds |
| --- | ---: | ---: | --- | ---: |
| BIOS | 43 | 12 | 31 / 79,342,293 | 1883 |
| Game | 37 | 6 | 31 / 89,837,093 | 1958 |

The first lit frame has only 12 lit pixels. Starting video timing does not imply
that a lit image is already available. The extra 50 million cycles allow about
28 additional NTSC frames. Final baselines at 150,000,000 cycles:

| Scenario | Frames | Lit frames | Last completed frame end cycle | Build + run seconds |
| --- | ---: | ---: | ---: | ---: |
| BIOS | 71 | 40 | 148,415,973 | 2339 |
| Game | 65 | 34 | 148,284,053 | 2396 |

Both final video hashes differ from the first lit frame. The BIOS and game
baselines were generated concurrently from unchanged RTL. Acceptance measurements (wall time includes building):

| Command | Exit | Seconds | Result |
| --- | ---: | ---: | --- |
| `bash netsim/regress/check.sh` (first) | 0 | 2519 | Both scenarios identical |
| `bash netsim/regress/check.sh` (second, consecutive) | 0 | 2457 | Both scenarios identical |
| `bash netsim/regress/selftest.sh` | 0 | 2254 | BIOS frame 31 differs |

The injected frame 31 ends at cycle 79,342,293. Its video hash changes from
`5bffa80bc74e3fcb` to `17a74a55497f5123`; cycle, active/lit pixel counts and audio
remain identical. All other 70 frame rows match the BIOS baseline, also checking
that the hash reset prevents contamination of subsequent frames.

Legacy acceptance: `bash netsim/compare.sh 300000` passed, identical traces through
cycle 300000, 297 seconds wall time.
