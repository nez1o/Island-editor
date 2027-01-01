-- Undo and redo for all the island editor changes: furniture, fences and what lies or grows there; buildings, bridges
-- and inclines (placed, removed, moved, turned, their looks, a house's exterior); land and paths; residents carried
-- elsewhere. Hold L and press ZL (undo) or ZR (redo), or the camera's panel (camera.luau).
-- Each cell the editor changes is heard of from sync.luau (ed.beforeCell, with what it had) and what is grabbed from
-- items.luau (ed.grabbedItem). Once the hand is empty again that is one step: per cell what it had and has now, and
-- what was moved from where to where. A step is done backwards by items.luau (ed.swapCells): what moved goes back as
-- the same furniture, the rest is taken away or put there anew, and the others on the island are told as of any change.
-- The rest tells of itself before it changes: records (buildings.luau, structures.luau: ed.beforeRecord, set back by
-- ed.setRecord), tiles of land (cliffs.luau: ed.beforeLand, state.landSet), house exteriors and residents. A stroke of
-- terraforming is one step.
-- Nothing is done when the cells aren't as the step left them (someone else changed them, say), or are taken.
-- ACNH 3.0.3.
local pill = require("./pill")

return function(ed)
    local L, ZL, ZR = 0x40, 0x100, 0x200
    local STEPS = 100 -- this port's own choice: so many are kept
    local SETTLED, LAND_SETTLED = 0.1, 0.4 -- seconds without a change before a step is over (water takes its time)
    local STILL_FOR = 3 -- seconds an undo asked for waits for the hand to be empty
    local HELP = if game.captureMouse then "Undo: hold L, press ZL (keyboard: Q + Z)   Redo: hold L, press ZR (Q + C)"
        else "Undo: hold L, press ZL   Redo: hold L, press ZR"

    local done, undone = {}, {} -- steps, the last one last: { cells = { { cell, before, after } }, moves = { { h, from, to } },
    -- records = { { idx, before, after } }, houses = the same, lands = { { i, before, after } }, people = { { a, vt, from, to } } }
    local open = nil -- the step under way: { cells, byKey, grabs, byHandle, at }
    local wish, wishedAt = nil, 0 -- "undo" or "redo", asked for
    local helped = false

    local function keyOf(c)
        return `{c.layer} {c.x} {c.z}`
    end
    local function same(a, b)
        return a == b or (a ~= nil and b ~= nil and a[1] == b[1] and a[2] == b[2])
    end
    local function step()
        open = open or { cells = {}, byKey = {}, grabs = {}, byHandle = {}, records = {}, houses = {}, lands = {}, people = {} }
        open.at = os.clock()
        return open
    end

    function ed.beforeCell(layer, x, z, item) -- the editor is about to change this cell, which has this item (or nil)
        local s = step()
        local c = { layer = layer, x = x, z = z }
        local key = keyOf(c)
        if not s.byKey[key] then
            s.byKey[key] = true
            table.insert(s.cells, { cell = c, before = item, stood = ed.finePlace(c) })
        end
        ed.treeCell(c, item) -- (placement.luau)
    end
    function ed.grabbedItem(h, place) -- the hand takes this furniture, which is there: { cell, at, yaw }
        local s = step()
        if not s.byHandle[h] then
            s.byHandle[h] = true
            table.insert(s.grabs, { h = h, from = place })
        end
    end

    -- (undoing goes the same ways: nothing of that is a step)
    local working = false
    local function alike(a, b)
        for k, v in a do
            if b[k] ~= v then
                return false
            end
        end
        return true
    end
    local function bodyOfRecord(idx)
        for _, a in ed.bodies() do
            if ed.recordOf(a) == idx then
                return a
            end
        end
        return nil
    end
    function ed.beforeRecord(idx) -- this building's record is about to change
        if working or ed.layout() == 0 then
            return
        end
        local s = step()
        s.records[idx] = s.records[idx] or ed.readRecord(idx)
    end
    function ed.beforeHouse(idx, body) -- this house's exterior is
        if working or ed.layout() == 0 or not idx then
            return
        end
        local s = step()
        s.houses[idx] = s.houses[idx] or ed.exteriorOf(body)
    end
    function ed.beforeLand(i, read, tiles) -- this tile of land is about to be written
        if working then
            return
        end
        local s = step()
        s.land = true
        s.lands[i] = s.lands[i] or read(tiles, i)
    end
    function ed.movedPerson(a, vt, from, to)
        if not working and ed.layout() ~= 0 and vector.magnitude(to - from) > 1 then
            table.insert(step().people, { a = a, vt = vt, from = from, to = to })
        end
    end

    local function close() -- the hand is empty: the step is over
        local s = open
        open = nil
        local made = { cells = {}, fines = {}, moves = {}, records = {}, houses = {}, lands = {}, people = s.people }
        for idx, before in s.records do
            local after = ed.readRecord(idx)
            if after and not alike(before, after) then
                table.insert(made.records, { idx = idx, before = before, after = after })
            end
        end
        for idx, before in s.houses do
            local body = bodyOfRecord(idx)
            local after = if body then ed.exteriorOf(body) else nil
            if after and not alike(before, after) then
                table.insert(made.houses, { idx = idx, before = before, after = after })
            end
        end
        for i, before in s.lands do
            local after = ed.state.landTile(i)
            if after and not alike(before, after) then
                table.insert(made.lands, { i = i, before = before, after = after })
            end
        end
        for _, c in s.cells do
            c.after = ed.itemIn(c.cell)
            if not same(c.before, c.after) then
                table.insert(made.cells, c)
            end
            local stands = ed.finePlace(c.cell) -- (how far from its cells' middle: placement.luau)
            if (c.stood or stands) and not (c.stood and stands and alike(c.stood, stands) and same(c.before, c.after)) then
                table.insert(made.fines, { cell = c.cell, before = c.stood, after = stands })
            end
        end
        if #made.cells + #made.fines + #made.records + #made.houses + #made.lands + #made.people == 0 then
            return
        end
        for _, g in s.grabs do
            local to = ed.placeOf(g.h)
            if to then
                table.insert(made.moves, { h = g.h, from = g.from, to = to })
            end
        end
        table.insert(done, made)
        if #done > STEPS then
            table.remove(done, 1)
        end
        table.clear(undone)
        if not helped then
            helped = true
            pill(HELP)
        end
    end

    local function go(back) -- -> whether it is done
        local from, to = if back then done else undone, if back then undone else done
        local s = table.remove(from)
        if not s then
            pill(if back then "Nothing to undo" else "Nothing to redo")
            return
        end
        local cells, moves = {}, {}
        for _, c in s.cells do
            table.insert(cells, { cell = c.cell, now = if back then c.after else c.before, want = if back then c.before else c.after })
        end
        for _, m in s.moves do
            table.insert(moves, { h = m.h, from = if back then m.to else m.from, to = if back then m.from else m.to })
        end
        local ok, problem = true, nil
        for _, r in s.records do
            if not alike(if back then r.after else r.before, ed.readRecord(r.idx) or {}) then
                ok, problem = false, `building {r.idx} is another`
            end
        end
        for _, l in s.lands do -- (its piece, its path and its level: the game may vary the rest)
            local is, now = ed.state.landTile(l.i), if back then l.after else l.before
            if not is or is[1] ~= now[1] or is[4] ~= now[4] or is[7] % 0x100 ~= now[7] % 0x100 then
                ok, problem = false, `the land at {l.i} is another`
            end
        end
        if ok and #cells > 0 then
            ed.undoing = true
            local went, why, said = pcall(ed.swapCells, cells, moves)
            ed.undoing = false
            ok, problem = went and why, if went then said else why
        end
        if ok then
            for _, f in s.fines do
                ed.setFinePlace(f.cell, if back then f.before else f.after)
            end
            working = true
            local went, why = pcall(function()
                local lands = {}
                for _, l in s.lands do
                    table.insert(lands, { i = l.i, now = if back then l.after else l.before, want = if back then l.before else l.after })
                end
                ed.state.landSet(lands)
                for _, r in s.records do
                    if not ed.setRecord(r.idx, table.clone(if back then r.before else r.after)) then
                        ok, problem = false, `building {r.idx} can't`
                    end
                end
                for _, h in s.houses do
                    local body = bodyOfRecord(h.idx)
                    if body then
                        ed.setExterior(body, if back then h.before else h.after)
                    end
                end
                for _, p in s.people do
                    if not ed.putPerson(p.a, p.vt, if back then p.from else p.to) then
                        ok, problem = false, "a resident isn't there any more"
                    end
                end
            end)
            working = false
            if not went then
                ok, problem = false, why
            end
        end
        if not ok then
            print(`undo: a step of {#cells} cells, {#s.records} buildings, {#s.lands} tiles left out: {problem}`)
            pill(if back then "Can't undo that: something changed there" else "Can't redo that: something changed there")
            return
        end
        table.insert(to, s)
        print(`undo: {if back then "undone" else "redone"}: {#cells} cells, {#moves} moved, {#s.records} buildings, {#s.houses} exteriors, {#s.lands} tiles, {#s.people} residents; {#done} to undo, {#undone} to redo`)
        pill(if back then "Undone" else "Redone")
    end

    function ed.undo()
        wish, wishedAt = "undo", os.clock()
    end
    function ed.redo()
        wish, wishedAt = "redo", os.clock()
    end
    function ed.undoSteps() -- how many there are to undo, and to redo
        return #done, #undone
    end

    -- L by itself is the game's (it changes the layer as it is pressed): so the game gets it when it is let go, and not at
    -- all when it was held for this
    local hide, alone = 0, false
    ed.onPad(function(pressed, held)
        local both, free = bit32.bor(ZL, ZR), not ed.guideOpen and (ed.idle() or ed.tfMode or ed.fenceTool())
        if bit32.btest(pressed, L) and free then
            hide, alone = bit32.bor(hide, L), true
        elseif alone and bit32.btest(pressed, 0x804) then -- (L and X: camera.luau, L and -: guide.luau)
            alone = false
        elseif alone and not bit32.btest(held, L) then
            alone = false
            if free and not ed.tfMode then
                ed.feed(L, 0, 0.1)
            end
        end
        if bit32.btest(held, L) and bit32.btest(pressed, both) and free then
            alone = false
            hide = bit32.bor(hide, bit32.band(pressed, both))
            if bit32.btest(pressed, ZL) then
                ed.undo()
            else
                ed.redo()
            end
        end
        hide = bit32.band(hide, held)
        return hide
    end)

    game.onFrame(function()
        if not ed.stage() then
            if open or done[1] or undone[1] then
                open = nil
                table.clear(done)
                table.clear(undone)
            end
            wish = nil
            return
        end
        if not open and not wish then
            return
        end
        local now, state = os.clock(), ed.editState()
        local empty = (state < 1 or state > 12) and not ed.itemsInHand() and not ed.menuOpen and not ed.villagerHeld
            and not ed.landBusy() and not ed.heldBuilding()
        if open and empty and (state == -1 or now - open.at > (if open.land then LAND_SETTLED else SETTLED)) then
            close()
        end
        if wish and not open and empty then
            local back = wish == "undo"
            wish = nil
            if ed.layout() ~= 0 then
                go(back)
            end
        elseif wish and now - wishedAt > STILL_FOR then
            wish = nil
        end
    end)
end
