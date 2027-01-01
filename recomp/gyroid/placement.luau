-- Where furniture can be put in the island editor, in steps: a whole tile, half a tile (the game's own), a quarter, an
-- eighth, or anywhere. Chosen in the camera's panel (camera.luau), kept as "editorPlacement"; for trees apart, "editorTrees".
-- The furniture in the hand follows the cursor freely; as it is put down (0x137ddd0) the game takes the cells nearest to
-- the place it is given (a cell is 5, half a tile; 0x137e698) and puts the furniture in their middle. Here that place is
-- first set to the step chosen, for the fit test (0x137e7e0) and the drop alike; and what is put down stands that far
-- from its cells' middle: never more than half a cell, so the cells it takes are the nearest there are. The game's save has
-- cells only, so how far is kept here, for each cell (game.data's "finePlaces", with the island's save), and is given
-- back to the furniture as the game makes it again. Turned, or put back by undo, it keeps its place; pushed or turned by
-- the player on foot it goes back to its cells' middle, as the game puts it there.
-- The others on the island are told (sync.luau); who comes later is told all of it by the island's own console.
-- Trees too, which are no actors of their own: the game has them in whole tiles, and draws each as a unit of FgActorMulti
-- (0x120 a piece: its item, matrix, cell, place), its fruit as further ones of the same cell. 0x10cc92c makes the matrix of
-- the place, as one is made (0x10c74a0) and as it moves; there it is put as far off as kept here. What one bumps into is
-- asked for cell by cell (0x840544), and told to 0x83f250 as a round place: that one is put off as much.
-- ACNH 3.0.3.
local acnh = require("@acnh")

local STEPS = { 10, 5, 2.5, 1.25, 0 } -- a tile is 10; 0: anywhere
local NAMES = { "1 tile", "1/2 tile", "1/4 tile", "1/8 tile", "Anywhere" }
local GAMES, GAMES_TREES = 2, 1 -- the game's own steps

return function(state, ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    local GRAB, DROP, FITS, FOOTPRINT, MOVE, BACK = 0x137d8f0, 0x137ddd0, 0x137e7e0, 0x137e698, 0x1375430, 0x13ea1d0
    local BODY, POSITION, EDITED, CELL_X, CELL_Z, LAYER = 0x68, 0x278, 0x900, 0x2c8, 0x2cc, 0x2d0
    local STANDS, TURN_R, TURN_L = 0, 3, 4 -- of EDITED
    local SET_PLACE = 0x100 -- the body's virtual the drop puts it in its place with
    local AT, AT_LAYER = 8, 0x18 -- of where it is put
    local ITEM_CELLS = 0x267f02c -- (an item, its cells from its own: + 0x10 to + 0x20)
    local CELL, UNIT = 5, 40 -- places are kept in fortieths: the steps are whole numbers of them
    local FARTHEST = CELL / 2 * UNIT + 1
    local PLACES = 14 -- the message (sync.luau): { u8 how many, 0, then each: u16 x + layer, u16 z, u16 item, s8 x, s8 z }
    -- (a tree's x and z by halves: it can be a whole cell off the middle of its tile)
    local PER_MESSAGE = 9
    -- this port's own choices: places looked after a frame; seconds an item isn't there before its place is forgotten,
    -- until a newcomer is told, and until a change is
    local A_FRAME, FORGET, NEWCOMER, SETTLED = 12, 5, 3, 0.3

    local function chosen()
        local s = state.value("editorPlacement")
        return if STEPS[s] then s else GAMES
    end
    local function chosenTrees()
        local s = state.value("editorTrees")
        return if STEPS[s] then s else GAMES_TREES
    end
    function ed.placement(trees) -- for the panel
        return NAMES[if trees then chosenTrees() else chosen()]
    end
    function ed.stepPlacement(d, trees)
        local now = if trees then chosenTrees() else chosen()
        state.set(if trees then "editorTrees" else "editorPlacement", math.clamp(now + d, 1, #STEPS))
    end

    -- ---- the places kept: "layer x z" -> { layer, x, z, item, how far along x, along z (fortieths) } -----------------

    local TREE_FARTHEST = CELL * UNIT + 1
    local PLANTS_GOT, ROW_KIND = 0x4abbc68, 0xc -- what grows: FgMainParam, ids from 60000
    local TREES = {} -- (crc32 of the kind's name; saplings and what they grow to are of the same kind)
    for _, kind in { 0x8c7669d7, 0x19d651c, 0x38ed6330, 0xbe011278, 0x9710a621, 0x1649a46f, 0xc2d344d6, -- TreeOak, TreeFruit,
        -- TreeCedar, TreePalm, TreeBamboo, TreeMoney, TreeEasterEgg; and the stumps of Oak, Cedar, Palm, Bamboo:
        0x351163c5, 0xb1b7a4c3, 0xc79666bb, 0x39274460 } do
        TREES[kind] = true
    end
    local treeKnown = {}
    local function isTree(id)
        local is = treeKnown[id]
        if is == nil then
            local items = ptr(ptr(game.base + PLANTS_GOT))
            local rows = if items ~= 0 then ptr(items + 0x1e0) else 0
            if rows == 0 then
                return false
            end
            local i = id - mem.read("u16", items + 0x1f8)
            local row = if i >= 0 and i < mem.read("u32", items + 0x1d8) then ptr(rows + i * 8) else 0
            is = row ~= 0 and TREES[mem.read("u32", row + ROW_KIND)] == true
            treeKnown[id] = is
        end
        return is
    end
    local function farthest(id)
        return if isTree(id) then TREE_FARTHEST else FARTHEST
    end

    local visited = {} -- on someone else's island: only while there
    local applied = {} -- key -> the handle of the furniture that has been put there
    local missing = {} -- key -> since when its item isn't there
    -- (the game may put it in its cells' middle once more a moment after, what turned on something, or take it along with
    -- what it stands on: looked at each frame for WATCH seconds) key -> { layer, x, z, how far x, z, since }
    local watched, WATCH = {}, 0.5
    local changed, changedAt = {}, 0 -- keys the others are to be told of
    local function places()
        if not state.ownIsland() then
            return visited
        end
        local kept = game.data.finePlaces
        if not kept then
            kept = {}
            game.data.finePlaces = kept
        end
        return kept
    end
    local function keyOf(c)
        return `{c.layer} {c.x} {c.z}`
    end
    local function cellOf(actor)
        return { layer = mem.read("u32", actor + LAYER), x = mem.read("s32", actor + CELL_X), z = mem.read("s32", actor + CELL_Z) }
    end

    local itemBytes, cellsOf, vec, rect = mem.alloc(0x10), mem.alloc(0x40), mem.alloc(0x10), mem.alloc(0x30)
    local function middleOf(c, item) -- x, z
        mem.write("u32", itemBytes, item[1])
        mem.write("u32", itemBytes + 4, item[2])
        game.call(game.base + ITEM_CELLS, "v(pp)", itemBytes, cellsOf)
        return (c.x + (mem.read("s32", cellsOf + 0x10) + mem.read("s32", cellsOf + 0x20) + 1) / 2) * CELL,
            (c.z + (mem.read("s32", cellsOf + 0x14) + mem.read("s32", cellsOf + 0x24) + 1) / 2) * CELL
    end
    -- What stands on something goes along with it: the game keeps which (+0x2d4) and where on it, as that one is turned
    -- (+0x2d8 x, +0x2e0 z; 0x13788dc fills it as the thing is put there), and puts it back there each frame
    local STANDS_ON, ON_X, ON_Z, YAW, WHOLE = 0x2d4, 0x2d8, 0x2e0, 0x2b4, 2 ^ 32
    local function put(actor, body, x, z)
        local under, its = ed.furnitureBody(mem.read("u32", actor + STANDS_ON))
        if under ~= 0 then
            local at = readVec(its + POSITION)
            local a = mem.read("u32", its + YAW) / WHOLE * 2 * math.pi
            local c, s, dx, dz = math.cos(a), math.sin(a), x - at.x, z - at.z
            mem.write("f32", actor + ON_X, dx * c - dz * s)
            mem.write("f32", actor + ON_Z, dx * s + dz * c)
        end
        local at = readVec(body + POSITION)
        if math.abs(at.x - x) + math.abs(at.z - z) > 0.001 then
            writeVec(vec, vector.create(x, at.y, z))
            game.call(ptr(ptr(body) + SET_PLACE), "v(pp)", body, vec)
        end
    end
    -- The editor's highlight goes on the cells; where it has to go for what stands off them, or is in the hand:
    -- the cells' middle -> { x, z, its key and how far, or since when }
    local standing, carried, FRESH = {}, {}, 0.1
    local treeCarried = nil -- { x, z, when }: a tree's place in the hand; the game's square is up to a tile behind
    local function spot(x, z)
        return math.floor(x * 2 + 0.5) * 100000 + math.floor(z * 2 + 0.5)
    end
    function ed.fineSquare(x, z) -- for a highlight with its middle there: x, z, or nil where it is right
        local at = spot(x, z)
        local c = carried[at]
        if c and os.clock() - c[3] < FRESH then
            return c[1], c[2]
        end
        c = treeCarried
        if c and os.clock() - c[3] < FRESH and math.abs(x - c[1]) < 2 * CELL + 1 and math.abs(z - c[2]) < 2 * CELL + 1 then
            return c[1], c[2]
        end
        local s = standing[at]
        if s then
            local p = places()[s[3]]
            if p and p[5] == s[4] and p[6] == s[5] then
                return s[1], s[2]
            end
            standing[at] = nil
        end
        return nil
    end

    -- ---- trees -------------------------------------------------------------------------------------------------------

    local MATRIX, MAKE, BUMPS = 0x10cc92c, 0x10c74a0, 0x83f250
    local UNITS, UNIT_SIZE, UNITS_USED, UNITS_MOST = 0x278, 0x120, 0x46790, 1000 -- of FgActorMulti
    local UNIT_X, UNIT_Z, UNIT_AT, GONE, UNIT_KIND = 0xb0, 0xb4, 0xb8, 4, 0xfc -- of a unit
    local trunks = {} -- a tile's middle -> { how far x, z, key }: the trees off it
    local treeUnit, lookedFor = {}, 0 -- key -> its unit; when any was last looked for
    local function treePlace(unit)
        local all = places()
        if next(all) == nil then
            return nil
        end
        local p = all[`0 {mem.read("s32", unit + UNIT_X)} {mem.read("s32", unit + UNIT_Z)}`]
        return if p and isTree(p[4]) then p else nil
    end
    local function shift(unit, x, z)
        mem.write("f32", unit + UNIT_AT, mem.read("f32", unit + UNIT_AT) + x)
        mem.write("f32", unit + UNIT_AT + 8, mem.read("f32", unit + UNIT_AT + 8) + z)
    end
    local making = game.scope()
    game.hook(game.base + MAKE, "p(ppp)", function(original, multi, record, matrix)
        return making:with(true, original, multi, record, matrix)
    end)
    game.hook(game.base + MATRIX, "v(p)", function(original, unit)
        local p = treePlace(unit)
        -- (made, its place is the game's own; later only what the game puts right in the middle again is)
        if p and (making:get() or mem.read("f32", unit + UNIT_AT) == (p[2] + 1) * CELL
            and mem.read("f32", unit + UNIT_AT + 8) == (p[3] + 1) * CELL) then
            shift(unit, p[5] / UNIT, p[6] / UNIT)
        end
        original(unit)
    end)
    -- Whoever stands in the tree's own tile (two cells each way) it takes for caught in it, and only nudges out. Off its tile's
    -- middle a trunk has others' room in its tile: there it is the plain push, as from without.
    local IN_TILE, pushing = 0x83ee80, false
    game.hook(game.base + IN_TILE, "b(pp)", function(original, a, b)
        if pushing then
            pushing = false
            return false
        end
        return original(a, b)
    end)
    game.hook(game.base + BUMPS, "b(ffppupp)", function(original, high, wide, body, at, flags, mask, more)
        local t = next(trunks) and trunks[spot(mem.read("f32", at), mem.read("f32", at + 8))]
        local p = t and places()[t[3]]
        if not p or p[5] ~= t[1] or p[6] ~= t[2] then
            return original(high, wide, body, at, flags, mask, more)
        end
        local wasX, wasZ = mem.read("f32", at), mem.read("f32", at + 8)
        local x, z = wasX + t[1] / UNIT, wasZ + t[2] / UNIT
        mem.write("f32", at, x)
        mem.write("f32", at + 8, z)
        local dx, dz = mem.read("f32", body + 8) - x, mem.read("f32", body + 0x10) - z
        pushing = dx * dx + dz * dz > high * high
        local r = original(high, wide, body, at, flags, mask, more)
        pushing = false
        mem.write("f32", at, wasX)
        mem.write("f32", at + 8, wasZ)
        return r
    end)
    -- On foot a tree is shaken (0x23dfbf0 looks for one ahead, and tells where to stand; 0x23e02d0 goes there) from where the
    -- player is to its tile. By one that is off it, the player is put as far back for as long as that looks, so all
    -- of it is as at any tree; and a tile whose tree stands elsewhere is not shaken.
    -- The same for the axe (0x237b738 aims, and keeps where it hits and where the player stands, in thousandths).
    local PICK, GO_TO, AXE, BODY, BODY_X, BODY_Z, BODY_TURN = 0x23dfbf0, 0x23e02d0, 0x237b738, 0x68, 0x278, 0x280, 0x2b4
    local AXE_X, AXE_Z = { 0x1900, 0x190a }, { 0x1906, 0x1910 }
    local AHEAD, REACH = 8, 7.5 -- (the game looks that far ahead: 8.125, the axe 7.5)
    local function treeBy(body) -- the tree off its tile whose trunk is ahead; or whether its tile is
        local turn = mem.read("u32", body + BODY_TURN) / 0x100000000 * 2 * math.pi
        local x = mem.read("f32", body + BODY_X) + math.sin(turn) * AHEAD
        local z = mem.read("f32", body + BODY_Z) + math.cos(turn) * AHEAD
        local best, bestAt, tile = nil, REACH * REACH, false
        for _, t in trunks do
            local p = places()[t[3]]
            if p then
                local mx, mz = (p[2] + 1) * CELL, (p[3] + 1) * CELL
                local dx, dz = mx + t[1] / UNIT - x, mz + t[2] / UNIT - z
                local d = dx * dx + dz * dz
                if d < bestAt then
                    best, bestAt = t, d
                end
                tile = tile or (mx - x) * (mx - x) + (mz - z) * (mz - z) < REACH * REACH
            end
        end
        return best, tile
    end
    local function putBack(body, dx, dz, original, ...)
        mem.write("f32", body + BODY_X, mem.read("f32", body + BODY_X) - dx)
        mem.write("f32", body + BODY_Z, mem.read("f32", body + BODY_Z) - dz)
        local r = original(...)
        mem.write("f32", body + BODY_X, mem.read("f32", body + BODY_X) + dx)
        mem.write("f32", body + BODY_Z, mem.read("f32", body + BODY_Z) + dz)
        return r
    end
    game.hook(game.base + PICK, "i(pi)", function(original, player, a)
        local body = if next(trunks) then ptr(player + BODY) else 0
        if body == 0 then
            return original(player, a)
        end
        local t, tile = treeBy(body)
        if t then
            return putBack(body, t[1] / UNIT, t[2] / UNIT, original, player, a)
        end
        return if tile then 1 else original(player, a) -- (1: nothing to shake)
    end)
    game.hook(game.base + AXE, "v(p)", function(original, player)
        local body = if next(trunks) then ptr(player + BODY) else 0
        local t = if body ~= 0 then treeBy(body) else nil
        if not t then
            return original(player)
        end
        putBack(body, t[1] / UNIT, t[2] / UNIT, original, player)
        for i, x in AXE_X do
            mem.write("s32", player + x, mem.read("s32", player + x) + t[1] * 1000 // UNIT)
            mem.write("s32", player + AXE_Z[i], mem.read("s32", player + AXE_Z[i]) + t[2] * 1000 // UNIT)
        end
        return nil
    end)
    game.hook(game.base + GO_TO, "b(ppp)", function(original, player, goal, out)
        local key = if next(trunks) then `0 {mem.read("u8", goal) // 2 * 2} {mem.read("u8", goal + 1) // 2 * 2}` else nil
        local p = key and places()[key]
        local body = if p and isTree(p[4]) then ptr(player + BODY) else 0
        if body == 0 then
            return original(player, goal, out)
        end
        local dx, dz = p[5] / UNIT, p[6] / UNIT
        local r = putBack(body, dx, dz, original, player, goal, out)
        if out ~= 0 then
            mem.write("f32", out, mem.read("f32", out) + dx)
            mem.write("f32", out + 8, mem.read("f32", out + 8) + dz)
        end
        return r
    end)
    local function eachUnit(c, f) -- those of a cell
        for _, a in acnh.actors("FgActorMulti") do
            local first = a._address + UNITS
            for n = 0, math.min(mem.read("u32", a._address + UNITS_USED), UNITS_MOST) - 1 do
                local u = first + n * UNIT_SIZE
                if mem.read("s32", u + UNIT_X) == c.x and mem.read("s32", u + UNIT_Z) == c.z and mem.read("u32", u + UNIT_KIND) ~= GONE then
                    f(u)
                end
            end
        end
    end
    local function showTree(p, key, id, now) -- the tree there, if it is drawn now, has its place, its fruit with it
        local mx, mz = (p.x + 1) * CELL, (p.z + 1) * CELL
        local x, z = mx + p[5] / UNIT, mz + p[6] / UNIT
        local where = spot(mx, mz)
        if p[5] == 0 and p[6] == 0 then
            trunks[where], standing[where] = nil, nil
        else
            trunks[where], standing[where] = { p[5], p[6], key }, { x, z, key, p[5], p[6] }
        end
        local u = treeUnit[key]
        if not u or mem.read("s32", u + UNIT_X) ~= p.x or mem.read("s32", u + UNIT_Z) ~= p.z or mem.read("u16", u) ~= id then
            u = nil
            treeUnit[key] = nil
            if now then
                eachUnit(p, function(one)
                    u = if mem.read("u16", one) == id then one else u
                end)
                treeUnit[key] = u
            end
        end
        if not u then
            return
        end
        local dx, dz = x - mem.read("f32", u + UNIT_AT), z - mem.read("f32", u + UNIT_AT + 8)
        if math.abs(dx) + math.abs(dz) > 0.01 and math.abs(dx) <= 2 * CELL and math.abs(dz) <= 2 * CELL then
            eachUnit(p, function(one)
                shift(one, dx, dz)
                game.call(game.base + MATRIX, "v(p)", one)
            end)
        end
    end

    local function show(p, key, item) -- the furniture there, if there is any now, has its place
        if isTree(item[1] % 0x10000) then
            showTree(p, key, item[1] % 0x10000, true)
            return
        end
        local h = ed.furnitureIn(p)
        local actor, body = ed.furnitureBody(h)
        if actor == 0 or mem.read("u32", actor + EDITED) ~= STANDS then
            return
        end
        applied[key] = h
        local x, z = middleOf(p, item)
        put(actor, body, x + p[5] / UNIT, z + p[6] / UNIT)
        standing[spot(x, z)] = { x + p[5] / UNIT, z + p[6] / UNIT, key, p[5], p[6] }
    end
    -- What is in this cell stands so far from its cells' middle (0, 0: in it)
    local function setPlace(c, x, z, tell, always)
        local key, all = keyOf(c), places()
        local item = ed.itemIn(c)
        local was = all[key]
        missing[key], applied[key] = nil, nil
        if x == 0 and z == 0 or not item then
            all[key] = nil
        else
            all[key] = { c.layer, c.x, c.z, item[1] % 0x10000, x, z }
        end
        if tell and (was or all[key]) then
            changed[key], changedAt = c, os.clock()
        end
        watched[key] = nil
        if item and (was or all[key] or always) then
            watched[key] = { layer = c.layer, x = c.x, z = c.z, [5] = x, [6] = z, item = item[1], since = os.clock() }
            show(watched[key], key, item)
        end
    end

    -- For undo.luau: how far what is in this cell stands from its middle, { x, z } or nil; and back to that
    function ed.finePlace(c)
        local p = places()[keyOf(c)]
        return if p then { p[5], p[6] } else nil
    end
    function ed.setFinePlace(c, fine)
        setPlace(c, if fine then fine[1] else 0, if fine then fine[2] else 0, true, true)
    end

    -- ---- taken and put down ------------------------------------------------------------------------------------------

    local function editing()
        return ed.layout() ~= 0 and ed.map() and not ed.isQuiet()
    end
    local function nearest(actor, at) -- where the step chosen has it: x, z
        local x, z = mem.read("f32", at + AT), mem.read("f32", at + AT + 8)
        local step = STEPS[chosen()]
        if step == 0 or mem.read("u32", at + AT_LAYER) > 1 then
            return x, z
        end
        game.call(game.base + FOOTPRINT, "v(ppp)", actor, rect, at)
        local fromX = (mem.read("s32", rect + 0x20) - mem.read("s32", rect + 0x10) + 1) * CELL / 2
        local fromZ = (mem.read("s32", rect + 0x24) - mem.read("s32", rect + 0x14) + 1) * CELL / 2
        return fromX + step * math.floor((x - fromX) / step + 0.5), fromZ + step * math.floor((z - fromZ) / step + 0.5)
    end
    local function with(at, x, z, f, ...) -- done with that place, which is then as it was
        local wasX, wasZ = mem.read("u32", at + AT), mem.read("u32", at + AT + 8)
        mem.write("f32", at + AT, x)
        mem.write("f32", at + AT + 8, z)
        local r = f(...)
        mem.write("u32", at + AT, wasX)
        mem.write("u32", at + AT + 8, wasZ)
        return r
    end

    -- The editor is about to change a cell (undo.luau), which has this item, or nil. A tree in the hand is no actor: the layout
    -- has its item, and where the hand is; it goes in the free tile nearest to that, and stands as far off its middle
    -- as the step chosen has it, a cell at most. Of several at once each keeps how far it stood off.
    local HELD_KIND, TREE_HELD, HELD_TREE, HAND_X, HAND_Z, DRAGS = 0x738, 6, 0x780, 0xa3c, 0xa44, 4
    local HOLDER = 0x720 -- of the layout: what it has selected or holds
    local taken, landed, takenAt = {}, {}, 0 -- trees of several, off their middles: { cell, id, x, z }; cells filled since
    local function treeStep(v, middle) -- how far off the middle, in fortieths
        local step = STEPS[chosenTrees()]
        local off = math.clamp(v - middle, -CELL, CELL)
        if step > CELL then
            return 0
        elseif step > 0 then
            off = step * math.floor(off / step + 0.5)
        end
        return math.floor(math.clamp(off, -CELL, CELL) * UNIT / 2 + 0.5) * 2
    end
    local function treeInHand(layout) -- its item, or nil
        if mem.read("u32", layout + HELD_KIND) == TREE_HELD and ed.editState() == DRAGS then
            local item = mem.read("u32", layout + HELD_TREE)
            return if isTree(item % 0x10000) then item else nil
        end
        return nil
    end
    -- (The game counts whole tiles from where the tree was, and steps back towards there where the hand isn't a quarter
    -- past the next: given the middle of the tile under the hand, it takes that one.)
    local PUT_DOWN = 0x13ebb40
    local function overTile(holder, at, original, ...)
        if holder == 0 or at == 0 or not ed.map() or mem.read("u32", holder + HELD_KIND - HOLDER) ~= TREE_HELD
            or not isTree(mem.read("u16", holder + HELD_TREE - HOLDER)) then
            return original(holder, ...)
        end
        local x, z = mem.read("f32", at + AT), mem.read("f32", at + AT + 8)
        return with(at, (x // (2 * CELL) + 0.5) * 2 * CELL, (z // (2 * CELL) + 0.5) * 2 * CELL, original, holder, ...)
    end
    ed.overTile = overTile -- (editor.luau: whether it fits there)
    game.hook(game.base + PUT_DOWN, "u(plllllll)", function(original, holder, at, ...)
        return overTile(holder, at, original, at, ...)
    end)
    function ed.treeCell(c, item)
        -- (the others have a tree's going down from the game's own request, so it is quiet: sync.luau)
        if c.layer ~= 0 or ed.undoing or ed.layout() == 0 or not ed.map() then
            return
        end
        local key, all = keyOf(c), places()
        if item then
            local p = all[key]
            if p and isTree(item[1] % 0x10000) then
                table.insert(taken, { c, p[4], p[5], p[6] })
                takenAt = os.clock()
                all[key], watched[key], treeUnit[key] = nil, nil, nil
                changed[key], changedAt = c, takenAt
            end
            return
        end
        local layout = ed.layout()
        local held = treeInHand(layout)
        if held then
            table.clear(taken)
            local x = treeStep(mem.read("f32", layout + HAND_X), (c.x + 1) * CELL)
            local z = treeStep(mem.read("f32", layout + HAND_Z), (c.z + 1) * CELL)
            if x ~= 0 or z ~= 0 then
                all[key] = { 0, c.x, c.z, held % 0x10000, x, z }
                changed[key], changedAt = c, os.clock()
                watched[key] = { layer = 0, x = c.x, z = c.z, [5] = x, [6] = z, item = held, since = os.clock() }
            end
        elseif #taken > 0 then
            table.insert(landed, c)
        end
    end
    local function severalTrees(now)
        if #taken == 0 then
            return
        end
        if #landed > 0 and ed.editState() ~= 5 then
            for _, first in landed do -- (all went equally far)
                local dx, dz, all = first.x - taken[1][1].x, first.z - taken[1][1].z, true
                for _, t in taken do
                    local item = ed.itemIn({ layer = 0, x = t[1].x + dx, z = t[1].z + dz })
                    all = all and item ~= nil and item[1] % 0x10000 == t[2]
                end
                if all then
                    for _, t in taken do
                        setPlace({ layer = 0, x = t[1].x + dx, z = t[1].z + dz }, t[3], t[4], true)
                    end
                    break
                end
            end
            table.clear(taken)
            table.clear(landed)
        elseif ed.idle() and now - takenAt > 1 then
            table.clear(taken)
            table.clear(landed)
        end
    end

    local hadPlace = {} -- handle -> it stood off its cells' middle as it was taken
    game.hook(game.base + GRAB, "v(plll)", function(original, actor, ...)
        local cells = {}
        if actor ~= 0 and editing() and ptr(actor + BODY) ~= 0 then
            local function note(a)
                local c = cellOf(a)
                local has = places()[keyOf(c)] ~= nil
                hadPlace[ed.handle(a)] = has or nil
                if has then
                    table.insert(cells, c)
                end
            end
            note(actor)
            ed.eachOnFurniture(actor, note)
        end
        original(actor, ...)
        for _, c in cells do
            local key = keyOf(c)
            places()[key], applied[key], watched[key] = nil, nil, nil
            changed[key], changedAt = c, os.clock()
        end
    end)
    local goesBack = game.scope()
    game.hook(game.base + BACK, "v(pp)", function(original, hand, at)
        goesBack:with(true, original, hand, at)
    end)
    game.hook(game.base + FITS, "b(ppp)", function(original, actor, layer, at)
        if actor == 0 or at == 0 or chosen() == GAMES or not editing() then
            return original(actor, layer, at)
        end
        local x, z = nearest(actor, at)
        if mem.read("u32", at + AT_LAYER) <= 1 then
            local now = os.clock()
            for where, c in carried do
                if now - c[3] > FRESH then
                    carried[where] = nil
                end
            end
            game.call(game.base + FOOTPRINT, "v(ppp)", actor, rect, at)
            carried[spot((mem.read("s32", rect + 0x10) + mem.read("s32", rect + 0x20) + 1) * CELL / 2,
                (mem.read("s32", rect + 0x14) + mem.read("s32", rect + 0x24) + 1) * CELL / 2)] = { x, z, now }
        end
        return with(at, x, z, original, actor, layer, at)
    end)

    local function round(v)
        return math.floor(v * UNIT + 0.5)
    end
    game.hook(game.base + DROP, "v(plp)", function(original, actor, s, at)
        local body = if actor ~= 0 then ptr(actor + BODY) else 0
        if body == 0 or at == 0 or not editing() or mem.read("u32", at + AT_LAYER) > 1 then
            return original(actor, s, at)
        end
        local h = ed.handle(actor)
        local how = mem.read("u32", actor + EDITED)
        local stays = how == TURN_R or how == TURN_L or goesBack:get() == true
        local had = hadPlace[h]
        hadPlace[h] = nil
        local x, z
        if stays then
            x, z = mem.read("f32", at + AT), mem.read("f32", at + AT + 8)
        else
            x, z = nearest(actor, at)
        end
        local from, on = readVec(body + POSITION), {}
        ed.eachOnFurniture(actor, function(a, b)
            on[ed.handle(a)] = readVec(b + POSITION) - from
        end)
        with(at, x, z, original, actor, s, at)

        local c = cellOf(actor)
        local item = ed.itemIn(c)
        if not item or c.layer > 1 then
            return
        end
        local mx, mz = middleOf(c, item)
        local fx, fz = round(x - mx), round(z - mz)
        if stays and not had or math.abs(fx) > FARTHEST or math.abs(fz) > FARTHEST then
            fx, fz = 0, 0 -- (as the game has it)
        end
        fx, fz = math.clamp(fx, -FARTHEST + 1, FARTHEST - 1), math.clamp(fz, -FARTHEST + 1, FARTHEST - 1)
        setPlace(c, fx, fz, true)
        -- what stands on it, as it stood there
        ed.eachOnFurniture(actor, function(a, b)
            local its, off = cellOf(a), on[ed.handle(a)]
            local what = ed.itemIn(its)
            local hadIts = hadPlace[ed.handle(a)]
            hadPlace[ed.handle(a)] = nil
            if not what or not off or fx == 0 and fz == 0 and not hadIts then
                return
            end
            local ix, iz = middleOf(its, what)
            local ox, oz = fx, fz
            if not stays then
                ox, oz = round(mx + fx / UNIT + off.x - ix), round(mz + fz / UNIT + off.z - iz)
            end
            if math.abs(ox) <= FARTHEST and math.abs(oz) <= FARTHEST then
                setPlace(its, ox, oz, true)
            end
        end)
    end)

    -- The player pushes, pulls or turns it on foot: the game's own places again
    game.hook(game.base + MOVE, "b(pppppuu)", function(original, actor, ...)
        local cells = {}
        if actor ~= 0 and ed.layout() == 0 and ed.stage() and ptr(actor + BODY) ~= 0 then
            table.insert(cells, cellOf(actor))
            ed.eachOnFurniture(actor, function(a)
                table.insert(cells, cellOf(a))
            end)
        end
        local went = original(actor, ...)
        if went then
            for _, c in cells do
                local key = keyOf(c)
                if places()[key] then
                    places()[key], applied[key], watched[key] = nil, nil, nil
                    changed[key], changedAt = c, os.clock()
                end
            end
        end
        return went
    end)

    -- ---- with others -------------------------------------------------------------------------------------------------

    local function tell(list) -- { { cell, item, x, z } }
        for first = 1, #list, PER_MESSAGE do
            local page = table.move(list, first, math.min(first + PER_MESSAGE - 1, #list), 1, {})
            ed.tell(PLACES, function(to)
                mem.write("u8", to, #page)
                mem.write("u8", to + 1, 0)
                for i, p in page do
                    local at = to + 2 + (i - 1) * 8
                    mem.write("u16", at, p[1].x + p[1].layer * 0x4000)
                    mem.write("u16", at + 2, p[1].z)
                    mem.write("u16", at + 4, p[2])
                    local by = if isTree(p[2]) then 2 else 1
                    mem.write("s8", at + 6, p[3] // by)
                    mem.write("s8", at + 7, p[4] // by)
                end
            end)
        end
    end
    local function hear(_, at)
        for i = 1, math.min(mem.read("u8", at), PER_MESSAGE) do
            local from = at + 2 + (i - 1) * 8
            local packed = mem.read("u16", from)
            local c = { layer = packed // 0x4000, x = packed % 0x4000, z = mem.read("u16", from + 2) }
            local id, x, z = mem.read("u16", from + 4), mem.read("s8", from + 6), mem.read("s8", from + 7)
            if isTree(id) then
                x, z = x * 2, z * 2
            end
            if c.layer <= 1 and math.abs(x) < farthest(id) and math.abs(z) < farthest(id) then
                local key, item = keyOf(c), ed.itemIn(c)
                if x == 0 and z == 0 then
                    if places()[key] and item and item[1] % 0x10000 == id then
                        setPlace(c, 0, 0, false)
                    else
                        places()[key], applied[key], watched[key] = nil, nil, nil
                    end
                else -- (its item may come a moment later)
                    places()[key] = { c.layer, c.x, c.z, id, x, z }
                    applied[key], missing[key], watched[key] = nil, nil, nil
                end
            end
        end
    end

    local known, lookedAt, newAt = {}, -10, nil -- the players here; when one came
    local function newcomers(now)
        if now - lookedAt < 1 then
            return
        end
        lookedAt = now
        local here = {}
        for _, a in acnh.actors("PlayerActor") do
            if not a:isLocal() then
                local h = ed.handle(a._address)
                here[h] = true
                if not known[h] then
                    newAt = now
                end
            end
        end
        known = here
        if newAt and now - newAt > NEWCOMER then
            newAt = nil
            local list = {}
            for _, p in places() do
                table.insert(list, { { layer = p[1], x = p[2], z = p[3] }, p[4], p[5], p[6] })
            end
            tell(list)
        end
    end

    -- ---- each frame --------------------------------------------------------------------------------------------------

    local walk = nil -- the keys being gone through
    local function lookAfter(now)
        local all = places()
        if not walk or #walk == 0 then
            walk = {}
            for key in all do
                table.insert(walk, key)
            end
        end
        for _ = 1, math.min(A_FRAME, #walk) do
            local key = table.remove(walk)
            local p = all[key]
            if p then
                local c = { layer = p[1], x = p[2], z = p[3], [5] = p[5], [6] = p[6] }
                local item = ed.itemIn(c)
                local id = if item then item[1] % 0x10000 else 0
                if isTree(p[4]) and isTree(id) then
                    p[4], missing[key] = id, nil -- (it grows, or is a stump now)
                    local look = not treeUnit[key] and now - lookedFor > 0.1
                    lookedFor = if look then now else lookedFor
                    if not watched[key] then
                        showTree(c, key, id, look)
                    end
                elseif item and id == p[4] then
                    missing[key] = nil
                    if applied[key] ~= ed.furnitureIn(c) and not watched[key] then
                        c.item, c.since = item[1], now
                        watched[key] = c
                        show(c, key, item)
                    end
                else
                    missing[key] = missing[key] or now
                    if now - missing[key] > FORGET then
                        all[key], missing[key], applied[key] = nil, nil, nil
                    end
                end
            end
        end
    end

    game.onFrame(function()
        if not ed.hear[PLACES] then
            ed.hear[PLACES] = hear
        end
        if not ed.stage() or not ed.me() then -- (or the island isn't there yet)
            table.clear(trunks)
            table.clear(treeUnit)
            table.clear(taken)
            table.clear(landed)
            table.clear(applied)
            table.clear(standing)
            table.clear(missing)
            table.clear(watched)
            walk = nil
            return
        end
        local now = os.clock()
        if state.ownIsland() then
            table.clear(visited)
        end
        for key, w in watched do
            local item = ed.itemIn(w)
            if now - w.since > WATCH or not item or item[1] % 0x10000 ~= w.item % 0x10000 then
                watched[key] = nil
            else
                show(w, key, item)
            end
        end
        lookAfter(now)
        severalTrees(now)
        if ed.layout() ~= 0 and treeInHand(ed.layout()) then -- (its highlight goes along)
            local x, z = mem.read("f32", ed.layout() + HAND_X), mem.read("f32", ed.layout() + HAND_Z)
            local mx, mz = (x // (2 * CELL) + 0.5) * 2 * CELL, (z // (2 * CELL) + 0.5) * 2 * CELL
            treeCarried = { mx + treeStep(x, mx) / UNIT, mz + treeStep(z, mz) / UNIT, now }
        end
        if not ed.together() then
            table.clear(changed)
            table.clear(known)
            newAt = nil
            return
        end
        if state.ownIsland() then
            newcomers(now)
        end
        if next(changed) and now - changedAt > SETTLED and not ed.itemsInHand() then
            local list = {}
            for key, c in changed do
                local p = places()[key]
                local item = ed.itemIn(c)
                table.insert(list, { c, if p then p[4] elseif item then item[1] % 0x10000 else 0, if p then p[5] else 0, if p then p[6] else 0 })
            end
            table.clear(changed)
            tell(list)
        end
    end)
end
