-- What lies on the ground without being furniture (a present, an item dropped), in another player's hand in the island
-- editor, seen as it happens: lifted, carried along, turned and put down, with their hand and face over it (hands.luau).
-- Such a thing has no actor: the field draws it from its cell. In the editor's hand (state 4, no furniture held) the cell
-- is empty and the editor draws it by itself each frame (0x13bf6a0 and the like of the held thing's class, main+48a6930):
-- main+1125960 (the field's item drawer, whose it is (any address), the item, a 3 x 4 matrix, 1, 0, 0, 0). So here: the
-- one who holds says where it is 20 times a second, and the others empty the look of its cell and draw it there.
-- What it ends as is sent by sync.luau, as a "take away" and a "put".
-- ACNH 3.0.3.
local acnh = require("@acnh")

return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    -- the editor's layout: the furniture in the hand; the thing in the hand, its place, how it is turned, how high it is
    local HELD, THING, THING_AT, THING_YAW, THING_HIGH = 0xbcc, 0x780, 0x7d4, 0x7e0, 0x7f4
    local HOLDS = 4
    local LAND_GOT, FIELD, SLOTS, CELL_VT_GOT = 0x4ab27a8, 0x1f8, 0xc8, 0x4ab2010
    local PUT, CLEAR = 0x11e5290, 0x11e5af4 -- (layer, item, cell) and (layer, cell)
    local DRAW, DRAWER_GOT = 0x1125960, 0x4ab4778
    local NO_ITEM = 0xfffd -- ids from here on are no item
    local BODY_POSITION = 0x278 -- where hands.luau reads the place, of a body
    local CELL, LIFTED = 5, 10 -- (a present is lifted 10, a flower 5)
    local OVER = 4 -- this port's own choice: how far over it the hand is

    local HELD_PRESENT = 8 -- the message (sync.luau)
    local HOLDING, DOWN, BACK, GONE = 1, 0, 2, 3 -- put down elsewhere; where it was; not put down
    local TELL_EVERY, JUST_NOW = 0.05, 1 -- seconds
    local QUIET, WAIT = 6, 6 -- seconds: without word; for its "take away" and "put" once it is down
    local REDRAWN = 0.15 -- seconds: the field draws a cell again a few frames after it is asked to

    -- ---- cells ---------------------------------------------------------------------------------------------------------

    local cell, itemBytes = mem.alloc(0x20), mem.alloc(0x10)
    local function setCell(x, z)
        mem.write("u64", cell, ptr(game.base + CELL_VT_GOT) + 0x10)
        mem.write("s32", cell + 8, x)
        mem.write("s32", cell + 0xc, z)
        return cell
    end
    local function layerOf(index)
        local land = ptr(ptr(game.base + LAND_GOT))
        local f = if land ~= 0 then ptr(land + FIELD) else 0
        return if f ~= 0 then ptr(f + SLOTS + index * 0x10 + 8) else 0
    end
    local function idAt(index, x, z)
        local layer = layerOf(index)
        local item = if layer ~= 0 then ed.itemAt(layer, x, z) else nil
        return if item then item[1] % 0x10000 else nil
    end
    local function clear(index, x, z)
        ed.quietly(function()
            game.call(game.base + CLEAR, "v(pp)", layerOf(index), setCell(x, z))
        end)
    end
    local function put(index, x, z, item)
        ed.quietly(function()
            mem.write("u32", itemBytes, item[1])
            mem.write("u32", itemBytes + 4, item[2])
            game.call(game.base + PUT, "b(ppp)", layerOf(index), itemBytes, setCell(x, z))
        end)
    end
    local function onGround(at) -- the place under it, held
        local floor = ed.groundAt(at.x, at.z)
        floor = math.max(floor, ed.deckHeight(at.x, at.z) or floor)
        return vector.create(at.x, if math.abs(at.y - floor) <= LIFTED + 2 then floor else at.y - LIFTED, at.z)
    end
    local function redraw(x, z)
        local at = acnh.types.FieldCell.temp()
        at.x, at.z = x, z
        at:redraw(0)
    end

    -- ---- held here: told to the others -------------------------------------------------------------------------------

    local mine = nil -- { layer, x, z (as the others have it), item, at, yaw, hand, own = { x, z }, off, since }
    local last = nil -- the one put down last: { layer, x, z (as the others had it), toX, toZ }
    local toldAt, passed = -10, 0

    local function tell(kind)
        toldAt = os.clock()
        local m, stamp = mine, ed.stamp()
        local at, yaw, hand = m.at, m.yaw, m.hand
        ed.tell(HELD_PRESENT, function(to)
            mem.write("u8", to, kind)
            mem.write("u8", to + 1, m.layer)
            mem.write("s16", to + 2, m.x)
            mem.write("s16", to + 4, m.z)
            mem.write("u16", to + 6, stamp)
            mem.write("u32", to + 8, m.item[1])
            mem.write("u32", to + 0xc, m.item[2])
            writeVec(to + 0x10, at)
            mem.write("u32", to + 0x1c, yaw)
            writeVec(to + 0x20, hand)
        end, if kind == HOLDING then "present" else nil)
    end

    local function finish()
        local p = ed.lastPut
        local down = p and p[5] >= mine.since and p[4][1] % 0x10000 == mine.item[1] % 0x10000
        if down then
            mine.item = p[4]
            mine.at = onGround(vector.create(p[2] * CELL, mine.at.y, p[3] * CELL) + mine.off)
            local back = p[1] == mine.layer and p[2] == mine.x and p[3] == mine.z
            tell(if back then BACK else DOWN)
            last = { layer = mine.layer, x = mine.x, z = mine.z, toLayer = p[1], toX = p[2], toZ = p[3] }
        else
            tell(GONE)
            last = nil
        end
        mine = nil
    end

    local function look()
        local l = ed.layout()
        local holds = l ~= 0 and ed.editState() == HOLDS and mem.read("u32", l + HELD) == 0
        local id = if holds then mem.read("u16", l + THING) else NO_ITEM
        if id >= NO_ITEM then
            if mine then
                finish()
            end
            return
        end
        local at, yaw, now = readVec(l + THING_AT), mem.read("u32", l + THING_YAW), os.clock()
        if not mine then
            local t = ed.lastTaken
            if not t or now - t[5] > JUST_NOW or t[5] <= passed or t[4][1] % 0x10000 ~= id then
                return
            end
            passed = t[5]
            local layer, x, z = t[1], t[2], t[3]
            if last and last.toLayer == layer and last.toX == x and last.toZ == z
                and ed.unsent(layer, x, z) and not ed.theirsAt(layer, x, z) then
                layer, x, z = last.layer, last.x, last.z -- (put down a moment ago: the others still have it there)
            end
            local off = vector.create(at.x - t[2] * CELL, 0, at.z - t[3] * CELL) -- (from its cell to its middle)
            if vector.magnitude(off) > 2 * CELL then
                off = vector.create(CELL, 0, CELL)
            end
            mine = { layer = layer, x = x, z = z, item = t[4], off = off, since = now }
            print(`presents: item {string.format("%x", id)} at {t[2]}, {t[3]} in the hand`)
        end
        local high = mem.read("f32", l + THING_HIGH)
        mine.at, mine.yaw = at, yaw
        mine.hand = vector.create(0, OVER + (if high > 0 and high < 50 then high else CELL), 0)
        if now - toldAt >= TELL_EVERY then
            tell(HOLDING)
        end
    end

    -- ---- held by others ------------------------------------------------------------------------------------------------

    -- { from, told (its cell as the holder says it), layer, x, z (as it is here now), item, track, at, yaw, hand, since, own (whose it is, for the drawer), body, downAt, ending,
    -- putBack (when the emptied cell gets it back), taken, put = { layer, x, z }, drawnAt, there }
    local held, settling = {}, {} -- by who holds; put down, until the field has it there
    local spare = {} -- memory to use again: { own, body, matrix }

    local function memory()
        return table.remove(spare) or { own = mem.alloc(0x10), body = mem.alloc(0x290), matrix = mem.alloc(0x30) }
    end

    local function begin(from, layer, x, z, item, at, yaw)
        for i, g in settling do -- (put down a moment ago and picked up again)
            local again = g.told == `{layer} {x} {z}`
            if g.from == from and not g.drawnAt and (again or g.put and g.put.layer == layer and g.put.x == x and g.put.z == z) then
                table.remove(settling, i)
                if g.put then -- (it is in its new cell here already)
                    g.layer, g.x, g.z, g.taken, g.put = g.put.layer, g.put.x, g.put.z, false, nil
                end
                g.told = `{layer} {x} {z}`
                g.downAt, g.ending, g.there, g.heard = nil, nil, nil, nil
                return g
            end
        end
        local g = { from = from, told = `{layer} {x} {z}`, layer = layer, x = x, z = z, item = item, memory = memory() }
        g.track = ed.newTrack(onGround(at), yaw)
        if idAt(layer, x, z) == item[1] % 0x10000 then
            local here = onGround(vector.create(x * CELL + CELL, at.y, z * CELL + CELL))
            g.track = ed.newTrack(here, yaw)
            g.was = ed.itemAt(layerOf(layer), x, z)
            clear(layer, x, z)
            redraw(x, z)
            g.putBack = os.clock() + REDRAWN -- (the island keeps it there until it is told otherwise)
        end
        print(`presents: player {from} holds item {string.format("%x", item[1] % 0x10000)} of {x}, {z}`)
        ed.soundAt("PickUp", at)
        return g
    end

    local function hear(from, at, number)
        if not ed.stage() then
            return
        end
        local late = not ed.newer(`present {from}`, number)
        local kind, layer, x, z = mem.read("u8", at), mem.read("u8", at + 1), mem.read("s16", at + 2), mem.read("s16", at + 4)
        local item = { mem.read("u32", at + 8), mem.read("u32", at + 0xc) }
        local place, yaw, stamp = readVec(at + 0x10), mem.read("u32", at + 0x1c), mem.read("u16", at + 6)
        if layer > 1 or item[1] % 0x10000 >= NO_ITEM or not (vector.magnitude(place) < 3000) or layerOf(layer) == 0 then
            return
        end
        local g = held[from]
        local same = g and g.told == `{layer} {x} {z}`
        if late then -- (an older one, after a newer: of use only on the way)
            if same and kind == HOLDING then
                g.track.add(stamp, place, yaw)
            end
            return
        end
        if g and not same then
            held[from] = nil
            g.downAt, g.ending = os.clock(), GONE
            table.insert(settling, g)
            g = nil
        end
        if not g then
            if kind == GONE then
                return
            end
            g = begin(from, layer, x, z, item, place, yaw)
            held[from] = g
        end
        g.since, g.hand, g.item = os.clock(), readVec(at + 0x20), item
        g.track.add(stamp, place, yaw, kind ~= HOLDING)
        if kind ~= HOLDING then
            held[from] = nil
            g.downAt, g.ending = os.clock(), kind
            table.insert(settling, g)
        end
    end

    local function each(f)
        for _, g in held do
            if f(g) then
                return true
            end
        end
        for _, g in settling do
            if f(g) then
                return true
            end
        end
        return false
    end

    -- another player's "take away" is done here (sync.luau): true when it is what they carry
    function ed.presentTaken(layer, x, z)
        return each(function(g)
            if g.taken or g.layer ~= layer or g.x ~= x or g.z ~= z then
                return false
            end
            g.taken, g.putBack = true, nil
            clear(layer, x, z)
            redraw(x, z)
            return true
        end)
    end

    -- another player's "put" is done here: true when it is what they carried. It is in its cell at once and is drawn there
    -- by the field from when what was carried has got there
    function ed.presentPut(from, layer, x, z, item)
        return each(function(g)
            if g.put or not g.taken or g.from ~= from or layer > 1 or g.item[1] % 0x10000 ~= item[1] % 0x10000 then
                return false
            end
            put(layer, x, z, item)
            if g.downAt then
                g.put = { layer = layer, x = x, z = z }
            else -- (picked up again meanwhile: what they hold is this one now)
                g.layer, g.x, g.z, g.taken = layer, x, z, false
            end
            return true
        end)
    end

    local function draw(g)
        local m, turn = g.memory.matrix, g.yaw / 2 ^ 32 * 2 * math.pi
        local c, s = math.cos(turn), math.sin(turn)
        for i, v in { c, 0, s, g.at.x, 0, 1, 0, g.at.y, -s, 0, c, g.at.z } do
            mem.write("f32", m + (i - 1) * 4, v)
        end
        local drawer = ptr(ptr(game.base + DRAWER_GOT))
        if drawer ~= 0 then
            mem.write("u32", itemBytes, g.item[1])
            mem.write("u32", itemBytes + 4, g.item[2])
            game.call(game.base + DRAW, "v(ppppffff)", drawer, g.memory.own, itemBytes, m, 1, 0, 0, 0)
        end
        writeVec(g.memory.body + BODY_POSITION, g.at)
    end

    local function carry(g, now) -- -> whether it is over
        if g.putBack and now >= g.putBack then
            g.putBack = nil
            if not idAt(g.layer, g.x, g.z) then
                put(g.layer, g.x, g.z, g.was)
            end
        end
        if g.drawnAt then -- (the field has it: this one goes once it shows)
            draw(g)
            return now - g.drawnAt > REDRAWN
        end
        g.at, g.yaw, g.there = g.track.now()
        if g.ending ~= GONE then
            draw(g)
        end
        local cx, cz = g.at.x // CELL, g.at.z // CELL
        if cx ~= g.soundX or cz ~= g.soundZ then -- (as items.luau)
            if g.soundX and now - (g.movedAt or 0) >= 0.06 then
                g.movedAt = now
                ed.soundAt("Move", g.at)
            end
            g.soundX, g.soundZ = cx, cz
        end
        if not g.downAt then
            if now - g.since > QUIET then -- (no word: they left)
                held[g.from] = nil
                g.downAt, g.ending, g.drawnAt = now, BACK, now
                if g.taken and not idAt(g.layer, g.x, g.z) then -- (it isn't lost with them)
                    put(g.layer, g.x, g.z, g.item)
                end
                redraw(g.x, g.z)
                table.insert(settling, g)
            end
            return false
        end
        local late = now - g.downAt > WAIT
        if g.there and not g.heard then
            g.heard = true
            ed.soundAt("Drop", g.at)
        end
        if g.put and g.there then
            redraw(g.put.x, g.put.z)
            g.drawnAt = now
        elseif (g.ending == BACK and g.there or late) and not g.taken and not g.putBack then
            redraw(g.x, g.z) -- (where it was)
            g.drawnAt = now
        elseif late or g.ending == GONE and g.taken then
            if g.put then
                redraw(g.put.x, g.put.z)
            end
            return true
        end
        return false
    end

    -- what other players hold: f(who, where a body would have its place, their hand over it)
    function ed.eachHeldPresent(f)
        for from, g in held do
            if g.at then
                f(from, g.memory.body, g.hand)
            end
        end
    end

    game.onFrame(function()
        if ed.hear and not ed.hear[HELD_PRESENT] then
            ed.hear[HELD_PRESENT] = hear
        end
        if not ed.stage() then
            table.clear(held)
            table.clear(settling)
            mine, last = nil, nil
            return
        end
        if mine or ed.layout() ~= 0 and ed.together() then
            look()
        end
        local now = os.clock()
        for _, g in table.clone(held) do
            carry(g, now)
        end
        for i = #settling, 1, -1 do
            if carry(settling[i], now) then
                table.insert(spare, table.remove(settling, i).memory)
            end
        end
    end)
end
