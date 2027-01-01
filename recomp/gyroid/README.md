# Island Editor for Project Horizons (Luau)

Island Editor ported to [Project Horizons](https://github.com/ProjectHorizons/Horizons), the PC port of ACNH 3.0.3, as one Luau mod (`gyroid`).

## What's in it
Both phone apps come after the game's own apps in the NookPhone (none of the game's apps is replaced), each with its own tile and animated icon.
- **Gyroid's menu** (phone app): the island switches, decorate any house, unlock everything, and weather.
- **Island Editor** (phone app): the outdoor editor on the main island, items anywhere, move houses and shops, place, turn, resize and remove bridges, inclines and shops.
  - D-pad left opens the build menu.
  - Hold L and press - (keyboard: Q + Esc) for the help guide: every button, page by page. Left / right turns the page, B closes it. A button beside Turn Guide Off shows the keys. With the mouse: the middle button opens and closes it, click a leaf, an arrow or the cross, the wheel turns pages.
  - Hold L and press X (keyboard: Q + X) for the Camera & cursor panel; B closes it: Zoom (40-200%), Angle (10-85 degrees or top-down), Turning (Smooth, Snap 90, Snap 45), Cursor speed (50-300%), Furniture, Trees, Reset, Undo, Redo and Help guide. Your choices are kept.
  - Furniture and Trees (in that panel): the steps each is put down in: 1 tile, 1/2, 1/4, 1/8 or Anywhere. The game's own are 1/2 for furniture and 1 tile for trees. Two things still can't take the same half tile, unless one is on the other. Stumps count as trees; fences, flowers, bushes and buildings keep the game's grid. A tree off the grid is walked around, shaken and chopped where you see it; still one tree to a tile. Kept with the island by the mod, not in the game's save: without the mod, or pushed or turned by the player on foot, it is back on the game's half tile.
  - The right stick turns the camera left / right. On PC it also zooms when pushed up / down, and so does the mouse's wheel. With a menu open, nothing turns or zooms.
  - Furniture goes on top of any other: a chair on a table, a lantern on a log. An island has two layers, so nothing goes on top of what is itself on top of something, and a thing with others on it stays on the ground. It turns with them, though. A new one from the item list appears at the cursor, or on top of what is there. The list's "Other" tab has what the catalogue leaves out, wall furniture and posters too: they stand on the ground outdoors, and turn and move like the rest.
  - Hold L and press ZL to undo, ZR to redo (keyboard: Q + Z, Q + C): everything changed in the editor: furniture and fences, buildings, bridges and inclines, house exteriors, cliffs and water, villagers moved. Also in the Camera & cursor panel. 100 steps, until you leave the island.
  - D-pad right opens the item list: all of the catalogue that can stand outdoors, with a tab for rugs.
  - Put the hand on a villager and hold A to pick them up; they dangle from the hand, facing you, until you let go. Where you put them isn't saved: they walk on from there.
  - Mouse (option, only where the game's build gives mods the mouse): click to pick up and put down, or hold and drag. Drag from empty ground to select several. Hold the right button and move left / right to turn the camera: the faster, the further. Hold right and left and move up / down to tilt it. Double click it to reset the camera. While terraforming the right button takes away, and in the item list or the camera panel it closes them. In the item list the hand follows the mouse, a click opens a tab, the middle button scrolls, and the scroll bar can be dragged. In all of the game's menus (NookPhone, pockets, answers and so on) the game's hand follows the mouse too.
  - D-pad down turns terraforming on or off; + cycles Cliffs / Cliff corners / Waterscaping / Waterfall.
  - Cliffs: A raises a tile a level and Y lowers it (hold to paint). Cliffs stack right on each other's edges, up to level 4 with level-4 cliffs on; tall drops get full walls down to the ground, in one piece.
  - Cliff corners: A makes a cliff's outer corner round, Y (right click) square again. A stack's walls follow it down.
- **Rules**: trees, rugs, partitions, fences and terraforming anywhere, level 4, instant bridges, and the Slumber HUD.

## Playing with others
Gyroid changes islands, so it stays out of other people's. While you play with others, local or online, as host or as visitor, all of its switches are off and its two apps leave the phone. They come back once you play alone again. One thing stays on: the game's own check that takes away "misplaced" furniture when an island loads is skipped, also with others.

## Install
Import the release zip from the launcher's **Mods** row and turn it on. Or by hand:
1. Copy `gyroid/` (with its `romfs/`, see below) into the game folder's `mods/` folder.
2. In `config.ini`, under `[game]`, set `mods = gyroid`.

## romfs
The game files this mod uses (layouts, messages, icons and the Slumber HUD stage edit) aren't in git, like everywhere else in this repo. Copy `romfs/` from an installed copy of this mod, or build it from your own dump with the `tools/` scripts.
