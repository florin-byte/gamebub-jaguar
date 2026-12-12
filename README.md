# Atari Jaguar core for the Game Bub

This is an Atari Jaguar core for the [Game Bub](https://github.com/elipsitz/gamebub), loaded from the SD card. It
plays cartridge games.

It is not my core. The Jaguar itself comes from the MiSTer core
([Jaguar_MiSTer](https://github.com/MiSTer-devel/Jaguar_MiSTer)), which is built on Gregory Estrade's conversion of
the original Tom and Jerry chips, and I started from the Analogue Pocket port of it,
[openfpga-Jaguar](https://github.com/mmnbass/openfpga-Jaguar) by mmnbass. What I did is the port to the Game Bub and
the work to make it run correctly there. It is not an official Game Bub core.

**It runs on rev2 and, since v0.2.0, on rev4.** I have no rev4, so the rev4 build has not been run on a console;
the rev2 build is the one I play on.

**Firmware:** I run it on my [Retro Bub firmware](https://github.com/florin-byte/retrobub-firmware) v0.6.0. The
core's files follow the checks of the official Game Bub firmware (1.0.3 or newer) and the core uses nothing that only
my firmware has, so I think it works there too, but I have not tried it.

If you only want to play, take the zip from the [releases](../../releases), you don't need to build anything.

## What works

Tested on my rev2 console:

- Cartridge games as `.j64`, `.jag` or `.rom`, 1 MB to 4 MB.
- Sound.
- Saves. A game that saves on its cartridge keeps its save in a `.sav` file next to the game. It is written when
  you leave the game to the console's menu, so leave through the menu before you switch the console off.
- Reset from the menu.
- Two controllers.

Games I tested, all of them at least into the game: Alien vs Predator, Atari Karts, Attack of the Mutant Penguins,
Bubsy - Fractured Furry Tails, Cannon Fodder, Checkered Flag, Club Drive, Cybermorph, Defender 2000, Doom, Double
Dragon V, Dragon - The Bruce Lee Story, Evolution - Dino Dudes, Fever Pitch Soccer, Fight For Your Life, Flashback,
Flip Out, Hover Strike, I-War, International Sensible Soccer, Iron Soldier, Kasumi Ninja, Missile Command 3D, NBA Jam
TE, Pinball Fantasies, Pitfall - The Mayan Adventure, Power Drive Rally, Raiden, Rayman, Ruiner Pinball, Super
Burnout, Super Cross 3D, Syndicate, Tempest 2000, Theme Park, Trevor McFur in the Crescent Galaxy, Troy Aikman NFL
Football, Ultra Vortek, Val D'Isere Skiing & Snowboarding, White Men Can't Jump, Wolfenstein 3D, Zool 2, Zoop!


Not supported:

- Jaguar CD.
- Save states.
- The game does not pause when you open the menu, it keeps running under it. Pause the game first if it matters.

If a game does not work, please tell me which one and what happens.

## Install

1. Have the official Game Bub firmware 1.0.3 or newer (not tried by me), or
   [Retro Bub firmware](https://github.com/florin-byte/retrobub-firmware) v0.6.0 or newer.
2. Copy the folder from the zip to the SD card as `cores/Retro-Bub.Jaguar/` (`core.json`, `files.json`,
   `settings.json` and `jaguar-gamebub_rev2.bit`).
3. Put a Jaguar BIOS in the same folder, named `jagboot.rom` (128 KB). It is not included.
4. Put your games anywhere on the card, for example in `roms/jaguar/`. Start the core and pick a game.

## Buttons

| Jaguar | Game Bub |
| --- | --- |
| D-pad | D-pad or the left stick |
| A, B, C | A, B, Y |
| Option | X or R2 |
| Pause | Start |

The Jaguar pad also has a keypad of twelve keys. Hold Select and press:

| Keypad | Game Bub (with Select held) |
| --- | --- |
| 1, 2, 3 | Up, X, Right |
| 4, 5, 6 | Left, Y, A |
| 7, 8, 9 | Down, B, R |
| 0, \*, # | L, Start, L2 |

## Update v0.2.0 (12 Dec 2026)

- **A rev4 build.** Until now the core used 134 of the FPGA's 135 block RAMs and the rev4 menu needs three more.
  The two microcode tables of the 68000 were in block RAM; they are now in logic, which frees eight blocks. The core
  uses 126 block RAMs on rev2 and 129 on rev4. Nothing in the console's behaviour changes: the test bench gives the
  same frames as before, with the BIOS and with a game.
- New rev2 bitstream from the same sources.
- Both builds use the `-2` speed grade of the FPGA, which is the part on the boards.

## What is new compared with the Pocket core

The console inside is the same. The work was around it:

- **It is built for another FPGA and another tool**: a Xilinx Artix-7 with Vivado instead of the Pocket's Intel chip,
  and one SDRAM chip.
- **The memory path was reworked.** The Jaguar's RAM lives in the SDRAM chip, with a small cache in front of it, and
  the Jaguar's video chip was released to go on at a fixed time, whether the data had come or not. On this board it
  sometimes had not, and games crashed. Now the video chip is released when the data of its own read is really
  there: at once when the cache has it, later when it has to come from the chip.
- **The blitter reads its data safely.** With the cache, the blitter could take a word a moment too early and get
  part of the previous one. I saw it for the Z buffer of the destination. Reads made by the blitter now always wait
  for the whole word.
- **The cache fills only with the right word.** When the memory chip was late, a word could be stored in the cache
  under the wrong address.

I checked each of these in simulation against the real content of the memory, not only by looking at the picture.

## Building

You need Vivado (I use 2025.2), Python and a JDK for the Chisel part.

```
python scripts/rev2/make_vivado_bundle.py --core-class net.gamebub.core.jaguar.JaguarCore --name jaguar --target gamebub_rev2
```

writes the generated sources and constraints to `dist/vivado/jaguar-gamebub_rev2/`. My builds add two files to that
folder, `impl_directive.txt` with the one word `Explore` and `post_route_physopt.txt` with the one word `on` (the
optimization after routing), and run:

```
vivado -mode batch -source fpga/vendor/jaguar_pocket/gb/timing/build.tcl -tclargs dist/vivado/jaguar-gamebub_rev2 out jaguar
```

This is the direct flow of my other cores with one step added. The Jaguar here runs on a clock four times faster
than its own, and most of its registers load in one quarter of it only. The added step works out, from the netlist
being built, how many clocks each path really has, and tells Vivado.

For rev4 use `--target gamebub_rev4` and `jaguar-gamebub_rev4` in the two commands.

With `set_param general.maxThreads 8` before it, a build takes about 45 minutes. The released builds: rev2 setup
slack +0.039 ns, hold slack +0.058 ns, 126 of 135 block RAMs; rev4 setup slack +0.087 ns, hold slack +0.061 ns, 129
of 135. The margin is small, so a different Vivado version may need another try.

Where things are:

- `fpga/vendor/jaguar_pocket/` is the core. `ORIGIN.md` there says where it comes from. `rtl/upstream/` and
  `xilinx/upstream/` are the console and its memory controller, with my changes marked `GAMEBUB_` or `GB-` in the
  files; `xilinx/NOTES.md` has the details of the Vivado port.
- `fpga/vendor/jaguar_pocket/gb/` is the Game Bub side, `xilinx/gb_rdhs.sv` the part that releases the video chip
  when its data is there, `xilinx/blkcache.sv` the cache.
- `fpga/vendor/jaguar_pocket/netsim/` and `gb/sim/` are the test benches: the whole console against the content
  of a memory model, the blitter with a small test program (`netsim/gb304/`), the Game Bub side with the BIOS and
  a game. They need a BIOS and a game image in `netsim/local/`, which are not in the repository.

This repository is the Game Bub firmware and framework with my changes, like my other core repositories. The
firmware in it is the same as in
[retrobub-firmware](https://github.com/florin-byte/retrobub-firmware) v0.6.0.

## Thanks

To Gregory Estrade for turning the Jaguar's own chips into something an FPGA can build, to the MiSTer Jaguar core
contributors, to mmnbass for the Pocket port this started from, to Eli Lipsitz for the Game Bub and its framework,
and to everybody listed in [THIRD-PARTY.md](THIRD-PARTY.md).

No games and no BIOS are included.
