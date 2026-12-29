-- Bridges, inclines and shops in the island editor (Island Editor's spawn menu and structure edits): the build menu
-- places one at the cursor (a new record in the first free slot, built at once by the island's spawner), X changes a
-- bridge's or incline's look, Y removes one (or a building that may go), ZL turns and ZR resizes one you placed (a tap
-- of A turns it too). Walkable shapes are rebuilt once the editor has closed (its play mode builds none), and what the
-- editor's closing restore puts back is changed again. Record: u16 type (26 bridge, 27 incline), x, z (5-unit cells),
-- rotation (quarter turns), look id.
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
        table.insert(removed, { idx = idx, rec = ed.readRecord(idx) })
        for i = #new, 1, -1 do
            if new[i].idx == idx then
                table.remove(new, i)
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
        ed.actors(function(a)
            if ed.vt(a) == FTR_MGR_VT then
                local list = a + CHILDREN
                local offset = mem.read("s32", list + 0x14)
                local node, n = ptr(list + 8), 0
                while node ~= 0 and node ~= list and n < 64 do
                    local child = node - offset
                    if ed.vt(child) == FTR_OUTDOOR_VT then
                        mem.write("u8", child + RESCAN, 1)
                        mem.write("u8", child + RESCAN + 1, 1)
                        asked += 1
                    end
                    node, n = ptr(node + 8), n + 1
                end
            end
            return false
        end)
        print(`island editor: furniture looked at again ({asked})`)
        rescanDue, rescanWait = false, 0
    end

    -- ---- the buttons: Y removes, ZL turns, ZR resizes what's near the cursor (those presses hidden from the game);
    -- A tapped on one you placed turns it (held, it grabs) --------------------------------------------------------------

    local hideY, hideZL, hideZR = false, false, false
    local lastReshape, aWas, aDown, aBody = -10, false, 0, 0
    ed.onPad(function(pressed, held)
        local free = ed.idle()
        local y, zl, zr = bit32.btest(pressed, Y), bit32.btest(pressed, ZL), bit32.btest(pressed, ZR)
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
    end)
end
