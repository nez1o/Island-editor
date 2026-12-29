-- Buildings, bridges and inclines another player changes in the island editor. Held, they move here as they do there
-- (their actors, as buildings.luau moves them there), with the holder's hand and face over them (hands.luau); and each
-- building record that changed (moved, placed, turned, another look, removed: buildings.luau, structures.luau) goes to
-- the others, who write it into theirs and have it built again there. The island's own console so has it in its save;
-- a visitor's console has no save of the island, only the list of its buildings, and writes there alone.
-- The walkable shapes are built as after editing here: once no editor is open on this console.
return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    local POS, RECORD_INDEX, RECORDS = 0x7f0, 0x174, 47
    local HELD_AT, HELD_HIGH = 0xf10, 0xf28 -- of the editor's layout (items.luau)
    local HELD_BUILDING, RECORD = 5, 6 -- the messages (sync.luau)
    local HOLDING, DOWN = 1, 0
    local TELL_EVERY, QUIET, WAIT = 0.05, 6, 4 -- as items.luau; seconds for its record to come
    local A_FRAME, SETTLED, AFTER = 8, 0.3, 4 -- records looked at a frame; seconds: for one to stay as it is
    -- before it is told, and how long after the editor has closed (its restore, structures.luau)
    local HIGHEST_TYPE, WIDEST = 60, 400 -- what a record can be: its type, its place in cells

    local function bodyOf(idx) -- the newest body of a record
        for _, a in ed.bodies() do
            if mem.read("u32", a + RECORD_INDEX) == idx then
                return a
            end
        end
        return 0
    end

    local function same(a, b)
        for k = 1, 10 do
            if a[k] ~= b[k] then
                return false
            end
        end
        return true
    end

    -- ---- told to the others ----------------------------------------------------------------------------------------

    local mine = nil -- { idx, d, hand }
    local toldAt = -10
    local function tellHeld(kind)
        toldAt = os.clock()
        local m = mine
        local d, hand, stamp = m.d, m.hand, ed.stamp()
        ed.tell(HELD_BUILDING, function(at)
            mem.write("u8", at, kind)
            mem.write("u8", at + 1, m.idx)
            writeVec(at + 4, d)
            mem.write("u16", at + 0x10, stamp)
            writeVec(at + 0x18, hand)
        end, if kind == HOLDING then "building" else nil)
    end
    local function lookHeld(now)
        local idx, body, start = nil, 0, nil
        if ed.layout() ~= 0 and ed.heldBuilding then
            idx, body, start = ed.heldBuilding()
        end
        if mine and mine.idx ~= idx then
            tellHeld(DOWN)
            mine = nil
        end
        if not idx then
            return
        end
        local at = readVec(body + POS)
        local d = at - start
        if not mine then
            mine = { idx = idx, d = d, hand = vector.create(0, 15, 0) }
        end
        local high = mem.read("f32", ed.layout() + HELD_HIGH)
        local hand = readVec(ed.layout() + HELD_AT) + vector.create(0, if high > 0 and high < 200 then high else 0, 0) - at
        if vector.magnitude(hand) < 200 then
            mine.hand = hand
        end
        mine.d = d
        if now - toldAt >= TELL_EVERY then
            tellHeld(HOLDING)
        end
    end

    local known, changing = nil, {} -- the records as the others have them; idx -> { record, since when }
    local nextLook, raw, editedAt = 0, {}, -100 -- the record looked at next, each as it was at the last look; when edited
    local function tellRecord(idx, r)
        ed.tell(RECORD, function(at)
            mem.write("u8", at, idx)
            for k = 1, 10 do
                mem.write("u16", at + k * 2, r[k])
            end
        end)
    end
    local function lookRecords(now)
        if ed.layout() ~= 0 then
            editedAt = now
        end
        if now - editedAt > AFTER or not ed.together() or not ed.records() then
            known = nil
            table.clear(changing)
            return
        end
        if not known then
            raw = {}
            if ed.layout() ~= 0 then
                known = {}
                for i = 0, RECORDS - 1 do
                    known[i] = ed.readRecord(i)
                end
            end
            return
        end
        local recs = ed.records()
        if not recs then
            return
        end
        for _ = 1, A_FRAME do -- (all of them at once was felt on a Switch)
            local i = nextLook
            nextLook = (nextLook + 1) % RECORDS
            local at, was, new = recs + i * 0x14, raw[i], false
            if not was then
                was, new = {}, true
                raw[i] = was
            end
            for k = 1, 5 do
                local v = mem.read("u32", at + k * 4 - 4)
                if was[k] ~= v then
                    was[k], new = v, true
                end
            end
            if not new and not changing[i] then
                continue -- (as at the last look)
            end
            local r = ed.readRecord(i)
            if not r or same(r, known[i]) then
                changing[i] = nil
            elseif not changing[i] or not same(changing[i][1], r) then
                changing[i] = { r, now }
            elseif now - changing[i][2] >= SETTLED and not (mine and mine.idx == i) then
                known[i], changing[i] = r, nil
                tellRecord(i, r)
                print(`builds: record {i} told to the others: type {r[1]} at {r[2]}, {r[3]}, turned {r[4]}, look {r[5]}`)
            end
        end
    end

    -- ---- from the others -------------------------------------------------------------------------------------------

    local held = {} -- who holds -> { idx, h, parts, track, applied, hand, since, downAt }

    local function grab(g) -- its actors, as they are now
        local body = bodyOf(g.idx)
        g.h, g.parts, g.applied = 0, nil, vector.zero
        if body ~= 0 and not ed.respawnPending(body) then
            g.h, g.parts = ed.handle(body), ed.buildingParts(body)
        end
    end
    local function hearHeld(from, at, number)
        if not ed.stage() then
            return
        end
        local late = not ed.newer(`building {from}`, number)
        local idx, d, stamp = mem.read("u8", at + 1), readVec(at + 4), mem.read("u16", at + 0x10)
        if idx >= RECORDS or not (vector.magnitude(d) < 2500) then
            return
        end
        local g = held[from]
        if late then -- (an older one, after a newer: of use only on the way)
            if g and g.idx == idx and mem.read("u8", at) == HOLDING then
                g.track.add(stamp, d, 0)
            end
            return
        end
        if g and g.idx ~= idx then
            if g.parts and ed.actorOf(g.h) ~= 0 then
                ed.shiftParts(g.parts, -g.applied)
            end
            g = nil
        end
        if not g then
            g = { idx = idx, track = ed.newTrack(vector.zero, 0) }
            grab(g)
            held[from] = g
            if mem.read("u8", at) == HOLDING then
                print(`builds: player {from} holds building {idx}`)
                if g.h ~= 0 then
                    ed.soundAt("PickUp", readVec(ed.actorOf(g.h) + POS))
                end
            end
        end
        g.track.add(stamp, d, 0, mem.read("u8", at) == DOWN)
        g.since, g.hand = os.clock(), readVec(at + 0x18)
        if mem.read("u8", at) == DOWN then
            if not g.downAt and g.h ~= 0 and ed.actorOf(g.h) ~= 0 then
                ed.soundAt("Drop", readVec(ed.actorOf(g.h) + POS))
            end
            g.downAt = g.downAt or os.clock()
        else
            g.downAt = nil
        end
    end

    local waiting = {} -- records told while this console wasn't on the island: idx -> record
    local function apply(idx, r)
        local old = ed.readRecord(idx)
        if not old then
            return
        end
        if known then
            known[idx] = r
        end
        if same(old, r) then
            return
        end
        local body = bodyOf(idx)
        for from, g in table.clone(held) do -- (what was carried is built where it was put; the old goes then)
            if g.idx == idx then
                held[from] = nil
            end
        end
        if r[1] == 0 then
            if body ~= 0 and ed.structureOf(body) == 0 and ed.removableOf(body) == 0 then
                print(`builds: record {idx} (type {old[1]}) stays: it isn't one that may go`)
                return
            end
            ed.removeRecord(idx)
        else
            ed.writeRecord(idx, r)
            if body ~= 0 then
                ed.respawn(body, true)
            else
                ed.spawnRecord(idx)
            end
        end
        ed.sharedShape(idx, r[1] == 0)
        local x, z = (if r[1] == 0 then old[2] else r[2]) * 5, (if r[1] == 0 then old[3] else r[3]) * 5
        local at = vector.create(x, ed.groundAt(x, z), z)
        ed.dust(at)
        if r[1] ~= 0 and old[1] == r[1] and old[4] ~= r[4] then
            ed.soundAt("Rotate", at)
        end
        print(`builds: record {idx}: type {old[1]} at {old[2]}, {old[3]} -> type {r[1]} at {r[2]}, {r[3]}, turned {r[4]}, look {r[5]}`)
    end
    local function hearRecord(_, at)
        local idx, r = mem.read("u8", at), {}
        for k = 1, 10 do
            r[k] = mem.read("u16", at + k * 2)
        end
        if idx < RECORDS and r[1] <= HIGHEST_TYPE and r[2] < WIDEST and r[3] < WIDEST and r[4] % 0x100 < 4 then
            waiting[idx] = r
        end
    end

    -- the buildings other players hold: f(who, its actor, where a body would have its place, their hand over it)
    function ed.eachHeldBuilding(f)
        for from, g in held do
            local body = if g.parts and not g.downAt then ed.actorOf(g.h) else 0
            if body ~= 0 then
                f(from, body, body + POS - 0x278, g.hand)
            end
        end
    end

    game.onFrame(function()
        if ed.hear and not ed.hear[RECORD] then
            ed.hear[RECORD], ed.hear[HELD_BUILDING] = hearRecord, hearHeld
        end
        local now = os.clock()
        if not ed.stage() then
            table.clear(held)
            mine, known = nil, nil
            return
        end
        for idx, r in table.clone(waiting) do
            if not ed.records() then
                break
            end
            local body = bodyOf(idx)
            if body == 0 or not ed.respawnPending(body) then
                waiting[idx] = nil
                apply(idx, r)
            end
        end
        if ed.together and ed.together() or mine or known then
            lookHeld(now)
            lookRecords(now)
        end
        for from, g in table.clone(held) do
            if not g.parts or ed.actorOf(g.h) == 0 then
                grab(g)
            end
            if g.parts then
                local over = now - (g.downAt or g.since) > (if g.downAt then WAIT else QUIET)
                local shown = if over then vector.zero else g.track.now()
                ed.shiftParts(g.parts, shown - g.applied)
                g.applied = shown
            end
            if now - (g.downAt or g.since) > (if g.downAt then WAIT else QUIET) then
                held[from] = nil -- (its record didn't change, or they left)
            end
        end
    end)
end
