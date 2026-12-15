# The Island Editor's phone app icon for the Luau port (recomp/gyroid/phoneapps.luau): pixel art in the style of the
# Gyroid's menu icon (32x32 cells of 4 px, the game's brown ink round the figure), a palm-tree island with a pencil
# that scribbles while the palm sways, drawn over the app's sea-teal tile by the module. FRAMES pictures of 0.2 s, as
# the gyroid's hop. Writes 128x128 PNGs <out>_<n>.png; Project Dodo's modkit/tools/icon.py makes each the game's icon
# file:
#   python tools/editor_app_icon.py island_editor
#   python <ProjectDodo>/modkit/tools/icon.py island_editor_<n>.png <romfs> <mod folder> IslandEditorApp_<n>
import sys
from PIL import Image

INK = (76, 60, 51, 255)            # the outline colour of the game's phone icons (#4C3C33)
SAND, SAND_SHADE = (250, 232, 170, 255), (232, 204, 132, 255)
GRASS, GRASS_SHADE = (132, 206, 96, 255), (96, 172, 76, 255)
TRUNK, TRUNK_SHADE = (178, 122, 74, 255), (146, 96, 58, 255)
LEAF, LEAF_SHADE = (104, 190, 84, 255), (70, 150, 66, 255)
PENCIL, PENCIL_SHADE = (252, 206, 72, 255), (232, 170, 48, 255)
ERASER, BAND = (242, 150, 160, 255), (214, 214, 204, 255)
WOOD, LEAD = (250, 226, 186, 255), INK
CELLS, PX = 32, 4
FRAMES = 8
SWAY = [0, 0, 1, 1, 0, 0, -1, -1]       # the fronds, cells right
SCRIBBLE = [0, -1, -2, -1, 0, -1, -2, -1]  # the pencil, cells right: two strokes a loop

FRONDS = [
    "....LLLL.....LLLL...",
    "..LLLLLLL...LLLLLLL.",
    ".LLLDDLLLL.LLLLDDLLL",
    "LLD....DLLLLLD....DL",
    "LD......LLLLL......D",
    "D.....LLLDLDLLL.....",
    "....LLLD..L..DLLL...",
    "...LLD.........DLL..",
    "...LD............DL.",
    "...D..............D.",
]


def draw(frame=0):
    grid = [[None] * CELLS for _ in range(CELLS)]
    sway, scribble = SWAY[frame % FRAMES], SCRIBBLE[frame % FRAMES]

    def put(x, y, c):
        if 0 <= x < CELLS and 0 <= y < CELLS:
            grid[y][x] = c

    # the island: a flat sand oval with grass on top
    for y in range(20, 29):
        for x in range(CELLS):
            dx, dy = (x - 14.5) / 12.5, (y - 21.5) / 6.5
            if dy >= -0.25 and dx * dx + dy * dy <= 1:
                put(x, y, SAND_SHADE if y >= 26 else SAND)
    for y in range(19, 24):
        for x in range(CELLS):
            dx, dy = (x - 13.5) / 8.5, (y - 21.6) / 2.6
            if dx * dx + dy * dy <= 1:
                put(x, y, GRASS_SHADE if y == 23 else GRASS)

    # the palm: a trunk leaning right as it rises (its top bends with the sway), fronds at its top
    for y in range(9, 21):
        x = 10 + (20 - y) * 3 // 11 + (sway if y < 12 else 0)
        put(x, y, TRUNK)
        put(x + 1, y, TRUNK_SHADE if y % 3 == 0 else TRUNK)
    for r, row in enumerate(FRONDS):
        for c, ch in enumerate(row):
            if ch != ".":
                put(c + 2 + sway, r + 3, LEAF if ch == "L" else LEAF_SHADE)

    # the pencil: from the top right down to its point, moving along as it writes
    for t in range(13):
        x, y = 28 - t + scribble, 5 + t
        if t < 2:
            colours = (ERASER, ERASER)
        elif t == 2:
            colours = (BAND, BAND)
        elif t < 10:
            colours = (PENCIL, PENCIL_SHADE)
        elif t < 12:
            colours = (WOOD, WOOD)
        else:
            colours = (LEAD, LEAD)
        put(x, y, colours[0])
        if t < 12:
            put(x + 1, y, colours[1])
            put(x, y + 1, colours[0] if t < 11 else colours[1])

    # the ink: every empty cell beside the figure (8 ways) is outline, as round the gyroid
    out = [row[:] for row in grid]
    for y in range(CELLS):
        for x in range(CELLS):
            if grid[y][x] is None and any(
                0 <= x + dx < CELLS and 0 <= y + dy < CELLS and grid[y + dy][x + dx] not in (None, INK)
                for dx in (-1, 0, 1) for dy in (-1, 0, 1)
            ):
                out[y][x] = INK

    img = Image.new("RGBA", (CELLS * PX, CELLS * PX), (0, 0, 0, 0))
    for y in range(CELLS):
        for x in range(CELLS):
            if out[y][x]:
                img.paste(out[y][x], (x * PX, y * PX, (x + 1) * PX, (y + 1) * PX))
    return img


if __name__ == "__main__":
    base = sys.argv[1] if len(sys.argv) > 1 else "island_editor"
    for n in range(FRAMES):
        draw(n).save(f"{base}_{n}.png")
