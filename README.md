# Island Editor

An island editor for **Animal Crossing: New Horizons 3.0.3**: place items anywhere, move houses and shops, place bridges
and inclines, terraform and stack cliffs, and bring Slumber Island features to your main island.

> **Play offline and back up your save first.** Version 3.0.3 only.

## Download

All downloads are in one release, **[Island Editor](../../releases/latest)**: the same mod, *Gyroid's menu*, for each
platform. What's new is in the [changelog](CHANGELOG.md).

| Platform | Download | Install |
| --- | --- | --- |
| [Project Horizons](https://github.com/ProjectHorizons/Horizons) | **[Island-Editor-Project-Horizons.zip](../../releases/latest/download/Island-Editor-Project-Horizons.zip)** | Import the zip from the launcher's **Mods** row and turn it on |
| [Project Dodo](https://github.com/Nycolazs/ProjectDodo) | **[Island-Editor-Project-Dodo.zip](../../releases/latest/download/Island-Editor-Project-Dodo.zip)** | Import the zip from the launcher's **Mods** row and turn it on |
| Switch (Atmosphère), Eden, Ryujinx | **[Island-Editor-Switch.zip](../../releases/latest/download/Island-Editor-Switch.zip)** | Follow the zip's `README.txt` |

On PC you can also copy the zip's `gyroid` folder into the game folder's `mods/`.

## What it does

Two apps on the NookPhone, after the game's own:

- **Gyroid's menu**: the switches (trees, rugs, partitions, fences and terraforming anywhere, level 4 cliffs, instant
  bridges, the Slumber HUD), decorate any house, 1-bell bridges and inclines, unlock everything, and weather.
- **Island Editor**: Happy Home Paradise's outdoor editor on your island (needs HHP). The controls are in
  [the mod's README](recomp/gyroid/README.md).

### Mouse on PC

The island editor can be used with the mouse, but only in a Windows build of Horizons or Dodo that gives mods the mouse
(`game.captureMouse`). No official build has that yet. It is on these branches:

- Horizons: [`feat/mod-mouse`](https://github.com/nez1o/Horizons/tree/feat/mod-mouse)
- Dodo: [`feat/mod-mouse-dodo`](https://github.com/nez1o/ProjectDodo/tree/feat/mod-mouse-dodo)

Elsewhere the option isn't shown. The item list's middle-button scrolling and hand pointer, there and in the game's other
menus, need these branches as of 2026-12-28 (`game.hidePointer`).

## Playing with others

The editor changes islands, so it stays out of other people's. While you play with others, local or online, as
host or as visitor, every switch is off and both phone apps leave the phone. They come back once you play alone
again.

One thing stays on: since 3.0 the game takes away furniture it finds misplaced when an island loads (in water, or on
top of something it can't stand on). The mod skips that check, also with others, so nothing vanishes from your island.

## What's in this repository

| Folder | What it is |
| --- | --- |
| [`recomp/gyroid`](recomp/gyroid) | The Luau mod, the same for every platform |
| [`switch`](switch) | The loader that runs it on a Switch or in an emulator |
| [`source`](source) | The older exlaunch mod (v0.81), notes in [NOTES.md](NOTES.md) |
| [`tools`](tools) | Scripts for the game files and the releases (`make_releases.py` makes all three downloads) |

## The older exlaunch version (v0.81)

SlumberToggle, an [exlaunch](https://github.com/shadowninja108/exlaunch) code mod (build id `FF1D1C05670DB602`, game language
English), tested on Switch (Atmosphère), Eden and Ryujinx.

### Features

Each feature can be switched on or off from the **Gyroid's menu** phone app, the Island Designer app's
"Slumber settings" menu, or `sd:/slumbertoggle/toggles.txt` (re-read every second; log in `log.txt`).

The phone app, **Gyroid's menu**, opens its own screen: a scrollable list of every switch (D-pad / left stick
up and down, **A** switches, left / right sets off / on or changes the terraforming speed, **L** / **R**
page, **B** closes). If that screen can't be shown on your setup, the app falls back to the old talk menu
and `log.txt` says why.

| Switch | What it does |
| --- | --- |
| `slumber_dpad` | Slumber catalog and time/weather screen on the D-pad |
| `instant_bridges` | Bridges and inclines finish instantly |
| `trees_anywhere` | Plant trees anywhere |
| `outdoor_rugs`, `outdoor_partition_walls` | Rugs and partition walls outdoors |
| `level4_access` | Reach level-4 cliffs |
| `slumber_weather` | Pick sunny or rain/snow on your island from the Slumber time screen |
| `slumber_phone_app` | A "Gyroid's menu" NookPhone app with the settings screen (needs Nook Miles+) |
| `fast_terraform` | Cliff and water building plays fast (`terraform_speed=1..60`) |
| `slumber_hud` | Slumber's fence / helper / bag HUD and build modes (+) on your island |
| `island_editor` | Happy Home Paradise's outdoor editor on your island: place items anywhere, move houses and buildings, edit house exteriors, change a bridge's or incline's look with X in extra tabs of the house menu (needs HHP) |
| `unlock_all` | All phone apps, construction permits and HHP unlocks |
| `cliff_stack` | The cliff tool stacks a cliff on a flush edge, instantly, with solid walls |
| `slumber_terraform`, `terraform_near_trees` | Experimental, off by default |

### Install

It can no longer be downloaded: build it as below. Use it or the current version, not both.

- **Switch (Atmosphère):** copy `atmosphere/` to the root of the SD card.
- **Eden / yuzu-based:** right-click the game > *Open Mod Data Location*, and copy the mod folder in (it holds `exefs/` and `romfs/`).
- **Ryujinx:** right-click the game > *Open Mods Directory*, and copy the mod folder in.

If the game hangs on the loading screen in an emulator, check that the emulator's GDB stub / debugger is off.

Updating from v0.80 or older: also delete `atmosphere/exefs_patches/ACNH_MultiplayerDecorationUnlock` from the SD
card (emulators: the `ACNH_MultiplayerDecorationUnlock` mod folder). Releases no longer include it.

### Build

Needs [devkitPro](https://devkitpro.org/) with devkitA64 and Python 3.

```bash
./exlaunch.sh build        # -> deploy/subsdk8 + main.npdm
```

`source/program/main.cpp` holds the mod; `source/program/patches.inc` holds the instruction-word switches
(generated by `tools/gen_patches.py`); `offsets.hpp` lists the 3.0.3 addresses. `slumber_app.cpp` is the
Slumber app's screen; its font bitmaps (`app_font.inc`) come from `tools/gen_font.py` (needs Pillow and
the Inter font). The gyroid pixel art (`gyroid_sprite.inc`, used by the menu and the phone icon) comes from
`tools/gyroid_design.py` (or, automatically from any picture, `tools/gyroid_art.py`). Its animation frames for the
phone icon (`icon_frames.inc`) come from `tools/phone_icon.py --frames`; rerun that whenever the sprite or
icon changes, so frame 0 stays identical to the icon `build_romfs.py` writes.

The RomFS part (menu texts, event flow, phone icon, the HUD stage entry) is **not in this repository**, since
it is modified Nintendo game data. Build it from your own dump of the game:

```bash
pip install zstandard evfl
python tools/build_romfs.py <your RomFS dir> <your Player_ConstructionLicenseApp.bfevfl> <out romfs dir>
```

## Credits

- [exlaunch](https://github.com/shadowninja108/exlaunch) by shadowninja108 (GPL-2.0), the code-injection
  framework this mod is built on, and oss-rtld ([license](source/rtld/LICENSE.txt)).
- Atmosphère, as a reference.
- [Inter](https://rsms.me/inter) by Rasmus Andersson (SIL Open Font License 1.1), the font of the Slumber
  app screen (rendered to bitmaps in `app_font.inc`).
- The release zip also ships a third-party exefs patch, *ACNH_PlaceAnywhere*; all credit for it goes to its
  authors.

## License

GPL-2.0, see [LICENSE](LICENSE) (inherited from exlaunch). Animal Crossing is © Nintendo; this project
is not affiliated with Nintendo, and no game files are included.
