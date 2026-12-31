-- Furniture another player edits in the island editor, seen as it happens: lifted, carried along, turned, put down,
-- several at once, taken away - with their hand and face over it (hands.luau). As on the editor's own console it is the
-- same furniture all along: the editor takes the actor out of the item layer (0x1372270), moves it and puts it back in
-- (0x137ddd0). So here too; no console makes a new one of what only moved. (It did, by "take away" and "put" requests of
-- the game: one refused, because someone stood there, left two of it, or one the hand couldn't touch.)
-- Two messages of ours (sync.luau): where the hand has it, 20 times a second; and, once put down, what the item layer
-- has (told from sync.luau, which notes each cell the editor changes).
-- ACNH 3.0.3.
local acnh = require("@acnh")

return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    local FTR_VT, BODY = 0x48a4a78, 0x68 -- FtrActor; its FtrActorBody
    local POSITION, YAW, YAW2 = 0x278, 0x2ac, 0x2b4 -- of the body: the place, how it is turned twice (2^32 round)
    -- of the actor: its own cell and layer; what stands on it (a ring of nodes, each with the next at + 8 and the
    -- handle before it); in the editor's hand or not
    local CELL_X, CELL_Z, LAYER, ON_IT, ON_IT_COUNT, EDITED = 0x2c8, 0x2cc, 0x2d0, 0x2f0, 0x300, 0x900
    local STANDS, REMOVING = 0, 5 -- of EDITED: also 1 held, 3 and 4 turning, 6 on something held
    local GRAB, DROP, OUT, REMOVE = 0x137d8f0, 0x137ddd0, 0x1372270, 0x13719b0
    local NO_VEC_GOT, NO_ANGLE_GOT, VEC_VT = 0x4ab2150, 0x4ab2ce8, 0x4ab2010
    local EDITORS_WAY = 8 -- how the editor's "Y Remove" has it go
    -- the editor's layout: the furniture in the hand, its place with how high it is (the hand is on its top)
    local HELD, HELD_AT, HELD_HIGH = 0xbcc, 0xf10, 0xf28
    local LAND_GOT, FIELD, SLOTS, FIND = 0x4ab27a8, 0x1f8, 0xc8, 0x13fbd50
    local FIELD_VT_GOT, CELL_VT_GOT = 0x4ab3140, 0x4ab2010
    local PUT, CLEAR = 0x11e5290, 0x11e5af4 -- (layer, item, cell) and (layer, cell)
    local PUT_IN_SIGHT, MESSAGE = 0x21dbc40, 0x28 -- the game's own doing of another player's "put" (_, event)
    local WHOLE = 2 ^ 32

    local HELD_ITEMS, CELLS = 4, 9 -- the messages (sync.luau)
    local HOLDING, DOWN, GONE = 1, 0, 2
    local TELL_EVERY, TELL_REST, PER_PAGE, PAGES = 0.05, 0.3, 9, 8 -- seconds: the first page, the others; items in one
    local QUIET, WAIT = 6, 10 -- seconds without word; for the item layer's word once it is down
    local CELL, FAR = 5, 60 -- (further than that from its cell a place isn't true)
    local JUST_MOVED = 5 -- seconds

    -- ---- cells and actors ------------------------------------------------------------------------------------------

    local field, cell, itemBytes = mem.alloc(0x20), mem.alloc(0x20), mem.alloc(0x10)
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
    local function itemOf(c) -- { low, high } of the item whose own cell it is, or nil
        local layer = layerOf(c.layer)
        return if layer ~= 0 then ed.itemAt(layer, c.x, c.z) else nil
    end
    local function furnitureAt(c) -- its actor's handle, or 0
        if layerOf(c.layer) == 0 then
            return 0
        end
        mem.write("u64", field, ptr(game.base + FIELD_VT_GOT) + 0x10)
        mem.write("u32", field + 8, 0)
        local at = game.call(game.base + FIND, "p(pup)", field, c.layer, setCell(c.x, c.z))
        return if at ~= 0 then mem.read("u32", at) else 0
    end
    local function bodyOf(h) -- of a furniture's actor that is there -> actor, body, or 0, 0
        local a = if h ~= 0 then ed.actorOf(h) else 0
        if a == 0 or ed.vt(a) ~= FTR_VT then
            return 0, 0
        end
        local body = ptr(a + BODY)
        return if body ~= 0 then a else 0, body
    end
    local function move(body, at, yaw)
        writeVec(body + POSITION, at)
        mem.write("u32", body + YAW, yaw % WHOLE)
        mem.write("u32", body + YAW2, yaw % WHOLE)
    end
    local function turned(from, to) -- the short way round
        return (to - from + WHOLE / 2) % WHOLE - WHOLE / 2
    end
    local function keyOf(c)
        return `{c.layer} {c.x} {c.z}`
    end
    local function cellFrom(packed, z)
        return { layer = packed // 0x4000, x = packed % 0x4000, z = z % 0x4000 }
    end
    local function same(a, b)
        return a and b and a[1] == b[1] and a[2] == b[2]
    end

    local function empty(c)
        ed.quietly(function()
            game.call(game.base + CLEAR, "v(pp)", layerOf(c.layer), setCell(c.x, c.z))
        end)
    end
    local function fill(c, item)
        ed.quietly(function()
            mem.write("u32", itemBytes, item[1])
            mem.write("u32", itemBytes + 4, item[2])
            game.call(game.base + PUT, "b(ppp)", layerOf(c.layer), itemBytes, setCell(c.x, c.z))
        end)
    end
    local function takeOut(actor, c) -- out of the item layer, the actor stays: as the editor's grab
        ed.quietly(function()
            game.call(game.base + OUT, "v(pppu)", actor, ptr(game.base + NO_VEC_GOT), ptr(game.base + NO_ANGLE_GOT), 1)
        end)
        if itemOf(c) then
            empty(c)
        end
    end
    local target = mem.alloc(0x20) -- { a vector's vtable, x, y, z, how it is turned, the layer }
    local function putIn(actor, body, c, at, yaw) -- into the item layer, where the actor is: as the editor's drop
        move(body, at, yaw)
        mem.write("u64", target, ptr(game.base + VEC_VT) + 0x10)
        writeVec(target + 8, at)
        mem.write("u32", target + 0x14, yaw % WHOLE)
        mem.write("u32", target + 0x18, c.layer)
        ed.quietly(function()
            game.call(game.base + DROP, "v(plp)", actor, STANDS, target)
        end)
        move(body, at, yaw)
    end
    local how = mem.alloc(8)
    mem.write("u8", how, EDITORS_WAY)
    local function remove(actor) -- it goes as the editor has it go
        ed.quietly(function()
            game.call(game.base + REMOVE, "v(pp)", actor, how)
        end)
    end

    -- ---- held here: told to the others -------------------------------------------------------------------------------

    -- What the hand here took and the others haven't been told all of: handle -> { h, key (its cell as it is told while
    -- held), cell (where the others have it), held }
    local lifted, order = {}, {}
    local moved = {} -- where something was -> { h, when }: told a moment ago (when two take the same at once)
    local mine = nil -- { lead, list, told, restAt }
    local toldAt = -10

    local function cellOf(actor)
        return { layer = mem.read("u32", actor + LAYER), x = mem.read("s32", actor + CELL_X), z = mem.read("s32", actor + CELL_Z) }
    end
    local function eachOn(actor, f) -- what stands on it
        local ring = actor + ON_IT
        local n, count = ptr(ring + 8), mem.read("u32", actor + ON_IT_COUNT)
        while n ~= 0 and n ~= ring and count > 0 do
            local on, body = bodyOf(mem.read("u32", n - 8))
            n, count = ptr(n + 8), count - 1
            if on ~= 0 and on ~= actor then
                f(on, body)
            end
        end
    end
    local grabbed = {} -- handle -> true: in the hand here, as far as known (undo.luau)
    local function grabs(actor, body) -- it and what stands on it, as they stand now
        local h, c = ed.handle(actor), cellOf(actor)
        if c.layer <= 1 and mem.read("u32", actor + EDITED) == STANDS then
            grabbed[h] = true
            ed.grabbedItem(h, { cell = c, at = readVec(body + POSITION), yaw = mem.read("u32", body + YAW2) })
        end
        eachOn(actor, grabs)
    end

    local function note(actor)
        local h = ed.handle(actor)
        if not lifted[h] and mem.read("u32", actor + LAYER) <= 1 then
            local c = { layer = mem.read("u32", actor + LAYER), x = mem.read("s32", actor + CELL_X), z = mem.read("s32", actor + CELL_Z) }
            lifted[h] = { h = h, key = c, cell = c }
            table.insert(order, lifted[h])
        end
        eachOn(actor, note) -- (it comes along)
    end
    game.hook(game.base + GRAB, "v(plll)", function(original, actor, ...)
        if actor ~= 0 and ed.layout() ~= 0 and ed.stage() and ptr(actor + BODY) ~= 0 then
            if ed.grabbedItem then
                grabs(actor, ptr(actor + BODY))
            end
            if ed.together() then
                note(actor)
            end
        end
        original(actor, ...)
    end)

    local function tell(kind)
        local lead = mine.lead
        local _, body = bodyOf(lead.h)
        if body == 0 then
            kind = GONE
        end
        local at, yaw, hand = mine.at, mine.yaw, vector.create(0, 12, 0)
        if body ~= 0 then
            at, yaw = readVec(body + POSITION), mem.read("u32", body + YAW2)
            mine.at, mine.yaw = at, yaw
            if kind == HOLDING and ed.layout() ~= 0 then
                local high = mem.read("f32", ed.layout() + HELD_HIGH)
                hand = readVec(ed.layout() + HELD_AT) + vector.create(0, if high > 0 and high < 100 then high else 12, 0) - at
                if vector.magnitude(hand) > 150 then
                    hand = vector.create(0, 12, 0)
                end
            end
        end
        if not at then
            return
        end
        local now = os.clock()
        toldAt = now
        local list, stamp, up = mine.list, ed.stamp(), mine.up
        local pages = math.min(PAGES, math.ceil(#list / PER_PAGE))
        if kind == HOLDING and mine.restAt and now - mine.restAt < TELL_REST and mine.count == #list then
            pages = 1 -- (where the first is says it of all)
        else
            mine.restAt, mine.count = now, #list
        end
        for page = 0, pages - 1 do
            local n = math.min(PER_PAGE, #list - page * PER_PAGE)
            local cells = {}
            for i = 1, n do
                cells[i] = list[page * PER_PAGE + i].key
            end
            ed.tell(HELD_ITEMS, function(to)
                mem.write("u8", to, kind)
                mem.write("u8", to + 1, n)
                mem.write("u8", to + 2, page)
                mem.write("u8", to + 3, if up then 1 else 0)
                writeVec(to + 4, at)
                mem.write("u32", to + 0x10, yaw)
                mem.write("u16", to + 0x14, stamp)
                writeVec(to + 0x1c, hand)
                for i, c in cells do
                    mem.write("u16", to + 0x28 + (i - 1) * 4, c.x + c.layer * 0x4000)
                    mem.write("u16", to + 0x2a + (i - 1) * 4, c.z)
                end
            end, if kind == HOLDING then `held {page}` else nil)
        end
    end

    local function look() -- what is in the hand
        local lead, list, up = nil, {}, false
        for _, e in order do
            local actor = bodyOf(e.h)
            local how = if actor ~= 0 then mem.read("u32", actor + EDITED) else STANDS
            e.held = how ~= STANDS and how ~= REMOVING
            if e.held then
                table.insert(list, e)
                if how ~= 6 and not lead then
                    lead, up = e, how == 1
                end
            end
        end
        lead = lead or list[1]
        if mine and (not lead or not mine.lead.held) then
            tell(DOWN)
            mine = nil
        end
        if not lead then
            return
        end
        if not mine then
            mine = { lead = lead }
        end
        if list[1] ~= mine.lead then -- (the first one's place is what is told)
            table.remove(list, table.find(list, mine.lead))
            table.insert(list, 1, mine.lead)
        end
        mine.list, mine.up = list, mine.up or up
        if os.clock() - toldAt >= TELL_EVERY or not mine.at then
            tell(HOLDING)
        end
    end

    -- For sync.luau, once the hand is empty: what was moved, from which cell of the others' to which; nil while
    -- something is still in the hand
    function ed.movedItems()
        local list = {}
        for _, e in order do
            local actor, body = bodyOf(e.h)
            local how = if actor ~= 0 then mem.read("u32", actor + EDITED) else STANDS
            if how ~= STANDS and how ~= REMOVING then -- (as it is now: it may have been taken this very frame)
                return nil
            end
            if actor ~= 0 and how == STANDS then
                local c = { layer = mem.read("u32", actor + LAYER), x = mem.read("s32", actor + CELL_X), z = mem.read("s32", actor + CELL_Z) }
                if c.layer <= 1 and furnitureAt(c) == e.h then
                    table.insert(list, { e = e, from = e.cell, to = c, at = readVec(body + POSITION) })
                end
            end
        end
        return list
    end
    function ed.movedTold(list) -- they have it now
        local now = os.clock()
        for _, m in list do
            m.e.cell = m.to
            moved[keyOf(m.from)] = { h = m.e.h, when = now }
        end
        for i = #order, 1, -1 do -- (picked up again meanwhile: it goes on)
            local e = order[i]
            local actor = bodyOf(e.h)
            if actor == 0 or mem.read("u32", actor + EDITED) == STANDS then
                lifted[e.h] = nil
                table.remove(order, i)
            end
        end
    end

    -- ---- held by others ----------------------------------------------------------------------------------------------

    -- a group is what one player holds, or has put down: { from, items = { { h, key, cell (where it is, for them), off (to
    -- the first one), yaw, home = { cell, item, at, yaw } (where it belongs until told otherwise), put (it may go in) } },
    -- lead (one of them), leadYaw, at, yaw, hand, track, since, downAt }
    local held, settling = {}, {} -- by who holds; put down, until the item layer's word has come

    local function find(f) -- -> item, group, index
        for _, g in held do
            for i, it in g.items do
                if f(it, g) then
                    return it, g, i
                end
            end
        end
        for _, g in settling do
            for i, it in g.items do
                if f(it, g) then
                    return it, g, i
                end
            end
        end
        return nil
    end
    local function carriedOf(c) -- what belongs in this cell and is carried
        local key = keyOf(c)
        return find(function(it)
            return it.cell ~= nil and keyOf(it.cell) == key
        end)
    end

    local function takeUp(c, own) -- what stands there, to be carried here; nil if nothing does
        local h = furnitureAt(c)
        local actor, body = bodyOf(h)
        if actor == 0 then
            return nil
        end
        local item = itemOf(c)
        if lifted[h] and not own or not item then
            return nil -- (in this player's own hand)
        end
        local at, yaw = readVec(body + POSITION), mem.read("u32", body + YAW2)
        takeOut(actor, c)
        return { h = h, key = c, cell = c, at = at, yaw = yaw, home = { cell = c, item = item, at = at, yaw = yaw } }
    end

    local function vanish(c) -- whatever stands there goes (another's is to be there)
        local actor = bodyOf(furnitureAt(c))
        if actor ~= 0 then
            takeOut(actor, c)
            remove(actor)
        elseif itemOf(c) then
            empty(c)
        end
    end

    local putNew -- (below)
    local function settle(it) -- into the item layer, where it belongs
        local to = it.home
        local actor, body = bodyOf(it.h)
        it.put = nil
        if itemOf(to.cell) and furnitureAt(to.cell) ~= it.h then
            print(`items: something else stood at {to.cell.x}, {to.cell.z}`)
            vanish(to.cell)
        end
        if actor ~= 0 then
            if furnitureAt(to.cell) ~= it.h then -- (it is: what it stands on took it along)
                putIn(actor, body, to.cell, to.at, to.yaw)
            else
                move(body, to.at, to.yaw)
            end
            if furnitureAt(to.cell) ~= it.h then
                print(`items: the furniture put at {to.cell.x}, {to.cell.z}, layer {to.cell.layer} isn't there`)
            end
        elseif not same(itemOf(to.cell), to.item) then -- (the game let go of it: it is far from this player)
            putNew(it.from or ed.me() or 0, to.cell, to.item)
        end
        if not same(itemOf(to.cell), to.item) then
            fill(to.cell, to.item)
        end
    end
    local function settleAll(items) -- what others stand on first
        table.sort(items, function(a, b)
            return a.home.cell.layer < b.home.cell.layer
        end)
        for _, it in items do
            settle(it)
        end
    end

    local function hearItems(from, at, number)
        if not ed.stage() then
            return
        end
        local kind, n, page = mem.read("u8", at), math.min(mem.read("u8", at + 1), PER_PAGE), mem.read("u8", at + 2)
        local place, yaw, stamp = readVec(at + 4), mem.read("u32", at + 0x10), mem.read("u16", at + 0x14)
        if page >= PAGES or n == 0 or not (vector.magnitude(place) < 3000) then
            return
        end
        local late = not ed.newer(`items {from} {page}`, number)
        local cells = {}
        for i = 0, n - 1 do
            local c = cellFrom(mem.read("u16", at + 0x28 + i * 4), mem.read("u16", at + 0x2a + i * 4))
            if c.layer <= 1 then
                table.insert(cells, c)
            end
        end
        local first = cells[1] and keyOf(cells[1])
        local g = held[from]
        if late then -- (an older one, after a newer: of use only on the way)
            if g and page == 0 and kind == HOLDING and g.first == first then
                g.track.add(stamp, place, yaw)
            end
            return
        end
        if g and page == 0 and g.first ~= first then -- (something else already: its "put down" is on the way)
            held[from] = nil
            g.downAt = os.clock()
            table.insert(settling, g)
            g = nil
        end
        if not g then
            if page ~= 0 then
                return
            end
            g = { from = from, first = first, items = {}, soundYaw = yaw }
        end
        for i, c in cells do
            local key = keyOf(c)
            local known = false
            for _, it in g.items do
                known = known or keyOf(it.key) == key
            end
            if not known then
                local it, was, index = find(function(o, s) -- (put down a moment ago and picked up again)
                    return s ~= g and s.from == from and s.downAt ~= nil and keyOf(o.key) == key
                end)
                if not it then
                    it, was, index = find(function(o, s)
                        return s ~= g and s.from == from and s.downAt ~= nil and o.cell ~= nil and keyOf(o.cell) == key
                    end)
                end
                if it then
                    table.remove(was.items, index)
                    it.put = nil
                    if not g.lead or g.lead ~= was.lead then
                        it.off = nil
                    end
                    if g.lead == nil and was.lead == it then
                        g.leadYaw = was.leadYaw
                    end
                else
                    it = takeUp(c)
                end
                if it then
                    it.key = c
                    if page == 0 and i == 1 then
                        g.lead, it.off = it, vector.zero
                        g.leadYaw = g.leadYaw or it.yaw
                        g.at, g.yaw = it.at, it.yaw
                        g.track = ed.newTrack(it.at, it.yaw)
                        held[from] = g
                        print(`items: player {from} holds the furniture at {c.x}, {c.z}, layer {c.layer}`)
                    elseif g.lead then
                        if not it.off then -- (from the first one, as both stand now)
                            it.off, it.offYaw = it.at - g.at, it.yaw - (g.yaw - g.leadYaw)
                        end
                    end
                    it.from = from
                    table.insert(g.items, it)
                end
            end
        end
        if not g.lead then
            return
        end
        g.since, g.hand = os.clock(), readVec(at + 0x1c)
        if page == 0 then
            g.track.add(stamp, place, yaw, kind ~= HOLDING)
            g.toldYaw = yaw
            if mem.read("u8", at + 3) == 1 and not g.up then
                g.up = true
                ed.soundAt("PickUp", g.at)
            end
        end
        if kind ~= HOLDING then
            if held[from] == g and page == 0 then
                held[from] = nil
                g.downAt = os.clock()
                table.insert(settling, g)
            end
        end
    end

    local putBytes, putEvent = mem.alloc(0x70), mem.alloc(0x40)
    function putNew(from, c, item) -- something that wasn't there: comes as the game has another player's come
        for k = 0, 0x68, 8 do
            mem.write("u64", putBytes + k, 0)
        end
        for k = 0, 0x38, 8 do
            mem.write("u64", putEvent + k, 0)
        end
        mem.write("u16", putBytes + 2, item[1] % 0x10000)
        mem.write("u16", putBytes + 4, item[1] // 0x10000)
        mem.write("u16", putBytes + 6, item[2] % 0x10000)
        mem.write("u16", putBytes + 8, item[2] // 0x10000)
        mem.write("s16", putBytes + 0xa, c.x)
        mem.write("s16", putBytes + 0xc, c.z)
        mem.write("u8", putBytes + 0xe, c.layer)
        mem.write("u8", putBytes + 0xf, item[1] // 0x10000 % 4)
        mem.write("u8", putBytes + 0x10, 1) -- (these two as the request's maker fills them, 0x21cc1b0)
        mem.write("u8", putBytes + 0x12, 1)
        mem.write("u8", putBytes + 0x68, from)
        mem.write("u64", putEvent + MESSAGE, putBytes)
        ed.quietly(function()
            game.call(game.base + PUT_IN_SIGHT, "v(pp)", putBytes, putEvent)
        end)
        if not same(itemOf(c), item) then
            fill(c, item)
        end
    end
    local function redraw(c)
        local at = acnh.types.FieldCell.temp()
        at.x, at.z = c.x, c.z
        at:redraw(0)
    end

    -- ---- for undo.luau: what this player changed, changed back ----------------------------------------------------------

    ed.itemIn = itemOf
    ed.furnitureIn, ed.furnitureBody, ed.eachOnFurniture = furnitureAt, bodyOf, eachOn -- (placement.luau)
    function ed.itemsInHand()
        for h in grabbed do
            local actor = bodyOf(h)
            local how = if actor ~= 0 then mem.read("u32", actor + EDITED) else STANDS
            if how ~= STANDS and how ~= REMOVING then
                return true
            end
            grabbed[h] = nil
        end
        return false
    end
    function ed.placeOf(h) -- where this furniture stands: { cell, at, yaw }, or nil
        local actor, body = bodyOf(h)
        if actor == 0 or mem.read("u32", actor + EDITED) ~= STANDS then
            return nil
        end
        local c = cellOf(actor)
        if c.layer > 1 or furnitureAt(c) ~= h then
            return nil
        end
        return { cell = c, at = readVec(body + POSITION), yaw = mem.read("u32", body + YAW2) }
    end

    local ITEM_CELLS = 0x267f02c -- (an item, its cells from its own: + 0x10 to + 0x20)
    local cellsOf = mem.alloc(0x40)
    local function eachCell(c, item, f) -- the cells an item takes in this one: f(layer, x, z); stops where f says true
        mem.write("u32", itemBytes, item[1])
        mem.write("u32", itemBytes + 4, item[2])
        game.call(game.base + ITEM_CELLS, "v(pp)", itemBytes, cellsOf)
        local x1, z1, x2, z2 = mem.read("s32", cellsOf + 0x10), mem.read("s32", cellsOf + 0x14), mem.read("s32", cellsOf + 0x20), mem.read("s32", cellsOf + 0x24)
        for x = c.x + x1, c.x + x2 do
            for z = c.z + z1, c.z + z2 do
                if f(c.layer, x, z) then
                    return true
                end
            end
        end
        return false
    end

    -- Each of `cells` { cell, now, want } gets the item it wants instead of the one it has now, or none; `moves`
    -- { h, from, to } (places as ed.placeOf has them) says which furniture goes from one to another. true; or false and
    -- why, with nothing done: a cell has something else now, or there is no room, or nothing to stand on
    function ed.swapCells(cells, moves)
        local goes, comes = {}, {} -- "layer x z" of all the cells that get empty, and that are filled
        for _, s in cells do
            local is = itemOf(s.cell)
            if layerOf(s.cell.layer) == 0 or not (is == s.now or same(is, s.now)) then
                return false, `{s.cell.x}, {s.cell.z}, layer {s.cell.layer} has something else`
            end
            if s.now then
                eachCell(s.cell, s.now, function(layer, x, z)
                    goes[`{layer} {x} {z}`] = true
                    return false
                end)
            end
            if s.want then
                eachCell(s.cell, s.want, function(layer, x, z)
                    comes[`{layer} {x} {z}`] = true
                    return false
                end)
            end
        end
        for _, s in cells do
            if s.want then
                local stands = s.cell.layer == 0
                local taken = eachCell(s.cell, s.want, function(layer, x, z)
                    local below = `0 {x} {z}`
                    stands = stands or comes[below] or ed.taken(0, x, z) and not goes[below]
                    return ed.taken(layer, x, z) and not goes[`{layer} {x} {z}`]
                end)
                if taken or not stands then
                    return false, `no place at {s.cell.x}, {s.cell.z}, layer {s.cell.layer}`
                end
            end
            if s.now and s.cell.layer == 0 and eachCell(s.cell, s.now, function(_, x, z)
                return ed.taken(1, x, z) and not goes[`1 {x} {z}`] and not comes[`0 {x} {z}`]
            end) then
                return false, `something is on what is at {s.cell.x}, {s.cell.z}`
            end
        end

        table.sort(cells, function(a, b) -- (what stands on something goes first and comes last)
            return a.cell.layer > b.cell.layer
        end)
        local wants, anew = {}, {} -- anew: "x z" on the ground of all that doesn't come from elsewhere there
        for _, s in cells do -- (the others do it in this order: what goes, then from below what comes)
            if s.now then
                ed.noteCell(s.cell.layer, layerOf(s.cell.layer), s.cell.x, s.cell.z)
            end
        end
        for i = #cells, 1, -1 do
            local s = cells[i]
            ed.noteCell(s.cell.layer, layerOf(s.cell.layer), s.cell.x, s.cell.z)
            wants[keyOf(s.cell)] = s.want
            if s.want and s.cell.layer == 0 then
                local moved = false
                for _, m in moves do
                    moved = moved or bodyOf(m.h) ~= 0 and keyOf(m.to.cell) == keyOf(s.cell)
                end
                if not moved then
                    eachCell(s.cell, s.want, function(_, x, z)
                        anew[`{x} {z}`] = true
                        return false
                    end)
                end
            end
        end
        moves = table.clone(moves)
        table.sort(moves, function(a, b)
            return a.from.cell.layer > b.from.cell.layer
        end)
        local up = {}
        for _, m in moves do
            local actor = bodyOf(m.h)
            local want = wants[keyOf(m.to.cell)]
            local is = itemOf(m.from.cell)
            -- (what goes on top of something new comes anew with it: the new one is only there some frames later, and what
            -- is put there before isn't on it for the game, and stays behind when it is moved)
            if want and m.to.cell.layer == 1 and eachCell(m.to.cell, want, function(_, x, z)
                return anew[`{x} {z}`]
            end) then
                actor = 0
            end
            if actor ~= 0 and want and is and want[1] % 0x10000 == is[1] % 0x10000 and furnitureAt(m.from.cell) == m.h
                and mem.read("u32", actor + EDITED) == STANDS then
                if ed.together() then
                    note(actor) -- (for the others it is moved, too)
                end
                local it = takeUp(m.from.cell, true)
                if it then
                    it.home = { cell = m.to.cell, item = want, at = m.to.at, yaw = m.to.yaw }
                    table.insert(up, it)
                end
            end
        end
        for _, s in cells do
            if itemOf(s.cell) then
                local thing = bodyOf(furnitureAt(s.cell)) == 0
                vanish(s.cell)
                if thing then
                    redraw(s.cell)
                end
            end
        end
        settleAll(up)
        for i = #cells, 1, -1 do
            local s = cells[i]
            if s.want and not same(itemOf(s.cell), s.want) then
                putNew(ed.me() or 0, s.cell, s.want)
                if bodyOf(furnitureAt(s.cell)) == 0 then
                    redraw(s.cell)
                end
            end
        end
        return true
    end

    local function still(from, it) -- a group for what is taken up without having been seen in the hand
        it.from = from
        table.insert(settling, { from = from, items = { it }, downAt = os.clock() })
    end

    -- The item layer's word: first what each cell loses (moved: it comes back elsewhere), then what it gets
    local function doCells(from, m)
        for _, l in m.lost do
            local c = l.cell
            local it, g, i = carriedOf(c)
            if it then
                it.put, it.cell, it.lost = nil, nil, keyOf(c)
                if not l.moved then -- (taken away while in the hand)
                    table.remove(g.items, i)
                    local actor = bodyOf(it.h)
                    if actor ~= 0 then
                        remove(actor)
                    end
                end
            else
                local item = itemOf(c)
                if item and item[1] % 0x10000 == l.id then
                    local h = furnitureAt(c)
                    if bodyOf(h) ~= 0 then
                        if lifted[h] then
                            continue
                        end
                        if l.moved then
                            local up = takeUp(c)
                            up.cell, up.lost = nil, keyOf(c)
                            still(from, up)
                        else
                            vanish(c)
                        end
                    elseif not (ed.presentTaken and ed.presentTaken(c.layer, c.x, c.z)) then
                        empty(c)
                        redraw(c)
                    end
                elseif ed.presentTaken then
                    ed.presentTaken(c.layer, c.x, c.z)
                end
            end
            ed.cellHeard(c.layer, c.x, c.z, nil)
        end
        for _, p in m.put do
            local c, it = p.cell, nil
            if p.from then
                local key = keyOf(p.from)
                it = find(function(o)
                    return o.lost == key
                end) or carriedOf(p.from)
                if not it and bodyOf(furnitureAt(p.from)) ~= 0 and (not itemOf(c) or keyOf(c) == keyOf(p.from)) then
                    it = takeUp(p.from)
                    if it then
                        still(from, it)
                    end
                end
                if not it then -- (both took the same at once: the one with the lower number has it their way)
                    local own, h = nil, 0
                    for _, e in order do
                        if keyOf(e.cell) == keyOf(p.from) then
                            own, h = e, e.h
                        end
                    end
                    local was = moved[keyOf(p.from)]
                    if not own and was and os.clock() - was.when < JUST_MOVED then
                        h = was.h
                    end
                    if bodyOf(h) ~= 0 then
                        if (ed.me() or 0) < from then
                            continue
                        end
                        if own and own.held then
                            own.cell = c
                            ed.cellHeard(c.layer, c.x, c.z, p.item)
                            continue
                        end
                        local actor, body = bodyOf(h)
                        local now = { layer = mem.read("u32", actor + LAYER), x = mem.read("s32", actor + CELL_X), z = mem.read("s32", actor + CELL_Z) }
                        lifted[h] = nil
                        if own then
                            table.remove(order, table.find(order, own))
                        end
                        takeOut(actor, now)
                        ed.cellHeard(now.layer, now.x, now.z, nil)
                        it = { h = h, key = now, cell = now, at = readVec(body + POSITION), yaw = mem.read("u32", body + YAW2) }
                        still(from, it)
                    end
                end
            end
            if it then
                it.cell, it.lost = c, nil
                it.home = { cell = c, item = p.item, at = p.at, yaw = p.item[1] // 0x10000 % 4 * (WHOLE / 4) }
                it.put = true
            elseif same(itemOf(c), p.item) then
                -- (told twice)
            elseif not (ed.presentPut and ed.presentPut(from, c.layer, c.x, c.z, p.item)) then
                if itemOf(c) then
                    vanish(c)
                end
                putNew(from, c, p.item)
            end
            ed.cellHeard(c.layer, c.x, c.z, p.item)
        end
    end

    local streams, waiting = {}, {} -- the last word of each player; words for when this console is on the island
    local function hearCells(from, at)
        local stream, count = mem.read("u16", at), mem.read("u16", at + 2)
        local last = streams[from]
        if last and last[1] == stream and (count - last[2] - 1) % 0x10000 >= 0x8000 then
            return -- (told twice)
        end
        streams[from] = { stream, count }
        local m, to = { from = from, lost = {}, put = {} }, at + 6
        local lost, put = math.min(mem.read("u8", at + 4), 11), math.min(mem.read("u8", at + 5), 3)
        for _ = 1, lost do
            local z = mem.read("u16", to + 2)
            table.insert(m.lost, { cell = cellFrom(mem.read("u16", to), z), moved = z >= 0x8000, id = mem.read("u16", to + 4) })
            to += 6
        end
        for _ = 1, put do
            local p = { cell = cellFrom(mem.read("u16", to), mem.read("u16", to + 2)) }
            p.item = { mem.read("u16", to + 4) + mem.read("u16", to + 6) * 0x10000, mem.read("u16", to + 8) + mem.read("u16", to + 10) * 0x10000 }
            local x, z = mem.read("u16", to + 12), mem.read("u16", to + 14)
            if x ~= 0xffff then
                p.from = cellFrom(x, z)
                p.at = vector.create(mem.read("u16", to + 16) / 16, mem.read("s16", to + 20) / 64, mem.read("u16", to + 18) / 16)
            end
            to += 22
            if p.cell.layer <= 1 and (not p.at or math.abs(p.at.x - p.cell.x * CELL) + math.abs(p.at.z - p.cell.z * CELL) < 2 * FAR) then
                table.insert(m.put, p)
            end
        end
        table.insert(waiting, m)
    end

    -- For sync.luau: how many of each fit in one message, and writing them
    ed.CELLS = CELLS
    local stream, count = math.floor(os.clock() * 977 + 1) % 0x10000, 0
    function ed.cellsFit(lost, put)
        return 6 + lost * 6 + put * 22 <= 76
    end
    function ed.tellCells(lost, put, done) -- lost { cell, id, moved }, put { cell, item, from, at }
        count = (count + 1) % 0x10000
        local mineNow = count
        ed.tell(CELLS, function(to)
            mem.write("u16", to, stream)
            mem.write("u16", to + 2, mineNow)
            mem.write("u8", to + 4, #lost)
            mem.write("u8", to + 5, #put)
            to += 6
            for _, l in lost do
                mem.write("u16", to, l.cell.x + l.cell.layer * 0x4000)
                mem.write("u16", to + 2, l.cell.z + (if l.moved then 0x8000 else 0))
                mem.write("u16", to + 4, l.id)
                to += 6
            end
            for _, p in put do
                mem.write("u16", to, p.cell.x + p.cell.layer * 0x4000)
                mem.write("u16", to + 2, p.cell.z)
                mem.write("u16", to + 4, p.item[1] % 0x10000)
                mem.write("u16", to + 6, p.item[1] // 0x10000)
                mem.write("u16", to + 8, p.item[2] % 0x10000)
                mem.write("u16", to + 10, p.item[2] // 0x10000)
                mem.write("u16", to + 12, if p.from then p.from.x + p.from.layer * 0x4000 else 0xffff)
                mem.write("u16", to + 14, if p.from then p.from.z else 0xffff)
                mem.write("u16", to + 16, if p.at then math.floor(p.at.x * 16 + 0.5) else 0)
                mem.write("u16", to + 18, if p.at then math.floor(p.at.z * 16 + 0.5) else 0)
                mem.write("s16", to + 20, if p.at then math.floor(p.at.y * 64 + 0.5) else 0)
                to += 22
            end
        end, nil, done)
    end

    local MOVE_SOUND, MOVE_EVERY = 5, 0.06 -- the editor moves by half squares; seconds (this port's own choice)
    local function carry(g) -- -> whether it has come to where it was put down
        if not g.track then
            return true
        end
        local there
        g.at, g.yaw, there = g.track.now()
        if math.abs(turned(g.soundYaw, g.toldYaw)) > WHOLE / 8 then
            g.soundYaw = math.floor(g.toldYaw / (WHOLE / 4) + 0.5) % 4 * (WHOLE / 4)
            ed.soundAt("Rotate", g.at)
        end
        local cx, cz = g.at.x // MOVE_SOUND, g.at.z // MOVE_SOUND
        if g.up and (cx ~= g.soundX or cz ~= g.soundZ) then -- (a cell further, as the editor sounds for who moves it)
            if g.soundX and os.clock() - (g.movedAt or 0) >= MOVE_EVERY then
                g.movedAt = os.clock()
                ed.soundAt("Move", g.at)
            end
            g.soundX, g.soundZ = cx, cz
        end
        local by = turned(g.leadYaw, g.yaw)
        local a = by / WHOLE * 2 * math.pi
        local c, s = math.cos(a), math.sin(a)
        for _, it in g.items do
            local actor, body = bodyOf(it.h)
            if actor ~= 0 then
                if it == g.lead then
                    it.at, it.yaw = g.at, g.yaw
                elseif it.off then
                    local o = it.off
                    it.at = g.at + vector.create(o.x * c + o.z * s, o.y, o.z * c - o.x * s)
                    it.yaw = (it.offYaw or 0) + by
                end
                move(body, it.at, it.yaw)
            end
        end
        if g.downAt and there and not g.landed then
            g.landed = true
            if g.up then
                ed.soundAt("Drop", g.at)
            end
        end
        return there
    end

    -- the furniture other players hold: f(who, its actor, its body, where their hand is over it)
    function ed.eachHeldItem(f)
        for from, g in held do
            local actor, body = bodyOf(if g.up then g.lead.h else 0)
            if actor ~= 0 then
                f(from, actor, body, g.hand)
            end
        end
    end
    function ed.carriedHandles() -- (for tests)
        local n = 0
        find(function()
            n += 1
            return false
        end)
        return n
    end

    game.onFrame(function()
        if not ed.hear[HELD_ITEMS] then
            ed.hear[HELD_ITEMS], ed.hear[CELLS] = hearItems, hearCells
        end
        if not ed.stage() then
            table.clear(held)
            table.clear(settling)
            table.clear(lifted)
            table.clear(order)
            mine = nil
            return
        end
        if #order > 0 then
            if ed.layout() == 0 and not mine and not ed.together() then
                table.clear(lifted)
                table.clear(order)
            else
                look()
            end
        end
        while waiting[1] do
            local m = table.remove(waiting, 1)
            local ok, problem = pcall(doCells, m.from, m)
            if not ok then
                print(`items: what player {m.from} changed: {problem}`)
            end
        end
        if next(held) == nil and #settling == 0 then
            return
        end
        local now = os.clock()
        for from, g in table.clone(held) do
            carry(g)
            if now - g.since > QUIET then -- (no word: they left)
                held[from] = nil
                settleAll(g.items)
            end
        end
        for i = #settling, 1, -1 do
            local g = settling[i]
            local there, ready, stay = carry(g), {}, {}
            local late = now - g.downAt > WAIT
            for _, it in g.items do
                table.insert(if late or it.put and there then ready else stay, it)
            end
            g.items = stay
            settleAll(ready)
            if #stay == 0 then
                table.remove(settling, i)
            end
        end
    end)
end
