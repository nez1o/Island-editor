-- Where a building, bridge or incline really stands: the floor its outline goes around, and how high its walls and roof are.
-- The editor's cursor is a place on the ground. It is on a building where it stands on its floor, and where the building
-- is what is seen there: between the camera and that place (its front, its roof).
--
-- The game's outline comes in the sizes of furniture only, up to 5 x 5 tiles, and none for some (4 x 2): the nearest one is
-- asked for, and laid around the floor as it is, a little longer or shorter (squares.luau has how an effect is placed).
return function(ed)
    local BRIDGE, INCLINE = 26, 27
    local POS, TRANSFORM, ANGLE = 0x7f0, 0x68, 0x2b4
    local TURN = 2 * math.pi / 0x100000000
    local HIGH = 130 -- higher than any above the ground beside it, a cliff lower too
    local NEAR = 95 -- no part of one is further from its position, nor hides ground further away

    -- By record type: boxes { x from, to, z from, to, height, its floor's height if not 0 }, from the building's position, not turned. The first is its
    -- floor and walls, the others what is higher or lower. Measured on pictures of the game, the boxes drawn over them.
    local TYPES = {
        [19] = { { -34, 34, -40, 0, 2 }, { -29, 29, -38, -15, 24 } }, -- Nook's Cranny, with its porch
        [20] = { { -28, 28, -36, -10, 24 }, { -8, 8, -28, -18, 44 } }, -- Resident Services
        [21] = { { -34, 34, -37, -4, 28 }, { -16, 16, -37, -6, 38 } }, -- the museum
        [22] = { { -26, 11, -83, -52, 52, 30 }, { -6, 12, -78, -66, 62, 30 } }, -- the airport: on the pier, over its position
        [24] = { { -24, 24, -35, -11, 22 }, { -24, 24, -28, -18, 34 } }, -- the tailors
        [25] = { { -19, 19, -33, -4, 1 } }, -- the campsite
        [42] = { { -29, 29, -40, -16, 36 }, { -13, 13, -17, -5, 14 } }, -- the hotel
    }
    local PLAYERS = { { -24, 24, -25, -1, 20 }, { -24, 24, -17, -9, 44 } }
    local VILLAGERS = { { -19, 19, -24, -1, 20 }, { -19, 19, -16, -9, 37 } }
    for t = 1, 8 do
        TYPES[t] = PLAYERS
    end
    for t = 9, 18 do
        TYPES[t] = VILLAGERS
    end
    local OTHER = { { -20, 20, -30, 0, 20 } }
    local RISE, LOW, DECK = 12.5 / 40, 9, 3 -- its outline goes up with it: by how much, and its middle's height; a bridge's
    local SLOPE = { { -20, 20, -10, 10, 1 }, { 0, 20, -10, 10, 13 } } -- (up along x)
    local BRIDGES = {} -- by shape: 3, 4 and 5 tiles long, and the diagonal ones, whose own x is along them
    for k = 1, 3 do
        local long = 5 * (k + 2) + 5
        BRIDGES[k] = { { -long, long, -16, 16, 6 } }
        BRIDGES[k + 3] = { { -long, long, -16, 16, 6 } }
    end

    local function typeOf(body)
        local recs, i = ed.records(), ed.recordOf(body)
        if not recs or not i then
            return 0, 0
        end
        return mem.read("s16", recs + i * 0x14), mem.read("u16", recs + i * 0x14 + 8)
    end

    -- its boxes, and how it is turned
    local function shapeOf(body)
        local t, look = typeOf(body)
        local xf = mem.read("u64", body + TRANSFORM)
        local turn = if xf ~= 0 then mem.read("u32", xf + ANGLE) * TURN else 0
        if t == INCLINE then
            return SLOPE, turn
        elseif t == BRIDGE then
            local _, k = ed.bridgeLook(look)
            k = k or 1
            return BRIDGES[k], if k > 3 then turn + math.pi / 4 else turn
        end
        return TYPES[t] or OTHER, turn
    end

    -- its floor: the middle's offset from its position, how wide and deep (not turned), its turn
    local AROUND = 1.5 -- the outline is this far outside of it, not in its walls
    local function floorOf(body)
        local boxes, turn = shapeOf(body)
        local b = boxes[1]
        local x, z = (b[1] + b[2]) / 2, (b[3] + b[4]) / 2
        local c, s = math.cos(turn), math.sin(turn)
        return x * c + z * s, z * c - x * s, b[2] - b[1], b[4] - b[3], turn
    end
    ed.floorOf, ed.shapeOf = floorOf, shapeOf

    -- ---- the one under the cursor -----------------------------------------------------------------------------------

    -- how far along the way from a place (x, y, z) towards the camera, 0 .. 1, it leaves the box, or nil where it misses it
    local function through(b, x, y, z, dx, dy, dz)
        local from, to = 0, 1
        for _, a in { { x, dx, b[1], b[2] }, { y, dy, (b[6] or 0) - 1, b[5] }, { z, dz, b[3], b[4] } } do
            local p, d, low, high = a[1], a[2], a[3], a[4]
            if math.abs(d) < 1e-6 then
                if p < low or p > high then
                    return nil
                end
            else
                local t0, t1 = (low - p) / d, (high - p) / d
                if t0 > t1 then
                    t0, t1 = t1, t0
                end
                from, to = math.max(from, t0), math.min(to, t1)
                if from > to then
                    return nil
                end
            end
        end
        return to
    end

    local function onFloor(body, x, z)
        local boxes, turn = shapeOf(body)
        local c, s = math.cos(turn), math.sin(turn)
        local dx, dz = x - mem.read("f32", body + POS), z - mem.read("f32", body + POS + 8)
        local lx, lz = dx * c - dz * s, dx * s + dz * c
        for _, b in boxes do
            if lx >= b[1] and lx <= b[2] and lz >= b[3] and lz <= b[4] then
                return true
            end
        end
        return false
    end
    ed.onFloor = onFloor

    -- in the walls of a house or shop, or right at them: nobody is put or thrown there (not on a bridge or incline, those
    -- are fine to stand on; nor the campsite's floor)
    local AT_WALL, FLAT = 4, 2 -- units; no higher than this is a floor
    function ed.wallAt(x, z)
        for _, a in ed.bodies() do
            if math.abs(mem.read("f32", a + POS) - x) < NEAR and math.abs(mem.read("f32", a + POS + 8) - z) < NEAR
                and ed.structureOf(a) == 0 then
                local boxes, turn = shapeOf(a)
                local c, s = math.cos(turn), math.sin(turn)
                local dx, dz = x - mem.read("f32", a + POS), z - mem.read("f32", a + POS + 8)
                local lx, lz = dx * c - dz * s, dx * s + dz * c
                for _, b in boxes do
                    if b[5] > FLAT and lx > b[1] - AT_WALL and lx < b[2] + AT_WALL and lz > b[3] - AT_WALL and lz < b[4] + AT_WALL then
                        return true
                    end
                end
            end
        end
        return false
    end

    -- the building, bridge or incline seen at a place on the ground, or 0: of several the one nearest the camera
    function ed.bodyUnder(x, z)
        local best, found = -1, 0
        local ex, ey, ez, ground -- (the way to the camera)
        for _, a in ed.bodies() do
            local px, pz = mem.read("f32", a + POS), mem.read("f32", a + POS + 8)
            if math.abs(px - x) < NEAR and math.abs(pz - z) < NEAR then
                if not ground then
                    ground = ed.groundAt(x, z)
                    ex, ey, ez = ed.sight(x, ground, z, HIGH)
                end
                if onFloor(a, x, z) and best < 0 then
                    best, found = 0, a
                end
                if ex then
                    local boxes, turn = shapeOf(a)
                    local c, s = math.cos(turn), math.sin(turn)
                    local dx, dz = x - px, z - pz
                    local y = ground - mem.read("f32", a + POS + 4)
                    for _, b in boxes do
                        local t = through(b, dx * c - dz * s, y, dx * s + dz * c, ex * c - ez * s, ey, ex * s + ez * c)
                        if t and t > best then
                            best, found = t, a
                        end
                    end
                end
            end
        end
        return found
    end

    -- ---- the outline ------------------------------------------------------------------------------------------------

    -- the outline's size to ask the game for: in tiles, the longer side first
    local SIZES = { { 2, 2 }, { 3, 2 }, { 3, 3 }, { 4, 3 }, { 4, 4 }, { 5, 4 }, { 5, 5 } }
    local function sizeFor(wide, deep) -- the one stretched the most evenly
        local long, short = math.max(wide, deep), math.min(wide, deep)
        local best, size
        for _, q in SIZES do
            local a, b = long / (q[1] * 10), short / (q[2] * 10)
            local off = math.abs(math.log(a / b)) + 0.5 * math.abs(math.log(a * b))
            if not best or off < best then
                best, size = off, q
            end
        end
        return size[1], size[2]
    end

    -- what the game is asked for: tiles along its own x and z, and the floor's middle where that size can be
    function ed.outlineOf(body)
        local ox, oz, wide, deep, turn = floorOf(body)
        local long, short = sizeFor(wide, deep)
        local w, d = if wide >= deep then long else short, if wide >= deep then short else long
        local across = math.abs(math.sin(turn)) > 0.72 -- (its own x is along the island's z)
        local x, z = mem.read("f32", body + POS) + ox, mem.read("f32", body + POS + 8) + oz
        local function middle(v, tiles)
            local half = if tiles % 2 == 1 then 5 else 0
            return math.floor((v - half) / 10 + 0.5) * 10 + half
        end
        return w, d, middle(x, if across then d else w), middle(z, if across then w else d)
    end

    local CARRIED = 25
    -- an outline of a building's size with its middle at (x, z): how it lies around that building's floor
    -- { turn, x, z, along its own x, along its own z, how high (nil: as it is),
    -- how much it goes up along its own x }, or nil. `size`: { name, wide, deep } of squares.luau (of 5 units)
    function ed.fitOutline(size, x, z, reach)
        if size[2] < 4 then
            return nil
        end
        for _, a in ed.bodies() do
            local px, pz = mem.read("f32", a + POS), mem.read("f32", a + POS + 8)
            if math.abs(px - x) < NEAR and math.abs(pz - z) < NEAR then
                local ox, oz, wide, deep, turn = floorOf(a)
                local carried = ed.grabbed(a) -- (its outline goes ahead of it, and further off its middle)
                local r = if carried then math.max(reach, CARRIED) else reach
                if math.abs(px + ox - x) < r and math.abs(pz + oz - z) < r then
                    local long, short = sizeFor(wide, deep)
                    if carried then
                        long, short = size[2] / 2, size[3] / 2
                    end
                    if size[2] == long * 2 and size[3] == short * 2 then
                        if deep > wide then
                            wide, deep, turn = deep, wide, turn + math.pi / 2
                        end
                        -- (the game puts it on the highest ground under it, a cliff behind a house too)
                        local kind, high, rise = ed.structureOf(a), nil, 0
                        if not carried then
                            high = mem.read("f32", a + POS + 4)
                            if kind == INCLINE then
                                high, rise = high + LOW, RISE
                            elseif kind == BRIDGE then
                                high += DECK
                            else
                                high += shapeOf(a)[1][6] or 0
                            end
                        end
                        return { turn, px + ox, pz + oz, (wide + 2 * AROUND) / (long * 10),
                            (deep + 2 * AROUND) / (short * 10), high, rise }
                    end
                end
            end
        end
        return nil
    end
end
