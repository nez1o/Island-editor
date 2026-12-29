# Changelog

The Luau mod (`recomp/gyroid`). Horizons, Dodo and Switch get the same version, all in one release.

## 1.3 (2026-12-28)

Download: [Island Editor v1.3](https://github.com/nez1o/Island-editor/releases/tag/v1.3), one file for each platform.

Island editor:
- The item list (D-pad right) offers all of the catalogue that can stand outdoors, also without Happy Home
  Paradise's own unlocks, and has a tab for rugs.
- Happy Home Paradise's tutorial screens no longer come up on the island.
- You go up into the air as the editor opens, and land with an animation as it closes.
- Bridges, inclines and buildings: less work each frame, felt most on a Switch.
- Switch: the right stick only turns the camera. Zoom is in the Camera & cursor panel.

Mouse (Windows builds that give mods the mouse, see the README):
- In the item list the game's hand follows the mouse in every direction, and a click opens a tab.
- The middle button scrolls the list, as in a web browser. The right button closes it.
- The pointer is exact while the island is shown curved.

Playing with others:
- As before, everything is off while you play with others. New: what another player's own build of the mod sends is
  not obeyed either, so it can't edit your island through this one.

## 1.2.1 (2026-12-25)

Replaced by 1.3.

Playing with others:
- When another player on the island opens the island editor, you no longer turn invisible on your own screen.

## 1.2 (2026-12-24)

Replaced by 1.2.1.

Island editor:
- The camera goes up and down with cliffs and bridges.
- Villagers are picked up with the editor's own hand, with their animation and sounds.
- D-pad left opens the build menu, never the game's Season menu.
- The hand stays on the cursor over a building, and no longer jumps near the edge of a house or shop.
- A building picked up again right after a drop no longer sends the cursor out to sea.
- Moved furniture is solid again once the editor closes, and moved bridges and inclines can be walked onto again.
- Mouse support, off by default, on Windows builds of Horizons or Dodo that give mods the mouse (see the README).

Switch:
- 2026-12-25: the download was replaced. The first one stopped at the start on a real Switch (error 2021-0008), as
  its `main.npdm` lacked 7 services the game uses. Switch 0.4 and 0.5 have the same fault.

Island:
- Items placed with the editor or NHSE stay where you put them when the island loads.

## Before 1.2

| Version | Release |
| --- | --- |
| Horizons 1.1 | no longer available |
| Switch 0.5 (the same mod as Horizons 1.1) | removed: it could stop at the start on a real Switch ([source](https://github.com/nez1o/Island-editor/tree/lua-switch-v0.5)) |
| Switch 0.4 | removed: it could stop at the start on a real Switch ([source](https://github.com/nez1o/Island-editor/tree/lua-switch-v0.4)) |
| The older exlaunch mod, 0.81 | no longer available |
