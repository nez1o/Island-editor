-- Bridges, inclines and shops in the island editor (Island Editor's spawn menu and structure edits): the build menu
-- places one at the cursor (a new record in the first free slot, built at once by the island's spawner), X changes a
-- bridge's or incline's look, Y removes one (or a building that may go), ZL turns and ZR resizes one you placed (a tap
-- of A turns it too). Walkable shapes are rebuilt once the editor has closed (its play mode builds none), and what the
-- editor's closing restore puts back is changed again. Record: u16 type (26 bridge, 27 incline), x, z (5-unit cells),
-- rotation (quarter turns), look id.
local acnh = require("@acnh")
local screen = require("@acnh/screen")

return function(ed)
    local ptr, readVec = ed.ptr, ed.readVec
    local BRIDGE, INCLINE = 26, 27
    local BRIDGE_IDS = ed.BRIDGE_IDS
    local INCLINE_IDS = { 0x1d, 0x02, 0x03, 0x00, 0x04, 0x01, 0x1e, 0x1f }
    local SHOP_TYPES = { 19, 21, 20, 24, 25, 28, 23, 29, 42, 9 } -- the build menu's shops
    local FIELD_MGR, SLOTS, PLAY_MODES_GOT = 0x5535578, 0x26e8, 0x4abbf90
    local SLOT_REMOVE = 0x2a3cfa0
    local POS, RECORD_INDEX = 0x7f0, 0x174
    local MAX_NEW = 16
    local A, Y, ZL, ZR = 0x1, 0x8, 0x100, 0x200

    ed.INCLINE_IDS, ed.SHOP_TYPES = INCLINE_IDS, SHOP_TYPES

    local new = {} -- { idx, rec } placed: written back after the editor's closing restore
    local removed = {} -- { idx, rec } removed: emptied again after it
    local overrides = {} -- { idx, oldId, newId } looks changed: set again after it
    local shapePending, removePending = {}, {} -- record index -> true

    function ed.queueShape(idx) -- its walkable shape built again (its type's builder) once the editor has closed
        shapePending[idx] = true
    end
    local othersShapes = false
    function ed.sharedShape(idx, gone) -- the same for one another player changed: also with no editor closed here
        shapePending[idx], othersShapes = true, true
        if gone then
            removePending[idx] = true
        end
    end
    local shapeWait = 0

    local ZERO_RECORD = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }

    local function empty(i)
        local r = ed.readRecord(i)
        if not r then
            return false
        end
        for _, v in r do
            if v ~= 0 then
                return false
            end
        end
        return true
    end

    local function same(a, b, keys)
        for _, k in keys do
            if a[k] ~= b[k] then
                return false
            end
        end
        return true
    end

    local function newOf(idx)
        for _, n in new do
            if n.idx == idx then
                return n
            end
        end
        return nil
    end

    local function bodiesOf(idx) -- the bodies of a record
        local list = {}
        for _, a in ed.bodies() do
            if mem.read("u32", a + RECORD_INDEX) == idx then
                table.insert(list, a)
            end
        end
        return list
    end

    function ed.spacesLeft() -- free records for the build menu (at most 16 placed at once)
        local n = 0
        for i = 0, 46 do
            if empty(i) then
                n += 1
            end
        end
        return math.max(0, math.min(n, MAX_NEW - #new))
    end

    -- ---- placing -----------------------------------------------------------------------------------------------------

    -- tab 1 bridges (cell = material), 2 inclines, 3 shops: at the cursor
    function ed.place(tab, cell)
        local c = ed.cursor()
        if not c or not ed.records() then
            return false
        end
        local rtype, id
        if tab == 1 then
            rtype, id = BRIDGE, BRIDGE_IDS[cell][1]
        elseif tab == 2 then
            rtype, id = INCLINE, INCLINE_IDS[cell]
        else
            rtype, id = SHOP_TYPES[cell], 0
        end
        if not rtype or not id then
            return false
        end
        local slot = nil
        if #new < MAX_NEW then
            for i = 0, 46 do
                if empty(i) then
                    slot = i
                    break
                end
            end
        end
        if not slot then
            screen.toast("No room for more on the island", 3)
            return false
        end
        local rec = { rtype, math.floor(c.x / 5 + 0.5), math.floor(c.z / 5 + 0.5), 0, id, 0, 0, 0, 0, 0 }
        ed.beforeRecord(slot)
        ed.writeRecord(slot, rec)
        table.insert(new, { idx = slot, rec = rec })
        print(`island editor: placed type {rtype} look {id} in record {slot} at ({rec[2] * 5}, {rec[3] * 5})`)
        ed.spawnRecord(slot)
        shapePending[slot] = true
        ed.fx("道造成煙：四角", "道造成煙：四角", c) -- the path tool's puff and its sound
        return true
    end

    -- the editor's closing restore empties placed records: written back and built again
    local function keepNew()
        local recs = ed.records()
        if not recs then
            return
        end
        for i = #new, 1, -1 do
            local n = new[i]
            local now = ed.readRecord(n.idx)
            if not same(now, n.rec, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }) then
                if now[1] == n.rec[1] and now[5] == n.rec[5] then
                    n.rec = now -- still ours (moved, or filled in by the game): its version from now on
                elseif empty(n.idx) then
                    ed.writeRecord(n.idx, n.rec)
                    print(`island editor: record {n.idx} was emptied - written back`)
                    ed.spawnRecord(n.idx)
                    shapePending[n.idx] = true
                else
                    table.remove(new, i) -- something else is there now
                end
            end
        end
    end

    -- ---- looks -------------------------------------------------------------------------------------------------------

    local function rememberOverride(idx, oldId, newId)
        shapePending[idx] = true
        for i, o in overrides do
            if o.idx == idx then
                if o.oldId == newId then
                    table.remove(overrides, i) -- back as it was
                else
                    o.newId = newId
                end
                return
            end
        end
        if #overrides < 32 then
            table.insert(overrides, { idx = idx, oldId = oldId, newId = newId })
        end
    end

    -- the look of a bridge (which = material, its size kept) or an incline (which = look) of record idx
    function ed.applyLook(idx, which)
        local rec = ed.readRecord(idx)
        if not rec then
            return false
        end
        local oldId, newId = rec[5], nil
        if rec[1] == BRIDGE then
            local _, k = ed.bridgeLook(oldId)
            newId = if k and BRIDGE_IDS[which] then BRIDGE_IDS[which][k] else nil
        elseif rec[1] == INCLINE then
            newId = INCLINE_IDS[which]
        end
        if not newId then
            return false
        end
        if newId == oldId then
            return true
        end
        ed.beforeRecord(idx)
        rec[5] = newId
        ed.writeRecord(idx, rec)
        rememberOverride(idx, oldId, newId)
        local n = newOf(idx)
        if n then
            n.rec = rec
        end
        local body = bodiesOf(idx)[1]
        if body then
            ed.fx("道造成煙：角丸", "橋坂外観変更", readVec(body + POS))
            ed.respawn(body)
        end
        print(`island editor: record {idx} look {oldId} -> {newId}`)
        return true
    end

    function ed.lookOf(idx) -- the material (bridges) or look (inclines) of record idx, from 1
        local rec = ed.readRecord(idx)
        if not rec then
            return nil
        end
        if rec[1] == BRIDGE then
            return (ed.bridgeLook(rec[5]))
        end
        return table.find(INCLINE_IDS, rec[5])
    end

    -- the editor's closing restore puts the old look back: set again (and its shape rebuilt)
    local function keepOverrides()
        if #overrides == 0 or not ed.records() then
            return
        end
        for i = #overrides, 1, -1 do
            local o = overrides[i]
            local rec = ed.readRecord(o.idx)
            if (rec[1] ~= BRIDGE and rec[1] ~= INCLINE) or (rec[5] ~= o.oldId and rec[5] ~= o.newId) then
                table.remove(overrides, i) -- changed elsewhere
            elseif rec[5] == o.oldId then
                rec[5] = o.newId
                ed.writeRecord(o.idx, rec)
                shapePending[o.idx] = true
                print(`island editor: record {o.idx} was put back - look set again`)
            end
        end
    end

    -- ---- turning and resizing one you placed ------------------------------------------------------------------------
    -- The new one is built and the old deleted once it's there; a turn dips the old one and pops the new one up

    local POP_S = { 0.82, 0.88, 0.95, 1.02, 1.07, 1.08, 1.05, 1.01, 0.99, 1.0 }
    local POP_Y = { -1.5, -0.8, 0.2, 1.2, 1.8, 1.6, 1.0, 0.4, 0, 0 }
    local pop = nil -- { idx, old = { handles }, f, y, h, waited }

    local function popTick()
        if not pop then
            return
        end
        local nb = if pop.h then ed.actorOf(pop.h) else 0
        if nb == 0 and pop.f == 0 then
            for _, a in bodiesOf(pop.idx) do
                if not table.find(pop.old, ed.handle(a)) then
                    nb = a
                    break
                end
            end
            pop.waited += 1
            if nb == 0 then
                if pop.waited > 150 then
                    pop = nil
                end
                return
            end
            pop.h, pop.y = ed.handle(nb), mem.read("f32", nb + POS + 4)
        end
        if nb == 0 or pop.f >= #POP_S then
            pop = nil
            return
        end
        pop.f += 1
        ed.setLook(nb, POP_S[pop.f], pop.y + POP_Y[pop.f])
    end

    local function reshape(body, rotate, resize, say)
        local idx, rtype = ed.recordOf(body), ed.structureOf(body)
        local n = if idx then newOf(idx) else nil
        if not idx or rtype == 0 or not n then
            if say then
                screen.toast("Only bridges and inclines you placed turn and resize", 3)
            end
            return false
        end
        local rec = ed.readRecord(idx)
        if rotate then
            rec[4] = (rec[4] + 1) % 4
        end
        if resize then
            local m, k = ed.bridgeLook(rec[5])
            if rtype ~= BRIDGE or not m then
                if say then
                    screen.toast("Inclines come in one size", 3)
                end
                return false
            end
            rec[5] = BRIDGE_IDS[m][k % 6 + 1]
        end
        ed.beforeRecord(idx)
        local at = readVec(body + POS)
        if rotate then
            if pop and pop.h and ed.actorOf(pop.h) ~= 0 then
                ed.setLook(ed.actorOf(pop.h), 1, pop.y) -- one still popping: done
            end
            pop = { idx = idx, old = {}, f = 0, waited = 0 }
            for _, a in bodiesOf(idx) do
                table.insert(pop.old, ed.handle(a))
                ed.setLook(a, 0.85, mem.read("f32", a + POS + 4) - 1.5)
            end
        end
        ed.writeRecord(idx, rec)
        n.rec = rec
        ed.respawn(body)
        shapePending[idx] = true
        if rotate then
            ed.fx(nil, "90度回転させる", at)
        else
            ed.fx("道造成煙：角丸", "橋坂外観変更", at)
        end
        return true
    end

    -- ---- removing ----------------------------------------------------------------------------------------------------
    -- Its actors shrink away like furniture put away (and the parts of a building go after its body), its record is
    -- emptied, its walkable shape cleared once the editor has closed

    local shrink = {} -- { h, f, y, parts }
    local later = {} -- parts to go a frame after their body
    local SHRINK_FRAMES = 6

    local function shrinkTick()
        for _, h in later do
            local a = ed.actorOf(h)
            if a ~= 0 then
                ed.delete(a)
            end
        end
        table.clear(later)
        for i = #shrink, 1, -1 do
            local k = shrink[i]
            local a = ed.actorOf(k.h)
            k.f += 1
            if a ~= 0 and k.f < SHRINK_FRAMES then
                local t = k.f / SHRINK_FRAMES
                ed.setLook(a, math.max(0.02, 1 - t * t), k.y - 4 * t * t)
            else
                if a ~= 0 then
                    ed.delete(a)
                end
                table.move(k.parts, 1, #k.parts, #later + 1, later)
                table.remove(shrink, i)
            end
        end
    end

    local function partsOf(body) -- a building's other actors (not a bridge's or incline's)
        local parts = {}
        if ed.structureOf(body) == 0 then
            local b = readVec(body + POS)
            ed.actors(function(a)
                if a ~= body and ed.vt(a) ~= ed.vt(body) and ed.nearBody(a, b) then
                    table.insert(parts, ed.handle(a))
                end
                return false
            end)
        end
        return parts
    end

    local function remove(body)
        local rtype = ed.structureOf(body)
        if rtype == 0 then
            rtype = ed.removableOf(body)
        end
        local idx = ed.recordOf(body)
        if rtype == 0 or not idx or #removed >= 16 then
            return false
        end
        ed.beforeRecord(idx)
        local gone = { idx = idx, rec = ed.readRecord(idx), ours = false }
        table.insert(removed, gone)
        for i = #new, 1, -1 do
            if new[i].idx == idx then
                table.remove(new, i)
                gone.ours = true
            end
        end
        for i = #overrides, 1, -1 do
            if overrides[i].idx == idx then
                table.remove(overrides, i)
            end
        end
        ed.fx("道造成消失煙", "道造成消失煙", readVec(body + POS)) -- the path tool's vanishing smoke
        for _, a in bodiesOf(idx) do -- every actor of the record (a moved one still has its old one a moment)
            local parts = partsOf(a)
            if #shrink >= 8 then
                ed.delete(a)
                table.move(parts, 1, #parts, #later + 1, later)
            else
                table.insert(shrink, { h = ed.handle(a), f = 0, y = mem.read("f32", a + POS + 4), parts = parts })
            end
        end
        ed.writeRecord(idx, ZERO_RECORD)
        shapePending[idx], removePending[idx] = true, true
        print(`island editor: removed record {idx} (type {rtype})`)
        return true
    end

    -- Undo and redo (undo.luau): a building's record as it was, or is to be again: taken away, built again where it
    -- stood, or moved, turned or given its look back
    local placedHere = {} -- idx -> the record placed there in the editor (so built again, it stays after closing)
    function ed.setRecord(idx, want)
        local now = ed.readRecord(idx)
        local body = bodiesOf(idx)[1]
        if want[1] == 0 then
            local n = newOf(idx)
            if n then
                placedHere[idx] = table.clone(n.rec)
            end
            return body ~= nil and remove(body)
        end
        if now[1] ~= 0 then
            if not body then
                return false
            end
            if now[5] ~= want[5] then
                rememberOverride(idx, now[5], want[5])
            end
            local n = newOf(idx)
            if n then
                n.rec = table.clone(want)
            end
            ed.moveRecord(body, idx, want)
            return true
        end
        local ours = placedHere[idx] ~= nil and same(placedHere[idx], want, { 1, 5 })
        for i = #removed, 1, -1 do
            if removed[i].idx == idx then
                ours = ours or removed[i].ours
                table.remove(removed, i)
            end
        end
        for i = #shrink, 1, -1 do -- (still shrinking away: gone at once, so that it isn't taken for the new one)
            local a = ed.actorOf(shrink[i].h)
            if a ~= 0 and mem.read("u32", a + RECORD_INDEX) == idx then
                ed.delete(a)
                table.move(shrink[i].parts, 1, #shrink[i].parts, #later + 1, later)
                table.remove(shrink, i)
            end
        end
        ed.writeRecord(idx, want)
        if ours then
            table.insert(new, { idx = idx, rec = table.clone(want) })
        end
        ed.spawnRecord(idx)
        shapePending[idx], removePending[idx] = true, true
        local x, z = want[2] * 5, want[3] * 5
        ed.fx("道造成煙：四角", "道造成煙：四角", vector.create(x, ed.groundAt(x, z), z))
        print(`island editor: building {idx} (type {want[1]}) is back at ({x}, {z})`)
        return true
    end

    function ed.removeRecord(idx) -- one another player removed (builds.luau)
        for _, a in bodiesOf(idx) do
            table.insert(shrink, { h = ed.handle(a), f = 0, y = mem.read("f32", a + POS + 4), parts = partsOf(a) })
        end
        for _, list in { new, overrides } do
            for i = #list, 1, -1 do
                if list[i].idx == idx then
                    table.remove(list, i)
                end
            end
        end
        ed.writeRecord(idx, ZERO_RECORD)
    end

    -- the editor's closing restore brings a removed record back: emptied again, its actors deleted
    local function keepRemoved()
        if #removed == 0 or not ed.records() then
            return
        end
        for i = #removed, 1, -1 do
            local r = removed[i]
            local now = ed.readRecord(r.idx)
            if now[1] ~= 0 then
                if not same(now, r.rec, { 1, 2, 3, 5 }) then
                    table.remove(removed, i) -- used again
                else
                    for _, a in bodiesOf(r.idx) do
                        local parts = partsOf(a)
                        table.move(parts, 1, #parts, #later + 1, later)
                        ed.delete(a)
                    end
                    ed.writeRecord(r.idx, ZERO_RECORD)
                    shapePending[r.idx], removePending[r.idx] = true, true
                    print(`island editor: removed record {r.idx} came back - emptied again`)
                end
            end
        end
    end

    -- ---- walkable shapes, once the editor has closed -----------------------------------------------------------------
    -- As the island's load builds them: the slot emptied (0x2a3cfa0), then the type's own builder (bridges 0x2a3aef0,
    -- inclines 0x2a3b680, houses and shops 0x2a3a450); in the main island's play mode only

    local function islandPlayMode() -- the main island's own play mode (1 or 0x32), not the editor's
        local modes = ptr(game.base + PLAY_MODES_GOT)
        if modes == 0 then
            return false
        end
        local hash = ed.playModeHash()
        for i = 0, 0x38 do
            if mem.read("u32", modes + 8 + i * 4) == hash then
                return i == 1 or i == 0x32
            end
        end
        return false
    end

    local function rebuildShapes()
        if next(shapePending) == nil or not (ed.editorClosed or othersShapes and ed.layout() == 0) or not ed.stage() then
            shapeWait = 0
            return
        end
        shapeWait += 1
        if shapeWait < 20 then -- the closing settles first
            return
        end
        local field, modes, recs = ptr(game.base + FIELD_MGR), ptr(game.base + PLAY_MODES_GOT), ed.records()
        if field == 0 or modes == 0 or not recs then
            return
        end
        local hash = ed.playModeHash()
        if not islandPlayMode() then
            shapeWait = 19
            return
        end
        for i in shapePending do
            local rtype = mem.read("s16", recs + i * 0x14)
            local builder = ed.slotBuilder(rtype)
            if builder or removePending[i] then
                game.call(game.base + SLOT_REMOVE, "v(puu)", field + SLOTS, i, hash)
            end
            if builder then
                game.call(game.base + builder, "l(puullll)", field + SLOTS, i, hash, 0, 0, 0, 0)
            end
        end
        print("island editor: walkable shapes rebuilt")
        table.clear(shapePending)
        table.clear(removePending)
        shapeWait = 0
        ed.editorClosed, othersShapes = false, false
        ed.syncSaveCopies()
    end

    -- ---- furniture, once the editor has closed ----------------------------------------------------------------------
    -- The editor moves items in the field's item layers itself. The island's outdoor furniture manager
    -- (FtrActorMgrModeOutdoor) builds an item's actor and collision from those layers only when it is asked to look at
    -- them again (+0x280 / +0x281, as the modkit's acnh.placeFurniture does). Without that a moved item could be walked
    -- through until the island was reloaded (a crate moved together with a wheelbarrow, reported 2026-12-16).
    -- Rule: after any editing session on the island, ask every outdoor furniture manager to look again.
    local FTR_MGR_VT, FTR_OUTDOOR_VT, CHILDREN, RESCAN = 0x48a5888, 0x48a5ce0, 0xa8, 0x280
    local rescanDue, rescanWait = false, 0

    local function outdoorFurniture(f) -- each outdoor furniture manager; without f: the first
        local first = nil
        ed.actors(function(a)
            if ed.vt(a) == FTR_MGR_VT then
                local list = a + CHILDREN
                local offset = mem.read("s32", list + 0x14)
                local node, n = ptr(list + 8), 0
                while node ~= 0 and node ~= list and n < 64 do
                    local child = node - offset
                    if ed.vt(child) == FTR_OUTDOOR_VT then
                        first = first or child
                        if f then
                            f(child)
                        end
                    end
                    node, n = ptr(node + 8), n + 1
                end
            end
            return first ~= nil and not f
        end)
        return first
    end

    local function rescanFurniture()
        if ed.layout() ~= 0 then -- editing: once it closes
            rescanDue, rescanWait = ed.map(), 0
            return
        end
        if not rescanDue or not ed.stage() then
            return
        end
        rescanWait += 1
        if rescanWait < 20 or not islandPlayMode() then -- the closing settles first, back in the island's play mode
            return
        end
        local asked = 0
        outdoorFurniture(function(child)
            mem.write("u8", child + RESCAN, 1)
            mem.write("u8", child + RESCAN + 1, 1)
            asked += 1
        end)
        print(`island editor: furniture looked at again ({asked})`)
        rescanDue, rescanWait = false, 0
    end

    -- ---- what stands on something, but reaches over its edge --------------------------------------------------------
    -- The outdoor furniture manager (0x13a3d60) builds what is on top of an item only where its first cell is one of
    -- that item's, and 4 at most: a bed on a table was saved and not there, from the moment the editor closed. Those it
    -- leaves out are built here, by the game's own (0x1391ddc: manager, result, item, cell, layer), once what they stand
    -- on is there. It asks what is on the ground at the item's first cell for that: for the call alone the support is
    -- there (its item, and its actor's handle in the ground's grid of them, layer + 0x18), then what was there again.
    -- Only what is shown: the island's items are as they were. So also with others, on every console by itself.
    local BUILD, ITEM_REACH, ACTOR_AT = 0x1391ddc, 0x267f02c, 0x13fbd50
    local LAND_GOT, FIELD, SLOTS_AT, CELL_VT_GOT = 0x4ab27a8, 0x1f8, 0xc8, 0x4ab2010
    local ORIGIN, HANDLES, MANAGER, LOADED = 0x10, 0x18, 0x48, 0x10 -- LOADED: a bit of an actor's + 0x248
    local LAST_ID = 0xfff0 -- of a real item
    local STANDS_ON, ON_IT, ON_IT_COUNT, BODY, BODY_Y = 0x2d4, 0x2f0, 0x300, 0x68, 0x27c -- of an actor
    local CELLS_A_FRAME, ITEMS_A_LOOK, LOOK_EVERY, WAIT, NEAR, TRIES = 500, 40, 0.25, 0.6, 60, 3 -- NEAR in cells
    local cellAt, reach, what, made, which = mem.alloc(0x20), mem.alloc(0x40), mem.alloc(0x10), mem.alloc(0x10), mem.alloc(0x10)
    local onTop, reading, readOf, readAt, nextLook, nextItem = {}, nil, 0, 0, 0, 1

    local function layerOf(i)
        local land = ptr(ptr(game.base + LAND_GOT))
        local field = if land ~= 0 then ptr(land + FIELD) else 0
        return if field ~= 0 then ptr(field + SLOTS_AT + i * 0x10 + 8) else 0
    end
    local function atCell(x, z)
        mem.write("u64", cellAt, ptr(game.base + CELL_VT_GOT) + 0x10)
        mem.write("s32", cellAt + 8, x)
        mem.write("s32", cellAt + 0xc, z)
        return cellAt
    end
    local function handleSlot(layer, x, z) -- where the handle of the actor of the item with this first cell is, or 0
        local grid = ptr(layer + HANDLES)
        local gx, gz = x - mem.read("s32", layer + ORIGIN), z - mem.read("s32", layer + ORIGIN + 4)
        if grid == 0 or gx < 0 or gz < 0 or gx >= mem.read("u32", grid + 8) or gz >= mem.read("u32", grid + 0xc) then
            return 0
        end
        return ptr(grid + 0x10) + (gz * mem.read("u32", grid + 8) + gx) * 4
    end
    local function itemSlot(layer, x, z) -- its 8 bytes in the island's items, or 0
        local l = acnh.types.FieldItemLayer(layer)
        local grid = l.cells:grid()
        local gx, gz = x - l.originX, z - l.originZ
        if gx < 0 or gz < 0 or gx >= grid:width() or gz >= grid:height() then
            return 0
        end
        return grid.save + grid:offset(gx, gz)
    end
    local function standing(x, z) -- the handle of what is on the ground in this cell, once it is all there, or 0
        local h = mem.read("u32", game.call(game.base + ACTOR_AT, "p(pup)", which, 0, atCell(x, z)))
        local a = if h ~= 0 then ed.actorOf(h) else 0
        return if a ~= 0 and bit32.btest(mem.read("u32", a + 0x248), LOADED) then h else 0
    end
    ed.standing = standing

    -- What hangs on a wall at home (posters, wall clocks, door decorations: 0x19fb8e8 says 1 for the item) had no place
    -- outdoors: without a wall it was left at 0, 0, 0 and taken away as too far off, again and again, and its cells
    -- didn't turn with it. On the island the answer is that it stands on the ground (0), and so it is placed, turned,
    -- pushed and put on things like what does. Its middle is where others have their foot, so half of it was in the ground:
    -- its picture goes up by half its height, which its cells have as their depth. Not the item itself: what of it is
    -- solid would be above the player's feet, who then walks through and can't grab it. A model's bones (+0x110) have
    -- their own place at +0x18: what of it to skip, and + 0x50 the shift. They are read from its files a while after
    -- the item is set up (0x136f214, 1), and the motion it makes as the player has hold of it writes them each frame
    -- and clears them at its end. So all of them are looked at in turn, and one that had to be raised for a while on.
    local ON_GROUND, ON_WALL, ACTOR_ITEM, ACTOR_MODEL, MODELS = 0, 1, 0x288, 0x60, 0x1150
    local HANDLE, NO_SHIFT, WATCH_FOR, LOOKS_A_FRAME = 0x230, 0x8000000, 1, 25
    local onWall, nextOnWall = {}, 0
    local WHERE, ITEMS_GOT = 0x19fb8e8, 0x4ac0428
    local gamesOwn, described = false, mem.alloc(0x20)
    game.hook(game.base + WHERE, "i()", function(original)
        local where = original()
        return if where == ON_WALL and not gamesOwn and ed.stage() then ON_GROUND else where
    end)
    local function hangsAtHome(actor) -- it takes the item at + 8 and its line in the item table at + 0x10
        local items, id = ptr(ptr(game.base + ITEMS_GOT)), mem.read("u16", actor + ACTOR_ITEM)
        local i = if items ~= 0 then id - mem.read("u16", items + 0x1f8) else -1
        local line = if i >= 0 and i < mem.read("u32", items + 0x1d8) then ptr(ptr(items + 0x1e0) + i * 8) else 0
        if line == 0 then
            return false
        end
        mem.write("u32", described + 8, mem.read("u32", actor + ACTOR_ITEM))
        mem.write("u32", described + 0xc, mem.read("u32", actor + ACTOR_ITEM + 4))
        mem.write("u64", described + 0x10, line)
        gamesOwn = true
        local ok, where = pcall(game.call, game.base + WHERE, "i(p)", described)
        gamesOwn = false
        return ok and where == ON_WALL
    end
    game.hook(game.base + 0x136f214, "l(pu)", function(original, actor, when)
        local r = original(actor, when)
        if when == 1 and ed.stage() and hangsAtHome(actor) then
            table.insert(onWall, { handle = mem.read("u32", actor + HANDLE), watched = 0 })
        end
        return r
    end)
    local function halfHeight(actor)
        mem.write("u32", what, mem.read("u32", actor + ACTOR_ITEM))
        mem.write("u32", what + 4, mem.read("u32", actor + ACTOR_ITEM + 4))
        game.call(game.base + ITEM_REACH, "v(pp)", what, reach)
        local wide, deep = mem.read("s32", reach + 0x20) - mem.read("s32", reach + 0x10), mem.read("s32", reach + 0x24) - mem.read("s32", reach + 0x14)
        return ((if mem.read("u8", actor + ACTOR_ITEM + 2) % 2 == 0 then deep else wide) + 1) * 2.5
    end
    local function raise(actor, up) -- true: it had to be
        local model = ptr(actor + ACTOR_MODEL)
        local all = if model ~= 0 then ptr(model + MODELS) else 0
        local did = false
        for i = 0, if all ~= 0 then mem.read("s32", all + 0x30) - 1 else -1 do
            local one = ptr(ptr(all + 0x38) + i * 8)
            local shape = if one ~= 0 then ptr(one) else 0
            local bones = if shape ~= 0 then ptr(shape + 0x110) else 0
            local root = if bones ~= 0 then ptr(bones + 0x18) else 0
            local skip = if root ~= 0 then mem.read("u32", root) else 0
            if root ~= 0 and (bit32.btest(skip, NO_SHIFT) or mem.read("f32", root + 0x54) ~= up) then
                mem.write("u32", root, bit32.band(skip, bit32.bnot(NO_SHIFT)))
                mem.write("f32", root + 0x54, up)
                did = true
            end
        end
        return did
    end
    local function raiseAll()
        if #onWall == 0 then
            return
        end
        local now = os.clock()
        local looks = math.min(LOOKS_A_FRAME, #onWall)
        for i = #onWall, 1, -1 do
            local one = onWall[i]
            if now < one.watched or (i - nextOnWall) % #onWall < looks then
                local a = ed.actorOf(one.handle)
                if a == 0 then
                    table.remove(onWall, i)
                elseif bit32.btest(mem.read("u32", a + 0x248), LOADED) then
                    one.up = one.up or halfHeight(a)
                    if raise(a, one.up) then
                        one.watched = now + WATCH_FOR
                    end
                end
            end
        end
        nextOnWall += looks
    end

    local function readOnTop() -- what is on top of something, all over the island: a part each frame
        local layer = layerOf(1)
        if layer == 0 then
            onTop, reading, readOf = {}, nil, 0
            return
        end
        if layer ~= readOf then
            onTop, reading, readOf, ed.itemsChanged = {}, nil, layer, true
        end
        if not reading then
            if not ed.itemsChanged then
                return
            end
            ed.itemsChanged, reading, readAt = false, {}, 0
        end
        local l = acnh.types.FieldItemLayer(layer)
        local grid, originX, originZ = l.cells:grid(), l.originX, l.originZ
        local width, height, save = grid:width(), grid:height(), grid.save
        for i = readAt, math.min(readAt + CELLS_A_FRAME, width * height) - 1 do
            local gx, gz = i % width, i // width
            local id = mem.read("u16", save + grid:offset(gx, gz))
            if id < LAST_ID then
                table.insert(reading, { x = gx + originX, z = gz + originZ, id = id, tries = 0 })
            end
        end
        readAt += CELLS_A_FRAME
        if readAt >= width * height then
            onTop, reading = reading, nil
        end
    end

    local function under(item) -- the handle of what is under most of it, or 0; leaves the item's 8 bytes in `what`
        local slot = itemSlot(layerOf(1), item.x, item.z)
        if slot == 0 or mem.read("u16", slot) ~= item.id then
            return 0
        end
        mem.write("u32", what, mem.read("u32", slot))
        mem.write("u32", what + 4, mem.read("u32", slot + 4))
        game.call(game.base + ITEM_REACH, "v(pp)", what, reach)
        local support, most, cells = 0, 0, {}
        for x = mem.read("s32", reach + 0x10), mem.read("s32", reach + 0x20) do
            for z = mem.read("s32", reach + 0x14), mem.read("s32", reach + 0x24) do
                local h = standing(item.x + x, item.z + z)
                cells[h] = (cells[h] or 0) + 1
                if h ~= 0 and cells[h] > most then
                    support, most = h, cells[h]
                end
            end
        end
        return support
    end

    -- An item has places for a few on it (its + 0x318). One more is built on the ground, inside it: it goes as high as
    -- the first of those that are on it.
    local function lift(item, handle)
        local a = ed.actorOf(handle)
        if a == 0 or mem.read("u32", a + STANDS_ON) ~= 0 or not bit32.btest(mem.read("u32", a + 0x248), LOADED) then
            return
        end
        local support = ed.actorOf(under(item))
        local ring = support + ON_IT
        local node = if support ~= 0 and mem.read("u32", support + ON_IT_COUNT) > 0 then ptr(ring + 8) else 0
        local other = if node ~= 0 and node ~= ring then ed.actorOf(mem.read("u32", node - 8)) else 0
        local body, its = ptr(a + BODY), if other ~= 0 then ptr(other + BODY) else 0
        if body ~= 0 and its ~= 0 then
            local y = mem.read("f32", its + BODY_Y)
            if mem.read("f32", body + BODY_Y) < y then
                mem.write("f32", body + BODY_Y, y)
            end
        end
    end

    local function buildOnTop(manager, item) -- true: tried
        local ground, support = layerOf(0), under(item)
        if ground == 0 or support == 0 then
            return false
        end
        -- lent for the call: the support, where the item's first cell is
        local floor, handle = itemSlot(ground, item.x, item.z), handleSlot(ground, item.x, item.z)
        local lent = floor ~= 0 and handle ~= 0 and standing(item.x, item.z) == 0
        local low, high, was = 0, 0, 0
        if lent then
            local a = ed.actorOf(support)
            low, high, was = mem.read("u32", floor), mem.read("u32", floor + 4), mem.read("u32", handle)
            mem.write("u32", floor, mem.read("u32", a + 0x288))
            mem.write("u32", floor + 4, mem.read("u32", a + 0x28c))
            mem.write("u32", handle, support)
        end
        mem.write("u32", made, 0)
        mem.write("u32", made + 8, 1)
        local ok, problem = pcall(game.call, game.base + BUILD, "u(ppppp)", manager, made, what, atCell(item.x, item.z), made + 8)
        if lent then
            mem.write("u32", floor, low)
            mem.write("u32", floor + 4, high)
            mem.write("u32", handle, was)
        end
        if not ok then
            error(problem, 0)
        end
        return true
    end

    local function keepOnTop()
        if not ed.stage() then
            return
        end
        readOnTop()
        local now = os.clock()
        if now < nextLook or #onTop == 0 then
            return
        end
        nextLook = now + LOOK_EVERY
        local layer, at = layerOf(1), ed.lookingAt()
        if not at then
            return
        end
        local cx, cz, manager = at.x / 5, at.z / 5, nil
        for _ = 1, math.min(ITEMS_A_LOOK, #onTop) do
            nextItem = if nextItem >= #onTop then 1 else nextItem + 1
            local item = onTop[nextItem]
            local slot = if math.abs(item.x - cx) < NEAR and math.abs(item.z - cz) < NEAR then handleSlot(layer, item.x, item.z) else 0
            if slot == 0 or mem.read("u32", slot) ~= 0 then
                item.since, item.tries = nil, 0
                if slot ~= 0 then
                    lift(item, mem.read("u32", slot))
                end
            elseif not item.since then
                item.since = now
            elseif now - item.since > WAIT and item.tries < TRIES then -- (the game had its time to do it)
                manager = manager or outdoorFurniture()
                if manager and buildOnTop(ptr(manager + MANAGER), item) then
                    item.since, item.tries = now, item.tries + 1
                    return -- (one at a time)
                end
            end
        end
    end

    -- ---- the buttons: Y removes, ZL turns, ZR resizes what's near the cursor (those presses hidden from the game);
    -- A tapped on one you placed turns it (held, it grabs) --------------------------------------------------------------

    local hideY, hideZL, hideZR = false, false, false
    local UNDO_WITH = 0x40 -- L
    local lastReshape, aWas, aDown, aBody = -10, false, 0, 0
    ed.onPad(function(pressed, held)
        local free = ed.idle()
        local y, zl, zr = bit32.btest(pressed, Y), bit32.btest(pressed, ZL), bit32.btest(pressed, ZR)
        if bit32.btest(held, UNDO_WITH) then
            zl, zr = false, false -- (undo and redo: undo.luau)
        end
        if y or zl or zr then
            local c = ed.cursor()
            local body = 0
            if free and c then
                body = if y then ed.nearestRemovable(c.x, c.z) else ed.nearestStructure(c.x, c.z)
            end
            if y then
                hideY = body ~= 0
            end
            if zl then
                hideZL = body ~= 0
            end
            if zr then
                hideZR = body ~= 0
            end
            if body ~= 0 then
                local h = ed.handle(body)
                if y then
                    ed.later(function()
                        local b = ed.actorOf(h)
                        if b ~= 0 then
                            remove(b)
                        end
                    end)
                elseif os.clock() - lastReshape >= 0.35 then -- holding it turned it again and again
                    lastReshape = os.clock()
                    ed.later(function()
                        local b = ed.actorOf(h)
                        if b ~= 0 then
                            reshape(b, zl, not zl, true)
                        end
                    end)
                end
            end
        end
        local a = bit32.btest(held, A)
        if a and not aWas then
            aBody, aDown = 0, os.clock()
            local c = ed.cursor()
            if free and c then
                local b = ed.nearestStructure(c.x, c.z)
                aBody = if b ~= 0 then ed.handle(b) else 0
            end
        elseif not a and aWas and aBody ~= 0 and os.clock() - aDown < 0.3 then
            local h = aBody
            ed.later(function()
                local b = ed.actorOf(h)
                if b ~= 0 and not ed.grabbed(b) then
                    reshape(b, true, false, false)
                end
            end)
        end
        if not a then
            aBody = 0
        end
        aWas = a
        hideY = hideY and bit32.btest(held, Y)
        hideZL = hideZL and bit32.btest(held, ZL)
        hideZR = hideZR and bit32.btest(held, ZR)
        return (if hideY then Y else 0) + (if hideZL then ZL else 0) + (if hideZR then ZR else 0)
    end)

    game.onFrame(function()
        shrinkTick()
        popTick()
        keepRemoved()
        keepNew()
        keepOverrides()
        rebuildShapes()
        rescanFurniture()
        keepOnTop()
        raiseAll()
    end)
end
