Gyroid (Lua) for the Switch - v1.9
Animal Crossing: New Horizons 3.0.3 only.

Gyroid is the Luau port of Island Editor. This zip runs it on the Switch through a
small Lua loader (an exlaunch module, subsdk9, with the Luau VM and Project Horizons' modkit).

SWITCH (ATMOSPHERE)
1. Back up your save.
2. If Island Editor is installed, delete
   atmosphere/contents/01006F8002326000/exefs/subsdk8
   (Gyroid replaces it: both at once would change the same things).
3. Copy the "atmosphere" folder from this zip to the root of the SD card
   (merge it, replace the files).
4. Start the game and play offline.

EMULATORS (EDEN, RYUJINX)
1. Copy the "Gyroid Lua" folder into the game's mod folder
   (Eden: right-click the game > Open Mod Data Location).
2. Turn Island Editor's mod off.

NEW IN v1.9
(Tried in the PC versions of the mod; on the Switch only its start was tested,
in an emulator.)
- Removed: 1-bell bridges and inclines. Players who tested it reported that it
  interfered with the Wi-Fi connection (online play).
- Island editor: trees and stumps can be placed off the grid too. The Camera &
  cursor panel (hold L, press X) has a row for Furniture and one for Trees:
  1 tile, 1/2, 1/4, 1/8 or Anywhere.
- Island editor: buildings, bridges and inclines are highlighted only when the
  cursor is on them, and furniture where it really stands.
- Island editor: Undo, Redo and Help Guide are shown at the bottom with their
  buttons.
- Villagers you hold swing smoothly.
- Fixed: L on a thing with another on top went back and forth without end.

NEW IN v1.8
(Tried in the PC versions of the mod; on the Switch only its start was tested,
in an emulator.)
- All the menus are on crumpled paper, with torn edges, tape and stickers.
- Island editor: a help guide with every button. Hold L and press -, or pick
  Help guide in the Camera & cursor panel (hold L, press X).
- Fixed: thick blue fog over everything when the camera was turned to look
  south.

NEW IN v1.7
(Tried in the PC versions of the mod; on the Switch only its start was tested,
in an emulator.)
- Island editor: Placement, a new row in the Camera & cursor panel (hold L,
  press X). Put furniture down in steps of 1 tile, 1/2, 1/4, 1/8, or anywhere.
- Island editor: new terraforming tool, Cliff corners (+ picks it): A makes a
  cliff's outer corner round, Y square again.
- Tall cliffs have one smooth wall, without gaps, and no longer vanish when
  seen from afar or when their top is out of the picture.
- Raising and lowering cliffs no longer flickers.
- Fixed: after undo or redo of cliffs a tile could turn into a corner piece;
  some cliff shapes couldn't be raised or lowered.

NEW IN v1.6
(Tried in the PC versions of the mod; on the Switch only its start was tested,
in an emulator.)
- Island editor: the Camera & cursor panel opens with L + X now (hold L, press
  X). Pressing the right stick in no longer opens it.
- Island editor: the camera only turns while no menu is open.
- Island editor: a villager you hold dangles from the hand as a player does,
  faces you, and no longer turns or walks in the air.
- Fixed: picking up and putting down a building, bridge, incline or villager
  made its sound twice.

NEW IN v1.5
(Tried in the PC versions of the mod; on the Switch only its start was tested,
in an emulator.)
- Island editor: undo and redo for everything you change. Hold L and press ZL to
  undo, ZR to redo: furniture, fences, buildings, bridges, inclines, house
  exteriors, cliffs, water, waterfalls and villagers you moved. 100 steps, until
  you leave the island.
- Island editor: 118 items that were blank in the item list have a picture, and
  those without a name have one (in English). 18 items that can't be seen on the
  island are no longer offered.
- Island editor: something new from the item list makes the sound of furniture
  put down.
- Fixed: all sound stopped for a moment at each switch of the terraforming tool.
- Fixed: with fast terraforming on, filling a hole with the shovel was sped up
  too, and you ran much too fast for a while after terraforming.

NEW IN v1.4
(Played on a real Switch, in the author's own build of the same code. Not yet
tested with a second console.)
- Your island as it was: furniture on top of other furniture, and about 30
  items the game doesn't allow, are no longer taken away when the island loads.
  What the game already took isn't brought back: use the save from before it.
- What reaches over the edge of what it stands on is shown.
- Island editor: furniture goes on top of any other furniture (two layers). It
  turns with things on top of it.
- Island editor: L goes from the lower item to the one on top and back.
- Island editor: furniture from the item list appears at the cursor.
- Island editor: the item list's "Other" tab has what the catalogue leaves out,
  wall furniture and posters too. They stand on the ground outdoors.
- Furniture with things on top of it can be pushed and pulled, wall items too.

NEW IN v1.3
- Island editor: the item list (D-pad right) offers all of the catalogue that
  can stand outdoors, also without Happy
  Home Paradise's own unlocks, and has a tab for rugs.
- Island editor: Happy Home Paradise's tutorial screens no longer come up.
- Island editor: you go up into the air as it opens and land as it closes.
- Island editor: less work each frame around bridges, inclines and buildings.
- Island editor: the right stick only turns the camera. Zoom is in the Camera &
  cursor panel (press the right stick in).

NEW IN v1.2 (since v0.5; the version is now the same on every platform)
(Played on a real Switch: the island loads and the island editor works. The new
features below were each tried in the PC version of the mod.)
- 2026-12-25: fixed the game stopping at the start on a real Switch (error
  2021-0008). v0.4, v0.5 and the first v1.2 download have that fault.
- Island editor: the camera goes up and down with cliffs and bridges.
- Island editor: villagers are picked up with the editor's own hand, with their
  animation and sounds.
- Island editor: D-pad left opens the build menu, not the game's Season menu.
- Island editor: the hand stays on the cursor over a building, and no longer
  jumps up and down near the edge of a house or shop.
- Island editor: a building picked up again right after a drop no longer sends
  the cursor out to sea.
- Items placed with the island editor or NHSE stay where you put them (e.g.
  furniture in water): the island no longer removes them when it loads.
- Moved furniture is solid again once the island editor closes.
- Moved bridges and inclines can be walked onto again (they got a house's shape).
- Turning the "Slumber phone app" off now lasts only until the game restarts
  (there is no settings page on the Switch to bring the app back).

NOTES
- Playing with others: Gyroid changes islands, so it stays out of other people's.
  While you play with others, local or online, as host or as visitor, all of its
  switches are off and its two apps leave the phone. They come back once you
  play alone again.
- Gyroid's menu and Island Editor each have their own app on the NookPhone,
  after the game's apps.
- Gyroid's settings are kept between restarts: they are saved when the game
  saves, in sd:/modkit/data/ on the SD card.
- Tested on a real Switch: the phone apps, saved settings, terraforming,
  waterscaping and waterfalls.
- A Switch leaves the game less memory than an emulator, so at the boot the loader
  makes two of the game's heaps smaller to give the mods 96 MB of room. To change
  that, put a number of MB in sd:/modkit/memory.txt (0 turns it off).
- What the mods print goes to sd:/modkit/log.txt on the SD card.
- Source: github.com/nez1o/Island-editor, folder switch/.
