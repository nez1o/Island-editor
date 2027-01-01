-- What each player who edits points at or holds something over, for the others: the squares their editor shows them, told
-- whenever they change. squares.luau reads them there and draws them here, in that player's color; hands.luau puts their
-- face at the first.
return function(ed)
    local FINE, MOST = 8, 9 -- (told in eighths of a unit; what fits in a message)
    local POINT = 10 -- the message (sync.luau): { u8 how many, u8 sized, then for each: u8 square, u8 turn, 3 * s16 x, y, z;
    -- sized (1): last, how the first is longer than the game's: u8 along its own x, u8 along z, s8 going up }
    local SIZED = 64 -- (told in 64ths)
    -- this port's own choices, in seconds: told at most this often, again after this long, gone without a word; and none
    -- shown for less than BLINK isn't told (the editor's own go for a moment as something is turned or grabbed)
    local EVERY, AGAIN, GONE, BLINK = 0.05, 2, 6, 0.15
    local CELL = 5
    ed.atOnce[POINT] = true

    local function mine()
        if ed.layout() == 0 or not ed.map() or ed.menuOpen or ed.cameraOpen or ed.guideOpen or ed.menuOver() then
            return {}
        end
        return ed.ownSquares(MOST)
    end

    local toldKey, toldAt, seenAt, lookedAt = "", -10, -10, -10
    local function tellMine(now)
        if now - lookedAt < EVERY then
            return
        end
        lookedAt = now
        local list, parts = mine(), {}
        for i, q in list do
            for j = 3, 5 do
                q[j] = math.clamp(math.floor(q[j] * FINE + 0.5), -32768, 32767)
            end
            if q[6] and i > 1 then
                q[6], q[7], q[8] = nil, nil, nil
            elseif q[6] then
                q[6], q[7] = math.clamp(math.floor(q[6] * SIZED + 0.5), 1, 255), math.clamp(math.floor(q[7] * SIZED + 0.5), 1, 255)
                q[8] = math.clamp(math.floor(q[8] * SIZED + 0.5), -127, 127)
            end
            parts[i] = table.concat(q, " ")
        end
        if #list > 0 then
            seenAt = now
        elseif now - seenAt < BLINK and ed.layout() ~= 0 then
            return
        end
        local key = table.concat(parts, ",")
        if key == toldKey and (key == "" or now - toldAt < AGAIN) then
            return
        end
        toldKey, toldAt = key, now
        ed.tell(POINT, function(at)
            local sized = list[1] ~= nil and list[1][6] ~= nil and #list < MOST
            mem.write("u8", at, #list)
            mem.write("u8", at + 1, if sized then 1 else 0)
            if sized then
                local to = at + 2 + #list * 8
                mem.write("u8", to, list[1][6])
                mem.write("u8", to + 1, list[1][7])
                mem.write("s8", to + 2, list[1][8])
            end
            for i, q in list do
                local to = at + 2 + (i - 1) * 8
                mem.write("u8", to, q[1])
                mem.write("u8", to + 1, q[2])
                for j = 3, 5 do
                    mem.write("s16", to + (j - 2) * 2, q[j])
                end
            end
        end, "point")
    end

    local pointed = {} -- another player -> { list, since }
    local function hear(from, at, number)
        if not ed.stage() or not ed.newer(`point {from}`, number) then
            return
        end
        local list = {}
        for i = 1, math.min(mem.read("u8", at), MOST) do
            local to = at + 2 + (i - 1) * 8
            local q = { mem.read("u8", to), mem.read("u8", to + 1) }
            for j = 3, 5 do
                q[j] = mem.read("s16", to + (j - 2) * 2) / FINE
            end
            if ed.squareSizes[q[1]] then
                table.insert(list, q)
            end
        end
        local count = mem.read("u8", at)
        if mem.read("u8", at + 1) == 1 and count < MOST and list[1] then
            local to = at + 2 + count * 8
            list[1][6], list[1][7], list[1][8] = mem.read("u8", to) / SIZED, mem.read("u8", to + 1) / SIZED, mem.read("s8", to + 2) / SIZED
        end
        pointed[from] = if #list > 0 then { list, os.clock() } else nil
    end

    function ed.eachPointed(f) -- f(who, { x0, z0, x1, z1, height }): the first of theirs
        for from, r in pointed do
            local q = r[1][1]
            local size, turn = ed.squareSizes[q[1]], q[2] / 256 * 2 * math.pi
            local c, s = math.abs(math.cos(turn)), math.abs(math.sin(turn))
            local long, short = size[2] * (q[6] or 1), size[3] * (q[7] or 1)
            local wide = (long * c + short * s) * CELL / 2
            local deep = (long * s + short * c) * CELL / 2
            f(from, { q[3] - wide, q[5] - deep, q[3] + wide, q[5] + deep, q[4] })
        end
    end

    local before
    game.onFrame(function()
        if not ed.hear[POINT] then
            ed.hear[POINT] = hear
        end
        local now = os.clock()
        local dt = math.clamp(now - (before or now), 0, 0.1)
        before = now
        for from, r in pointed do
            if now - r[2] > GONE or not ed.stage() then
                pointed[from] = nil
            else
                ed.showSquares(from, r[1], dt)
            end
        end
        ed.endSquares()
        if ed.stage() and ed.together() and (toldKey ~= "" or ed.layout() ~= 0) then
            tellMine(now)
        else
            toldKey = ""
        end
    end)
end
