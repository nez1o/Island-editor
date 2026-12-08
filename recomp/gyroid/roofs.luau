-- The roofs walk through anything takes you onto: the tops of the buildings' own models (houses' roofs and walls, shops,
-- the museum...), read from their bfres in memory as the highest point over each 1-unit square, a little each frame
-- (a big building is tens of thousands of reads). Bridges and inclines are the game's own ground already: left out.
-- A building actor's model files: its look +0x1148 -> +0x158 -> +0x50, its model loader +0x278 -> +0x1a8 -> +0x20. A shop's
-- door holds its building's model (Nook's Cranny's body only its season's decorations), which goes with its body.
-- In the file (relocated, so its offsets are addresses): models +0x28 (each 0x78), their buffers +0xb0 -> +8.
local CELL = 1 -- the squares' size
local KEY = 4096 -- cells[(i + KEY / 2) * KEY + k + KEY / 2]
local BUDGET = 600 -- reads a frame
local NEAR = 90 -- how near a building is read
local REFRESH = 60 -- frames between looks for the buildings
local PARTS = { "StructureActor", "StructureHouseRoofActor", "StructureHouseWallActor", "StructureHotelBoxActor" }
local DOORS, BODY_NEAR = "StructureDoorActor", 80 -- doors, and how near one is to its building's body
local LEFT_OUT = { "Bridge", "Slope" } -- models whose names start with these
local DOOR = "Door" -- doors' models (moved by their bones, and under the roof): left out
local CHAINS = { { 0x60, 0x1148, 0x158, 0x50 }, { 0x78, 0x278, 0x1a8, 0x20 } } -- to an actor's model files
local FRES = 0x53455246
local BODY, POS, ANGLE = 0x68, 0x278, 0x2b4 -- an actor's body: its position, its angle (2^32 a turn)

local acnh = require("@acnh")

local function u64(a) return mem.read("u64", a) end
local function u32(a) return mem.read("u32", a) end
local function u16(a) return mem.read("u16", a) end
local function u8(a) return mem.read("u8", a) end
local function f32(a) return mem.read("f32", a) end

local function valid(p)
    return type(p) == "number" and p >= 0x10000 and p < 0x800000000000 and p % 8 == 0
end

local function follow(p, path) -- an address through pointers at these offsets, or nil
    for _, off in path do
        if not valid(p) then
            return nil
        end
        p = u64(p + off)
    end
    return if valid(p) then p else nil
end

local function half(h)
    local sign = if bit32.btest(h, 0x8000) then -1 else 1
    local e = bit32.band(bit32.rshift(h, 10), 0x1f)
    local m = bit32.band(h, 0x3ff)
    if e == 0 then
        return sign * m * 2 ^ -24
    elseif e == 31 then
        return 0
    end
    return sign * (1 + m / 1024) * 2 ^ (e - 15)
end

local function name(p) -- a bfres string: u16 length, then the text
    return mem.string(p + 2, u16(p))
end

-- Each bone's rest pose in the model, as 12 numbers (rows of a 3x4 matrix)
local function boneMatrices(skel)
    local count = u16(skel + 0x38)
    local bones = u64(skel + 0x10)
    local world = {}
    for i = 0, count - 1 do
        local b = bones + i * 0x60
        local parent = mem.read("s16", b + 0x2a)
        local flags = u32(b + 0x34)
        local sx, sy, sz = f32(b + 0x38), f32(b + 0x3c), f32(b + 0x40)
        local rx, ry, rz, rw = f32(b + 0x44), f32(b + 0x48), f32(b + 0x4c), f32(b + 0x50)
        local tx, ty, tz = f32(b + 0x54), f32(b + 0x58), f32(b + 0x5c)
        local m
        if bit32.btest(flags, 0x1000) then -- Euler XYZ
            local cx, snx, cy, sny = math.cos(rx), math.sin(rx), math.cos(ry), math.sin(ry)
            local cz, snz = math.cos(rz), math.sin(rz)
            m = {
                cy * cz * sx, (snx * sny * cz - cx * snz) * sy, (cx * sny * cz + snx * snz) * sz, tx,
                cy * snz * sx, (snx * sny * snz + cx * cz) * sy, (cx * sny * snz - snx * cz) * sz, ty,
                -sny * sx, snx * cy * sy, cx * cy * sz, tz,
            }
        else -- a quaternion
            local x, y, z, w = rx, ry, rz, rw
            m = {
                (1 - 2 * (y * y + z * z)) * sx, 2 * (x * y - z * w) * sy, 2 * (x * z + y * w) * sz, tx,
                2 * (x * y + z * w) * sx, (1 - 2 * (x * x + z * z)) * sy, 2 * (y * z - x * w) * sz, ty,
                2 * (x * z - y * w) * sx, 2 * (y * z + x * w) * sy, (1 - 2 * (x * x + y * y)) * sz, tz,
            }
        end
        local p = parent >= 0 and world[parent]
        if p then
            local r = table.create(12)
            for row = 0, 2 do
                for col = 1, 4 do
                    local v = p[row * 4 + 1] * m[col] + p[row * 4 + 2] * m[4 + col] + p[row * 4 + 3] * m[8 + col]
                    r[row * 4 + col] = if col == 4 then v + p[row * 4 + 4] else v
                end
            end
            m = r
        end
        world[i] = m
    end
    return world
end

-- A model's shapes to read (LOD 0, positions as three f32 or four f16, triangle lists)
local function shapesOf(model, buffers)
    local list = {}
    local bones = boneMatrices(u64(model + 0x18))
    local shapes = u64(model + 0x28)
    for s = 0, u16(model + 0x6a) - 1 do
        local shape = shapes + s * 0x60
        local vb, mesh = u64(shape + 0x10), u64(shape + 0x18)
        local at = buffers + u32(vb + 0x48)
        local starts, strides = {}, {}
        for b = 0, u8(vb + 0x4d) - 1 do
            starts[b] = at
            strides[b] = u32(u64(vb + 0x38) + b * 0x10)
            at += bit32.band(u32(u64(vb + 0x30) + b * 0x10) + 7, bit32.bnot(7))
        end
        for a = 0, u8(vb + 0x4c) - 1 do
            local attr = u64(vb + 0x08) + a * 0x10
            local kind = bit32.rshift(u32(attr + 8), 8)
            if name(u64(attr)) == "_p0" and (kind == 0x18 or kind == 0x19 or kind == 0x15) and u32(mesh + 0x24) == 3 then
                local buf, format = u8(attr + 0xe), u32(mesh + 0x28)
                table.insert(list, {
                    at = starts[buf] + u16(attr + 0xc), stride = strides[buf], half = kind == 0x15, count = u32(vb + 0x50),
                    matrix = if u8(shape + 0x5a) == 0 then bones[u16(shape + 0x54)] else nil,
                    indices = buffers + u32(mesh + 0x20), size = if format == 2 then 4 elseif format == 1 then 2 else 1,
                    first = u32(mesh + 0x30), triangles = u32(mesh + 0x2c) // 3,
                })
            end
        end
    end
    return list
end

-- A model's top surface, read a little at a time: step(budget) says whether it is done
local function surfaceJob(model, buffers)
    local shapes = shapesOf(model, buffers)
    local surface = { cells = {}, minX = math.huge, minZ = math.huge, maxX = -math.huge, maxZ = -math.huge }
    local cells = surface.cells
    local s, v, t, pos = 1, 0, 0, nil
    local function step(budget)
        while budget > 0 do
            local shape = shapes[s]
            if not shape then
                return true
            end
            if not pos then
                pos = table.create(shape.count * 3)
                v, t = 0, 0
            end
            if v < shape.count then -- its vertices
                local m = shape.matrix
                local last = math.min(shape.count, v + budget) - 1
                for n = v, last do
                    local p = shape.at + n * shape.stride
                    local x, y, z
                    if shape.half then
                        x, y, z = half(u16(p)), half(u16(p + 2)), half(u16(p + 4))
                    else
                        x, y, z = f32(p), f32(p + 4), f32(p + 8)
                    end
                    if m then
                        x, y, z = m[1] * x + m[2] * y + m[3] * z + m[4], m[5] * x + m[6] * y + m[7] * z + m[8],
                            m[9] * x + m[10] * y + m[11] * z + m[12]
                    end
                    pos[n * 3 + 1], pos[n * 3 + 2], pos[n * 3 + 3] = x, y, z
                end
                budget -= last - v + 1
                v = last + 1
            elseif t < shape.triangles then -- its triangles, onto the squares
                local last = math.min(shape.triangles, t + budget // 3 + 1) - 1
                local size, first, base = shape.size, shape.first, shape.indices
                for n = t, last do
                    local a = base + n * 3 * size
                    local ia, ib, ic
                    if size == 2 then
                        ia, ib, ic = u16(a), u16(a + 2), u16(a + 4)
                    elseif size == 4 then
                        ia, ib, ic = u32(a), u32(a + 4), u32(a + 8)
                    else
                        ia, ib, ic = u8(a), u8(a + 1), u8(a + 2)
                    end
                    ia, ib, ic = (ia + first) * 3, (ib + first) * 3, (ic + first) * 3
                    local ax, ay, az = pos[ia + 1], pos[ia + 2], pos[ia + 3]
                    local bx, by, bz = pos[ib + 1], pos[ib + 2], pos[ib + 3]
                    local cx, cy, cz = pos[ic + 1], pos[ic + 2], pos[ic + 3]
                    if ax and bx and cx then
                        local ux, uy, uz, wx, wy, wz = bx - ax, by - ay, bz - az, cx - ax, cy - ay, cz - az
                        local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
                        if ny * ny > 1e-6 * (nx * nx + ny * ny + nz * nz) then -- not a wall
                            local lo, hi = math.min(ay, by, cy), math.max(ay, by, cy)
                            local x0, x1 = math.min(ax, bx, cx), math.max(ax, bx, cx)
                            local z0, z1 = math.min(az, bz, cz), math.max(az, bz, cz)
                            surface.minX, surface.maxX = math.min(surface.minX, x0), math.max(surface.maxX, x1)
                            surface.minZ, surface.maxZ = math.min(surface.minZ, z0), math.max(surface.maxZ, z1)
                            for i = math.floor(x0 / CELL), math.floor(x1 / CELL) do
                                for k = math.floor(z0 / CELL), math.floor(z1 / CELL) do
                                    local px, pz = (i + 0.5) * CELL, (k + 0.5) * CELL
                                    local y = math.clamp(ay - (nx * (px - ax) + nz * (pz - az)) / ny, lo, hi)
                                    local key = (i + KEY / 2) * KEY + k + KEY / 2
                                    if (cells[key] or -math.huge) < y then
                                        cells[key] = y
                                    end
                                end
                            end
                        end
                    end
                end
                budget -= (last - t + 1) * 3
                t = last + 1
            else
                s, pos = s + 1, nil
            end
        end
        return shapes[s] == nil
    end
    return surface, step
end

local function cell(cells, i, k)
    return cells[(i + KEY / 2) * KEY + k + KEY / 2]
end

-- The surface's height over (x, z) of its model (between the squares' middles), nil off it
local function heightAt(surface, x, z)
    local cells = surface.cells
    local own = cell(cells, math.floor(x / CELL), math.floor(z / CELL))
    if not own then
        return nil
    end
    local fx, fz = x / CELL - 0.5, z / CELL - 0.5
    local i, k = math.floor(fx), math.floor(fz)
    local h00, h10, h01, h11 = cell(cells, i, k), cell(cells, i + 1, k), cell(cells, i, k + 1), cell(cells, i + 1, k + 1)
    if not (h00 and h10 and h01 and h11) then
        return own
    end
    local ax, az = fx - i, fz - k
    return (h00 * (1 - ax) + h10 * ax) * (1 - az) + (h01 * (1 - ax) + h11 * ax) * az
end

local function keep(text)
    for _, prefix in LEFT_OUT do
        if string.sub(text, 1, #prefix) == prefix then
            return false
        end
    end
    return not string.find(text, DOOR, 1, true)
end

-- The models of an actor: { model, buffers, name }
local function modelsOf(actor)
    local found, seen = {}, {}
    for _, chain in CHAINS do
        pcall(function()
            local file = follow(actor, chain)
            if not file or seen[file] or u32(file) ~= FRES then
                return
            end
            seen[file] = true
            local info = follow(file, { 0xb0 })
            local buffers = info and u64(info + 8)
            if not buffers then
                return
            end
            if buffers < u32(file + 0x1c) then -- (an offset, not relocated)
                buffers += file
            end
            local models = u64(file + 0x28)
            for i = 0, u16(file + 0xdc) - 1 do
                local model = models + i * 0x78
                local okName, text = pcall(name, u64(model + 0x08))
                if okName and keep(text) then
                    table.insert(found, { model = model, buffers = buffers, name = text })
                end
            end
        end)
    end
    return found
end

local function actorsOf(class)
    local ok, list = pcall(acnh.actors, class)
    return if ok then list else {}
end

return function()
    local parts = {} -- { actor, vtable, models }
    local surfaces = {} -- model address -> { surface, step, done, name }
    local wait = 0
    local stage = nil

    local roofs = {}

    function roofs.clear()
        table.clear(parts)
        table.clear(surfaces)
        wait, stage = 0, nil
    end

    local function where(actor)
        local body = u64(actor + BODY)
        return f32(body + POS), f32(body + POS + 4), f32(body + POS + 8), u32(body + ANGLE) / 2 ^ 32 * 2 * math.pi
    end

    local function look()
        table.clear(parts)
        local bodies = {}
        for _, class in PARTS do
            for _, actor in actorsOf(class) do
                local a = actor._address
                local ok, models = pcall(modelsOf, a)
                if ok and class == PARTS[1] then
                    table.insert(bodies, { actor = a, models = models })
                end
                if ok and #models > 0 then
                    table.insert(parts, { actor = a, vtable = u64(a), models = models })
                end
            end
        end
        -- a shop's door's models, with its body (the nearest): those it doesn't have
        for _, door in actorsOf(DOORS) do
            local ok, models = pcall(modelsOf, door._address)
            local okAt, x, _, z = pcall(where, door._address)
            if ok and okAt and #models > 0 then
                local best, bestDistance = nil, BODY_NEAR
                for _, body in bodies do
                    local okBody, bx, _, bz = pcall(where, body.actor)
                    local distance = if okBody then math.max(math.abs(bx - x), math.abs(bz - z)) else math.huge
                    if distance < bestDistance then
                        best, bestDistance = body, distance
                    end
                end
                if best then
                    local own, extra = {}, {}
                    for _, m in best.models do
                        own[m.model] = true
                    end
                    for _, m in models do
                        if not own[m.model] then
                            table.insert(extra, m)
                        end
                    end
                    if #extra > 0 then
                        table.insert(parts, { actor = best.actor, vtable = u64(best.actor), models = extra })
                    end
                end
            end
        end
    end

    -- Once a frame: the buildings looked for now and then, the surfaces near (x, z) read a little
    function roofs.update(x, z)
        local now = acnh.stage()
        if now ~= stage then
            roofs.clear()
            stage = now
        end
        wait -= 1
        if wait <= 0 then
            wait = REFRESH
            look()
        end
        local budget = BUDGET
        for _, part in parts do
            if budget <= 0 then
                break
            end
            if u64(part.actor) == part.vtable then
                local px, _, pz = where(part.actor)
                if math.abs(px - x) < NEAR and math.abs(pz - z) < NEAR then
                    for _, m in part.models do
                        local s = surfaces[m.model]
                        if not s or s.name ~= m.name then
                            local ok, surface, step = pcall(surfaceJob, m.model, m.buffers)
                            s = { surface = if ok then surface else { cells = {} }, step = step, done = not ok, name = m.name }
                            surfaces[m.model] = s
                        end
                        if not s.done then
                            local ok, done = pcall(s.step, budget)
                            s.done = not ok or done
                            if not ok then
                                s.surface = { cells = {} } -- (its memory went away: none)
                            end
                            budget = 0
                            break
                        end
                    end
                end
            end
        end
    end

    -- The highest roof over (x, z), nil if none
    function roofs.height(x, z)
        local best = nil
        for _, part in parts do
            if u64(part.actor) == part.vtable then
                local px, py, pz, angle = where(part.actor)
                local dx, dz = x - px, z - pz
                if math.abs(dx) < NEAR and math.abs(dz) < NEAR then
                    if angle ~= 0 then -- into the model's own turn
                        local c, s = math.cos(angle), math.sin(angle)
                        dx, dz = c * dx - s * dz, s * dx + c * dz
                    end
                    for _, m in part.models do
                        local s = surfaces[m.model]
                        if s and s.done then
                            local h = heightAt(s.surface, dx, dz)
                            if h and (not best or h + py > best) then
                                best = h + py
                            end
                        end
                    end
                end
            end
        end
        return best
    end

    return roofs
end
