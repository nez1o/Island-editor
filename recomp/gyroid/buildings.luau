-- Buildings in the island editor (Island Editor's building edit): houses, shops, bridges and inclines are hovered,
-- grabbed and dropped like furniture. Each building body gets an edit component of ours (the game's garden house
-- component's vtable with its grab / drag / drop / cancel / check slots ours) and the editor's building lookups answer
-- for them on the main island. A drop moves the building's record in 5-unit cells and rebuilds it there with the
-- island's own spawner. X on a house opens Happy Home Paradise's exterior menu, answered from the house's save data.
return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec

    local BODY_VT, SIGN_VT = 0x499b1a0, 0x49a33d0
    local COMP_VTABLE, COMP_SLOTS = 0x49a5880, 34 -- Happy Home Paradise's garden house component
    local EDIT_COMP, TRANSFORM, RECORD_INDEX = 0xc98, 0x68, 0x174 -- actor: edit component, transform (+0x2b4 angle)
    local POS, SCALE = 0x7f0, 0x818 -- body: position (and its copy 12 on), scale
    local ITEM_NONE, RECT_FULL, RECT_MIN, POS_VT_GOT = 0x267d4ac, 0x2a85468, 0x2a8622c, 0x4abbc20
    local FIELD_MGR, SLOTS, SLOT_REMOVE = 0x5535578, 0x26e8, 0x2a3cfa0
    -- A building slot's walkable shape is built by its type's own builder, as the island's load does (the type switch
    -- at 0x2981abc): bridges 0x2a3aef0, inclines 0x2a3b680, houses and shops 0x2a3a450. The house builder on a bridge
    -- or an incline gives a box you can't walk onto, so every shape this mod builds picks its builder here.
    local HOUSE_SLOT, BRIDGE_SLOT, INCLINE_SLOT = 0x2a3a450, 0x2a3aef0, 0x2a3b680
    local AT_CELL, HOVER_QUERY, EDIT_OBJECT = 0x13d0308, 0x13f1bc4, 0x13ba988
    local HOVER_PLAIN, HOVER_EXTERIOR, DESIGN_GET, DESIGN_SET = 0x13ed990, 0x13ed9dc, 0x2a914b0, 0x2a91660
    local THEME_BANNER = 0x345c280 -- the exterior menu sets its theme banner
    local PLAYER_HOUSE_OF, VILLAGER_HOUSE_OF, BODY_KIND, STYLE_FIELD = 0x2a673a0, 0x2a67620, 0x288, 0xb6f501d2
    -- the actors a building is made of: class -> where its position is
    local PARTS = { [0x499b1a0] = 0x7f0, [0x49a0bb8] = 0x808, [0x49a0838] = 0x7f0, [0x499e4d0] = 0xa78,
        [0x49a04e8] = 0x7e0, [0x49a33d0] = 0x7d8 }
    local MAX_PARTS, LIFT = 16, 5 -- a held building is 5 up, as Happy Home Paradise holds its house
    local BRIDGE, INCLINE = 26, 27
    local BRIDGE_REACH, INCLINE_REACH, BUILDING_REACH = 28, 18, 30 -- hovered within this of their middle
    local FARTHEST = 30 -- (the most of them)

    -- Bridge looks [material][shape]: log, suspension, stone, wooden, brick, iron, zen, red zen x 3 / 4 / 5 long and the
    -- diagonal 2.5 / 3.0 / 3.5
    local BRIDGE_IDS = {
        { 0x0e, 0x0d, 0x0f, 0x10, 0x11, 0x12 }, { 0x07, 0x06, 0x08, 0x09, 0x0a, 0x0b },
        { 0x00, 0x01, 0x02, 0x03, 0x04, 0x05 }, { 0x2c, 0x25, 0x2d, 0x2e, 0x2f, 0x30 },
        { 0x31, 0x26, 0x34, 0x35, 0x36, 0x37 }, { 0x27, 0x19, 0x28, 0x29, 0x2a, 0x2b },
        { 0x13, 0x0c, 0x14, 0x15, 0x16, 0x17 }, { 0x20, 0x18, 0x21, 0x22, 0x23, 0x24 },
    }
    ed.BRIDGE_IDS = BRIDGE_IDS

    function ed.bridgeLook(id) -- material, shape (from 1) of a bridge's look id
        for m, shapes in BRIDGE_IDS do
            local k = table.find(shapes, id)
            if k then
                return m, k
            end
        end
        return nil
    end

    local function trunc(v)
        return if v >= 0 then math.floor(v) else math.ceil(v)
    end

    -- ---- the records ----------------------------------------------------------------------------------------------

    function ed.recordOf(body) -- a building's index in the island's records
        local i = mem.read("u32", body + RECORD_INDEX)
        return if i < 47 then i else nil
    end

    function ed.readRecord(i) -- its 10 u16
        local recs = ed.records()
        if not recs or i < 0 or i >= 47 then
            return nil
        end
        local r = {}
        for k = 0, 9 do
            r[k + 1] = mem.read("u16", recs + i * 0x14 + k * 2)
        end
        return r
    end

    -- into the save, the island's building list (what saving writes, when it isn't the same) and the save's copies
    function ed.writeRecord(i, r)
        local recs = ed.records()
        local at = if recs then recs + i * 0x14 else 0
        local entry = ed.landEntry(i)
        for _, to in { at, if entry ~= at then entry else 0 } do
            if to ~= 0 then
                for k = 0, 9 do
                    mem.write("u16", to + k * 2, (r[k + 1] or 0) % 0x10000)
                end
            end
        end
        ed.syncSaveCopies()
    end

    local function typeOf(body)
        local recs, i = ed.records(), ed.recordOf(body)
        return if recs and i then mem.read("s16", recs + i * 0x14) else 0
    end

    function ed.slotBuilder(rtype) -- a record type's walkable shape builder, or nil for an empty record
        return if rtype == BRIDGE then BRIDGE_SLOT elseif rtype == INCLINE then INCLINE_SLOT
            elseif rtype > 0 then HOUSE_SLOT else nil
    end

    function ed.structureOf(body) -- 26 a bridge, 27 an incline, else 0
        local t = typeOf(body)
        return if t == BRIDGE or t == INCLINE then t else 0
    end

    -- Y may remove any building but those holding story or save data (player houses 1-8, Resident Services 20, the
    -- airport 22), and also those when they are a copy (an earlier record has the type): its type, else 0
    function ed.removableOf(body)
        local recs, i = ed.records(), ed.recordOf(body)
        if not recs or not i then
            return 0
        end
        local t = mem.read("s16", recs + i * 0x14)
        if t <= 0 or t == BRIDGE or t == INCLINE then
            return 0
        end
        if not ((t >= 1 and t <= 8) or t == 20 or t == 22) then
            return t
        end
        for k = 0, i - 1 do
            if mem.read("s16", recs + k * 0x14) == t then
                return t
            end
        end
        return 0
    end

    -- ---- where they are -------------------------------------------------------------------------------------------

    local function nearest(x, z, reachOf)
        local best, body = math.huge, 0
        for _, a in ed.bodies() do -- (asked every frame of the editor: the far ones are out at the first look)
            local dx = mem.read("f32", a + POS) - x
            if math.abs(dx) < FARTHEST then
                local d = dx ^ 2 + (mem.read("f32", a + POS + 8) - z) ^ 2
                if d < best and d < FARTHEST * FARTHEST then
                    local reach = reachOf(a)
                    if d < reach * reach then
                        best, body = d, a
                    end
                end
            end
        end
        return body
    end

    function ed.nearestStructure(x, z) -- the bridge or incline nearest (x, z) in its reach, or 0
        return nearest(x, z, function(a)
            local k = ed.structureOf(a)
            return if k == BRIDGE then BRIDGE_REACH elseif k == INCLINE then INCLINE_REACH else 0
        end)
    end

    function ed.nearestRemovable(x, z) -- for Y: a bridge, an incline or a building that may go
        return nearest(x, z, function(a)
            local k = ed.structureOf(a)
            if k ~= 0 then
                return if k == BRIDGE then BRIDGE_REACH else INCLINE_REACH
            end
            return if ed.removableOf(a) ~= 0 then BUILDING_REACH else 0
        end)
    end

    -- the building of a cell's middle: the house or shop whose box holds it, else the bridge or incline near it
    function ed.buildingAt(x, z)
        for _, a in ed.bodies() do
            local px = mem.read("f32", a + POS)
            if x >= px - 20 and x < px + 20 then
                local pz = mem.read("f32", a + POS + 8)
                if z >= pz - 25 and z < pz + 25 and ed.structureOf(a) == 0 then
                    return a
                end
            end
        end
        return ed.nearestStructure(x, z)
    end

    -- The square the editor draws: its half sizes and middle's offset from the body, per kind (houses and shops by
    -- record type, bridges by length), measured from screenshots; turned as the body is
    local DIM = { [0] = { 21, 22, 0, -22, 0 }, { 5, 15, 0, 0, 5 }, { 20, 17.5, 0, -5, 0 }, { 10, 10, 0, 0, 5 } }
    local TYPE_DIM = {
        [19] = { 34, 29, 0, -5 }, [20] = { 29.5, 28, 0, -5 }, [21] = { 36, 29, 0, -5 }, [24] = { 24, 24, 0, 5 },
        [25] = { 21, 25, 0, -5 },
    }
    for t = 1, 8 do
        TYPE_DIM[t] = { 26, 21, 0, -5 } -- player houses
    end
    for t = 9, 18 do
        TYPE_DIM[t] = { 21.5, 22, 0, -5 } -- villager houses
    end

    local function squareDims(body, fk)
        local rot, shape = 0, 0
        local recs, i = ed.records(), ed.recordOf(body)
        local r = if recs and i then recs + i * 0x14 else 0
        local rtype = if r ~= 0 then mem.read("s16", r) else 0
        if r ~= 0 then
            rot = bit32.band(mem.read("u16", r + 6), 3)
            if fk == 1 then
                local _, k = ed.bridgeLook(mem.read("u16", r + 8))
                shape = if k then k - 1 else 0
            end
        end
        local xf = ptr(body + TRANSFORM)
        if xf ~= 0 then -- the body's own angle is what's drawn (the record's isn't always 0-3): a turn is 2^32
            rot = bit32.band(bit32.rshift((mem.read("u32", xf + 0x2b4) + 0x20000000) % 0x100000000, 30), 3)
        end
        if fk == 0 and rtype == BRIDGE then
            fk = 1
        elseif fk == 0 and rtype == INCLINE then
            fk = 2
        end
        local dk = if fk == 1 and shape >= 3 then 3 else fk
        local d = DIM[dk]
        local hx, hz, ox, oz, per = d[1], d[2], d[3], d[4], d[5]
        if fk == 0 and TYPE_DIM[rtype] then
            local t = TYPE_DIM[rtype]
            hx, hz, ox, oz, per = t[1], t[2], t[3], t[4], 0
        end
        local len = shape % 3 + 3 -- bridges: 3 / 4 / 5 tiles
        if fk == 1 then
            hx += per * len
        end
        if dk == 3 then
            hz += per * len
        end
        for _ = 1, rot do
            hx, hz, ox, oz = hz, hx, -oz, ox
        end
        return hx, hz, ox, oz
    end

    local function kindOf(body)
        local k = ed.structureOf(body)
        return if k == BRIDGE then 1 elseif k == INCLINE then 2 else 0
    end

    -- (x, z) is under a building, bridge or incline: inside the square the editor draws for it
    function ed.builtOver(x, z)
        for _, a in ed.bodies() do
            local p = readVec(a + POS)
            local hx, hz, ox, oz = squareDims(a, kindOf(a))
            if math.abs(x - (p.x + ox)) < hx and math.abs(z - (p.z + oz)) < hz then
                return true
            end
        end
        return false
    end

    -- the square's middle minus the body, so the middle is on the 5-unit grid
    local function squareOffset(body)
        local _, _, ox, oz = squareDims(body, kindOf(body))
        local p = readVec(body + POS)
        return math.floor((p.x + ox) / 5 + 0.5) * 5 - p.x, math.floor((p.z + oz) / 5 + 0.5) * 5 - p.z
    end

    -- The game's square is W x D tiles, its middle a tile's middle for odd sizes and a tile line for even ones: the
    -- middle wanted is rounded to 5 units and the size whose parity puts it there is used (the nearer, the bigger on a
    -- tie; at most 5 tiles, the most the game draws)
    local function pickSize(half, c)
        local raw = half / 5
        local c5 = trunc(c / 5 + (if c >= 0 then 0.5 else -0.5))
        local odd = c5 % 2 ~= 0
        local lo = math.floor(raw)
        local hi = lo + 1
        if (lo % 2 ~= 0) ~= odd then
            lo -= 1
        end
        if (hi % 2 ~= 0) ~= odd then
            hi += 1
        end
        local size = if lo < 1 then hi elseif hi > 5 then lo elseif raw - lo < hi - raw then lo else hi
        return size, c5 * 5
    end

    local function footOf(body, fk) -- last tile index in x / z, and the square's middle
        local p = readVec(body + POS)
        local hx, hz, ox, oz = squareDims(body, fk)
        local w, cx = pickSize(hx, p.x + ox)
        local d, cz = pickSize(hz, p.z + oz)
        return w - 1, d - 1, cx, cz
    end

    -- ---- our edit components -----------------------------------------------------------------------------------
    -- Laid out as the game's where the editor and its reused slots read it: +0 vtable, +8 owner (a fake one: its
    -- transform at +0x68, its footprint at +0x5a8 / +0x5ac / +0x5b8 / +0x5bc), +0x10 state (1 = off), +0x14 held,
    -- +0x18..+0x60 the game's own (unused), +0x60 the body, +0x68 the position slot 0x20 gives

    local pool = game.keep("editorComponents", {}) -- { component, owner }, kept when the mod loads again
    if #pool == 0 then
        for _ = 1, 12 do
            table.insert(pool, { mem.alloc(0x80), mem.alloc(0x600) })
        end
    end
    local kept = game.keep("editorVtable", {})
    kept[1] = kept[1] or mem.alloc(COMP_SLOTS * 8)
    local vtable = kept[1]
    local info = {} -- component -> { parts = { { actor, offset, handle } }, startX, startZ, dx, dz }
    for _, p in pool do
        info[p[1]] = { parts = {}, startX = 0, startZ = 0, dx = 0, dz = 0 }
    end

    -- The villager stand-in (villagers.luau answers for it): one component and owner of our own, never written into
    -- the villager's actor (its +0xc98 is not an edit component there), so the editor finds it by this alone
    local standIn = game.keep("villagerStandIn", {})
    standIn[1] = standIn[1] or mem.alloc(0x80)
    standIn[2] = standIn[2] or mem.alloc(0x600)
    standIn[3] = standIn[3] or mem.alloc(COMP_SLOTS * 8)
    local vc, vOwner, vVtable = standIn[1], standIn[2], standIn[3]

    local function villagerOf(c) -- the villager a stand-in is for, or 0
        return if c == vc then mem.read("u64", vc + 0x60) else 0
    end

    local function compOf(actor) -- our component of an actor, or nil
        if actor == 0 then
            return nil
        end
        if actor == mem.read("u64", vc + 0x60) and ed.villagerAlive and ed.villagerAlive(actor) then
            return vc
        end
        local c = mem.read("u64", actor + EDIT_COMP)
        return if info[c] and mem.read("u64", c + 0x60) == actor then c else nil
    end

    local function held(c)
        return mem.read("s32", c + 0x14) ~= 0
    end

    function ed.grabbed(body)
        local c = compOf(body)
        return c ~= nil and held(c)
    end

    local function inUse(c)
        local body = mem.read("u64", c + 0x60)
        return body ~= 0 and ed.actorOf(mem.read("u32", body + 0x230)) == body and mem.read("u64", body + EDIT_COMP) == c
    end

    local function attach(body)
        local c = compOf(body)
        if c then
            return c
        end
        local slot = nil
        for _, p in pool do
            if not inUse(p[1]) then
                slot = p
                break
            end
        end
        if not slot then -- all in use: the first not held
            for _, p in pool do
                if not held(p[1]) then
                    slot = p
                    break
                end
            end
            if not slot then
                return nil
            end
            local old = mem.read("u64", slot[1] + 0x60)
            if mem.read("u64", old + EDIT_COMP) == slot[1] then
                mem.write("u64", old + EDIT_COMP, 0)
            end
        end
        local owner
        c, owner = slot[1], slot[2]
        for k = 0, 0x78, 8 do
            mem.write("u64", c + k, 0)
        end
        for k = 0, 0x5f8, 8 do
            mem.write("u64", owner + k, 0)
        end
        mem.write("u64", c, vtable)
        mem.write("u64", c + 8, owner)
        mem.write("u64", c + 0x60, body)
        mem.write("u64", owner + TRANSFORM, ptr(body + TRANSFORM))
        mem.write("s32", owner + 0x5b8, 3)
        mem.write("s32", owner + 0x5bc, 3)
        mem.write("u64", body + EDIT_COMP, c)
        info[c] = { parts = {}, startX = 0, startZ = 0, dx = 0, dz = 0, h = ed.handle(body) }
        return c
    end

    -- The component's body, live: a drop rebuilds the building and deletes the old body (respawnTick) while the
    -- game may still hold this component (picked up again at once: the grab is refused while it is rebuilt). Then the
    -- rebuilt body, if it has no component of its own; else nil. Read from a deleted body, its place was the island's
    -- corner: the cursor went out to sea.
    local function bodyOf(c)
        local body = mem.read("u64", c + 0x60)
        if body == 0 then
            return nil
        end
        local i = info[c]
        local h = if i and i.h then i.h else ed.handle(body)
        if h ~= 0 and ed.actorOf(h) == body then
            return body
        end
        local nh = if h ~= 0 then ed.follow(h) else 0
        local nb = if nh ~= 0 and nh ~= h then ed.actorOf(nh) else 0
        if nb == 0 or nb == body or mem.read("u64", nb + EDIT_COMP) ~= 0 then
            return nil
        end
        mem.write("u64", c + 0x60, nb)
        mem.write("u64", mem.read("u64", c + 8) + TRANSFORM, ptr(nb + TRANSFORM))
        mem.write("u64", nb + EDIT_COMP, c)
        if i then
            i.h = nh
        end
        return nb
    end

    local function shift(i, dx, dz, dy)
        local d = vector.create(dx, dy, dz)
        for _, part in i.parts do
            local a, off = part[1], part[2]
            if ed.actorOf(part[3]) == a then
                writeVec(a + off, readVec(a + off) + d)
                writeVec(a + off + 12, readVec(a + off + 12) + d)
            end
        end
    end

    -- Held like furniture: it bobs and glides to each new cell (an offset on top of its real place, undone first)
    local ZERO = vector.create(0, 0, 0)
    local heldComp, heldV, glideX, glideZ, heldT = nil, ZERO, 0, 0, 0

    local function heldUndo(c)
        if c == heldComp then
            shift(info[c], -heldV.x, -heldV.z, -heldV.y)
            heldV = ZERO
        end
    end

    local function heldTick()
        local c = heldComp
        if not c then
            return
        end
        if not held(c) or mem.read("u64", c + 0x60) == 0 then
            heldComp, heldV = nil, ZERO
            return
        end
        heldT += 1
        glideX *= 0.65
        glideZ *= 0.65
        if math.abs(glideX) < 0.05 then
            glideX = 0
        end
        if math.abs(glideZ) < 0.05 then
            glideZ = 0
        end
        local v = vector.create(glideX, 0.8 * math.sin(heldT * 0.1), glideZ)
        shift(info[c], v.x - heldV.x, v.z - heldV.z, v.y - heldV.y)
        heldV = v
    end

    local function buildingSlot(body, create) -- its collision and tiles, as Happy Home Paradise does on grab / drop
        local field = ptr(game.base + FIELD_MGR)
        if field == 0 then
            return
        end
        local idx = mem.read("u32", body + RECORD_INDEX)
        if create then
            local recs = ed.records()
            local rtype = if recs and idx < 47 then mem.read("s16", recs + idx * 0x14) else 0
            local builder = ed.slotBuilder(rtype)
            if builder then
                game.call(game.base + builder, "l(puullll)", field + SLOTS, idx, ed.playModeHash(), 0, 0, 0, 0)
            end
            if rtype == BRIDGE or rtype == INCLINE then
                ed.queueShape(idx) -- the editor's play mode builds none of theirs: built again once it has closed
            end
        else
            game.call(game.base + SLOT_REMOVE, "v(puu)", field + SLOTS, idx, ed.playModeHash())
        end
    end

    -- its record (the body's own index if it is where the body is, else the nearest at the body's x) moves by cells
    local function saveMove(index, bodyX, bodyZ, dcx, dcz)
        local recs = ed.records()
        if not recs then
            print("island editor: no building records")
            return
        end
        local bx, bz = trunc(bodyX), trunc(bodyZ)
        local best, bestDz = -1, 61
        if index < 47 and mem.read("s16", recs + index * 0x14) ~= 0 and mem.read("s16", recs + index * 0x14 + 2) * 5 == bx then
            best = index
        end
        if best < 0 then
            for i = 0, 46 do
                local r = recs + i * 0x14
                if mem.read("s16", r) ~= 0 and mem.read("s16", r + 2) * 5 == bx then
                    local dz = math.abs(mem.read("s16", r + 4) * 5 - bz)
                    if dz < bestDz then
                        best, bestDz = i, dz
                    end
                end
            end
        end
        if best < 0 then
            print(`island editor: no record at ({bx}, {bz})`)
            return nil
        end
        local r = ed.readRecord(best)
        print(`island editor: record {best} (type {r[1]}) ({r[2]}, {r[3]}) -> ({r[2] + dcx}, {r[3] + dcz})`)
        ed.beforeRecord(best)
        r[2] += dcx
        r[3] += dcz
        ed.writeRecord(best, r)
        return best
    end

    -- ---- rebuilding a building from its record ------------------------------------------------------------------
    -- The island's spawner makes new actors; the old ones (the body and its parts near it) stay until the new body
    -- has its parts, so it never blinks out. Changes meanwhile are one more rebuild after it. The editor and the menus
    -- keep old handles: old -> new is remembered.

    local respawns = {} -- { idx, from, newBody, old = { handles }, frames, dirty, bounce }
    local remap, remapOrder = {}, {}

    local function remember(from, to)
        if from ~= 0 and to and to ~= 0 and from ~= to then
            remap[from] = to
            table.insert(remapOrder, from)
            if #remapOrder > 32 then
                remap[table.remove(remapOrder, 1)] = nil
            end
        end
    end

    function ed.follow(h) -- a handle kept from before rebuilds, now
        for _ = 1, 16 do
            if h == 0 or ed.actorOf(h) ~= 0 or not remap[h] then
                break
            end
            h = remap[h]
        end
        return h
    end

    function ed.respawnPending(body)
        local idx = mem.read("u32", body + RECORD_INDEX)
        for _, r in respawns do
            if r.idx == idx then
                return true
            end
        end
        return false
    end

    local function nearBody(a, b, idx) -- a part of the building at b (not its sign, nor a body of another record)
        local vt = ed.vt(a)
        local off = PARTS[vt]
        if not off or vt == SIGN_VT then
            return false
        end
        if vt == BODY_VT and (not idx or mem.read("u32", a + RECORD_INDEX) ~= idx) then
            return false -- a bridge or building standing close by
        end
        local p = readVec(a + off)
        return math.abs(p.x - b.x) <= 8 and math.abs(p.z - b.z) <= 8
    end
    ed.nearBody = nearBody

    function ed.moveRecord(body, i, r) -- its record as it is to be, and the building rebuilt there (undo.luau)
        buildingSlot(body, false)
        ed.writeRecord(i, r)
        if ed.structureOf(body) ~= 0 then
            ed.queueShape(i)
        end
        buildingSlot(body, true)
        ed.respawn(body, true)
    end

    local function startRespawn(r, body)
        r.idx = mem.read("u32", body + RECORD_INDEX)
        r.old, r.frames, r.dirty = {}, 0, false
        local structure = ed.structureOf(body) ~= 0
        local b = readVec(body + POS)
        ed.actors(function(a)
            if #r.old <= MAX_PARTS and (a == body or (structure and ed.vt(a) == BODY_VT and mem.read("u32", a + RECORD_INDEX) == r.idx)
                or (not structure and nearBody(a, b, r.idx))) then
                table.insert(r.old, ed.handle(a))
            end
            return false
        end)
        r.from = ed.handle(body)
        r.newBody = ed.spawnRecord(r.idx)
        if not r.newBody then
            return false
        end
        remember(r.from, r.newBody)
        print(`island editor: building {r.idx} rebuilt ({#r.old} old actors)`)
        return true
    end

    function ed.respawn(body, bounce)
        local idx = mem.read("u32", body + RECORD_INDEX)
        for _, r in respawns do
            if r.idx == idx then
                r.dirty = true -- one is running: again after it
                r.bounce = r.bounce or bounce
                return
            end
        end
        if #respawns < 4 then
            local r = { bounce = bounce }
            if startRespawn(r, body) then
                table.insert(respawns, r)
            end
        end
    end

    -- a dropped bridge or incline lands with a little bounce, like furniture
    local BOUNCE = { 2, 3.5, 4, 3.5, 2.2, 0.6, -0.8, -0.6, 0.3, 0.6, 0.2, 0 }
    local bounceH, bounceF, bounceBase = 0, -1, 0

    local function bounceTick()
        if bounceF < 0 then
            return
        end
        local b = ed.actorOf(bounceH)
        if b == 0 then
            bounceF = -1
            return
        end
        if bounceF == 0 then
            bounceBase = mem.read("f32", b + POS + 4)
        end
        local y = bounceBase + BOUNCE[bounceF + 1]
        mem.write("f32", b + POS + 4, y)
        mem.write("f32", b + POS + 16, y)
        bounceF += 1
        if bounceF >= #BOUNCE then
            bounceF = -1
        end
    end

    local function respawnTick()
        for i = #respawns, 1, -1 do
            local r = respawns[i]
            r.frames += 1
            local nb = ed.actorOf(r.newBody)
            if nb == 0 then -- the spawner's handle doesn't always resolve: the record's body that isn't an old one
                for _, a in ed.bodies() do
                    if mem.read("u32", a + RECORD_INDEX) == r.idx and not table.find(r.old, ed.handle(a)) then
                        nb = a
                        break
                    end
                end
            end
            local ready = r.frames >= 150
            if nb ~= 0 and r.frames >= 2 and ed.structureOf(nb) ~= 0 then
                ready = true -- a bridge or incline is its body alone
            end
            if nb ~= 0 and r.frames >= 4 and not ready then
                if r.frames >= 90 then
                    ready = true
                else
                    local b = readVec(nb + POS)
                    ed.actors(function(a)
                        if a ~= nb and nearBody(a, b, r.idx) and not table.find(r.old, ed.handle(a)) then
                            ready = true
                            return true
                        end
                        return false
                    end)
                end
            end
            if ready then
                table.remove(respawns, i)
                if nb == 0 then
                    print(`island editor: building {r.idx} was not rebuilt - left as it was`)
                else
                    remember(r.from, ed.handle(nb))
                    if r.bounce and ed.structureOf(nb) ~= 0 then
                        bounceH, bounceF = ed.handle(nb), 0
                    end
                    for _, h in r.old do
                        local a = ed.actorOf(h)
                        if a ~= 0 and a ~= nb then
                            ed.delete(a)
                        end
                    end
                    if r.dirty then
                        local again = { bounce = r.bounce }
                        if startRespawn(again, nb) then
                            table.insert(respawns, again)
                        end
                    end
                end
            end
        end
    end

    -- ---- the component's slots -----------------------------------------------------------------------------------

    -- The cursor's place while it points at a building, bridge or incline not held (the cursor lookup sets it): the
    -- game draws its hand at 0x20's place, and at the square's middle the hand jumped off the cursor (4 tiles to a
    -- bridge's middle, and up to its deck). Held, the hand follows the middle with what it carries.
    local pointedAt = {} -- component -> { x, z, os.clock() }

    local function posOf(c) -- 0x20: the square's middle (under a held one, as the game reports its house)
        local body = bodyOf(c)
        if not body then -- gone: where it was last
            return c + 0x68
        end
        if ed.borrowed and ed.borrowed(body) and ed.spawn.cam then -- a build menu's house: at the cursor, out of sight
            local cam = ed.spawn.cam
            writeVec(c + 0x68, vector.create(cam.x, readVec(body + POS).y - 1000, cam.z))
            return c + 0x68
        end
        local p = readVec(body + POS)
        local at = pointedAt[c]
        if at and not held(c) and os.clock() - at[3] < 1 then -- pointed at: the hand stays on the cursor
            writeVec(c + 0x68, vector.create(at[1], p.y, at[2]))
            return c + 0x68
        end
        local hv = if c == heldComp then heldV else ZERO
        local ox, oz = squareOffset(body)
        writeVec(c + 0x68, vector.create(p.x - hv.x + ox, p.y - hv.y - (if held(c) then LIFT else 0), p.z - hv.z + oz))
        return c + 0x68
    end

    -- for buildings other players hold (builds.luau): a building's actors, and moving them
    function ed.buildingParts(body)
        local parts, b = {}, readVec(body + POS)
        if ed.structureOf(body) ~= 0 then -- a bridge or incline is its body alone
            return { { body, POS, ed.handle(body) } }
        end
        ed.actors(function(a)
            local vt = ed.vt(a)
            local off = PARTS[vt]
            if off and #parts < MAX_PARTS then
                local p = readVec(a + (if vt == SIGN_VT then 0x160 else off))
                if math.abs(p.x - b.x) <= 8 and math.abs(p.z - b.z) <= 8 then
                    table.insert(parts, { a, off, ed.handle(a) })
                end
            end
            return false
        end)
        return parts
    end
    function ed.shiftParts(parts, d)
        shift({ parts = parts }, d.x, d.z, d.y)
    end
    -- the one held here: its record, its body, where it was picked up; nil when none is
    function ed.heldBuilding()
        local c = heldComp
        if not c or c == vc or not held(c) then
            return nil
        end
        local body = bodyOf(c)
        local idx = if body then mem.read("u32", body + RECORD_INDEX) else 47
        if not body or idx >= 47 or not info[c].start or ed.borrowed and ed.borrowed(body) then
            return nil
        end
        return idx, body, info[c].start
    end

    local function grab(c) -- 0x58: the building's actors around the body
        local body = bodyOf(c) or 0
        if mem.read("s32", c + 0x10) == 1 or body == 0 then
            return false
        end
        if ed.respawnPending(body) then -- just dropped and still being rebuilt
            return false
        end
        local i = info[c]
        local b = readVec(body + POS)
        i.parts = ed.buildingParts(body)
        i.start = b
        i.startX, i.startZ, i.dx, i.dz = b.x, b.z, 0, 0
        i.fromX, i.fromZ = nil, nil -- the first drag's place: moves are counted from it
        mem.write("s32", c + 0x14, 1)
        shift(i, 0, 0, LIFT)
        heldComp, heldV, glideX, glideZ, heldT = c, ZERO, 0, 0, 0
        buildingSlot(body, false)
        ed.fx(nil, "家具をつかむ", b)
        return true
    end

    local function roundStep(v, step)
        return trunc(v / step + (if v >= 0 then 0.5 else -0.5)) * step
    end

    local function drag(c, pos) -- 0x68: to the square's middle at pos (+8 x, +0x10 z), in 5-unit cells
        if pos == 0 or not held(c) or not bodyOf(c) then
            return
        end
        local i = info[c]
        -- Moves counted from the first drag's place: the hand is on the cursor where it picked the building up
        -- (pointedAt), not on its middle, and whatever the game keeps between the two is left out.
        local px, pz = mem.read("f32", pos + 8), mem.read("f32", pos + 0x10)
        if not i.fromX then
            i.fromX, i.fromZ = px, pz
        end
        local tx = roundStep(px - i.fromX, 5)
        local tz = roundStep(pz - i.fromZ, 5)
        if tx == i.dx and tz == i.dz then
            return
        end
        local mx, mz = tx - i.dx, tz - i.dz
        if c == heldComp then -- it seems to stay, then glides over
            glideX -= mx
            glideZ -= mz
            heldV = vector.create(heldV.x - mx, heldV.y, heldV.z - mz)
        else
            shift(i, mx, mz, 0)
        end
        i.dx, i.dz = tx, tz
    end

    local function drop(c, pos) -- 0x78: kept where it is
        if not held(c) then
            return
        end
        if not bodyOf(c) then -- its body is gone: nothing to put down
            if c == heldComp then
                heldComp, heldV = nil, ZERO
            end
            mem.write("s32", c + 0x14, 0)
            return
        end
        drag(c, pos)
        heldUndo(c)
        heldComp = nil
        mem.write("s32", c + 0x14, 0)
        local i = info[c]
        shift(i, 0, 0, -LIFT)
        local body = mem.read("u64", c + 0x60)
        local moved = i.dx ~= 0 or i.dz ~= 0
        if moved then
            local index = mem.read("u32", body + RECORD_INDEX)
            local rec = saveMove(index, i.startX, i.startZ, trunc(i.dx / 5), trunc(i.dz / 5))
            if rec and ed.structureOf(body) ~= 0 then
                ed.queueShape(rec) -- its shape at the new spot, once the editor has closed
            end
        end
        buildingSlot(body, true)
        ed.fx(nil, "家具をはなす", readVec(body + POS))
        if moved then
            ed.respawn(body, true) -- rebuilt there: its ground height, door and all
        end
    end

    local function cancel(c) -- 0x60: put back
        if not held(c) then
            return
        end
        if not bodyOf(c) then
            if c == heldComp then
                heldComp, heldV = nil, ZERO
            end
            mem.write("s32", c + 0x14, 0)
            return
        end
        heldUndo(c)
        heldComp = nil
        local i = info[c]
        shift(i, -i.dx, -i.dz, -LIFT)
        i.dx, i.dz = 0, 0
        mem.write("s32", c + 0x14, 0)
        buildingSlot(mem.read("u64", c + 0x60), true)
    end

    -- 0xb0: the editor shows its "Y Remove" for those Y removes (structures.luau)
    local function canRemove(c)
        local body = mem.read("u64", c + 0x60)
        return if body ~= 0 and not ed.menuOpen and (ed.structureOf(body) ~= 0 or ed.removableOf(body) ~= 0) then 1 else 0
    end

    local noop = game.callback("v(p)", function() end) -- destructors: ours are kept
    local slots = {
        [0x10] = noop,
        [0x18] = noop,
        [0x20] = game.callback("p(p)", posOf),
        [0x58] = game.callback("b(p)", grab),
        [0x60] = game.callback("v(p)", cancel),
        [0x68] = game.callback("v(pp)", drag),
        [0x70] = game.callback("u(plp)", function(c) return if held(c) then 1 else 0 end), -- anywhere goes
        [0x78] = game.callback("v(pp)", drop),
        [0xb0] = game.callback("u(p)", canRemove),
    }
    for k = 0, COMP_SLOTS - 1 do
        mem.write("u64", vtable + k * 8, slots[k * 8] or mem.read("u64", game.base + COMP_VTABLE + k * 8))
    end

    game.onUnload(function() -- the slots go with this load
        for _, p in pool do
            local body = mem.read("u64", p[1] + 0x60)
            if inUse(p[1]) then
                mem.write("u64", body + EDIT_COMP, 0)
            end
            mem.write("u64", p[1] + 0x60, 0)
        end
    end)

    -- ---- the villager stand-in's slots ----------------------------------------------------------------------------
    -- The editor points at, grabs, carries and puts down a villager as it does a building: its own hand, its sounds
    -- (the grab and drop slots play the editor's, as for a building) and its button guide. villagers.luau moves the
    -- villager: ed.villagerPos(actor), ed.villagerGrab(actor), ed.villagerMove(actor, dx, dz), ed.villagerDrop(actor),
    -- ed.villagerCancel(actor).

    local vPointed = nil -- { x, z, os.clock() }: the cursor while it points at the villager
    local vFrom = nil -- the first drag's place, held

    local function vHeld()
        return mem.read("s32", vc + 0x14) ~= 0
    end

    local function vPos(c) -- 0x20
        local a = villagerOf(c)
        local p = if a ~= 0 and ed.villagerAlive(a) then ed.villagerPos(a) else nil
        if not p then
            return c + 0x68
        end
        if not vHeld() and vPointed and os.clock() - vPointed[3] < 1 then
            writeVec(c + 0x68, vector.create(vPointed[1], p.y, vPointed[2]))
        else
            writeVec(c + 0x68, vector.create(p.x, ed.groundAt(p.x, p.z), p.z))
        end
        return c + 0x68
    end

    local function vGrab(c) -- 0x58
        local a = villagerOf(c)
        if mem.read("s32", c + 0x10) == 1 or a == 0 or not ed.villagerAlive(a) or not ed.villagerGrab(a) then
            return false
        end
        vFrom = nil
        mem.write("s32", c + 0x14, 1)
        ed.fx(nil, "家具をつかむ", ed.villagerPos(a))
        return true
    end

    local function vDrag(c, pos) -- 0x68: moved by as much as the cursor, from the first drag's place
        local a = villagerOf(c)
        if pos == 0 or not vHeld() or a == 0 or not ed.villagerAlive(a) then
            return
        end
        local px, pz = mem.read("f32", pos + 8), mem.read("f32", pos + 0x10)
        if not vFrom then
            vFrom = { px, pz }
        end
        ed.villagerMove(a, px - vFrom[1], pz - vFrom[2])
    end

    local function vDrop(c, pos) -- 0x78
        if not vHeld() then
            return
        end
        vDrag(c, pos)
        mem.write("s32", c + 0x14, 0)
        local a = villagerOf(c)
        if a ~= 0 and ed.villagerAlive(a) then
            ed.villagerDrop(a)
            ed.fx(nil, "家具をはなす", ed.villagerPos(a))
        end
    end

    local function vCancel(c) -- 0x60: back where it was picked up
        if not vHeld() then
            return
        end
        mem.write("s32", c + 0x14, 0)
        local a = villagerOf(c)
        if a ~= 0 and ed.villagerAlive(a) then
            ed.villagerCancel(a)
        end
    end

    function ed.villagerCarried() -- the villager the editor holds, or 0
        return if vHeld() then villagerOf(vc) else 0
    end

    function ed.villagerLetGo() -- the editor closed while one was held (villagers.luau puts it down)
        mem.write("s32", vc + 0x14, 0)
    end

    local vSlots = {
        [0x10] = noop,
        [0x18] = noop,
        [0x20] = game.callback("p(p)", vPos),
        [0x58] = game.callback("b(p)", vGrab),
        [0x60] = game.callback("v(p)", vCancel),
        [0x68] = game.callback("v(pp)", vDrag),
        [0x70] = game.callback("u(plp)", function() return if vHeld() then 1 else 0 end),
        [0x78] = game.callback("v(pp)", vDrop),
        [0xb0] = game.callback("u(p)", function() return 0 end), -- no "Y Remove"
    }
    for k = 0, COMP_SLOTS - 1 do
        mem.write("u64", vVtable + k * 8, vSlots[k * 8] or mem.read("u64", game.base + COMP_VTABLE + k * 8))
    end
    game.onUnload(function()
        mem.write("u64", vc + 0x60, 0)
        mem.write("s32", vc + 0x14, 0)
    end)

    -- the stand-in made the villager's: a 1-tile square on the villager's tile; its middle, or nil
    local function standInFor(a)
        if mem.read("u64", vc + 0x60) ~= a or mem.read("u64", vc) ~= vVtable then
            if vHeld() then -- (one is carried: not another)
                return nil
            end
            for k = 0, 0x78, 8 do
                mem.write("u64", vc + k, 0)
            end
            for k = 0, 0x5f8, 8 do
                mem.write("u64", vOwner + k, 0)
            end
            mem.write("u64", vc, vVtable)
            mem.write("u64", vc + 8, vOwner)
            mem.write("u64", vc + 0x60, a)
        end
        mem.write("u64", vOwner + TRANSFORM, ptr(a + TRANSFORM)) -- (an actor's +0x68, as for a building)
        mem.write("s32", vOwner + 0x5a8, 0)
        mem.write("s32", vOwner + 0x5ac, 1)
        mem.write("s32", vOwner + 0x5b8, 0)
        mem.write("s32", vOwner + 0x5bc, 0)
        local p = ed.villagerPos(a)
        return math.floor(p.x / 5) * 5 + 2.5, p.y, math.floor(p.z / 5) * 5 + 2.5
    end

    function ed.pointingAtVillager() -- the cursor lookup found a villager just now
        return vPointed ~= nil and os.clock() - vPointed[3] < 0.15
    end

    -- ---- the editor's lookups ------------------------------------------------------------------------------------

    local at = mem.alloc(0x20) -- { vtable, Vec3f, u32 angle, u32 0 }: a position argument
    local atCellClock = -10

    -- the building whose square holds the cursor cell (query +8 / +0xc, 5-unit cells): its full rect and its first
    -- cell as the game makes them, and its actor's handle
    game.hook(game.base + AT_CELL, "u(plppllll)", function(original, q, flags, out, minOut, a4, a5, a6, a7)
        if q == 0 or not ed.map() then
            return original(q, flags, out, minOut, a4, a5, a6, a7)
        end
        ed.swapOff() -- (the editor's building check is past: the play modes are as they were)
        if ed.inHover() then
            atCellClock = os.clock()
        end
        -- just after D-pad left (a build menu): the borrowed house, wherever the cursor is
        local spawning = ed.spawning and ed.spawning()
        local body = if spawning then ed.spawnHouse() elseif vHeld() then 0 -- (a villager carried: it alone)
            else ed.buildingAt(mem.read("s32", q + 8) * 5 + 2.5, mem.read("s32", q + 0xc) * 5 + 2.5)
        -- just dropped and still being rebuilt (about a second and a half): no building there yet. A grab refused
        -- once the game had it left the game holding nothing, and the cursor went out to sea as it was moved.
        if body ~= 0 and not spawning and ed.respawnPending(body) then
            return 0
        end
        if body == 0 and not spawning and not heldComp and ed.villagerAt then -- no building: a villager there
            local cellX, cellZ = mem.read("s32", q + 8) * 5 + 2.5, mem.read("s32", q + 0xc) * 5 + 2.5
            local v = if vHeld() then villagerOf(vc) else ed.villagerAt(cellX, cellZ)
            local vx, vy, vz
            if v ~= 0 and ed.villagerAlive(v) then
                vx, vy, vz = standInFor(v)
            end
            if not vx then
                return 0
            end
            if not vHeld() then
                vPointed = { cellX, cellZ, os.clock() }
            end
            mem.write("u64", at, ptr(game.base + POS_VT_GOT) + 0x10)
            writeVec(at + 8, vector.create(vx, vy, vz))
            mem.write("u32", at + 0x14, 0)
            mem.write("u32", at + 0x18, 0)
            if out ~= 0 then
                game.call(game.base + RECT_FULL, "v(ppp)", vc, out, at)
            end
            if minOut ~= 0 then
                game.call(game.base + RECT_MIN, "v(ppp)", vc, minOut, at)
            end
            return ed.handle(v)
        end
        local c = if body ~= 0 then attach(body) else nil
        if not c then
            return 0
        end
        if not spawning and not ed.borrowed(body) then
            pointedAt[c] = { mem.read("s32", q + 8) * 5 + 2.5, mem.read("s32", q + 0xc) * 5 + 2.5, os.clock() }
        end
        local p = readVec(posOf(c))
        local y, cx, cz = p.y, p.x, p.z
        local owner = mem.read("u64", c + 8)
        if ed.borrowed(body) then -- one tile, not its square
            mem.write("s32", owner + 0x5b8, 0)
            mem.write("s32", owner + 0x5bc, 0)
        else
            local tx, tz
            tx, tz, cx, cz = footOf(body, kindOf(body))
            mem.write("s32", owner + 0x5a8, 0) -- the square is (+0x5b8 + 1) x (+0x5bc + 1) tiles
            mem.write("s32", owner + 0x5ac, 1)
            mem.write("s32", owner + 0x5b8, tx)
            mem.write("s32", owner + 0x5bc, tz)
        end
        mem.write("u64", at, ptr(game.base + POS_VT_GOT) + 0x10)
        writeVec(at + 8, vector.create(cx, y, cz))
        mem.write("u32", at + 0x14, mem.read("u32", ptr(body + TRANSFORM) + 0x2b4))
        mem.write("u32", at + 0x18, 0)
        if out ~= 0 then
            game.call(game.base + RECT_FULL, "v(ppp)", c, out, at)
        end
        if minOut ~= 0 then
            game.call(game.base + RECT_MIN, "v(ppp)", c, minOut, at)
        end
        return ed.handle(body)
    end)

    -- The hand's place, worked out at the end of the editor's frame (layout +0xf10: the cursor's x and z): over an object
    -- (layout +0xb40, its edit component by the handle at +0x90 of that) it is as high as the
    -- highest ground under the object's square, laid around 0x20's place. That is the cursor for a building pointed at
    -- (pointedAt), so near its edge the square reached past it, and the hand jumped up and down as the cursor moved.
    -- Over a building it stays at the building's own height. (A bridge or incline: as the game has it, for its deck.)
    local EDITOR_DRAW, HAND_Y, UNDER = 0x13c6300, 0xf14, 0xb40
    local deck = { body = 0, y = 0, at = -10 } -- the bridge last pointed at, the hand's height on it, when
    -- The height of the bridge's deck at (x, z), for the camera (editor.luau): the hand's own while a bridge is pointed
    -- at, and the last of it while the cursor is still over that one (a menu open, something carried); else nil
    function ed.deckHeight(x, z)
        if os.clock() - deck.at < 0.1 then
            return deck.y
        end
        if deck.body == 0 or table.find(ed.bodies(), deck.body) == nil or ed.structureOf(deck.body) ~= BRIDGE
            or ed.grabbed(deck.body) then
            return nil
        end
        local p = readVec(deck.body + POS)
        local hx, hz, ox, oz = squareDims(deck.body, 1)
        return if math.abs(x - (p.x + ox)) < hx and math.abs(z - (p.z + oz)) < hz then deck.y else nil
    end
    game.hook(game.base + EDITOR_DRAW, "v(p)", function(original, l)
        original(l)
        if l == 0 or l ~= ed.layout() or not ed.map() or ed.editState() > 1 -- (pointing, or A just pressed)
            or mem.read("u32", l + UNDER + 0x18) == 0 or mem.read("u32", l + UNDER + 0x98) == 0 then
            return
        end
        local c = game.call(game.base + EDIT_OBJECT, "p(p)", l + UNDER + 0x90)
        local body = if info[c] and not held(c) then bodyOf(c) else nil
        if body and ed.structureOf(body) == 0 and not ed.borrowed(body) then
            mem.write("f32", l + HAND_Y, readVec(body + POS).y)
        elseif body and ed.structureOf(body) == BRIDGE then
            deck.body, deck.y, deck.at = body, mem.read("f32", l + HAND_Y), os.clock()
        end
    end)

    -- the building the editor's hover is on (its building check ran just now, so no item is), or 0
    function ed.hoveredBody()
        local c = ed.cursor()
        if not c or os.clock() - atCellClock > 0.1 then
            return 0
        end
        return ed.buildingAt(math.floor(c.x / 5) * 5 + 2.5, math.floor(c.z / 5) * 5 + 2.5)
    end

    -- the hover's answer for a building of ours (kind 4: its square, angle and handle)
    local item = mem.alloc(8)
    game.hook(game.base + HOVER_QUERY, "b(pppp)", function(original, holder, q, hp, rect)
        if q ~= 0 and hp ~= 0 and rect ~= 0 and ed.map() then
            local h = mem.read("u32", hp)
            local body = ed.actorOf(h)
            if body ~= 0 and compOf(body) then
                local x0, z0 = mem.read("s32", rect + 0x10), mem.read("s32", rect + 0x14)
                local x1, z1 = mem.read("s32", rect + 0x20), mem.read("s32", rect + 0x24)
                mem.write("u32", item, 0xfffe)
                mem.write("u32", item + 4, 0)
                game.call(game.base + ITEM_NONE, "v(p)", item)
                mem.write("f32", q + 0x28, (x0 * 5 + x1 * 5 + 5) * 0.5)
                local isV = compOf(body) == vc
                mem.write("f32", q + 0x2c, if isV then ed.villagerPos(body).y else mem.read("f32", body + POS + 4))
                mem.write("f32", q + 0x30, (z0 * 5 + z1 * 5 + 5) * 0.5)
                mem.write("u32", q + 0x34, if isV then 0 else mem.read("u32", ptr(body + TRANSFORM) + 0x2b4))
                mem.write("u32", q + 0x38, 0)
                mem.write("u32", q + 0x60, mem.read("u32", item))
                mem.write("u32", q + 0x64, mem.read("u32", item + 4))
                mem.write("u32", q + 0x8c, h)
                mem.write("u32", q + 0x98, 2)
                mem.write("u32", q + 0xa0, h)
                mem.write("u32", q + 0x18, 4)
                return true
            end
        end
        return original(holder, q, hp, rect)
    end)

    local function editObject(h) -- a hover / held handle (+8 kind 2 / 3, +0x10 actor): our component
        local kind = mem.read("u32", h + 8)
        if kind ~= 2 and kind ~= 3 then
            return nil
        end
        return compOf(ed.actorOf(mem.read("u32", h + 0x10)))
    end

    game.hook(game.base + EDIT_OBJECT, "p(p)", function(original, h)
        if h ~= 0 and ed.map() then
            local c = editObject(h)
            if c then
                return c
            end
        end
        return original(h)
    end)

    -- a hovered building of ours is a "plain" house (the outline of its size), not Happy Home Paradise's own
    local function ours(q)
        return q ~= 0 and ed.map() and mem.read("s32", q + 0x18) == 4 and editObject(q + 0x90) ~= nil
    end
    game.hook(game.base + HOVER_PLAIN, "b(p)", function(original, q)
        return ours(q) or original(q)
    end)
    game.hook(game.base + HOVER_EXTERIOR, "b(p)", function(original, q)
        if ours(q) then
            return false
        end
        return original(q)
    end)

    -- ---- house exteriors: Happy Home Paradise's exterior menu on island houses ------------------------------------
    -- The menu reads the design with 0x2a914b0 (out, handle) and applies a choice with 0x2a91660 (handle, design),
    -- both only for its own house. For an island house: design = { u16 style, exterior, roof, door, 8 bytes door
    -- decoration }, from the house's save data (player houses: +0x119228 + i * 0xfa08 -> ids +4, copy +0xa,
    -- decoration +0x289fc; villager houses: +0x1962d8 + i * 0x10d8 -> ids +8, copy +0xe, decoration +0x1c8); a choice
    -- is written there and the house rebuilt.

    local index = mem.alloc(8)
    local function houseExt(body)
        local S = ed.saveMain()
        if S == 0 or body == 0 then
            return nil
        end
        local kind = mem.read("s32", body + BODY_KIND)
        mem.write("s32", index, 0)
        if bit32.band(game.call(game.base + VILLAGER_HOUSE_OF, "u(pi)", index, kind), 1) ~= 0 then
            local i = mem.read("s32", index)
            if i >= 0 and i < 10 then
                local R = ed.saveView(S + 0x1962d8 + i * 0x10d8)
                return { ids = R + 8, ids2 = R + 0xe, deco = R + 0x1c8 }
            end
        end
        mem.write("s32", index, 0)
        if bit32.band(game.call(game.base + PLAYER_HOUSE_OF, "u(pi)", index, kind), 1) ~= 0 then
            local i = mem.read("s32", index)
            if i >= 0 and i < 8 then
                local R = ed.saveView(S + 0x119228 + i * 0xfa08)
                return { ids = R + 4, ids2 = R + 0xa, deco = R + 0x289fc }
            end
        end
        return nil
    end

    function ed.hasExterior(body)
        return houseExt(body) ~= nil
    end

    local function styleOf(id) -- the exterior param row of an id: its style column
        local obj = ptr(game.base + FIELD_MGR)
        if obj == 0 then
            return 0
        end
        local r = id - mem.read("u16", obj + 0x9f0)
        if r < 0 or r >= mem.read("u32", obj + 0x9d0) then
            return 0
        end
        local row = ptr(mem.read("u64", obj + 0x9d8) + r * 8)
        if row == 0 or mem.read("u32", row) == 0 then
            return 0
        end
        local hdr = row - mem.read("u32", row)
        local f = hdr + (if mem.read("u8", hdr + 10) ~= 0 then 0x1c else 0xc)
        for _ = 1, mem.read("u16", hdr + 8) do
            if mem.read("u32", f) == STYLE_FIELD then
                local off = mem.read("s32", f + 4)
                return mem.read("u16", row + (if off == -1 then 0 else off))
            end
            f += 8
        end
        return 0
    end

    local function houseBody(handle)
        local a = ed.actorOf(ed.follow(handle))
        return if a ~= 0 and ed.vt(a) == BODY_VT then a else 0
    end

    game.hook(game.base + DESIGN_GET, "v(pu)", function(original, out, handle)
        if out == 0 or not ed.map() then
            return original(out, handle)
        end
        local body = houseBody(handle)
        local e = houseExt(body)
        if ed.menuOn(if e then 0 else body) then
            return -- a bridge / incline: no design ("none"), the menu starts on its tab (homemenu.luau)
        end
        if not e then
            return original(out, handle)
        end
        mem.write("u16", out, styleOf(mem.read("u16", e.ids)))
        for k = 0, 2 do
            mem.write("u16", out + 2 + k * 2, mem.read("u16", e.ids + k * 2))
        end
        mem.write("u32", out + 8, mem.read("u32", e.deco))
        mem.write("u32", out + 12, mem.read("u32", e.deco + 4))
    end)

    game.hook(game.base + DESIGN_SET, "u(upllllll)", function(original, handle, design, a2, a3, a4, a5, a6, a7)
        if ed.map() and ed.menuKeepsHouse() then -- the build menu, or a menu on a bridge / incline: not for a house
            return 1
        end
        local body = if design ~= 0 and ed.map() then houseBody(handle) else 0
        local e = body ~= 0 and houseExt(body)
        if not e then
            return original(handle, design, a2, a3, a4, a5, a6, a7)
        end
        ed.beforeHouse(ed.recordOf(body), body)
        for k = 0, 2 do
            local d = mem.read("u16", design + 2 + k * 2)
            if d ~= 0xffff then
                mem.write("u16", e.ids + k * 2, d)
                mem.write("u16", e.ids2 + k * 2, d)
            end
        end
        mem.write("u32", e.deco, mem.read("u32", design + 8))
        mem.write("u32", e.deco + 4, mem.read("u32", design + 12))
        print(`island editor: house exterior {mem.read("u16", e.ids)} {mem.read("u16", e.ids + 2)} {mem.read("u16", e.ids + 4)}`)
        ed.respawn(body)
        return 1
    end)

    -- a house's exterior as undo.luau keeps it: its ids and its door decoration
    function ed.exteriorOf(body)
        local e = houseExt(body)
        if not e then
            return nil
        end
        return { mem.read("u16", e.ids), mem.read("u16", e.ids + 2), mem.read("u16", e.ids + 4),
            mem.read("u32", e.deco), mem.read("u32", e.deco + 4) }
    end
    function ed.setExterior(body, look)
        local e = houseExt(body)
        if not e then
            return
        end
        for k = 0, 2 do
            mem.write("u16", e.ids + k * 2, look[k + 1])
            mem.write("u16", e.ids2 + k * 2, look[k + 1])
        end
        mem.write("u32", e.deco, look[4])
        mem.write("u32", e.deco + 4, look[5])
        ed.respawn(body)
    end

    -- the menu's theme banner (island houses have none): its pane N_InOut_00 hidden
    local function paneNamed(p, name) -- (this runs for other layouts too: their +0x90 isn't always a pointer)
        if type(p) ~= "number" or p < 0x10000 or p >= 0x800000000000 or p % 8 ~= 0 then
            return false
        end
        local ok, s = pcall(mem.string, p + 0xb0, 24)
        return ok and s == name
    end
    game.hook(game.base + THEME_BANNER, "v(p)", function(original, obj)
        original(obj)
        if obj == 0 or not ed.map() then
            return
        end
        local text = ptr(obj + 0x90)
        if not paneNamed(text, "T_Text_00") then
            return
        end
        local centre = ptr(text + 0x18)
        local capture = if paneNamed(centre, "N_Center_00") then ptr(centre + 0x18) else 0
        local banner = if paneNamed(capture, "N_Capture_00") then ptr(capture + 0x18) else 0
        if paneNamed(banner, "N_InOut_00") then
            local flag = mem.read("u8", banner + 0x58)
            if bit32.band(flag, 1) ~= 0 then
                mem.write("u8", banner + 0x58, bit32.band(flag, 0xfe))
            end
        end
    end)

    -- ---- each frame ------------------------------------------------------------------------------------------------

    -- The game builds houses and shops at the cliff level's height: on the beach they hung in the air. Every 20 frames
    -- one whose middle is above the ground (by 0.3 to 20) is put on it, with its parts (bridges, inclines and a held
    -- one are left alone)
    local snapFrame, toSnap = 0, {} -- (their handles)
    local function snapToGround()
        snapFrame += 1
        local quick = ed.building() -- (else one at a time: nothing but the land under them changes then)
        if quick and snapFrame >= 20 or snapFrame > math.max(#toSnap, 20) then
            snapFrame = 0
            table.clear(toSnap)
            if ed.map() then
                for _, a in ed.bodies() do
                    table.insert(toSnap, ed.handle(a))
                end
            end
            return
        end
        if snapFrame > #toSnap or not ed.map() then
            return
        end
        local snaps = {}
        for k = snapFrame, if quick then #toSnap else snapFrame, 19 do -- (all at once was felt on a Switch)
            local a = ed.actorOf(toSnap[k])
            if a ~= 0 and ed.structureOf(a) == 0 and not ed.grabbed(a) then
                local p = readVec(a + POS)
                local dy = ed.groundAt(p.x, p.z) - p.y
                if dy <= -0.3 and dy >= -20 then
                    table.insert(snaps, { x = p.x, z = p.z, dy = dy })
                end
            end
        end
        if #snaps == 0 then
            return
        end
        ed.actors(function(a)
            local vt = ed.vt(a)
            local off = PARTS[vt]
            if not off then
                return false
            end
            local p = readVec(a + (if vt == SIGN_VT then 0x160 else off))
            for _, s in snaps do
                if math.abs(p.x - s.x) <= 8 and math.abs(p.z - s.z) <= 8 then
                    local d = vector.create(0, s.dy, 0)
                    writeVec(a + off, readVec(a + off) + d)
                    writeVec(a + off + 12, readVec(a + off + 12) + d)
                    break
                end
            end
            return false
        end)
    end

    -- the scale and height of a body (turning, removing)
    function ed.setLook(a, scale, y)
        writeVec(a + SCALE, vector.create(scale, scale, scale))
        mem.write("f32", a + POS + 4, y)
        mem.write("f32", a + POS + 16, y)
    end

    game.onFrame(function()
        heldTick()
        respawnTick()
        bounceTick()
        snapToGround()
    end)
end
