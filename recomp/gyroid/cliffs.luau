-- Stacked cliffs (Island Editor's cliff_stack): where the cliff tool refuses at a flush edge (a tile at your level whose
-- other side drops a level), the tile it aims at is raised one level, or lowered if it is one above you, so a cliff
-- sits right on another's edge as a save editor stacks them. The change goes through the game's own instant terrain
-- update: 0x11ee4e0 writes a 3 x 3 block of tiles (its centre, and the neighbours flagged in the byte after the tiles:
-- 0x120ac20), then 0x11ee6e0 (cliff models), 0x11eeba8 and 0x11eed50 (collision).
-- Every terrain change also gets its raised tiles' missing walls (FixTerrainBlock), and a tile two or more levels
-- above a neighbour is drawn as one tall wall instead of its own piece (below).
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
    local CLIFF_MODELS = { [0] = true, [147] = true } -- the land's pieces: flat, and the cliffs'
    for model = 22, 41 do
        CLIFF_MODELS[model] = true
    end
    local ROUND, SQUARE = { [32] = 31, [29] = 147 }, { [31] = 32, [147] = 29 } -- a corner's square piece and its round one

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

    local function liveTerrain() -- the land as it is shown
        local land = ptr(ptr(game.base + FIELD_LAND_GOT))
        local mid = ptr(if land ~= 0 then land + 0x1f8 else 0)
        return ptr(if mid ~= 0 then mid + 0xa8 else 0)
    end

    -- A visitor's console has no save of the island: its tiles are those of the land shown (as 0x120a960 reads them:
    -- the terrain's +0x38 gives the store: its virtuals +0x18 how many x, +0x20 z, +0x28 where a tile is from its +8)
    local visited = nil -- { terrain, tiles }
    local toldStore = false
    local function visitedTiles()
        local terrain = liveTerrain()
        if terrain == 0 then
            return nil
        end
        local store = terrain + 0x38
        local vt = ptr(store)
        store = if vt ~= 0 then game.call(ptr(vt), "l(p)", store) else 0
        vt = if type(store) == "number" and store ~= 0 then ptr(store) else 0
        if vt == 0 then
            return nil
        end
        local base = ptr(store + 8)
        if visited and visited[1] == terrain and visited[2] == base then
            return visited[3]
        end
        local function at(x, z) return game.call(ptr(vt + 0x28), "l(puu)", store, x, z) end
        local w, h, first = game.call(ptr(vt + 0x18), "u(p)", store), game.call(ptr(vt + 0x20), "u(p)", store), at(0, 0)
        local fits = base ~= 0 and w == W and h == H and at(0, 1) - first == TILE and at(1, 0) - first == H * TILE
            and mem.read("s32", terrain + 0x18) == 16 and mem.read("s32", terrain + 0x1c) == 16
        if not fits then
            if not toldStore then
                toldStore = true
                print(`cliffs: a visitor's land isn't laid out as thought: {w} x {h}, {at(0, 1) - first}, {at(1, 0) - first}, from {mem.read("s32", terrain + 0x18)}, {mem.read("s32", terrain + 0x1c)}`)
            end
            return nil
        end
        visited = { terrain, base, base + first }
        return base + first
    end

    function state.ownIsland() -- this console has the save of the island it is on
        local d = ptr(game.base + SAVE_ROOT)
        return d ~= 0 and bit32.band(mem.read("u8", d + 0x453), 1) == 0
    end

    local function terrainTiles()
        local d = ptr(game.base + SAVE_ROOT)
        if d == 0 or bit32.band(mem.read("u8", d + 0x453), 1) ~= 0 then
            return if editorMapStage() then visitedTiles() else nil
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

    local function edgePiece(mask, was) -- (was: the tile's piece now; a round corner stays round)
        local piece = EDGE[mask + 1]
        return if SQUARE[was] then ROUND[piece[1]] or piece[1] else piece[1], piece[2]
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

    -- The game's terrain update on a 3 x 3 block, on this console: at once, or with the cliff's rise (animated)
    local function update(b, lowers, animated)
        local terrain = liveTerrain()
        if terrain == 0 then
            return
        end
        mem.write("u64", args + 0, terrain)
        mem.write("u64", args + 8, terrain + 0x778)
        mem.write("u64", args + 16, mem.read("u64", terrain + 0x58))
        mem.write("u64", args + 24, b)
        mem.write("u32", args + 32, 1)
        mem.write("u8", args + 36, if animated then 1 else 0)
        mem.write("u8", args + 37, if lowers then 1 else 0)
        local r = game.call(game.base + APPLY, "l(lp)", 1, args)
        for _, step in { MODELS, REFRESH, COLLISION } do
            if low(r) ~= 1 then
                break
            end
            r = game.call(game.base + step, "l(lp)", r, args)
        end
    end

    -- Land changed for everyone on the island: done here, then the finished block goes to the others (sync.luau), who
    -- do the same with it. A tile goes as 6 of its 14 bytes: the land piece, the path piece, and their ways round,
    -- variations and level packed in two
    local LAND_MESSAGE, PACKED = 1, 6
    local BLOCK_SIZE = 12 + 9 * TILE + 2
    local again = {} -- { block, lowers, times }: water is put three times, a frame apart, as the water tool does
    local spare = {} -- blocks to use again
    local packed = mem.alloc(9 * PACKED)
    local function newBlock()
        return table.remove(spare) or mem.alloc(BLOCK_SIZE)
    end
    local function putAgain(w)
        state.tfApplying = true
        local ok, problem = pcall(update, w[1], w[2], false)
        state.tfApplying = false
        w[3] -= 1
        if not ok then
            print(`cliffs: water: {problem}`)
        end
    end
    local function finishAgain() -- before another change: what is left of the last one would undo it
        for _, w in again do
            while w[3] > 0 do
                putAgain(w)
            end
            table.insert(spare, w[1])
        end
        table.clear(again)
    end
    local function pack(from, to)
        for k = 0, 8 do
            local o, p = from + 12 + k * TILE, to + k * PACKED
            mem.write("u16", p, mem.read("u16", o))
            mem.write("u16", p + 2, mem.read("u16", o + 6))
            mem.write("u8", p + 4, mem.read("u8", o + 4) % 4 + mem.read("u8", o + ELEV) % 8 * 4 + mem.read("u16", o + 2) % 8 * 32)
            mem.write("u8", p + 5, mem.read("u8", o + 10) % 4 + mem.read("u16", o + 8) % 64 * 4)
        end
    end
    local function unpack(from, to)
        for k = 0, 8 do
            local p, o = from + k * PACKED, to + 12 + k * TILE
            local a, r = mem.read("u8", p + 4), mem.read("u8", p + 5)
            mem.write("u16", o, mem.read("u16", p))
            mem.write("u16", o + 2, a // 32)
            mem.write("u16", o + 4, a % 4)
            mem.write("u16", o + 6, mem.read("u16", p + 2))
            mem.write("u16", o + 8, r // 4)
            mem.write("u16", o + 10, r % 4)
            mem.write("u16", o + 12, a // 4 % 8)
        end
    end

    local function put(b, lowers, water)
        local fast = state.tfApplying
        finishAgain()
        state.tfApplying = fast or water
        update(b, lowers, not state.tfApplying)
        state.tfApplying = fast
        if water then
            local w = newBlock()
            mem.copy(w, b, BLOCK_SIZE)
            table.insert(again, { w, lowers, 2 })
        end
    end

    -- the player's own sounds of the tool, for the others: which one goes along with the land
    local SOUNDS = { "CliffMake", "CliffBreak", "RiverDigOut", "RiverBury", "WaterFallMake", "WaterFallBury" }
    function state.landPut(b, lowers, water, sound) -- (sound: one of SOUNDS)
        sound = table.find(SOUNDS, sound or "") or 0
        put(b, lowers, water)
        local ed = state.ed
        if not (ed and ed.together and ed.together()) then
            return
        end
        pack(b, packed) -- (now, as it was put, with what APPLY's hook set; it is sent when its turn comes)
        local bytes = {}
        for k = 0, 9 * PACKED - 1 do
            bytes[k + 1] = mem.read("u8", packed + k)
        end
        local x, z, mask = mem.read("s16", b), mem.read("s16", b + 2), mem.read("u8", b + WRITE_MASK)
        ed.tell(LAND_MESSAGE, function(at)
            mem.write("s16", at, x)
            mem.write("s16", at + 2, z)
            mem.write("u8", at + 4, mask)
            mem.write("u8", at + 5, (if lowers then 1 else 0) + (if water then 2 else 0) + sound * 0x10)
            for k, v in bytes do
                mem.write("u8", at + 5 + k, v)
            end
        end)
    end

    -- Undo and redo in the island editor (undo.luau): it is told of every tile before the game writes it (0x120ac20:
    -- terrain, block, first: the one place both its writers use), and has tiles put back here: each its own block of
    -- which only the middle is written, with the tiles around it as they are to be in the end
    local WRITE_BLOCK, SET_A_FRAME = 0x120ac20, 4
    local quiet = false -- what is written now is another player's, or undo's own
    local setting, wanted = {}, {} -- { tile index, was water }, tile index -> its 14 bytes as 7 u16
    local function tileOf(t, i)
        local r = {}
        for k = 0, 6 do
            r[k + 1] = mem.read("u16", t + i * TILE + k * 2)
        end
        return r
    end
    function state.landTile(i) -- a tile, by its index
        local t = terrainTiles()
        return if t then tileOf(t, i) else nil
    end
    function state.landSetting()
        return #setting > 0
    end
    function state.landSet(list) -- { { i, now, want } }: these tiles as they are to be
        for _, s in list do
            wanted[s.i] = s.want
            table.insert(setting, { s.i, not (CLIFF_MODELS[s.now[1]] and CLIFF_MODELS[s.want[1]]),
                s.want[7] % 0x100 < s.now[7] % 0x100 })
        end
    end
    local function setTick()
        local t = if #setting > 0 then terrainTiles() else nil
        if not t then
            table.clear(setting)
            table.clear(wanted)
            return
        end
        for _ = 1, math.min(SET_A_FRAME, #setting) do
            local s = table.remove(setting, 1)
            local x, z = s[1] // H, s[1] % H
            local b = newBlock()
            for i, v in { x + 16, z + 16, x + 15, z + 15, x + 17, z + 17 } do
                mem.write("s16", b + (i - 1) * 2, v)
            end
            for k = 0, 8 do
                local i = (x + k % 3 - 1) * H + z + k // 3 - 1
                local o = b + 12 + k * TILE
                mem.copy(o, t + i * TILE, TILE)
                if wanted[i] then
                    for j = 1, 7 do
                        mem.write("u16", o + j * 2 - 2, wanted[i][j])
                    end
                end
            end
            mem.write("u8", b + WRITE_MASK, 0)
            mem.write("u8", b + WRITE_MASK + 1, 0)
            quiet, state.tfApplying = true, true
            local ok, problem = pcall(state.landPut, b, s[3], s[2])
            quiet, state.tfApplying = false, false
            table.insert(spare, b)
            if not ok then
                print(`cliffs: undo: {problem}`)
            end
        end
        if #setting == 0 then
            table.clear(wanted)
        end
    end
    game.hook(game.base + WRITE_BLOCK, "v(ppl)", function(original, terrain, b, first)
        local ed = state.ed
        if not quiet and b ~= 0 and ed and ed.beforeLand and ed.layout() ~= 0 and editorMapStage() then
            local t = terrainTiles()
            if t then
                local x0 = math.min(mem.read("s16", b + 4), mem.read("s16", b + 8)) - 16
                local z0 = math.min(mem.read("s16", b + 6), mem.read("s16", b + 10)) - 16
                for x = math.max(x0, 0), math.min(x0 + 2, W - 1) do
                    for z = math.max(z0, 0), math.min(z0 + 2, H - 1) do
                        ed.beforeLand(x * H + z, tileOf, t)
                    end
                end
            end
        end
        original(terrain, b, first)
    end)

    local function hearLand(from, at)
        if not editorMapStage() then
            return
        end
        local x, z, how = mem.read("s16", at), mem.read("s16", at + 2), mem.read("u8", at + 5)
        if x < 17 or z < 17 or x > W + 14 or z > H + 14 then
            return
        end
        local b = newBlock()
        for i, v in { x, z, x - 1, z - 1, x + 1, z + 1 } do
            mem.write("s16", b + (i - 1) * 2, v)
        end
        unpack(at + 6, b)
        mem.write("u8", b + WRITE_MASK, mem.read("u8", at + 4))
        mem.write("u8", b + WRITE_MASK + 1, 0)
        quiet, state.tfApplying = true, true
        local ok, problem = pcall(put, b, bit32.btest(how, 1), bit32.btest(how, 2))
        quiet, state.tfApplying = false, false
        table.insert(spare, b)
        if ok and state.ed and state.ed.dust then
            local wx, wz = x * 10 + 5, z * 10 + 5
            local at = vector.create(wx, state.ed.groundAt(wx, wz), wz)
            state.ed.dust(at)
            local sound = SOUNDS[how // 0x10]
            if sound then
                state.ed.soundAt(sound, at)
            end
        end
        print(`cliffs: player {from} changed the land at ({x * 10 + 5}, {z * 10 + 5}){if ok then "" else `: {problem}`}`)
    end

    function state.landTiles() -- the island's tiles, on a visitor's console too
        return terrainTiles()
    end
    function state.dryLand(model) -- land or a cliff's piece, not water nor beach
        return CLIFF_MODELS[model] == true
    end
    function state.someoneAt(x, z) -- another player stands on this tile
        for _, actor in acnh.actors("PlayerActor") do
            local at = actor._address
            if not actor:isLocal() and math.floor(mem.read("f32", at + PLAYER_POS) / 10) == x
                and math.floor(mem.read("f32", at + PLAYER_POS + 8) / 10) == z then
                return true
            end
        end
        return false
    end

    -- Next frame: build the 3 x 3 block and run the game's terrain update on it
    local function stack(t, gx, gz, delta)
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
                        pieceModel, angle = edgePiece(mask, model)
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
        state.landPut(block, delta < 0, false, if delta < 0 then "CliffBreak" else "CliffMake")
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

    function state.isRound(gx, gz) -- a round corner: the game's height at its middle is the land below it
        local t = terrainTiles()
        return t ~= nil and gx >= 0 and gz >= 0 and gx < W and gz < H
            and SQUARE[mem.read("u16", t + (gx * H + gz) * TILE)] ~= nil
    end

    -- A cliff's corner made round, or square again (editterra.luau). -> why not, or nil when
    -- it is as wanted now; whether it changed
    function state.roundCorner(gx, gz, round)
        local t = terrainTiles()
        if not t or gx < 1 or gz < 1 or gx >= W - 1 or gz >= H - 1 then
            return "no land there"
        end
        local model = mem.read("u16", t + (gx * H + gz) * TILE)
        local other = if round then ROUND[model] else SQUARE[model]
        if not other then
            return if (if round then SQUARE else ROUND)[model] then nil else "no corner there"
        end
        local b = newBlock()
        for i, v in { gx + 16, gz + 16, gx + 15, gz + 15, gx + 17, gz + 17 } do
            mem.write("s16", b + (i - 1) * 2, v)
        end
        for k = 0, 8 do
            mem.copy(b + 12 + k * TILE, t + ((gx + k % 3 - 1) * H + gz + k // 3 - 1) * TILE, TILE)
        end
        mem.write("u16", b + 12 + 4 * TILE, other)
        mem.write("u8", b + WRITE_MASK, 0)
        mem.write("u8", b + WRITE_MASK + 1, 0)
        state.tfApplying = true
        local ok, problem = pcall(state.landPut, b, false, false, if round then "CliffBreak" else "CliffMake")
        state.tfApplying = false
        table.insert(spare, b)
        if not ok then
            error(problem)
        end
        print(`cliffs: the corner at ({gx},{gz}) is {if round then "round" else "square"}`)
        return nil, true
    end

    -- ---- Walls under stacked cliffs (Island Editor's CliffLowerPieces) ---------------------------------------------
    -- Each cliff piece is one level (15) tall, so a tile two or more levels above a neighbour leaves a see-through band
    -- under its wall. One piece a level leaves a ledge at each: a piece has a strip of the ground at its foot, under a
    -- round corner all of what is cut off, and its top stands out over the foot of the one above. So such a tile is drawn
    -- in runs, as many levels as its lower neighbours ask for the same piece: that piece at the run's foot, and over it a
    -- sheet, the piece again, a little wider and stretched from the top down to the lowest ground, wherever the run ends:
    -- a piece's wall is flat for the upper 10 of its 15 and turns in below, so walls beside each other only meet when
    -- they turn in alike (they ended at their own feet, with a gap at the side of the higher one). The foot closes the
    -- sheet's side towards a wall of one level. The game's own piece of that tile is
    -- left out. Which tiles, and with what, is worked out as
    -- the terrain changes (`walls`).
    -- The game draws the land from a record of each tile (table at job+0x108, *(terrain+0x58): +0x18 width, +0x1c depth,
    -- +0x28 x, z of the first (tile + 16), +0x30 count, +0x38 records of 0x68 bytes: +0xc flags (4: flat ground), s8 +0x10
    -- level, s32 +0x14 the number of its cliff piece's model (below 0: none), s8 +0x1c the way round). It makes them anew
    -- a frame after the terrain changed: a frame with walls, cursor and land apart. A change at once is written into them
    -- at once here.
    -- They are drawn by a job its render threads run together, 0x11fcb00(job): each takes tiles of the area job+0xe0
    -- (x0, z0) .. +0xf0 (x1, z1) from the counter at +0xf8 and adds the piece with 0x146a660(model manager, model, 3 x 4
    -- transform, draw context, render thread 0..2, 0, flag). The first thread into a run adds the walls in its area the
    -- same way once its share is done, so it costs a few calls a frame, not one per piece. A piece sits at its tile's
    -- middle, at exactly level * 15, turned angle * 90. The manager's models: how many at +0x500, at +0x508 each 0x4a8
    -- bytes with +0x18 -> +0xd8 -> the file's model, its name at +8.
    -- ADD tests whether a piece is in the picture by its model's own size at its place, not as tall as it is drawn: a
    -- sheet went once its top was out of the picture. Without a context it draws with no test.
    local JOB, ADD, LEVEL_H = 0x11fcb00, 0x146a660, 15
    local SHEET_WIDE, SHEET_MORE, SHEET_UNDER = 1.03, 0.01, 0.05 -- (wider, so that the foot's grass rim stays behind it)
    local RENDER, TLS_KEY, TLS_GET, CORE_NUMBER = 0x5131900, 0x4ab3508, 0x3f033a0, 0x3f033b0
    local ROT_C, ROT_S = { 1, 0, -1, 0 }, { 0, 1, 0, -1 } -- cos, sin of angle * 90 degrees
    local PIECE_NAMES = { [0] = "Base", [22] = "Cliff0A", [23] = "Cliff0A", [24] = "Cliff0A", [25] = "Cliff1A",
        [26] = "Cliff1A", [27] = "Cliff1A", [28] = "Cliff2A", [29] = "Cliff2C", [30] = "Cliff3A", [31] = "Cliff3B",
        [32] = "Cliff3C", [33] = "Cliff4A", [34] = "Cliff4B", [35] = "Cliff4C", [36] = "Cliff5A", [37] = "Cliff5B",
        [38] = "Cliff6A", [39] = "Cliff6B", [40] = "Cliff7A", [147] = "Cliff2B" }
    local FMDL, MODEL_SIZE, MOST_MODELS = 0x4c444d46, 0x4a8, 2000
    local numbers, isPiece = nil, {} -- "Cliff3C_0" -> the model's number; number -> true for these pieces'
    local walls, wallCount = {}, 0 -- tile index (x * H + z) -> { level of the tile, model, angle, top level, levels, ... }
    local wallList = {} -- { tile index, its walls, ... }: what the render threads read (a new one each change)
    local wallsOn, tilesAt, wallError = false, 0, false
    local dirty = nil -- "all", or the changed blocks { x0, z0, x1, z1 } to work out again
    local slow = {} -- tiles whose change the game shows with its own rise or sink: { tile index, until when (frame) }
    local SLOW_FRAMES = 180 -- (its own animation is over long before)
    local lookUntil = 0 -- (frame) the game may make records anew until then

    local function manager()
        local root = ptr(game.base + RENDER)
        return if root ~= 0 then ptr(root + 0xd0) else 0, root
    end
    local function learnNumbers()
        local mgr = manager()
        local count, models = if mgr ~= 0 then mem.read("u32", mgr + 0x500) else 0, if mgr ~= 0 then ptr(mgr + 0x508) else 0
        if count == 0 or count > MOST_MODELS or models == 0 then
            return false
        end
        local wanted, found = {}, {}
        for _, name in PIECE_NAMES do
            wanted[name] = true
        end
        for i = 0, count - 1 do
            local shown = ptr(models + i * MODEL_SIZE + 0x18)
            local model = if shown ~= 0 then ptr(shown + 0xd8) else 0
            if model ~= 0 and mem.read("u32", model) == FMDL then
                local at = ptr(model + 8)
                local long = if at ~= 0 then mem.read("u16", at) else 0
                if long >= 6 and long <= 9 then
                    local c = {}
                    for k = 1, long do
                        c[k] = string.char(mem.read("u8", at + 1 + k))
                    end
                    local name = table.concat(c)
                    if wanted[string.sub(name, 1, -3)] then
                        found[name] = i
                        isPiece[i] = true
                    end
                end
            end
        end
        for name in wanted do
            if not found[name .. "_0"] then
                return false
            end
        end
        numbers = found
        return true
    end
    local function numberOf(kind, variation)
        local name = PIECE_NAMES[kind]
        return if name then numbers[name .. "_" .. variation] or numbers[name .. "_0"] else nil
    end

    local function recordsOf(rt) -- -> a function: the record of tile x, z, or nil
        local rx, rz = mem.read("s32", rt + 0x28) - 16, mem.read("s32", rt + 0x2c) - 16
        local rw, rd = mem.read("s32", rt + 0x18), mem.read("s32", rt + 0x1c)
        local rn, records = mem.read("u32", rt + 0x30), ptr(rt + 0x38)
        return function(x, z)
            local dx, dz = x - rx, z - rz
            local i = dx + dz * rw
            return if records ~= 0 and dx >= 0 and dz >= 0 and dx < rw and dz < rd and i < rn then records + i * 0x68 else nil
        end
    end
    local function liveRecords()
        local terrain = liveTerrain()
        local rt = if terrain ~= 0 then ptr(terrain + 0x58) else 0
        return if rt ~= 0 then recordsOf(rt) else nil
    end

    local function wallsOf(t, x, z) -- what tile (x, z) is drawn with instead of its own piece, or nil
        local p = t + (x * H + z) * TILE
        local h, kind = mem.read("u8", p + ELEV), mem.read("u16", p)
        if h < 1 or h > MAX_LEVEL or kind == 0 or not CLIFF_MODELS[kind] then
            return nil
        end
        local around = {}
        for i = 1, 8 do
            local nx, nz = x + NX[i], z + NZ[i]
            around[i] = if nx < 0 or nz < 0 or nx >= W or nz >= H then 0 else mem.read("u8", t + (nx * H + nz) * TILE + ELEV)
        end
        local variation = mem.read("u16", p + 2)
        local runs, last = {}, nil -- { piece, angle, its highest level, how many }
        for level = h, 1, -1 do
            local mask = 0
            for i = 1, 8 do
                if around[i] < level then
                    mask = bit32.bor(mask, bit32.lshift(1, i - 1))
                end
            end
            local piece, angle = edgePiece(mask, kind)
            if piece == 0 then
                break -- nothing lower at this level, nor below
            end
            if last == piece * 4 + angle then
                runs[#runs][4] += 1
            else
                table.insert(runs, { piece, angle, level, 1 })
                last = piece * 4 + angle
            end
        end
        -- one level, with the piece the tile has: as the game draws it
        if #runs == 0 or #runs == 1 and runs[1][4] == 1 and runs[1][1] == kind then
            return nil
        end
        local list, roundAbove = { h }, false -- after the level, for each piece: model, angle, height, its scales
        for k, run in runs do
            local model, round = numberOf(run[1], variation), SQUARE[run[1]] ~= nil
            local foot = run[3] - run[4] + 1
            local top = if roundAbove and not round then run[3] else h -- (over a round corner's ledge it can't go on up)
            local n = #list
            if model then
                list[n + 1], list[n + 2], list[n + 3], list[n + 4], list[n + 5] = model, run[2], foot * LEVEL_H, 1, 1
                if top > foot then
                    local high = top * LEVEL_H - SHEET_UNDER * k
                    list[n + 6], list[n + 7], list[n + 8] = model, run[2], high
                    list[n + 9], list[n + 10] = SHEET_WIDE + SHEET_MORE * k, high / LEVEL_H
                end
            end
            roundAbove = roundAbove or round
        end
        return list
    end

    local function showOwn(i, rec) -- the game's own piece of a tile again
        local p = tilesAt + i * TILE
        if rec and mem.read("s32", rec + 0x14) < 0 then
            mem.write("s32", rec + 0x14, numberOf(mem.read("u16", p), mem.read("u16", p + 2)) or -1)
        end
    end
    local function leaveOut(recordAt) -- the game's own pieces of the tiles drawn as walls
        for k = 1, #wallList, 2 do
            local i = wallList[k]
            local rec = recordAt(i // H, i % H)
            if rec and mem.read("s32", rec + 0x14) >= 0 and mem.read("s8", rec + 0x10) == wallList[k + 1][1] then
                mem.write("s32", rec + 0x14, -1)
            end
        end
    end

    local function workOut(t, x0, z0, x1, z1, recordAt)
        for x = math.max(0, x0), math.min(W - 1, x1) do
            for z = math.max(0, z0), math.min(H - 1, z1) do
                local i = x * H + z
                local list = wallsOf(t, x, z)
                if list and not walls[i] then
                    wallCount += 1
                elseif walls[i] and not list then
                    wallCount -= 1
                    showOwn(i, recordAt(x, z))
                end
                walls[i] = list
            end
        end
    end

    local function forgetWalls(t)
        wallsOn = false
        tilesAt, walls, wallList, wallCount, dirty, numbers, isPiece = t, {}, {}, 0, if t ~= 0 then "all" else nil, nil, {}
        table.clear(slow)
    end
    local function wallsTick()
        local t = if editorMapStage() then terrainTiles() else nil
        if not t then
            if tilesAt ~= 0 then -- (left the island: its pieces' models may go)
                forgetWalls(0)
            end
            return
        end
        if t ~= tilesAt then
            forgetWalls(t)
        end
        if not dirty then
            return
        end
        local recordAt = liveRecords()
        if not recordAt or not numbers and not learnNumbers() then
            return
        end
        for k = #slow, 1, -1 do
            local i = slow[k][1]
            local rec = recordAt(i // H, i % H)
            if frame > slow[k][2] or not rec or mem.read("s8", rec + 0x10) == mem.read("u8", t + i * TILE + ELEV) then
                table.remove(slow, k)
            end
        end
        if #slow > 0 then
            return -- (the walls change with the land)
        end
        if dirty == "all" then
            workOut(t, 0, 0, W - 1, H - 1, recordAt)
        else
            for _, b in dirty do
                workOut(t, b[1] - 1, b[2] - 1, b[3] + 1, b[4] + 1, recordAt) -- (a tile's walls hang on the tiles around it)
            end
        end
        dirty = nil
        local list = {}
        for i, pieces in walls do
            table.insert(list, i)
            table.insert(list, pieces)
        end
        wallList, wallsOn, lookUntil = list, wallCount > 0, frame + 8
        leaveOut(recordAt)
    end

    -- A change at once, right after the game's update: into the records as the game will have them a frame later
    local function writeRecords(x0, z0, x1, z1)
        local t, recordAt = terrainTiles(), liveRecords()
        if not t or not recordAt or not numbers then
            return
        end
        for x = math.max(0, x0), math.min(W - 1, x1) do
            for z = math.max(0, z0), math.min(H - 1, z1) do
                local rec, p = recordAt(x, z), t + (x * H + z) * TILE
                local kind = mem.read("u16", p)
                local now = if rec then mem.read("s32", rec + 0x14) else 0
                if rec and CLIFF_MODELS[kind] and (now < 0 and walls[x * H + z] or isPiece[now]) then
                    mem.write("u8", rec + 0x10, mem.read("u8", p + ELEV))
                    mem.write("s32", rec + 0x14, numberOf(kind, mem.read("u16", p + 2)) or now)
                    mem.write("u8", rec + 0x1c, mem.read("u8", p + 4))
                    local flags = mem.read("u32", rec + 0xc)
                    mem.write("u32", rec + 0xc, if kind == 0 then bit32.bor(flags, 4) else bit32.band(flags, bit32.bnot(4)))
                end
            end
        end
    end

    local function renderThread() -- the number 0..2 the job works out for the thread it runs on
        local v = game.call(game.base + TLS_GET, "l(u)", mem.read("u32", mem.read("u64", game.base + TLS_KEY)))
        local n = if v ~= 0 then (v - 1) % 0x100000000 else game.call(game.base + CORE_NUMBER, "u()")
        return if n >= 0x80000000 then 0 else math.min(n, 2)
    end

    local function addWalls(job)
        local list = wallList
        local mgr, root = manager()
        local rt = mem.read("u64", job + 0x108)
        if mgr == 0 or rt == 0 then
            return
        end
        local recordAt = recordsOf(rt)
        local count, models = mem.read("u32", mgr + 0x500), mem.read("u64", mgr + 0x508)
        local context = mem.read("u64", root + 0x58)
        if context ~= 0 then
            context += 0x138
        end
        local x0, z0 = mem.read("s32", job + 0xe0) - 16, mem.read("s32", job + 0xe4) - 16
        local x1, z1 = mem.read("s32", job + 0xf0) - 16, mem.read("s32", job + 0xf4) - 16
        local thread = renderThread()
        local xf = mem.temp(48)
        for k = 1, #list, 2 do
            local i = list[k]
            local x, z = i // H, i % H
            if x >= x0 and x <= x1 and z >= z0 and z <= z1 then
                local rec = recordAt(x, z)
                local flag = if rec then bit32.extract(mem.read("u32", rec + 0xc), 17) else 0
                local pieces = list[k + 1]
                mem.write("f32", xf + 12, (x + 16) * 10 + 5)
                mem.write("f32", xf + 44, (z + 16) * 10 + 5)
                for j = 2, #pieces, 5 do
                    local m, a = pieces[j], pieces[j + 1] % 4 + 1
                    if m < count then
                        local wide, tall = pieces[j + 3], pieces[j + 4]
                        local c, s = ROT_C[a] * wide, ROT_S[a] * wide
                        mem.write("f32", xf + 0, c)
                        mem.write("f32", xf + 8, s)
                        mem.write("f32", xf + 20, tall)
                        mem.write("f32", xf + 28, pieces[j + 2])
                        mem.write("f32", xf + 32, -s)
                        mem.write("f32", xf + 40, c)
                        game.call(game.base + ADD, "v(ppppupu)", mgr, models + m * MODEL_SIZE, xf, if tall == 1 then context else 0, thread, 0, flag)
                    end
                end
            end
        end
    end

    local running = {} -- job -> true from when the first thread of its run comes in until one is done
    game.hook(game.base + JOB, "v(p)", function(original, job)
        if mem.read("u32", job + 0xf8) == 0 then
            if #slow > 0 then -- (the game's rise or sink may be over with this very frame)
                pcall(wallsTick)
            end
            if wallsOn then
                running[job] = true
                if frame < lookUntil or frame % 16 == 0 then
                    pcall(function() leaveOut(recordsOf(mem.read("u64", job + 0x108))) end)
                end
            end
        end
        original(job)
        if running[job] then
            running[job] = nil
            local ok, problem = pcall(addWalls, job)
            if not ok and not wallError then
                wallError = true
                print(`cliffs: walls: {problem}`)
            end
        end
    end)

    game.onFrame(function()
        frame += 1
        if state.ed and state.ed.hear and not state.ed.hear[LAND_MESSAGE] then
            state.ed.hear[LAND_MESSAGE] = hearLand
        end
        for i = #again, 1, -1 do
            local w = again[i]
            putAgain(w)
            if w[3] == 0 then
                table.insert(spare, w[1])
                table.remove(again, i)
            end
        end
        setTick()
        wallsTick()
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
        if a ~= 0 and dirty ~= "all" and editorMapStage() then -- (walls under stacks: this block again next frame)
            local b = mem.read("u64", a + 24)
            if type(b) == "number" and b ~= 0 then
                local bx0, bx1 = mem.read("s16", b + 4) - 16, mem.read("s16", b + 8) - 16
                local bz0, bz1 = mem.read("s16", b + 6) - 16, mem.read("s16", b + 10) - 16
                dirty = dirty or {}
                table.insert(dirty, { math.min(bx0, bx1), math.min(bz0, bz1), math.max(bx0, bx1), math.max(bz0, bz1) })
            end
        end
        if a ~= 0 and not quiet and (state.on("cliffStack") or state.tfApplying) and editorMapStage() then -- (put back, or
            -- another player's: finished as it comes; the land around may still be on its way)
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
        local r = original(prev, a)
        if a ~= 0 and editorMapStage() then
            local b = mem.read("u64", a + 24)
            if type(b) == "number" and b ~= 0 then
                local bx0, bx1 = mem.read("s16", b + 4) - 16, mem.read("s16", b + 8) - 16
                local bz0, bz1 = mem.read("s16", b + 6) - 16, mem.read("s16", b + 10) - 16
                bx0, bx1, bz0, bz1 = math.min(bx0, bx1), math.max(bx0, bx1), math.min(bz0, bz1), math.max(bz0, bz1)
                if mem.read("u8", a + 36) == 0 then
                    local ok, problem = pcall(function()
                        writeRecords(bx0, bz0, bx1, bz1)
                        wallsTick()
                    end)
                    if not ok and not wallError then
                        wallError = true
                        print(`cliffs: walls: {problem}`)
                    end
                else
                    table.insert(slow, { (mem.read("s16", b) - 16) * H + mem.read("s16", b + 2) - 16, frame + SLOW_FRAMES })
                end
            end
        end
        return r
    end)
    game.onUnload(function() -- the game draws all of its own again
        local recordAt = if tilesAt ~= 0 and numbers and editorMapStage() and terrainTiles() == tilesAt then liveRecords() else nil
        if recordAt then
            for i in walls do
                showOwn(i, recordAt(i // H, i % H))
            end
        end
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
