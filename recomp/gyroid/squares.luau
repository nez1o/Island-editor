-- The square the editor shows on the ground, for the others: the same effect of the game's (Ftr_Focus_11 and so on, one
-- for each size, in the effect file that is always loaded), at the same place, in the color of the player whose it is.
-- points.luau tells what a console's own editor shows; the ones of others are drawn here.
--
-- The game's effect library (nn::vfx): its system at [[[SYSTEM]] + 0x990], with the loaded files at +0x198 (their number at
-- +0x190) and the living effects at +0x438 (group 0, the next at +0x1e0). FIND(system, name, file) -> which one, or -1.
-- CREATE(system, handle*, which, file, group, 0, 0) -> made; an effect has its number at +0x34 (another once it is over),
-- which one at +0x30, the file at +0x38, "end now" at +0x19, and its place, a 4 x 4 matrix, at +0x70 (PLACE sets it).
-- All of it between LOCK and UNLOCK of the system's +0x2c10.
--
-- An effect's colors are in blocks the graphics chip reads, one for each part, so a player's own colors need blocks of
-- their own: borrowed from the squares of ceilings and of the photo studio, which nothing shows on an island, and given back
-- when it is left. A copy of the effect's description, with its parts pointing at those blocks, stands in the file's table
-- (+0x58: another description than the file's own, normally none) while the effect is made.
return function(ed)
    local ptr = ed.ptr
    local base = game.base
    local SYSTEM, IN_SYSTEM, FIND, CREATE, PLACE = 0x4ab2918, 0x990, 0x23e6b0, 0x23cbec, 0x222694
    local LOCK, UNLOCK, MUTEX = 0x3f03880, 0x3f038c0, 0x2c10
    -- a graphics buffer (nn::gfx): where it is in memory; what was written there, for the chip (buffer, from, how much)
    local MAP, FLUSH = 0x247cc4, 0x247cdc
    local FILES, FILE_COUNT, LIVING, NEXT = 0x198, 0x190, 0x438, 0x1e0
    local WHICH, NUMBER, FILE, ENDS, ALIVE, MATRIX = 0x30, 0x34, 0x38, 0x19, 0x1c, 0x70
    -- a file: loaded, descriptions (DESC each: the number of parts, the parts at +0x18 and +0x20), the table of others
    local LOADED, DESCS, OTHERS, DESC = 9, 0x50, 0x58, 0x38
    -- a part: PART long, the block's buffer and where in it; its two colors in the block, r, g, b each
    local PART, BUFFER, OFFSET, OFFSET_NEXT, COLOR_A, COLOR_B = 0x430, 0x20, 0x28, 0x38, 0x3c0, 0x4c0
    local BLOCK, MOST_PARTS = 0x800, 4

    -- the squares: name, wide, deep (of 5 units, not turned)
    local SQUARES = { { "0505_Select", 1, 1 }, { "051", 2, 1 }, { "052", 4, 1 }, { "053", 6, 1 }, { "11", 2, 2 }, { "115", 3, 2 },
        { "12", 4, 2 }, { "13", 6, 2 }, { "1515", 3, 3 }, { "152", 4, 3 }, { "22", 4, 4 }, { "23", 6, 4 }, { "33", 6, 6 },
        { "34", 8, 6 }, { "44", 8, 8 }, { "54", 10, 8 }, { "55", 10, 10 }, { "11Creation", 2, 2 }, { "11Fence", 2, 2 },
        { "11Charactor", 2, 2 }, { "11CharactorSelect", 2, 2 }, { "Tree", 2, 2 } }
    local LENT = { "052Ceiling", "11Ceiling", "12Ceiling", "22Ceiling", "Pillar", "NpcH", "PlayerH" }
    ed.squareSizes = SQUARES

    local told = {}
    local function tellOnce(what)
        if not told[what] then
            told[what] = true
            print(`squares: {what}`)
        end
    end

    local function system()
        local s = ptr(ptr(base + SYSTEM))
        return if s ~= 0 then ptr(s + IN_SYSTEM) else 0
    end
    local function locked(s, f)
        game.call(base + LOCK, "v(p)", s + MUTEX)
        local ok, a = pcall(f)
        game.call(base + UNLOCK, "v(p)", s + MUTEX)
        if not ok then
            tellOnce(a)
            return nil
        end
        return a
    end

    -- the file the squares are in and which ones they are there: file, by which one -> its place in SQUARES
    local file, whichOf, squareOf, lent = nil, {}, {}, {}
    local function find(s, at, name)
        name = "Ftr_Focus_" .. name
        local text = mem.temp(64)
        for i = 1, #name do
            mem.write("u8", text + i - 1, string.byte(name, i))
        end
        mem.write("u8", text + #name, 0)
        return game.call(base + FIND, "i(ppi)", s, text, at)
    end
    local known -- the file as it was found: { its place in memory, its descriptions' }
    local forget
    local function look(s)
        local files = ptr(s + FILES)
        if file then
            local f = ptr(files + file * 8)
            if f == known[1] and mem.read("u8", f + LOADED) ~= 0 and ptr(f + DESCS) == known[2] then
                return true
            end
            forget() -- (loaded anew: nothing of the old one is touched again)
        end
        for i = 0, mem.read("s32", s + FILE_COUNT) - 1 do
            local f = ptr(files + i * 8)
            if f ~= 0 and mem.read("u8", f + LOADED) ~= 0 and find(s, i, "11") >= 0 then
                file = i
                break
            end
        end
        if not file then
            return false
        end
        for i, q in SQUARES do
            for _, suffix in { "", "_impossible" } do
                local w = find(s, file, q[1] .. suffix)
                if w >= 0 then
                    squareOf[w] = i
                    whichOf[i] = whichOf[i] or w
                end
            end
        end
        for _, name in LENT do
            for _, suffix in { "", "_impossible" } do
                local w = find(s, file, name .. suffix)
                if w >= 0 then
                    table.insert(lent, w)
                end
            end
        end
        local f = ptr(files + file * 8)
        known = { f, ptr(f + DESCS) }
        print(`squares: in effect file {file}, {#lent} to borrow from`)
        return true
    end

    local ours = {} -- effect -> its number: the ones made here

    -- What this console's own editor shows now -> { { square, turn (0 .. 255), x, y, z }, ... }, at most MOST. One around
    -- a building also has how much longer it is than the game's, along its own x and z, and how it goes up along x
    function ed.ownSquares(most)
        local s, list = system(), {}
        if s == 0 or not look(s) then
            return list
        end
        locked(s, function()
            local e, n = ptr(s + LIVING), 0
            while e ~= 0 and n < 1000 and #list < most do
                n += 1
                local i = squareOf[mem.read("s32", e + WHICH)]
                if i and mem.read("s32", e + FILE) == file and ours[e] ~= mem.read("u32", e + NUMBER)
                    and mem.read("u8", e + ENDS) == 0 and mem.read("u8", e + ALIVE) ~= 0 then
                    local m = e + MATRIX
                    local turn = math.atan2(-mem.read("f32", m + 8), mem.read("f32", m))
                    local q = { i, math.floor(turn / (2 * math.pi) * 256 + 0.5) % 256,
                        mem.read("f32", m + 0x30), mem.read("f32", m + 0x34), mem.read("f32", m + 0x38) }
                    local sx = math.sqrt(mem.read("f32", m) ^ 2 + mem.read("f32", m + 8) ^ 2)
                    local sz = math.sqrt(mem.read("f32", m + 0x20) ^ 2 + mem.read("f32", m + 0x28) ^ 2)
                    if sx > 0.1 and (math.abs(sx - 1) > 0.001 or math.abs(sz - 1) > 0.001) then
                        q[6], q[7], q[8] = sx, sz, mem.read("f32", m + 4) / sx
                    end
                    table.insert(list, q)
                end
                e = ptr(e + NEXT)
            end
            return true
        end)
        return list
    end

    -- the blocks: { at, buffer, offset, saved, by }
    local blocks
    local function descOf(which)
        return ptr(ptr(ptr(system() + FILES) + file * 8) + DESCS) + which * DESC
    end
    local function mapped(buffer)
        return if buffer ~= 0 and ptr(buffer + 8) ~= 0 then game.call(base + MAP, "p(p)", buffer) else 0
    end
    local function takeBlocks()
        if blocks then
            return
        end
        blocks = {}
        for _, w in lent do
            local d = descOf(w)
            local parts = ptr(d + 0x18)
            for i = 0, mem.read("u32", d) - 1 do
                local p = parts + i * PART
                local offset = mem.read("u32", p + OFFSET)
                local buffer = ptr(p + BUFFER)
                local at = mapped(buffer)
                local after = mem.read("u32", p + OFFSET_NEXT) -- (a second one, right after it, or none)
                if at ~= 0 and (after == 0 or after - offset == BLOCK) then
                    local b = { at = at + offset, buffer = buffer, offset = offset, saved = mem.alloc(BLOCK) }
                    mem.copy(b.saved, b.at, BLOCK)
                    table.insert(blocks, b)
                end
            end
        end
        print(`squares: {#blocks} blocks borrowed`)
    end
    local function flush(b)
        game.call(base + FLUSH, "v(puu)", b.buffer, b.offset, BLOCK)
    end

    -- a player's colors for the chip (it adds light: not the values of a picture); the game's teal is 0.7 at most
    local BRIGHT, LIGHTER = 0.8, 0.7
    local function lightOf(player)
        local c, l = ed.colorOf(player), {}
        for i = 1, 3 do
            l[i] = (c[i] / 255) ^ 2.2 * BRIGHT
        end
        return l
    end

    -- the descriptions: "player square" -> { desc, parts, blocks, used = when, living = { effect -> number } }
    local kinds, spare = {}, {}
    local function living(k)
        local n = 0
        for e, number in k.living do
            if mem.read("u32", e + NUMBER) == number then
                n += 1
            else
                k.living[e] = nil
                if ours[e] == number then
                    ours[e] = nil
                end
            end
        end
        return n
    end
    local function giveUp(key)
        local k = kinds[key]
        kinds[key] = nil
        for _, b in k.blocks do
            b.by = nil
        end
        table.insert(spare, k)
    end
    local function freeBlocks(count)
        local list = {}
        for _, b in blocks do
            if not b.by and #list < count then
                table.insert(list, b)
            end
        end
        return if #list == count then list else nil
    end
    local function kindOf(player, square)
        local key = `{player} {square}`
        local k = kinds[key]
        if k then
            return k
        end
        takeBlocks()
        local from = descOf(whichOf[square])
        local count, parts = mem.read("u32", from), ptr(from + 0x18)
        if count < 1 or count > MOST_PARTS then
            return nil
        end
        local list = freeBlocks(count)
        while not list do -- the one longest not used goes
            local oldest
            for other, o in kinds do
                if os.clock() - o.used > 0.5 and living(o) == 0 and (not oldest or o.used < kinds[oldest].used) then
                    oldest = other
                end
            end
            if not oldest then
                return nil
            end
            giveUp(oldest)
            list = freeBlocks(count)
        end
        k = table.remove(spare) or { desc = mem.alloc(DESC), parts = mem.alloc(MOST_PARTS * PART) }
        k.living, k.used, k.blocks = {}, os.clock(), list
        mem.copy(k.desc, from, DESC)
        mem.write("u64", k.desc + 0x18, k.parts)
        mem.write("u64", k.desc + 0x20, k.parts)
        mem.copy(k.parts, parts, count * PART)
        for o = 0, count * PART - 8, 8 do -- (what points into the parts, into the copy)
            local v = ptr(parts + o)
            if v >= parts and v < parts + count * PART then
                mem.write("u64", k.parts + o, k.parts + (v - parts))
            end
        end
        local light = lightOf(player)
        for i, b in list do
            local p = parts + (i - 1) * PART
            mem.copy(b.at, mapped(ptr(p + BUFFER)) + mem.read("u32", p + OFFSET), BLOCK)
            for _, at in { COLOR_A, COLOR_B } do
                local c = {}
                for j = 1, 3 do
                    c[j] = mem.read("f32", b.at + at + (j - 1) * 4)
                end
                local top, low = math.max(c[1], c[2], c[3]), math.min(c[1], c[2], c[3])
                if top > 0 and top <= 1 and low < top * 0.5 then -- (white stays)
                    for j = 1, 3 do
                        mem.write("f32", b.at + at + (j - 1) * 4, light[j] * top / LIGHTER)
                    end
                end
            end
            flush(b)
            b.by = key
            mem.write("u64", k.parts + (i - 1) * PART + BUFFER, b.buffer)
            mem.write("u32", k.parts + (i - 1) * PART + OFFSET, b.offset)
        end
        kinds[key] = k
        return k
    end

    local handle, matrix = mem.alloc(0x10), mem.alloc(0x40)
    local laying = false
    -- turned by a, sx and sz times as long along its own sides, going up along the first
    local function lay(e, a, x, y, z, sx, sz, rise)
        local c, s = math.cos(a), math.sin(a)
        for i, v in { c * sx, rise * sx, -s * sx, 0, 0, 1, 0, 0, s * sz, 0, c * sz, 0, x, y, z, 1 } do
            mem.write("f32", matrix + (i - 1) * 4, v)
        end
        laying = true
        game.call(base + PLACE, "v(pp)", e, matrix)
        laying = false
    end
    local function place(e, q) -- { square, turn, x, y, z, longer along its own x, z, going up }
        lay(e, q[2] / 256 * 2 * math.pi, q[3], q[4], q[5], q[6] or 1, q[7] or 1, q[8] or 0)
    end

    -- This console's own: the game puts them where it wants them each frame, late in the frame. In place of that, one of a
    -- building is laid around its floor (shapes.luau), and one of furniture put where that really is, not on the cells it
    -- takes (placement.luau).
    function ed.findSquares() -- once a frame while the editor is open: which effects those are
        local s = system()
        if s ~= 0 then
            locked(s, function()
                return look(s)
            end)
        end
    end
    local MIDDLE = 11 -- the game's sizes go on the tiles: their middle is this close to the building's
    game.hook(base + PLACE, "v(pp)", function(original, e, m)
        if not laying and file and e ~= 0 and m ~= 0 and ed.layout() ~= 0 and ed.map() then
            local i = squareOf[mem.read("s32", e + WHICH)]
            if i and mem.read("s32", e + FILE) == file and ours[e] ~= mem.read("u32", e + NUMBER) then
                local mx, mz = mem.read("f32", m + 0x30), mem.read("f32", m + 0x38)
                local x, z = ed.fineSquare(mx, mz)
                if x then
                    lay(e, math.atan2(-mem.read("f32", m + 8), mem.read("f32", m)), x, mem.read("f32", m + 0x34), z, 1, 1, 0)
                    return
                end
                local fit = if SQUARES[i][2] >= 4 then ed.fitOutline(SQUARES[i], mx, mz, MIDDLE) else nil
                if fit then
                    lay(e, fit[1], fit[2], fit[6] or mem.read("f32", m + 0x34), fit[3], fit[4], fit[5], fit[7])
                    return
                end
            end
        end
        original(e, m)
    end)
    local function create(s, player, q)
        local k = kindOf(player, q[1]) -- (none: no blocks to be had, so in the game's own color)
        local which = whichOf[q[1]]
        local others = ptr(ptr(ptr(s + FILES) + file * 8) + OTHERS)
        if others == 0 then
            tellOnce("the effect file has no table of others")
            return nil
        end
        local slot = others + which * 8
        local was = ptr(slot)
        if k then
            mem.write("u64", slot, k.desc)
        end
        mem.write("u64", handle, 0)
        local made = game.call(base + CREATE, "b(ppiiiii)", s, handle, which, file, 0, 0, 0)
        mem.write("u64", slot, was)
        local e = if made then ptr(handle) else 0
        if e == 0 then
            tellOnce("the game made no effect")
            return nil
        end
        local number = mem.read("u32", handle + 8)
        ours[e] = number
        if k then
            k.living[e], k.used = number, os.clock()
        end
        place(e, q)
        return { e, number, k }
    end

    -- the squares of another player, each frame they are wanted: { { square, turn, x, y, z }, ... }
    local shown = {} -- player -> { { effect, number, kind, q = where it is, frame }, ... }
    local frame = 0
    local GLIDE, FAR = 0.05, 16 -- seconds; further than this at once: a new one, as the game does it
    function ed.showSquares(player, list, dt)
        local s = system()
        if s == 0 or not look(s) then
            return
        end
        local mine = shown[player] or {}
        shown[player] = mine
        locked(s, function()
            for i, to in list do
                local h = mine[i]
                local alive = h and mem.read("u32", h[1] + NUMBER) == h[2]
                local q = h and h.q
                if alive and q[1] == to[1] and q[2] == to[2] and math.abs(q[3] - to[3]) + math.abs(q[5] - to[5]) < FAR then
                    local moved = q[6] ~= to[6] or q[7] ~= to[7] or q[8] ~= to[8]
                    q[6], q[7], q[8] = to[6], to[7], to[8]
                    for j = 3, 5 do
                        if q[j] ~= to[j] then
                            local d = to[j] - q[j]
                            q[j] = if math.abs(d) < 0.05 then to[j] else q[j] + d * (1 - math.exp(-dt / GLIDE))
                            moved = true
                        end
                    end
                    if moved then
                        place(h[1], q)
                    end
                    h.frame = frame
                    if h[3] then
                        h[3].used = os.clock()
                    end
                elseif whichOf[to[1]] then
                    if alive then
                        mem.write("u8", h[1] + ENDS, 1)
                    end
                    h = create(s, player, to)
                    mine[i] = h
                    if h then
                        h.q, h.frame = table.clone(to), frame
                    end
                end
            end
            return true
        end)
    end

    function forget()
        print("squares: the effect file is another now")
        for _, k in kinds do
            table.insert(spare, k)
        end
        table.clear(kinds)
        table.clear(shown)
        table.clear(ours)
        table.clear(whichOf)
        table.clear(squareOf)
        table.clear(lent)
        file, known, blocks = nil, nil, nil
    end
    local function giveBack()
        for key in table.clone(kinds) do
            giveUp(key)
        end
        local s = system()
        if s == 0 or not look(s) then
            blocks = nil
            return
        end
        for _, b in blocks or {} do
            mem.copy(b.at, b.saved, BLOCK)
            flush(b)
        end
        blocks = nil
    end
    -- after everyone was shown: the ones nobody wants end
    local leftAt
    function ed.endSquares()
        for player, mine in shown do
            for i, h in table.clone(mine) do
                if h.frame ~= frame then
                    mine[i] = nil
                    if mem.read("u32", h[1] + NUMBER) == h[2] then
                        mem.write("u8", h[1] + ENDS, 1)
                    end
                end
            end
            if not next(mine) then
                shown[player] = nil
            end
        end
        frame += 1
        if blocks and not ed.stage() then
            leftAt = leftAt or os.clock()
            local n = 0
            for _, k in kinds do
                n += living(k)
            end
            if n == 0 and os.clock() - leftAt > 0.2 then
                giveBack()
                print("squares: the blocks are given back")
            end
        else
            leftAt = nil
        end
    end
    game.onUnload(function()
        for _, mine in shown do
            for _, h in mine do
                if mem.read("u32", h[1] + NUMBER) == h[2] then
                    mem.write("u8", h[1] + ENDS, 1)
                end
            end
        end
        if blocks then
            giveBack()
        end
    end)
end
