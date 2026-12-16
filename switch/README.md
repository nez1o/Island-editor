# Gyroid (Luau) on the Switch

Runs [Project Horizons](https://github.com/ProjectHorizons/Horizons)' Luau mods, here the gyroid port of Island Editor (`../recomp/gyroid`), in the real game on a
Switch (Atmosphere) or in an emulator. **ACNH 3.0.3 only.**

It is an exlaunch module (`subsdk9`) holding the Luau VM and Project Horizons' modkit, the same mod runtime the PC
port has. The mods are compiled to Luau bytecode on the PC, into `romfs/modkit/mods.bin`.

## Install (release zip)

- **Switch (Atmosphere):** copy the `atmosphere` folder to the root of the SD card.
- **Emulators (Eden, Ryujinx):** copy the `Gyroid Lua` folder into the game's mod folder.
- **Use it instead of Island Editor, not with it:** remove Island Editor's `exefs/subsdk8` (or switch its mod off in
  the emulator). Both would change the same parts of the game. `main.npdm` is the same file in both.
- Back up your save first and play offline.

What the mods print goes to `sd:/modkit/log.txt` (and to an emulator's log).

## Build

Needs devkitPro (devkitA64), Python 3, zig (for the compiler tool), a Project Horizons checkout
(`../../Horizons`) and Luau 0.748's source in `third_party/luau`.

1. The compiler: `zig c++ -O2 -std=c++17 -target x86_64-windows-gnu -I$L/Compiler/include -I$L/Ast/include
   -I$L/Common/include -I$L/Bytecode/include -o tools/luauc.exe tools/luauc.cpp $L/Compiler/src/*.cpp
   $L/Ast/src/*.cpp $L/Common/src/*.cpp $L/Bytecode/src/*.cpp` with `L=third_party/luau`. On Linux or macOS, build `tools/luauc` the
   same way with `g++` (no `-target`).
2. The mods and libraries to bytecode: `python tools/pack.py pack-gyroid.json` (writes `module/romfs/modkit/mods.bin`
   and `module/source/program/files.s`).
3. `make` in `module/` (from a path without spaces; on Windows from devkitPro's own MSYS2 shell). Out:
   `module/deploy/subsdk9` and `main.npdm`. The mod is these two in `exefs/`, and in `romfs/`: `modkit/mods.bin` and
   the mods' own RomFS files.
4. The release zip: `python tools/make_zip.py <out.zip> release/README.txt module/deploy <gyroid's romfs> [YYYY-MM-DD]`.

The same inputs give the same files, byte for byte, wherever they are built: the module leaves the build folder's path
out and links its sources in sorted order, and the zip gives every entry one date. The inputs that are not in this
repository: the Horizons checkout's `modkit/lib` and `modkit/acnh` (lua-switch-v0.5 used upstream `main` as of
2026-12-15, with `types-3.0.3.luau` from 4fb343f), gyroid's `romfs/` (game data, never committed) and `luauc` (Luau
0.748).

`tools/port_modkit.py` makes `module/source/modkit/modkit.cpp` from Project Horizons' `modkit/src/modkit.cpp` (no
threads, files or exceptions on the Switch); run it again when the modkit changes.

## How it works

- `source/program/host.cpp`: modkit's host. Guest addresses are the console's own; reading and writing checks the
  memory map; `game.call` and hooks go through `stubs.s` (1024 hook stubs, native calls with the vector registers).
  `onFrame` runs on the game's main thread, from its controller reads.
- Resource sizes: the game makes a heap for each RomFS file of the size its ResourceSizeTable gives, and that table
  has only a few hundred bytes to spare (a bigger one crashes the boot). So no table is shipped: `pack.py` measures
  what each of a mod's RomFS files can need (Project Horizons' formula) and the module answers the table's lookup with
  it, only ever raising the game's own size.
- Memory: the game gives its heap all the memory the code leaves, so whatever the module takes, the game loses (32 MB
  of module memory crashed a Switch's boot: AppStaticHeap, a fixed 2015 MB, no longer fit in the task heap cOthers).
  So the module is small (about 1.7 MB, like Island Editor's), its bytecode is a RomFS file, and Lua's memory comes
  from what cOthers keeps spare, only as Lua uses it and leaving 2 MB. The mods load once the game has made its heaps,
  at the boot, if there are 12 MB to spare.
- More room: a Switch gives the game about 112 MB less than an emulator, so cOthers keeps only about 26 MB (138 MB in
  Eden), too little for gyroid's screens. So where cOthers would keep less than 96 MB, the module makes AppStaticHeap
  and the game's resource heap in it (ResUnitMgr, 1153 MB, of which an island used 297 MB) smaller by the difference
  (at most 256 MB). `sd:/modkit/memory.txt` sets the MB instead (0: the game's own sizes).
- The log, `sd:/modkit/log.txt`: until the first frame each line is written at once (a crash at the boot keeps them);
  then a thread of the module's writes them once a second, as one write can take the SD card 0.4 s. A slow frame is
  logged with the mods' share of it and the slowest hook.
- `source/program/libc.cpp`: what newlib needs (locks, clocks) without libnx.
- Optional test presses: `sd:/modkit/input.txt` as the recomp's `NX_INPUT_SCRIPT` (`22:A:0.2;27:A:0.2`: seconds after
  the first controller read, a button, seconds held).
- `tools/hidden_run.ps1` runs an emulator on a desktop of its own (no window, no focus, below-normal priority).
- Each mod's `game.data` is kept in `sd:/modkit/data/<mod>.json`, written when the game saves.

Not yet on the Switch: mod settings (there is no settings page; each setting is its default).

## Licenses

exlaunch and this module: GPL-2.0 (the repository's `LICENSE`). Luau: MIT (`module/source/luau/LICENSE.txt`).
Project Horizons' modkit and its acnh libraries, built in as bytecode: MIT (`module/source/modkit/LICENSE`).
