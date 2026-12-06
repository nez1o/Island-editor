# Gyroid (Luau) on the Switch

Runs Project Dodo's Luau mods, here the gyroid port of Island Editor (`../recomp/gyroid`), in the real game on a
Switch (Atmosphere) or in an emulator. **ACNH 3.0.3 only.**

It is an exlaunch module (`subsdk9`) holding the Luau VM and Project Dodo's modkit, the same mod runtime the PC
recomp has. The mods are compiled to Luau bytecode on the PC and built into the module.

## Install (release zip)

- **Switch (Atmosphere):** copy the `atmosphere` folder to the root of the SD card.
- **Emulators (Eden, Ryujinx):** copy the `Gyroid Lua` folder into the game's mod folder.
- **Use it instead of Island Editor, not with it:** remove Island Editor's `exefs/subsdk8` (or switch its mod off in
  the emulator). Both would change the same parts of the game. `main.npdm` is the same file in both.
- Back up your save first and play offline.

What the mods print goes to `sd:/modkit/log.txt` (and to an emulator's log).

## Build

Needs devkitPro (devkitA64), Python 3, zig (for the compiler tool), a Project Dodo checkout with the Luau modkit
(`../../ProjectDodo-preview`, Nycolazs/ProjectDodo#114) and Luau 0.748's source in `third_party/luau`.

1. The compiler: `zig c++ -O2 -std=c++17 -target x86_64-windows-gnu -I$L/Compiler/include -I$L/Ast/include
   -I$L/Common/include -I$L/Bytecode/include -o tools/luauc.exe tools/luauc.cpp $L/Compiler/src/*.cpp
   $L/Ast/src/*.cpp $L/Common/src/*.cpp $L/Bytecode/src/*.cpp` with `L=third_party/luau`.
2. The mods and libraries to bytecode: `python tools/pack.py pack-gyroid.json` (writes `module/source/program/files.s`).
3. `make` in `module/` (from a path without spaces). Out: `module/deploy/subsdk9` and `main.npdm`.

`tools/port_modkit.py` makes `module/source/modkit/modkit.cpp` from Project Dodo's `modkit/src/modkit.cpp` (no
threads, files or exceptions on the Switch); run it again when the modkit changes.

## How it works

- `source/program/host.cpp`: modkit's host. Guest addresses are the console's own; reading and writing checks the
  memory map; `game.call` and hooks go through `stubs.s` (1024 hook stubs, native calls with the vector registers).
  `onFrame` runs on the game's main thread, from its controller reads.
- Resource sizes: the game makes a heap for each RomFS file of the size its ResourceSizeTable gives, and that table
  has only a few hundred bytes to spare (a bigger one crashes the boot). So no table is shipped: `pack.py` measures
  what each of a mod's RomFS files can need (Project Dodo's formula) and the module answers the table's lookup with
  it, only ever raising the game's own size.
- `source/program/libc.cpp`: what newlib needs (locks, clocks) without libnx.
- Optional test presses: `sd:/modkit/input.txt` as the recomp's `NX_INPUT_SCRIPT` (`22:A:0.2;27:A:0.2`: seconds after
  the first controller read, a button, seconds held).
- `tools/hidden_run.ps1` runs an emulator on a desktop of its own (no window, no focus, below-normal priority).

Not yet on the Switch: mod settings and `game.data` are not saved between boots.

## Licenses

exlaunch and this module: GPL-2.0 (the repository's `LICENSE`). Luau: MIT (`module/source/luau/LICENSE.txt`).
Project Dodo's modkit and its acnh libraries, built in as bytecode: MIT (`module/source/modkit/LICENSE`).
