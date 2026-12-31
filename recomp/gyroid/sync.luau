-- With others on the island: what the island editor puts down and takes away, for them too. The editor is Happy Home
-- Paradise's, played alone: it writes items into this console's own item layers and tells nobody (its fences and
-- terraforming do go through the game's requests). Here each cell it changes is noted, and told to the others once the
-- hand is empty: a message of ours (ed.tell) that says what the cells have now, and that a console does whatever stands
-- there (the game's own requests for furniture were refused where a player stood). Everything else is a message too:
-- what is held (items.luau, presents.luau, builds.luau), land (cliffs.luau), villagers and players picked up.
-- They ride on the game's furniture request: "take away" at the map's corner, in the sea where nobody stands, with our
-- own bytes in the part of the message that kind doesn't use: ask (0x21ccb20), the answer (0x1292d64: 1 yes, 2 no, 3 not
-- yet), then do it (0x1293458), on every console. A console with this mod does what the bytes say and nothing else; one
-- without it takes nothing away from an empty corner. Alone on the island nothing is sent.
-- ACNH 3.0.3.
local acnh = require("@acnh")

return function(ed)
    local ptr = ed.ptr
    local LAND_GOT, FIELD, SLOTS = 0x4ab27a8, 0x1f8, 0xc8 -- the item layers: field + 0xc8 + 0x10 i, the layer at + 8
    local PUT, CLEAR = 0x11e5290, 0x11e5af4 -- (layer, item, cell) and (layer, cell)
    local BLOCK_GOT, BLOCK, REQUESTER = 0x4ab4f78, 0x740, 0x658 -- each player's requests; the furniture one
    local ASK, ANSWER, APPLY = 0x21ccb20, 0x1292d64, 0x1293458
    local STAGE_GOT, RANGE_VT_GOT, CELL_VT_GOT = 0x4ab6298, 0x4abc1a0, 0x4ab2010
    local EDIT_KIND_GOT = 0x4abbc38
    local EDITOR_PLAYER = 0x5d0 -- of the editor's layout: its player's index
    local EMPTY, FILLER = 0xfffe, 0xfffd -- an item id for none, and for a cell of another's space
    local TYPE_TAKE = 1
    local GIVE_UP, PAUSE = 5, 1 -- seconds for an answer; before what didn't get through is told again

    -- Nothing is noted while a change that came from another player is being done
    local quiet = 0
    function ed.quietly(f, ...)
        quiet += 1
        local result = table.pack(pcall(f, ...))
        quiet -= 1
        if not result[1] then
            error(result[2], 0)
        end
        return table.unpack(result, 2, result.n)
    end

    function ed.isQuiet()
        return quiet > 0
    end

    -- ---- messages of ours --------------------------------------------------------------------------------------------

    -- A request's slot: its message's object at +0x78 (the 0x6c bytes of the message at + 0xc) and what handles its
    -- kind at +0x90 (the furniture's: vtable main+497ead0). Ours in the message: the mark, what it is, who sent it,
    -- its number, then up to 76 bytes
    local SLOT_MESSAGE, SLOT_HANDLER, FURNITURE_HANDLER, IN_OBJECT = 0x78, 0x90, 0x497ead0, 0xc
    local MARK_AT, OP_AT, FROM_AT, NUMBER_AT, DATA_AT, DATA = 0x14, 0x18, 0x19, 0x1a, 0x1c, 76
    local MARK = 0x32525947 -- "GYR2"
    local PLAYER_INDEX = 0x1ee8
    ed.hear = {} -- what it is (a number) -> function(from, at, number): what to do with the bytes at `at`
    -- What is only shown (held, going up) is done as the question gets here, not once everyone has said yes: it needn't
    -- be the same everywhere, and it is here one way of the three earlier. An older one may then come after a newer
    ed.atOnce = { [2] = true, [4] = true, [5] = true, [7] = true, [8] = true, [9] = true }

    local function ourMessage(slot)
        local handler = ptr(slot + SLOT_HANDLER)
        if handler == 0 or mem.read("u64", handler) ~= game.base + FURNITURE_HANDLER then
            return nil
        end
        local object = ptr(slot + SLOT_MESSAGE)
        if object == 0 or mem.read("u32", object + IN_OBJECT + MARK_AT) ~= MARK then
            return nil
        end
        return object + IN_OBJECT
    end

    -- Who is on the island: asked for many times a frame, looked up a few times a second
    local LOOK_UP = 0.25
    local meNow, othersNow, lookedUp = nil, false, -10
    local function lookUp()
        local now = os.clock()
        if now - lookedUp < LOOK_UP then
            return
        end
        lookedUp, meNow, othersNow = now, nil, false
        for _, actor in acnh.actors("PlayerActor") do
            if actor:isLocal() then
                meNow = mem.read("u8", actor._address + PLAYER_INDEX)
            else
                othersNow = true
            end
        end
    end
    function ed.me() -- this console's player's index, or nil
        lookUp()
        return meNow
    end

    local arrived = {} -- { op, from, number, its bytes }: done on the next frame, in the order they were sent
    local seen, seenOrder = {}, {}
    local function take(message)
        local from, number = mem.read("u8", message + FROM_AT), mem.read("u16", message + NUMBER_AT)
        local key = from * 0x10000 + number
        if seen[key] or from == ed.me() then
            return
        end
        seen[key] = true
        table.insert(seenOrder, key)
        if #seenOrder > 256 then
            seen[table.remove(seenOrder, 1)] = nil
        end
        local words = {}
        for k = 0, DATA - 4, 4 do
            table.insert(words, mem.read("u32", message + DATA_AT + k))
        end
        table.insert(arrived, { mem.read("u8", message + OP_AT), from, number, words })
    end

    local heard = mem.alloc(DATA)
    local function hearAll()
        local list = arrived
        arrived = {}
        if ed.shares == false then
            return -- (the public build: nobody's island is changed while with others, whatever they send)
        end
        table.sort(list, function(a, b)
            if a[2] ~= b[2] then
                return a[2] < b[2]
            end
            return a[3] ~= b[3] and (b[3] - a[3]) % 0x10000 < 0x8000 -- (the numbers start over)
        end)
        for _, m in list do
            local f = ed.hear[m[1]]
            if f then
                for i, word in m[4] do
                    mem.write("u32", heard + (i - 1) * 4, word)
                end
                local ok, problem = pcall(ed.quietly, f, m[2], heard, m[3])
                if not ok then
                    print(`sync: message {m[1]} of player {m[2]}: {problem}`)
                end
            end
        end
    end

    -- A request runs on every console through 0x1296898 once all agreed (0x12966b4 for the one that asked), and is over
    -- when each has said it is done (0x129534c); until then its cell takes no other. (0x12951c0 only runs when the area
    -- is left: 0x2808700.)
    local RUN, RUN_ASKER, LEAVE, DONE = 0x1296898, 0x12966b4, 0x12951c0, 0x129534c
    local asking = 0 -- what was asked for here is being done here: what the item list puts there, a fence

    game.hook(game.base + RUN, "l(plll)", function(original, slot, ...)
        local message = if slot ~= 0 then ourMessage(slot) else nil
        if not message then
            return ed.quietly(original, slot, ...)
        end
        if mem.read("u8", message + FROM_AT) == ed.me() then
            return 0
        end
        take(message)
        game.call(game.base + DONE, "v(p)", slot)
        return 0
    end)
    for _, at in { RUN_ASKER, LEAVE } do
        game.hook(game.base + at, "l(plll)", function(original, slot, ...)
            local message = if slot ~= 0 then ourMessage(slot) else nil
            if message then
                return 0
            end
            local mine = if at == RUN_ASKER then 1 else 0
            asking += mine
            local result = table.pack(pcall(ed.quietly, original, slot, ...))
            asking -= mine
            if not result[1] then
                error(result[2], 0)
            end
            return table.unpack(result, 2, result.n)
        end)
    end
    -- whether the request can't be done now (true: not): messages of ours always can
    game.hook(game.base + 0x1296358, "b(p)", function(original, slot)
        local message = if slot ~= 0 then ourMessage(slot) else nil
        if message then
            if ed.atOnce[mem.read("u8", message + OP_AT)] then
                take(message)
            end
            return false
        end
        return original(slot)
    end)

    -- Several messages are under way at once, so one can get here before an older one: true when `number` is newer than
    -- the last of `key`
    local newest = {}
    function ed.newer(key, number)
        local last = newest[key]
        if last and (number - last) % 0x10000 >= 0x8000 then
            return false
        end
        newest[key] = number
        return true
    end

    local outbox = {} -- { op, write(at), key }
    local nextNumber = math.floor(os.clock() * 1000) % 0x10000
    -- To the others: what it is, a function writing up to 76 bytes at the address it's given, and a key: one of the
    -- same key still waiting is replaced (where something held is now)
    -- done: told when it got through (true) or was given up (false); not when there is nobody to tell any more
    function ed.tell(op, write, key, done)
        if key then
            for _, m in outbox do
                if m.op == op and m.key == key then
                    m.write = write
                    return
                end
            end
        end
        table.insert(outbox, { op = op, write = write, key = key, done = done })
    end

    local function layerIndex(layer)
        local land = ptr(ptr(game.base + LAND_GOT))
        local field = if land ~= 0 then ptr(land + FIELD) else 0
        for i = 0, 1 do
            if field ~= 0 and ptr(field + SLOTS + i * 0x10 + 8) == layer then
                return i
            end
        end
        return nil
    end

    local function itemAt(layer, x, z) -- { low, high } of the item whose own cell it is, or nil
        local l = acnh.types.FieldItemLayer(layer)
        local grid = l.cells:grid()
        local gx, gz = x - l.originX, z - l.originZ
        if gx < 0 or gz < 0 or gx >= grid:width() or gz >= grid:height() then
            return nil
        end
        local at = grid.save + grid:offset(gx, gz)
        local id = mem.read("u16", at)
        if id == EMPTY or id == FILLER then
            return nil
        end
        return { mem.read("u32", at), mem.read("u32", at + 4) }
    end

    ed.itemAt = itemAt

    function ed.taken(index, x, z) -- something is in this cell of the island's items (0 the ground, 1 on top): also a part
        local land = ptr(ptr(game.base + LAND_GOT))
        local field = if land ~= 0 then ptr(land + FIELD) else 0
        local layer = if field ~= 0 then ptr(field + SLOTS + index * 0x10 + 8) else 0
        if layer == 0 then
            return false
        end
        local l = acnh.types.FieldItemLayer(layer)
        local grid = l.cells:grid()
        local gx, gz = x - l.originX, z - l.originZ
        if gx < 0 or gz < 0 or gx >= grid:width() or gz >= grid:height() then
            return true -- (nothing goes there)
        end
        return mem.read("u16", grid.save + grid:offset(gx, gz)) ~= EMPTY
    end

    local function same(a, b)
        return a == b or (a ~= nil and b ~= nil and a[1] == b[1] and a[2] == b[2])
    end

    function ed.together() -- someone else is on the island, and what is edited is shared with them (main.luau)
        lookUp()
        return othersNow and ed.shares ~= false
    end

    -- ---- what changed ------------------------------------------------------------------------------------------------

    local changes, order = {}, {} -- "layer x z" -> { layer, x, z, theirs, tries }: what the others have there
    local editorPlayer = 0 -- whose requests ours are

    function ed.noteCell(index, layer, x, z) -- this cell is about to change: the others are to be told
        local key = `{index} {x} {z}`
        if not changes[key] then
            changes[key] = { layer = index, at = layer, x = x, z = z, theirs = itemAt(layer, x, z) }
            table.insert(order, key)
        end
    end
    local function note(layer, cell)
        if quiet > 0 and asking > 0 and ed.layout() ~= 0 and ed.stage() then
            -- (the others have it from the game's own request; undo.luau is to know, and editor.luau for its sound)
            local index = layerIndex(layer)
            if index then
                ed.askedPut = os.clock()
                if ed.beforeCell then
                    local x, z = mem.read("s32", cell + 8), mem.read("s32", cell + 0xc)
                    ed.beforeCell(index, x, z, itemAt(layer, x, z))
                end
            end
            return nil
        end
        if quiet > 0 or ed.layout() == 0 or not ed.stage() then
            return nil
        end
        local index = layerIndex(layer)
        if not index then
            return nil
        end
        editorPlayer = mem.read("u8", ed.layout() + EDITOR_PLAYER)
        local x, z = mem.read("s32", cell + 8), mem.read("s32", cell + 0xc)
        ed.noteCell(index, layer, x, z)
        if ed.beforeCell then
            ed.beforeCell(index, x, z, itemAt(layer, x, z)) -- (undo.luau)
        end
        return true
    end
    -- whether what is in this cell, or was, is still on its way to the others
    function ed.unsent(index, x, z)
        return changes[`{index} {x} {z}`] ~= nil
    end
    -- the last item put and the last taken away in the editor here: { layer's index, x, z, item, when } (presents.luau)
    ed.lastPut, ed.lastTaken = nil, nil
    -- what the others have in this cell, of one changed here: its item, or nil
    function ed.theirsAt(index, x, z)
        local c = changes[`{index} {x} {z}`]
        return c and c.theirs
    end
    function ed.cellHeard(index, x, z, item) -- another player says what is there now
        local c = changes[`{index} {x} {z}`]
        if c then
            c.theirs = item
        end
    end
    game.hook(game.base + PUT, "b(ppp)", function(original, layer, item, cell)
        ed.itemsChanged = true -- (structures.luau: what stands on something)
        if note(layer, cell) and item ~= 0 then
            ed.lastPut = { layerIndex(layer), mem.read("s32", cell + 8), mem.read("s32", cell + 0xc),
                { mem.read("u32", item), mem.read("u32", item + 4) }, os.clock() }
        end
        return original(layer, item, cell)
    end)
    game.hook(game.base + CLEAR, "v(pp)", function(original, layer, cell)
        ed.itemsChanged = true
        if note(layer, cell) then
            local x, z = mem.read("s32", cell + 8), mem.read("s32", cell + 0xc)
            local item = itemAt(layer, x, z)
            if item then
                ed.lastTaken = { layerIndex(layer), x, z, item, os.clock() }
            end
        end
        original(layer, cell)
    end)

    -- ---- asking ------------------------------------------------------------------------------------------------------

    local header, message = mem.alloc(0x60), mem.alloc(0x70)
    local function clear(at, size)
        for k = 0, size - 8, 8 do
            mem.write("u64", at + k, 0)
        end
    end

    local function block()
        local all = ptr(ptr(game.base + BLOCK_GOT))
        return if all ~= 0 and editorPlayer < 8 then all + 0x20 + editorPlayer * BLOCK else 0
    end

    local function askTake(blk, c, fill) -- "take away" for one cell, the header as 0x21cc1b0 makes it
        clear(header, 0x60)
        clear(message, 0x70)
        local cellVt = ptr(game.base + CELL_VT_GOT) + 0x10
        mem.write("u16", header, mem.read("u16", ptr(game.base + STAGE_GOT)))
        mem.write("u64", header + 8, ptr(game.base + RANGE_VT_GOT) + 0x10)
        mem.write("u64", header + 0x10, cellVt)
        mem.write("u64", header + 0x20, cellVt)
        for _, at in { 0x18, 0x28 } do
            mem.write("s32", header + at, c.x)
            mem.write("s32", header + at + 4, c.z)
        end
        local kind = ptr(ptr(game.base + EDIT_KIND_GOT)) -- what is being decorated, if anything: marks layer 1 then
        local marked = c.layer == 1 and kind ~= 0 and mem.read("u32", kind + 0xc) ~= 0
        mem.write("u16", header + 0x30, if marked then 0xff01 else 0xff00)
        mem.write("u32", header + 0x38, 0xffffffff)
        mem.write("u32", header + 0x3c, 0xffffffff)
        mem.write("u32", header + 0x44, 0x41200000)
        mem.write("u8", header + 0x49, 1)
        mem.write("u8", header + 0x4b, 1)
        mem.write("u16", header + 0x4c, 0xff00)
        mem.write("u8", message, TYPE_TAKE)
        mem.write("s16", message + 2, c.x)
        mem.write("s16", message + 4, c.z)
        mem.write("u8", message + 6, c.layer)
        mem.write("u8", message + 0x68, editorPlayer)
        fill(message)
        return game.call(game.base + ASK, "b(ppp)", blk + REQUESTER, header, message)
    end

    -- a cell in the sea at the map's corner, another for each player; and another if one stays taken
    -- (another for each message: a cell takes no other until all have said they are done with the last)
    local CELLS, NEXT_CELL = 8, 1.5 -- how many each has; seconds until the next is tried
    local function corner(m)
        local land = ptr(ptr(game.base + LAND_GOT))
        local field = if land ~= 0 then ptr(land + FIELD) else 0
        local layer = if field ~= 0 then ptr(field + SLOTS + 8) else 0
        if layer == 0 then
            return nil
        end
        local l = acnh.types.FieldItemLayer(layer)
        local n = (nextNumber + (if m.since then math.floor((os.clock() - m.since) / NEXT_CELL) else 0)) % CELLS
        return { layer = 0, x = l.originX + editorPlayer * 4, z = l.originZ + n * 2 }
    end
    local function askTell(blk, m)
        local c = corner(m)
        return c ~= nil and askTake(blk, c, function(message)
            m.write(message + DATA_AT)
            mem.write("u32", message + MARK_AT, MARK)
            mem.write("u8", message + OP_AT, m.op)
            mem.write("u8", message + FROM_AT, editorPlayer)
            mem.write("u16", message + NUMBER_AT, nextNumber)
        end)
    end

    -- What the game itself does of another player's (put and take away, in sight and out of it) is no change of ours
    for _, at in { 0x21dbc40, 0x21dc440, 0x21d20bc, 0x21d2860 } do
        game.hook(game.base + at, "v(pp)", function(original, handler, event)
            ed.quietly(original, handler, event)
        end)
    end

    -- ---- messages of ours: several at a time ------------------------------------------------------------------------
    -- A player has 6 slots for furniture requests (the manager [[main+4abc218]]: for each kind of request at +0x20, 0x10
    -- each, the players' records of 0x30, with the slot of the last one asked at +0x10, which the answer and the doing
    -- go by). One takes about 170 ms to reach everyone and back, so with one at a time what is carried was heard of 6
    -- times a second at most. Here up to IN_FLIGHT are under way, each looked after with its own slot in the record.
    local MANAGER_GOT, RECORDS, RECORD_SIZE, RECORD_SLOT, IN_FLIGHT = 0x4abc218, 0x20, 0x30, 0x10, 5
    local inFlight = {} -- { m, slot, since, count }
    local asked, newest = 0, {} -- how many were asked; the last one of each key
    local plain = {} -- what it is -> the last one of it without a key
    local function slotRecord(blk) -- the address of the slot's number, or 0
        local manager = ptr(ptr(game.base + MANAGER_GOT))
        local kind, index = mem.read("u32", blk + REQUESTER + 8), mem.read("u32", blk + REQUESTER + 0xc)
        if manager == 0 or kind >= 0x1e then
            return 0
        end
        local records = ptr(manager + RECORDS + kind * 0x10 + 8)
        return if records ~= 0 and index < mem.read("u32", manager + RECORDS + kind * 0x10) then records + index * RECORD_SIZE + RECORD_SLOT else 0
    end

    local told, took = 0, 0 -- how many messages got through; the seconds of them all
    local TELL_FOR = 10 -- seconds a message of ours is tried
    local lastSent = 0

    local function tellOver(f, done, why) -- a message of ours is over
        if done then
            told += 1
            took += os.clock() - f.since
            if f.m.done then
                f.m.done(true)
            end
            return
        end
        local m = f.m
        m.since = m.since or os.clock()
        if m.key then
            if newest[`{m.op} {m.key}`] ~= f.count or (plain[m.op] or 0) > f.count then
                return -- (a newer one was asked already)
            end
            for _, o in outbox do
                if o.op == m.op and o.key == m.key then
                    return -- (there is a newer one of these)
                end
            end
        end
        if os.clock() - m.since < TELL_FOR then
            table.insert(outbox, 1, m)
        else
            print(`sync: message {m.op} didn't get through: {why}`)
            if m.done then
                m.done(false)
            end
        end
    end

    local function tellAll(blk)
        local record = slotRecord(blk)
        if record == 0 then
            return
        end
        local before = mem.read("u32", record)
        for i = #inFlight, 1, -1 do
            local f = inFlight[i]
            mem.write("u32", record, f.slot)
            local answer = game.call(game.base + ANSWER, "u(p)", blk + REQUESTER)
            if answer == 1 then
                game.call(game.base + APPLY, "v(p)", blk + REQUESTER)
            end
            if answer ~= 3 or os.clock() - f.since > GIVE_UP then
                table.remove(inFlight, i)
                tellOver(f, answer == 1, if answer == 3 then "no answer" else "the game said no")
            end
        end
        -- (what has no key is told in order, one after the other: the land; "put down" doesn't wait for where it was)
        local i = 1
        while outbox[i] and #inFlight < IN_FLIGHT do
            local m, waits = outbox[i], false
            for _, f in inFlight do
                waits = waits or f.m.op == m.op and not f.m.key
            end
            for k = 1, i - 1 do
                waits = waits or outbox[k].op == m.op
            end
            if waits then
                i += 1
            elseif askTell(blk, m) then
                table.remove(outbox, i)
                asked += 1
                if m.key then
                    newest[`{m.op} {m.key}`] = asked
                else
                    plain[m.op] = asked
                end
                table.insert(inFlight, { m = m, slot = mem.read("u32", record), since = os.clock(), count = asked })
                nextNumber = (nextNumber + 1) % 0x10000
            else -- (no slot, or its cell still taken: again next frame, elsewhere after a while)
                m.since = m.since or os.clock()
                if os.clock() - m.since > TELL_FOR then
                    table.remove(outbox, i)
                    print(`sync: message {m.op} couldn't be asked`)
                    if m.done then
                        m.done(false)
                    end
                end
                break
            end
        end
        mem.write("u32", record, before)
    end

    -- ---- what the cells have now ---------------------------------------------------------------------------------------

    -- Told all together once the hand is empty: first what cells lose, then what they get, in as many messages as it takes,
    -- one after the other. What has got through is what the others have; what hasn't is told again.
    local telling, again = nil, 0 -- { left, ok }; when to try again
    local function tellCells(now)
        if telling or now < again or not ed.tellCells then
            return
        end
        local moves = ed.movedItems()
        if not moves then
            return -- (something is in the hand)
        end
        local fromOf, leaves = {}, {} -- which came from where; which cells' things come back elsewhere
        for _, m in moves do
            fromOf[`{m.to.layer} {m.to.x} {m.to.z}`] = m
            leaves[`{m.from.layer} {m.from.x} {m.from.z}`] = true
        end
        local lost, put, cells = {}, {}, {}
        for i = #order, 1, -1 do
            local key = order[i]
            local c = changes[key]
            local item, m = itemAt(c.at, c.x, c.z), fromOf[key]
            local is = same(item, c.theirs)
            if is and not m then
                changes[key] = nil
                table.remove(order, i)
                continue
            end
            table.insert(cells, { c, item })
            if c.theirs and not is then
                table.insert(lost, { cell = c, id = c.theirs[1] % 0x10000, moved = leaves[key] })
            end
            if item then
                table.insert(put, { cell = c, item = item, from = m and m.from, at = m and m.at })
            end
        end
        if #lost + #put == 0 then
            return
        end
        table.sort(put, function(a, b) -- (what others stand on first)
            if a.cell.layer ~= b.cell.layer then
                return a.cell.layer < b.cell.layer
            end
            return if a.cell.x ~= b.cell.x then a.cell.x < b.cell.x else a.cell.z < b.cell.z
        end)
        local batch = { left = 0, ok = true }
        telling = batch
        local function done(ok)
            batch.left -= 1
            batch.ok = batch.ok and ok
            if telling ~= batch or batch.left > 0 then
                return
            end
            telling = nil
            if batch.ok then
                for _, c in cells do
                    c[1].theirs = c[2]
                end
                ed.movedTold(moves)
            else
                again = os.clock() + PAUSE
            end
        end
        local pages = {}
        local a, b = {}, {}
        for _, l in lost do
            if not ed.cellsFit(#a + 1, 0) then
                table.insert(pages, { a, b })
                a, b = {}, {}
            end
            table.insert(a, l)
        end
        for _, p in put do
            if not ed.cellsFit(#a, #b + 1) then
                table.insert(pages, { a, b })
                a, b = {}, {}
            end
            table.insert(b, p)
        end
        table.insert(pages, { a, b })
        batch.left = #pages
        for _, page in pages do
            ed.tellCells(page[1], page[2], done)
        end
        print(`sync: {#lost} cells emptied, {#put} filled, {#moves} of it moved: told to the others`)
    end

    game.onFrame(function()
        if #arrived > 0 then
            hearAll()
        end
        if #order == 0 and #outbox == 0 and #inFlight == 0 then
            if told > 0 and os.clock() - lastSent > 2 then
                print(`sync: {told} messages told to the others; one took {math.floor(took / told * 1000)} ms`)
                told, took = 0, 0
            end
            return
        end
        lastSent = os.clock()
        local now = os.clock()
        if not ed.stage() or not ed.together() then
            for _, list in { changes, order, outbox, inFlight, newest, plain } do
                table.clear(list)
            end
            telling = nil
            return
        end
        editorPlayer = ed.me() or editorPlayer
        local blk = block()
        if blk == 0 then
            return
        end
        if #order > 0 then
            local editState = ed.editState() -- (what is in the hand is told once it is put down)
            if editState < 1 or editState > 12 then
                tellCells(now)
            end
        end
        if #outbox > 0 or #inFlight > 0 then
            tellAll(blk)
        end
    end)
end
