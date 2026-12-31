-- Terraforming in the island editor (Island Editor's editor terraform mode): D-pad down switches it on and off. While
-- it's on the game sees no buttons (the sticks still move the cursor and the camera), + picks the tool (cliffs, their
-- corners, waterscaping, waterfall), A builds and Y takes away as paths are laid: hold and move to go on, each tile once a
-- stroke. Cliffs: A raises a tile a level and Y lowers it a level, stacking right on another cliff's edge too (a
-- taller drop gets its lower walls from cliffs.luau), to level 4 with level-4 cliffs on; with the water tools A also
-- takes away when its stroke starts on water (the original's way). Corners: A makes a cliff's outer corner round, Y
-- square again.
-- Each tile gets the game's own land-making check (0x21e37a0 cliffs, 0x21e24dc water) as if the player stood beside
-- it, then its apply (0x1293458) a frame or two later, as the tool's swing does; water is applied three times, as the
-- water tool does. A cliff tile the tool can't change from beside it (a pit, level 4, a tile it said no to) changes at
-- once through the terrain update stacked cliffs use (cliffs.luau), unless something is on it or a building is over it.
-- With others on the island the game's own requests don't carry it: they are refused beside another player, and a
-- visitor's are done from the island console's record of them, which knows nothing of the editor. So then every change
-- is made on this console at once, cliffs as above and water from the block the game's check works out, and the
-- finished land goes to the others (cliffs.luau, sync.luau).
local acnh = require("@acnh")
local pill = require("./pill")

return function(ed)
    local state = ed.state
    local ptr, writeVec = ed.ptr, ed.writeVec
    local BLOCK_GOT, REQUEST_VT_GOT = 0x4ab4f78, 0x4ac2ef8 -- players' land-making blocks; the check request's vtable
    local CLIFF_CHECK, WATER_CHECK, PREPARE, APPLY = 0x21e37a0, 0x21e24dc, 0x1292d64, 0x1293458
    local SAVE_GRID, W, H, TILE, ELEV = 0x116c50, 112, 96, 14, 12
    local LEVEL = 15 -- a cliff level's height
    local TOOLS = { "Cliffs", "Cliff corners", "Waterscaping", "Waterfall" }
    local CORNERS_TOOL, WATER_TOOL, FALL_TOOL = 2, 3, 4
    local A, B, Y, PLUS, DOWN = 0x1, 0x2, 0x8, 0x400, 0x8000
    local CELLS = { { -2.5, -2.5 }, { 2.5, -2.5 }, { -2.5, 2.5 }, { 2.5, 2.5 } } -- a tile's item cells, from its middle
    local STICKS = 0xff0000 -- the sticks' directions stay

    -- the sides to stand on; the diagonal ones; where else to try when those are refused (on the tile itself)
    local SIDES = { { 0, -10 }, { -10, 0 }, { 10, 0 }, { 0, 10 } }
    local CORNERS = { { -10, -10 }, { 10, -10 }, { -10, 10 }, { 10, 10 } }
    local TRY = { { 0, -10 }, { -10, 0 }, { 10, 0 }, { 0, 10 }, { 0, -3 }, { 0, 3 }, { -3, 0 }, { 3, 0 } }
    local FALL_SIDES = { { 0, 10 }, { -10, 0 }, { 10, 0 }, { 0, -10 } } -- south first: falls face the camera

    local function tileMiddle(v)
        return math.floor(v / 10) * 10 + 5
    end

    local function isWater(h) -- water sits 3 over a level
        return (math.floor(h + 100.5) - 100) % LEVEL == 3
    end

    local function elevation(x, z) -- the terrain's level byte (the height query reads a fall's top as the river)
        local S = ed.saveMain()
        if S == 0 then -- a visitor: this island's save isn't here, so from the land as it is shown
            local t, gx, gz = state.landTiles(), math.floor(x / 10) - 16, math.floor(z / 10) - 16
            if not t or gx < 0 or gz < 0 or gx >= W or gz >= H then
                return -1
            end
            return mem.read("u8", t + (gx * H + gz) * TILE + ELEV)
        end
        local grid = S + SAVE_GRID
        local tiles = mem.read("u64", grid + 8) + mem.read("u64", grid + 0x10)
        local gx, gz = math.floor(x / 10) - 16, math.floor(z / 10) - 16
        if gx < 0 or gz < 0 or gx >= W or gz >= H then
            return -1
        end
        return mem.read("u8", tiles + (gx * H + gz) * TILE + ELEV)
    end
    function ed.landHeight(x, z) -- the land's height without what is on it: water, a bridge, an incline (0 off the island)
        return math.max(elevation(x, z), 0) * LEVEL
    end

    local function editorPlayer()
        local l = ed.layout()
        local who = if l ~= 0 then mem.read("u8", l + 0x5d0) else 0
        return if who < 8 then who else 0
    end
    local function landBlock() -- the editor's player's land-making block (a visitor is not player 0)
        local g = ptr(game.base + BLOCK_GOT)
        local blk = if g ~= 0 then ptr(g) else 0
        return if blk ~= 0 then blk + 0x20 + editorPlayer() * 0x740 else 0
    end
    local function together()
        return ed.together ~= nil and ed.together()
    end

    -- the check for tile (tx, tz) with the player pretended at (px, y, pz): 2 = refused
    local request = mem.alloc(0x40)
    -- (quietly: it only works the change out, asking nobody: 0x21e26e0 asks if the request's byte +0x11 is set)
    local function check(blk, tx, tz, y, px, pz, water, quietly)
        for k = 0, 0x38, 8 do
            mem.write("u64", request + k, 0)
        end
        mem.write("u64", request, ptr(game.base + REQUEST_VT_GOT) + 0x10)
        writeVec(request + 8, vector.create(tx, y, tz))
        writeVec(request + 0x14, vector.create(px, y, pz))
        mem.write("u32", request + 0x24, 1)
        mem.write("u32", blk + 440, 0)
        mem.write("u64", blk + 280, 0x100000000)
        local asks = mem.read("u8", blk + 0x1c0 + 0x11)
        if quietly then
            mem.write("u8", blk + 0x1c0 + 0x11, 0)
        end
        state.tfChecking = true -- (not a stack for cliffs.luau)
        local ok, r = pcall(game.call, game.base + (if water then WATER_CHECK else CLIFF_CHECK), "u(pp)", blk + 0x1c0, request)
        state.tfChecking = false
        if quietly then
            mem.write("u8", blk + 0x1c0 + 0x11, asks)
        end
        if not ok then
            error(r)
        end
        return r
    end

    local function apply(blk)
        mem.write("u32", blk + 284, 3)
        state.tfApplying = true -- (no rise / sink animation: cliffs.luau)
        local ok, problem = pcall(game.call, game.base + APPLY, "v(p)", blk + 0x1c0)
        state.tfApplying = false
        if not ok then
            error(problem)
        end
    end

    -- Where the pretended player stands decides what the check does, as with the real tool: on the tile's level =
    -- raise or dig, a level below = lower the cliff, beside water (12 over it) = fill it. Refused from there: the
    -- other sides, then standing on the tile itself. The check's answer, and whether a fallback answered
    local function bestStand(tx, tz, ht, water, down, corner) -- -> where to stand, and at what height
        local sides = if corner == 1 then CORNERS else SIDES
        local pick, best, py = 1, math.huge, ht
        for k, s in sides do
            local h = ed.groundAt(tx + s[1], tz + s[2])
            local want = if water and down then ht + 12 elseif down then ht - LEVEL else ht
            local d = math.abs(h - want)
            if down and not water and h >= ht - 1 then
                d += 1000 -- lowering needs a lower side
            end
            if d < best then
                pick, best, py = k, d, h
            end
        end
        return tx + sides[pick][1], tz + sides[pick][2], if down then py else ht
    end
    local function prepare(blk, tx, tz, water, down, corner)
        local px, pz, y = bestStand(tx, tz, ed.groundAt(tx, tz), water, down, corner)
        local r = check(blk, tx, tz, y, px, pz, water)
        local fallback = false
        if r == 2 then
            local dig = water and not down -- a dig needs answer 0 (1 is the fill answer)
            for k, t in TRY do
                if (dig and r == 0) or (not dig and r ~= 2) then
                    break
                end
                local fx, fz = tx + t[1], tz + t[2]
                if not (k <= 4 and fx == px and fz == pz) then
                    r = check(blk, tx, tz, y, fx, fz, water)
                    fallback = r ~= 2
                    if dig and r == 1 then
                        r = 2
                    end
                end
            end
        end
        return r, fallback
    end

    -- ---- cliffs: a level up or down -----------------------------------------------------------------------------

    local function sideAt(tx, tz, want) -- a side to stand on, at height `want`
        for _, s in SIDES do
            if math.abs(ed.groundAt(tx + s[1], tz + s[2]) - want) <= 1 then
                return s
            end
        end
        return nil
    end

    local function blocked(tx, tz) -- something on the tile, or a building, bridge or incline over it
        for _, c in CELLS do
            local ground, top = acnh.itemAt(vector.create(tx + c[1], 0, tz + c[2]))
            if ground or top then
                return true
            end
        end
        return ed.builtOver ~= nil and ed.builtOver(tx, tz)
    end

    local said = false -- a note once a stroke, for a tile that can't change
    local function note(text)
        if not said then
            said = true
            ed.later(function() pill(text) end)
        end
    end

    local cur = { wait = -1, steps = 0, prep = 0, blk = 0, water = false, down = false, corner = 0, at = nil }

    -- A cliff tile raised (or lowered) a level: the game's own way when its tool could from a side (standing on the
    -- tile's level to raise, a level below to lower), else at once (cliffs.luau). True when it's the game's way:
    -- `cur` holds it, its apply comes a frame or two later
    local function cliff(j, blk, tx, tz, ht)
        local e, top = elevation(tx, tz), if state.on("level4") then 3 else 2
        if e < 0 or isWater(ht) or (j.down and e == 0) then
            return false
        end
        local round = state.isRound(math.floor(tx / 10) - 16, math.floor(tz / 10) - 16)
        if round then
            ht = e * LEVEL
        end
        if not j.down and e >= top then
            note("Cliffs can't go any higher")
            return false
        end
        local others = together()
        if others and state.someoneAt(math.floor(tx / 10), math.floor(tz / 10)) then
            note("Someone is standing there")
            return false
        end
        local stand = if j.direct or round or others or blk == 0 then nil else sideAt(tx, tz, if j.down then ht - LEVEL else ht)
        if stand then
            local py = ed.groundAt(tx + stand[1], tz + stand[2])
            if check(blk, tx, tz, if j.down then py else ht, tx + stand[1], tz + stand[2], false) ~= 2 then
                cur.blk, cur.at, cur.steps = blk, vector.create(tx, ht, tz), 0
                cur.water, cur.down, cur.corner = false, j.down, 0
                cur.wait, cur.prep = 2, 0 -- cliffs need 2 (1: see-through cliffs)
                return true
            end
        end
        local why = nil
        if blocked(tx, tz) then
            why = "something is in the way"
        elseif not state.cliffTile(math.floor(tx / 10) - 16, math.floor(tz / 10) - 16, if j.down then -1 else 1, top) then
            why = "no land there"
        end
        if why then
            print(`island editor: no cliff change at ({tx}, {tz}) - {why}`)
            if why ~= "no land there" then
                note("Something's in the way")
            end
            return false
        end
        print(`island editor: cliff {if j.down then "lowered" else "raised"} to level {if j.down then e else e + 2} at ({tx}, {tz})`)
        ed.fx("道造成煙：四角", if j.down then "道造成消失煙" else "道造成煙：四角", vector.create(tx, ht, tz), 0.7)
        return false
    end

    -- A cliff's outer corner made round, or square again
    local function roundOff(j, tx, tz, ht)
        local gx, gz = math.floor(tx / 10), math.floor(tz / 10)
        ht = math.max(ht, elevation(tx, tz) * LEVEL)
        if together() and state.someoneAt(gx, gz) then
            note("Someone is standing there")
            return
        end
        if not j.down and blocked(tx, tz) then
            note("Something's in the way")
            return
        end
        local why, changed = state.roundCorner(gx - 16, gz - 16, not j.down)
        if changed then
            ed.fx("道造成煙：四角", if j.down then "道造成煙：四角" else "道造成煙：角丸", vector.create(tx, ht, tz), 0.7)
        elseif why and not j.dragged then
            note("Only a cliff's outer corner can be round")
        end
    end

    -- ---- water with others here -----------------------------------------------------------------------------------

    -- The check starts working out the land it leads to, in the player's own land record (*[main+4ab4fb8] + 0x13f0 each,
    -- which one: 0x2482d8c): the 3 x 3 block at +0x5b8, whether it is one at +0x644, its job at +0x678 and how that
    -- stands at +0x670 (1: still at it)
    local RECORDS_GOT, RECORD, WHICH_RECORD = 0x4ab4fb8, 0x13f0, 0x2482d8c
    local R_ON, R_BLOCK, R_VALID, R_STATE, R_JOB = 0x13d4, 0x5b8, 0x644, 0x670, 0x678
    local CENTRE = 12 + 4 * TILE -- of a block: its middle tile
    local playerByte = mem.alloc(8)

    local function record()
        mem.write("u8", playerByte, editorPlayer())
        local i = game.call(game.base + WHICH_RECORD, "u(pu)", playerByte, 1)
        local all = ptr(ptr(game.base + RECORDS_GOT))
        if all == 0 or i > 7 or mem.read("u8", all + i * RECORD + R_ON) == 0 then
            return 0
        end
        return all + i * RECORD
    end

    -- the block the last check led to, once worked out: it is this tile's, and digs or fills as it should
    local function workedOut(tx, tz, down)
        local r = record()
        if r == 0 then
            return nil, "no record"
        elseif mem.read("u64", r + R_JOB) ~= 0 and mem.read("u32", r + R_STATE) == 1 then
            return nil, "wait"
        elseif mem.read("u8", r + R_VALID) == 0 then
            return nil, "nothing to change"
        end
        local b = r + R_BLOCK
        if mem.read("s16", b) ~= math.floor(tx / 10) or mem.read("s16", b + 2) ~= math.floor(tz / 10) then
            return nil, "another tile's"
        end
        local t = state.landTiles()
        if not t then
            return nil, "no land"
        end
        local now = t + ((mem.read("s16", b) - 16) * H + mem.read("s16", b + 2) - 16) * TILE
        if mem.read("u16", b + CENTRE) == mem.read("u16", now) and mem.read("u8", b + CENTRE + ELEV) == mem.read("u8", now + ELEV) then
            return nil, "no change"
        elseif state.dryLand(mem.read("u16", b + CENTRE)) ~= down then
            return nil, if down then "digs" else "fills"
        end
        return b, nil
    end

    local shared = nil -- a water change on its way: { x, z, h, y, blk, down, stands, i, frames }
    local SHARED_FRAMES = 60 -- a stand's block is waited for this long
    local function shareWater(j, blk, tx, tz, ht)
        local px, pz, y = bestStand(tx, tz, ht, true, j.down, j.corner)
        local stands = { { px, pz } }
        for _, t in TRY do
            table.insert(stands, { tx + t[1], tz + t[2] })
        end
        shared = { fall = j.corner == 2, x = tx, z = tz, h = ht, y = y, blk = blk, down = j.down, stands = stands, i = 0, frames = -1, why = {} }
    end
    local function shareStep()
        local s = shared
        if s.frames >= 0 then
            local b, why = workedOut(s.x, s.z, s.down)
            if b then
                state.landPut(b, false, true, if s.fall then (if s.down then "WaterFallBury" else "WaterFallMake")
                    else (if s.down then "RiverBury" else "RiverDigOut"))
                print(`island editor: water {if s.down then "taken away" else "made"} at ({math.floor(s.x)}, {math.floor(s.z)}), for the others too`)
                ed.fx("道造成煙：四角", if s.down then "道造成煙：戻す" else "道造成煙：角丸", vector.create(s.x, s.h, s.z), 0.7)
                shared = nil
                return
            end
            s.frames += 1
            if why == "wait" and s.frames < SHARED_FRAMES then
                return
            end
            table.insert(s.why, why)
        end
        s.frames = -1
        while s.i < #s.stands do
            s.i += 1
            local at = s.stands[s.i]
            if check(s.blk, s.x, s.z, s.y, at[1], at[2], true, true) ~= 2 then
                s.frames = 0
                return
            end
            table.insert(s.why, "no")
        end
        print(`island editor: no water change at ({math.floor(s.x)}, {math.floor(s.z)}) - {table.concat(s.why, ", ")}`)
        shared = nil
    end

    -- ---- jobs: a tile each, run on the game's frame --------------------------------------------------------------

    local jobs = {} -- { x, z, water, down, corner (1 a corner, 2 a waterfall's: its own timing), direct (a cliff: at once) }
    local last, lastAt = nil, -10

    local function queue(x, z, water, down, corner)
        local now = os.clock()
        if last and now - lastAt < 0.025 and last.x == x and last.z == z and last.water == water and last.down == down
            and last.corner == corner then
            return
        end
        last, lastAt = { x = x, z = z, water = water, down = down, corner = corner }, now
        if #jobs < 32 then
            table.insert(jobs, last)
        end
    end

    -- a waterfall: the cursor tile is a cliff's top; water there and on the tile below its edge (the game draws the
    -- fall where water meets water a level down)
    local function waterfall(x, z)
        local tx, tz = tileMiddle(x), tileMiddle(z)
        local ht = ed.groundAt(tx, tz)
        for _, s in FALL_SIDES do
            local h = ed.groundAt(tx + s[1], tz + s[2])
            if math.abs(h - (ht - LEVEL)) <= 1 then
                queue(tx + s[1], tz + s[2], true, false, 2)
                queue(tx, tz, true, false, 2)
                return
            end
        end
        ed.later(function() pill("A waterfall needs a cliff edge") end)
    end

    -- removing one: the water at the cursor and the water a level down (or up) beside it, the bottom first
    local function waterfallRemove(x, z)
        local tx, tz = tileMiddle(x), tileMiddle(z)
        local e0 = elevation(tx, tz)
        for _, s in FALL_SIDES do
            local nx, nz = tx + s[1], tz + s[2]
            local e = elevation(nx, nz)
            if e >= 0 and e0 >= 0 and math.abs(e - e0) == 1 and isWater(ed.groundAt(nx, nz)) then
                if e < e0 then
                    queue(nx, nz, true, true, 2)
                    queue(tx, tz, true, true, 2)
                else
                    queue(tx, tz, true, true, 2)
                    queue(nx, nz, true, true, 2)
                end
                return
            end
        end
        queue(tx, tz, true, true, 0)
    end

    local function onWater(tx, tz) -- a water tool's A stroke takes away when it starts on water
        return isWater(ed.groundAt(tx, tz))
    end

    local function tick()
        if shared then
            shareStep()
            return
        end
        for _ = 1, 4 do -- up to 4 tiles a frame
            if cur.wait > 0 then
                cur.wait -= 1
                if cur.wait == 0 and cur.blk ~= 0 then
                    if cur.prep > 0 then -- a fallback stand: the game's prepare step first (3 not yet, 1 ready, 2 no)
                        mem.write("u32", cur.blk + 284, 2)
                        if game.call(game.base + PREPARE, "u(p)", cur.blk + 0x1c0) == 3 then
                            cur.prep -= 1
                            if cur.prep > 0 then
                                cur.wait = 1
                                return
                            end
                        end
                        cur.prep = 0
                    end
                    local before = if cur.water then -1 else elevation(cur.at.x, cur.at.z)
                    apply(cur.blk)
                    if before >= 0 and elevation(cur.at.x, cur.at.z) == before then -- (its terrain write is at once)
                        table.insert(jobs, 1, { x = cur.at.x, z = cur.at.z, water = false, down = cur.down, corner = 0,
                            direct = true }) -- the game's apply left the cliff as it was: at once instead
                    elseif cur.steps == 0 then -- a small puff and the tool's own sound
                        print(`island editor: {if cur.water then "water" else "cliff"} {if cur.down then "taken away" else "made"} at ({math.floor(cur.at.x)}, {math.floor(cur.at.z)})`)
                        local sound = if cur.water then (if cur.down then "道造成煙：戻す" else "道造成煙：角丸")
                            else (if cur.down then "道造成消失煙" else "道造成煙：四角")
                        ed.fx("道造成煙：四角", sound, cur.at, 0.7)
                    end
                    if cur.water and cur.steps + 1 < 3 then -- water: three applies (one left it dug, dry)
                        cur.steps += 1
                        cur.wait = 1
                    else
                        cur.wait, cur.steps = -1, 0
                    end
                end
            end
            if cur.wait > 0 then
                return
            end
            local j = table.remove(jobs, 1)
            if not j then
                return
            end
            local blk = landBlock()
            if blk == 0 and j.water then
                table.insert(jobs, 1, j)
                return
            end
            local tx, tz = tileMiddle(j.x), tileMiddle(j.z)
            local ht = ed.groundAt(tx, tz)
            if j.round then
                roundOff(j, tx, tz, ht)
                continue
            end
            if not j.water then
                if cliff(j, blk, tx, tz, ht) then
                    return
                end
                continue
            end
            if together() then
                if state.someoneAt(math.floor(tx / 10), math.floor(tz / 10)) then
                    note("Someone is standing there")
                    continue
                end
                shareWater(j, blk, tx, tz, ht)
                return
            end
            local r, fallback = prepare(blk, tx, tz, j.water, j.down, j.corner)
            if r == 2 then
                print(`island editor: no {if j.water then "water" else "cliff"} change at ({math.floor(tx)}, {math.floor(tz)}) - the game said no`)
                return
            end
            cur.blk, cur.at, cur.steps = blk, vector.create(tx, ht, tz), 0
            cur.water, cur.down, cur.corner = j.water, j.down, j.corner
            cur.wait = if j.corner == 2 then 2 elseif j.water then 1 else 2 -- cliffs need 2 (1: see-through cliffs)
            cur.prep = if fallback then 60 else 0
            return
        end
    end

    local stroke = false
    function ed.landBusy() -- a stroke is under way, or its tiles are still being done (undo.luau: one step)
        return stroke or #jobs > 0 or cur.wait > 0 or shared ~= nil or state.landSetting()
    end

    -- ---- the mode ------------------------------------------------------------------------------------------------

    local tool, toggledAt = 1, -10
    local erase, lastX, lastZ, done = false, 0, 0, {}
    local strokeKey = 0 -- A (build) or Y (take away)
    local strokeEnd, endX, endZ = -10, -1, -1

    local function act(tx, tz, dragged)
        local key = tx * 1000 + tz
        if done[key] then
            return
        end
        done[key] = true
        local x, z = tx * 10 + 5, tz * 10 + 5
        if tool == CORNERS_TOOL then
            table.insert(jobs, { x = x, z = z, water = false, down = erase, round = true, dragged = dragged })
        elseif tool == FALL_TOOL then
            if erase then
                waterfallRemove(x, z)
            else
                waterfall(x, z)
            end
        else
            queue(x, z, tool == WATER_TOOL, erase, 0)
        end
    end

    local function tdiv(a, b) -- as C divides
        local q = a / b
        return if q >= 0 then math.floor(q) else math.ceil(q)
    end

    local function say(text, icon, switch) -- the original's notes (pill.luau)
        ed.later(function() pill(text, icon, switch) end)
    end

    ed.onPad(function(pressed, held)
        if ed.guideOpen then -- (guide.luau)
            stroke = false
            return 0
        end
        local now = os.clock()
        local quit = ed.tfMode and (bit32.btest(pressed, B) or not state.on("editorTerraform")) -- B leaves it too
        local wanted = ed.tfMode or ed.idle() and state.on("editorTerraform")
        if quit or bit32.btest(pressed, DOWN) and wanted and now - toggledAt > 0.4 then
            toggledAt = now
            ed.tfMode = not ed.tfMode
            stroke = false
            ed.fx(nil, if ed.tfMode then "家具をつかむ" else "家具をはなす", ed.cursor())
            if not ed.tfMode then
                say("Terraforming", nil, false)
                ed.swallow(held)
                return DOWN
            end
            say(TOOLS[tool], tool)
        end
        if not ed.tfMode then
            return 0
        end
        if bit32.btest(pressed, PLUS) then
            tool = tool % #TOOLS + 1
            say(TOOLS[tool], tool)
            ed.fx(nil, "家具をつかむ", ed.cursor())
        end
        local key = if bit32.btest(held, A) then A elseif bit32.btest(held, Y) then Y else 0
        if stroke and key ~= strokeKey then
            stroke, strokeEnd, endX, endZ = false, now, lastX, lastZ
        end
        if key ~= 0 then
            local c = ed.cursor()
            if c then
                local ix, iz = math.floor(c.x / 10), math.floor(c.z / 10)
                if not stroke then
                    if not (ix == endX and iz == endZ and now - strokeEnd < 0.025) then
                        stroke, strokeKey, said = true, key, false
                        table.clear(done)
                        erase = key == Y or (tool >= WATER_TOOL and onWater(ix * 10 + 5, iz * 10 + 5))
                        lastX, lastZ = ix, iz
                        act(ix, iz)
                    end
                elseif ix ~= lastX or iz ~= lastZ then -- every tile on the way: a fast cursor leaves no gaps
                    local dx, dz = ix - lastX, iz - lastZ
                    local n = math.max(math.abs(dx), math.abs(dz))
                    if n > 12 then
                        act(ix, iz, true)
                    else
                        local hx, hz = if dx > 0 then n // 2 else -(n // 2), if dz > 0 then n // 2 else -(n // 2)
                        for k = 1, n do
                            act(lastX + tdiv(dx * k + hx, n), lastZ + tdiv(dz * k + hz, n), true)
                        end
                    end
                    lastX, lastZ = ix, iz
                end
            end
        end
        return bit32.bnot(STICKS)
    end)

    game.onFrame(function()
        if ed.tfMode and (ed.layout() == 0 or not ed.map()) then
            ed.tfMode = false -- the editor closed
        end
        if #jobs > 0 or cur.wait > 0 or shared then
            tick()
        end
    end)
end
