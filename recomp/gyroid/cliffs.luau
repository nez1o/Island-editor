-- Stacked cliffs (Island Editor's cliff_stack): where the cliff tool refuses at a flush edge (a tile at your level whose
-- other side drops a level), the tile it aims at is raised one level, or lowered if it is one above you, so a cliff
-- sits right on another's edge as a save editor stacks them. The change goes through the game's own instant terrain
-- update: 0x11ee4e0 writes a 3 x 3 block of tiles (its centre, and the neighbours flagged in the byte after the tiles:
-- 0x120ac20), then 0x11ee6e0 (cliff models), 0x11eeba8 and 0x11eed50 (collision).
-- Every terrain change also gets its raised tiles' missing walls (FixTerrainBlock).
-- Not ported: drawing extra wall pieces under stacks two or more levels tall (it runs per piece, per frame).
--
-- Terrain grid: in the main save at +0x116c50, tiles at grid[1] + grid[2], 112 x 96 tiles of 14 bytes, index x * 96 + z,
-- tile x = world x / 10 - 16; a tile is { u16 model, u16 variation, u8 angle, ..., u8 elevation @+12 }.
local acnh = require("@acnh")
local EDGE = require("./edge_table")

return function(state)
    local SAVE_ROOT, TERRAIN_GRID = 0x5474040, 0x116c50
    local FIELD_LAND_GOT = 0x4ab27a8 -- -> field land manager; +0x1f8 -> +0xa8 terrain
    local STAGE_GOT, PLAY_MODE_GOT, HHP_PLAY_MODE, MAIN_FIELD = 0x4ab6298, 0x4ac3a80, 0xe820ff3d, 1
    local APPLY, MODELS, REFRESH, COLLISION = 0x11ee4e0, 0x11ee6e0, 0x11eeba8, 0x11eed50
    local DECISION = 0x21e37a0 -- the cliff tool's land decision: obj + 0x28 = action
    local W, H, TILE, ELEV, MAX_LEVEL = 112, 96, 14, 12, 3
    local PLAYER_POS, TOOL_TARGET = 0x29a0, 0x764 -- player actor: position, where the cliff tool aims (Vec3f)
    local COOLDOWN = 90 -- frames: one swing asks several times
    local NX = { 0, 1, 1, 1, 0, -1, -1, -1 }
    local NZ = { -1, -1, 0, 1, 1, 1, 0, -1 }
    -- The byte after a block's 9 tiles: the neighbours the game writes besides the centre, by the direction from it
    -- (0x5f0400 atan2 of dx, dz in eighths: bit 0 S, 1 SE, 2 E, 3 NE, 4 N, 5 NW, 6 W, 7 SW; south = +z)
    local WRITE_MASK = 12 + 9 * TILE
    local WRITE_BIT = { [-1] = { [-1] = 0x20, [0] = 0x40, [1] = 0x80 }, [0] = { [-1] = 0x10, [1] = 0x01 },
        [1] = { [-1] = 0x08, [0] = 0x04, [1] = 0x02 } }
    local CLIFF_MODELS = { [0] = true, [22] = true, [25] = true, [28] = true, [29] = true, [31] = true, [32] = true,
        [33] = true, [34] = true, [37] = true, [40] = true }

    local function ptr(at) -- (a value past 2^53 comes as a string: no address, 0)
        local v = if at == 0 then 0 else mem.read("u64", at)
        return if type(v) == "number" then v else 0
    end

    local function editorMapStage() -- the main island, not Happy Home Paradise's play
        local stage = ptr(game.base + STAGE_GOT)
        if stage == 0 or mem.read("s16", stage) ~= MAIN_FIELD then
            return false
        end
        local mode = ptr(game.base + PLAY_MODE_GOT)
        return mode == 0 or mem.read("u32", mode + 0x38) ~= HHP_PLAY_MODE
    end

    local function terrainTiles()
        local d = ptr(game.base + SAVE_ROOT)
        if d == 0 or bit32.band(mem.read("u8", d + 0x453), 1) ~= 0 then
            return nil
        end
        local p3 = ptr(d + 0x10)
        local x = ptr(p3)
        local data = ptr(if x ~= 0 then x + 0x20 else 0)
        if data == 0 then
            return nil
        end
        local grid = data + 0x70 + TERRAIN_GRID
        local base = ptr(grid + 8)
        if base == 0 then
            return nil
        end
        return base + mem.read("u64", grid + 0x10)
    end

    local function edgeFallback(mask)
        local n, e, s, w = bit32.band(mask, 1) ~= 0, bit32.band(mask, 4) ~= 0, bit32.band(mask, 0x10) ~= 0, bit32.band(mask, 0x40) ~= 0
        local sides = (if n then 1 else 0) + (if e then 1 else 0) + (if s then 1 else 0) + (if w then 1 else 0)
        if sides == 0 then
            if bit32.band(mask, 2) ~= 0 then return 40, 2 end
            if bit32.band(mask, 8) ~= 0 then return 40, 1 end
            if bit32.band(mask, 0x20) ~= 0 then return 40, 0 end
            if bit32.band(mask, 0x80) ~= 0 then return 40, 3 end
            return 0, 0
        end
        if sides == 1 then
            return 37, if w then 0 elseif s then 1 elseif e then 2 else 3
        end
        if sides == 2 then
            if n and s then return 28, 1 end
            if e and w then return 28, 0 end
            return 31, if n and e then 3 elseif e and s then 2 elseif s and w then 1 else 0
        end
        if sides == 3 then
            return 25, if not w then 3 elseif not e then 1 elseif not n then 2 else 0
        end
        return 22, 0 -- a lone tile, as a normal build makes it
    end

    local function edgePiece(mask)
        local piece = EDGE[mask + 1]
        if piece[1] == 255 then
            return edgeFallback(mask)
        end
        return piece[1], piece[2]
    end

    -- the game's 3 x 3 block (s16 cx, cz, x0, z0, x1, z1, then 9 tiles) and the update's arguments
    local block = mem.alloc(12 + 9 * TILE + 2)
    local args = mem.alloc(40)
    local frame, stackFrame = 0, -COOLDOWN
    local pending = nil -- { x, z, delta }

    game.hook(game.base + DECISION, "u(plllllll)", function(original, obj, a1, a2, a3, a4, a5, a6, a7)
        local result = original(obj, a1, a2, a3, a4, a5, a6, a7)
        if obj == 0 or pending or state.tfChecking or frame - stackFrame < COOLDOWN or not state.on("cliffStack")
            or not editorMapStage() then -- (not the island editor's own checks: editterra.luau)
            return result
        end
        local action = mem.read("u32", obj + 0x28)
        if action < 2 and result ~= 1 then -- a decision the tool takes: not a refusal
            return result
        end
        local player = acnh.player and acnh.player()
        local t = terrainTiles()
        if not player or not t then
            return result
        end
        local at = player._address
        local gx = math.floor(mem.read("f32", at + TOOL_TARGET) / 10) - 16
        local gz = math.floor(mem.read("f32", at + TOOL_TARGET + 8) / 10) - 16
        local px = math.floor(mem.read("f32", at + PLAYER_POS) / 10) - 16
        local pz = math.floor(mem.read("f32", at + PLAYER_POS + 8) / 10) - 16
        if gx < 1 or gz < 1 or gx >= W - 1 or gz >= H - 1 or px < 0 or pz < 0 or px >= W or pz >= H then
            return result
        end
        if gx == px and gz == pz then
            return result
        end
        local function tile(x, z) return t + (x * H + z) * TILE end
        local te, pe = mem.read("u8", tile(gx, gz) + ELEV), mem.read("u8", tile(px, pz) + ELEV)
        local delta = if te == pe then 1 elseif te == pe + 1 then -1 else 0
        if delta == 0 or te + delta > MAX_LEVEL or te + delta < 0 or not CLIFF_MODELS[mem.read("u16", tile(gx, gz))] then
            return result
        end
        local edge = false -- only on an edge: some neighbour of the target is lower than it
        for dx = -1, 1 do
            for dz = -1, 1 do
                if mem.read("u8", tile(gx + dx, gz + dz) + ELEV) < te then
                    edge = true
                end
            end
        end
        if edge then
            pending = { gx, gz, delta }
            stackFrame = frame
        end
        return result
    end)

    local function low(r) -- the result's bit 0 (a "0x..." string past 2^53)
        if type(r) == "string" then
            return tonumber(string.sub(r, -1), 16) % 2
        end
        return r % 2
    end

    -- Next frame: build the 3 x 3 block and run the game's terrain update on it
    local function stack(t, gx, gz, delta)
        local land = ptr(ptr(game.base + FIELD_LAND_GOT))
        local mid = ptr(if land ~= 0 then land + 0x1f8 else 0)
        local terrain = ptr(if mid ~= 0 then mid + 0xa8 else 0)
        if terrain == 0 then
            return
        end
        local function tile(x, z) return t + (x * H + z) * TILE end
        local newElev = mem.read("u8", tile(gx, gz) + ELEV) + delta
        local function elev(x, z)
            if x < 0 or z < 0 or x >= W or z >= H then
                return 0
            end
            return if x == gx and z == gz then newElev else mem.read("u8", tile(x, z) + ELEV)
        end
        local function oldElev(x, z)
            if x < 0 or z < 0 or x >= W or z >= H then
                return 0
            end
            return mem.read("u8", tile(x, z) + ELEV)
        end
        local function lowerMask(x, z, h, elevAt) -- the neighbours lower than h (bit 0 N .. 7 NW)
            local mask = 0
            for i = 1, 8 do
                if elevAt(x + NX[i], z + NZ[i]) < h then
                    mask = bit32.bor(mask, bit32.lshift(1, i - 1))
                end
            end
            return mask
        end
        local write = 0
        mem.write("s16", block + 0, gx + 16)
        mem.write("s16", block + 2, gz + 16)
        mem.write("s16", block + 4, gx + 15)
        mem.write("s16", block + 6, gz + 15)
        mem.write("s16", block + 8, gx + 17)
        mem.write("s16", block + 10, gz + 17)
        for dz = -1, 1 do
            for dx = -1, 1 do
                local x, z = gx + dx, gz + dz
                local o = block + 12 + ((dz + 1) * 3 + dx + 1) * TILE
                mem.copy(o, tile(x, z), TILE)
                local model = mem.read("u16", o)
                local centre = dx == 0 and dz == 0
                local h = elev(x, z)
                local mask = if h > 0 then lowerMask(x, z, h, elev) else 0
                -- river / pond tiles stay as they are; a neighbour keeps its piece unless the change turns one of its
                -- sides into an edge or back (then the game writes it too: else its old end piece leaves a crack)
                if CLIFF_MODELS[model] and (centre or mask ~= lowerMask(x, z, h, oldElev)) then
                    mem.write("u8", o + ELEV, h)
                    local pieceModel, angle = 0, 0
                    if h > 0 then
                        pieceModel, angle = edgePiece(mask)
                    end
                    if model ~= pieceModel then
                        mem.write("u16", o + 2, 0)
                    end
                    mem.write("u16", o, pieceModel)
                    mem.write("u8", o + 4, angle)
                    if not centre then
                        write = bit32.bor(write, WRITE_BIT[dx][dz])
                    end
                end
            end
        end
        mem.write("u8", block + WRITE_MASK, write)
        mem.write("u8", block + WRITE_MASK + 1, 0)
        mem.write("u64", args + 0, terrain)
        mem.write("u64", args + 8, terrain + 0x778)
        mem.write("u64", args + 16, mem.read("u64", terrain + 0x58))
        mem.write("u64", args + 24, block)
        mem.write("u32", args + 32, 1)
        mem.write("u8", args + 36, 1)
        mem.write("u8", args + 37, if delta < 0 then 1 else 0)
        local r = game.call(game.base + APPLY, "l(lp)", 1, args)
        for _, step in { MODELS, REFRESH, COLLISION } do
            if low(r) ~= 1 then
                break
            end
            r = game.call(game.base + step, "l(lp)", r, args)
        end
        print(`stacked cliffs: tile ({gx},{gz}) {if delta > 0 then "raised" else "lowered"} to level {newElev}`)
    end

    -- The island editor's cliffs (editterra.luau): grid tile (gx, gz) raised or lowered a level at once, as a stack is,
    -- with no rise / sink. False when it can't be: no land there (river, pond, beach), or past the ground or level `top`
    function state.cliffTile(gx, gz, delta, top)
        local t = terrainTiles()
        if not t or gx < 1 or gz < 1 or gx >= W - 1 or gz >= H - 1 then
            return false
        end
        local at = t + (gx * H + gz) * TILE
        local e = mem.read("u8", at + ELEV) + delta
        if e < 0 or e > top or not CLIFF_MODELS[mem.read("u16", at)] then
            return false
        end
        state.tfApplying = true
        local ok, problem = pcall(stack, t, gx, gz, delta)
        state.tfApplying = false
        if not ok then
            error(problem)
        end
        return true
    end

    game.onFrame(function()
        frame += 1
        if not pending then
            return
        end
        local p = pending
        pending = nil
        local t = terrainTiles()
        if t then
            stack(t, p[1], p[2], p[3])
        end
    end)

    -- Every terrain change (the game's and ours) goes through 0x11ee4e0 with its 3 x 3 block: a raised tile given the
    -- flat piece (model 0) although a neighbour is now lower gets the edge piece its lower neighbours call for.
    game.hook(game.base + APPLY, "l(lp)", function(original, prev, a)
        if a ~= 0 and state.tfApplying then
            mem.write("u8", a + 36, 0) -- the island editor's terraforming: at once, no rise / sink animation
        end
        if a ~= 0 and state.on("cliffStack") and editorMapStage() then
            local b = mem.read("u64", a + 24)
            local t = terrainTiles()
            if b ~= 0 and t and mem.read("u32", a + 32) == 1 then
                local x0 = math.min(mem.read("s16", b + 4), mem.read("s16", b + 8)) - 16
                local z0 = math.min(mem.read("s16", b + 6), mem.read("s16", b + 10)) - 16
                local function elev(x, z)
                    local bx, bz = x - x0, z - z0
                    if bx >= 0 and bx < 3 and bz >= 0 and bz < 3 then
                        return mem.read("u8", b + 12 + (bz * 3 + bx) * TILE + ELEV)
                    end
                    if x < 0 or z < 0 or x >= W or z >= H then
                        return 0
                    end
                    return mem.read("u8", t + (x * H + z) * TILE + ELEV)
                end
                local cx, cz = mem.read("s16", b) - 16, mem.read("s16", b + 2) - 16
                for k = 0, 8 do
                    local o = b + 12 + k * TILE
                    local h = mem.read("u8", o + ELEV)
                    if mem.read("u16", o) == 0 and h ~= 0 then
                        local x, z = x0 + k % 3, z0 + k // 3
                        local mask = 0
                        for i = 1, 8 do
                            if elev(x + NX[i], z + NZ[i]) < h then
                                mask = bit32.bor(mask, bit32.lshift(1, i - 1))
                            end
                        end
                        if mask ~= 0 then
                            local pieceModel, angle = edgePiece(mask)
                            mem.write("u16", o, pieceModel)
                            mem.write("u16", o + 2, 0)
                            mem.write("u8", o + 4, angle)
                            local dx, dz = x - cx, z - cz -- (a neighbour: written only if its bit is set)
                            if (dx ~= 0 or dz ~= 0) and WRITE_BIT[dx] and WRITE_BIT[dx][dz] then
                                mem.write("u8", b + WRITE_MASK, bit32.bor(mem.read("u8", b + WRITE_MASK), WRITE_BIT[dx][dz]))
                            end
                        end
                    end
                end
            end
        end
        return original(prev, a)
    end)

    return {
        {
            label = "Stacked cliffs",
            help = "The cliff tool stacks a cliff on a flush edge, instantly, with solid walls.",
            get = function() return state.on("cliffStack") end,
            set = function(value) state.set("cliffStack", value) end,
        },
    }
end
