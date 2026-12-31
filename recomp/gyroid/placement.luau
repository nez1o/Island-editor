-- Where furniture can be put in the island editor, in steps: a whole tile, half a tile (the game's own), a quarter, an
-- eighth, or anywhere. Chosen in the camera's panel (camera.luau), kept as "editorPlacement".
-- The furniture in the hand follows the cursor freely; as it is put down (0x137ddd0) the game takes the cells nearest to
-- the place it is given (a cell is 5, half a tile; 0x137e698) and puts the furniture in their middle. Here that place is
-- first set to the step chosen, for the fit test (0x137e7e0) and the drop alike; and what is put down stands that far
-- from its cells' middle: never more than half a cell, so the cells it takes are the nearest there are. The game's save has
-- cells only, so how far is kept here, for each cell (game.data's "finePlaces", with the island's save), and is given
-- back to the furniture as the game makes it again. Turned, or put back by undo, it keeps its place; pushed or turned by
-- the player on foot it goes back to its cells' middle, as the game puts it there.
-- The others on the island are told (sync.luau); who comes later is told all of it by the island's own console.
-- ACNH 3.0.3.
local acnh = require("@acnh")

local STEPS = { 10, 5, 2.5, 1.25, 0 } -- a tile is 10; 0: anywhere
local NAMES = { "1 tile", "1/2 tile", "1/4 tile", "1/8 tile", "Anywhere" }
local GAMES = 2 -- the game's own step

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
    local PER_MESSAGE = 9
    -- this port's own choices: places looked after a frame; seconds an item isn't there before its place is forgotten,
    -- until a newcomer is told, and until a change is
    local A_FRAME, FORGET, NEWCOMER, SETTLED = 12, 5, 3, 0.3

    local function chosen()
        local s = state.value("editorPlacement")
        return if STEPS[s] then s else GAMES
    end
    function ed.placement() -- for the panel
        return NAMES[chosen()]
    end
    function ed.stepPlacement(d)
        state.set("editorPlacement", math.clamp(chosen() + d, 1, #STEPS))
    end

    -- ---- the places kept: "layer x z" -> { layer, x, z, item, how far along x, along z (fortieths) } -----------------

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
    local function show(p, key, item) -- the furniture there, if there is any now, has its place
        local h = ed.furnitureIn(p)
        local actor, body = ed.furnitureBody(h)
        if actor == 0 or mem.read("u32", actor + EDITED) ~= STANDS then
            return
        end
        applied[key] = h
        local x, z = middleOf(p, item)
        put(actor, body, x + p[5] / UNIT, z + p[6] / UNIT)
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
                    mem.write("s8", at + 6, p[3])
                    mem.write("s8", at + 7, p[4])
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
            if c.layer <= 1 and math.abs(x) < FARTHEST and math.abs(z) < FARTHEST then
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
                if item and item[1] % 0x10000 == p[4] then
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
            table.clear(applied)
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
            if now - w.since > WATCH or not item or item[1] ~= w.item then
                watched[key] = nil
            else
                show(w, key, item)
            end
        end
        lookAfter(now)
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
