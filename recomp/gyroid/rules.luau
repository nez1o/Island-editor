-- Island Editor's switches that were instruction patches (patches.inc), as hooks: the game's code is recompiled, so
-- each patched test is reached from a function's start instead. Where a test is inside a bigger function, that
-- function is hooked to know when it runs (a scope, which only its own thread sees), and what the test asks (a small
-- query of the game's) answers as the patch made the test go, while it runs. ACNH 3.0.3.
--   instant bridges          the two functions that put a bridge / incline (kind 26 / 27) record on the map (0x1260e00,
--                            0x12618c0) copy its flags (record + 8) into the placed one: bit 1 (being built) is
--                            cleared in the record while they run, as the patch cleared it in the copy (all else they
--                            run reads bit 0 only)
--   trees anywhere           0x21a7140 "may a tree go here": yes (its first test, which the patch made always pass)
--   partition walls outdoors the pocket's item options (0x307e7e0) ask "is it a partition wall" (kinds 0x15-0x17,
--                            0x19d6a30) before offering to place it outdoors: no, as the patch skipped those
--   rugs outdoors            the same options skip a rug (category 8, 0x19f4e8c) outdoors: not one there (the indoor
--                            way, which has its own rug option, asks 0x19e87f0 first). Outdoors (the patch's test: the
--                            current map has no room), a rug's placement class (0x19fb8e8: 3) and the mode its spot
--                            is tested in (0x1440110 gives 0x138e51c mode 6) are a furniture's (0)
--   level-4 cliffs           three "too high" tests (ground over 44.5) skipped: 0x15f2b38 (the whole test), the ladder's
--                            (0x239630c: its other way out, 0x15ea82c, says yes) and the pole's (0x2213d38: the two
--                            map tests that lead to it, 0x15e6984 and 0x15e63c4, say no)
--   terraform near trees     the cliff and water rules (0x11f3250, 0x11f51ac) ask 0x11ffd88 whether a tree or cliff is
--                            next to a tile: no (not in the cliff rule's loop that checks a removal, whose second
--                            argument is its first - 0x10, which the patch left as it is)
--   terraform anywhere       the same, and the rules' other tests that are calls: 0x11f7630, 0x11f8fd0, 0x11f91c0,
--                            0x878710 and 0x11f8da0 (no), 0x11ffbd4 (the area's error: none). The patch also skipped
--                            three tests of a tile's marks read in place (building ground, a waterfall in front) and
--                            turned any error left into success: those are not calls, so they stay
--   fences anywhere          placing one from the pockets (0x238ad90) asks may a fence go here (0x21bdf4c): yes; is
--                            something in the way (0x1635e9c, 0x1636cb8, 0x15ed290) or does the ground refuse it
--                            (0x877f70, the one right after): no. The island editor's fence tool asks 0x21beacc (may
--                            it go here): yes, and its cursor (0x13bf2c0) and put step (0x13da980) then ask 0x877f70:
--                            no. A fence's area
--                            (0x10f3270) asks 0x194fafc and 0x878be0 (the area, the ground): yes; whether each tile
--                            has an item stays, so a fence never replaces one (the patch also skipped each tile's
--                            bounds test, 0x194f798, which the game runs thousands of times a frame: kept)
--   Slumber terraforming     the placement rules' 40 functions with the patch's reads see every real-island map as a
--                            Slumber Island (the map-attribute table, as the patch's copy of it, while they run)
--   Slumber catalog + time   the player's buttons (0x2268cd4) open Slumber Island's catalog (D-pad: input bit 32) and
--                            time screen (33 / 34) only on a map with the Slumber attribute (bit 32): while one of those
--                            is pressed, the map has it for that call
return function(state)
    local on = state.on

    -- (the busiest: 0x19fb8e8 at up to ~110 calls a frame, 0x877f70 ~45; never hook 0x194f798, ~4700)
    local function hook(at, signature, f)
        game.hook(game.base + at, signature, f)
    end

    -- A function that is a scope while a switch is on (its arguments and result untouched): the scope holds a table of
    -- that call
    local function during(at, scope, switch)
        hook(at, "v()", function(original)
            if on(switch) then
                scope:with({}, original)
            else
                original()
            end
        end)
    end

    -- A query that answers `value` while the scope holds (else it runs as it is). With `run`, it runs either way, as
    -- when the patch only changed what was done with its answer.
    local function answer(at, scope, value, run)
        hook(at, "b()", function(original)
            if scope:get() then
                if run then
                    original()
                end
                return value
            end
            return original()
        end)
    end

    local function ptr(at)
        local v = if at == 0 then 0 else mem.read("u64", at)
        return if type(v) == "number" then v else 0
    end

    -- ---- instant bridges & inclines ---------------------------------------------------------------------------------

    local BRIDGE, INCLINE, BUILDING = 26, 27, 2
    local function instantly(record, run)
        if not on("instantBridges") or record == 0 then
            return run()
        end
        local kind = mem.read("u32", record + 0xc)
        local flags = if kind == BRIDGE or kind == INCLINE then mem.read("u8", record + 8) else 0
        if bit32.band(flags, BUILDING) == 0 then
            return run()
        end
        mem.write("u8", record + 8, flags - BUILDING)
        local ok, result = pcall(run)
        mem.write("u8", record + 8, flags)
        if not ok then
            error(result, 0)
        end
        return result
    end
    hook(0x1260e00, "b(pp)", function(original, map, record)
        return instantly(record, function() return original(map, record) end)
    end)
    hook(0x12618c0, "b(ppu)", function(original, map, record, flag)
        return instantly(record, function() return original(map, record, flag) end)
    end)

    -- ---- keep creative item placements ------------------------------------------------------------------------------
    -- Since 3.0 the island's load (at boot when it is asked for or on a new day: 0x266dba0; also 0x25e36d0) checks its
    -- field items (the map's in the argument) and takes away what it finds misplaced: 0x1288630 what stands on the
    -- ground (layer 0, e.g. in water, at 0x1288bf4) with all that is on top of it (layer 1, at 0x1288c80), 0x1288cf0
    -- what is on top of something by itself (layer 1, at 0x128901c: nothing under it that is a table, too big for it).
    -- They do nothing else, so neither runs. (The Switch mod's patch skips only the first of the three removals: all on top of something went.)
    -- Also with others, in the public build too: it only leaves the island as it was saved.

    for _, check in { 0x1288630, 0x1288cf0 } do
        hook(check, "v(u)", function(original, map)
            if state.value("keepItems") ~= true then
                original(map)
            end
        end)
    end

    -- Each load also goes over both layers of the save (0x1286c10: 288 columns of 192 cells): it empties cells with no
    -- item that exists and those of a missing item's space, which is right, but also those with one of its list of
    -- items it doesn't allow (0x267f7f0, some 30 of them). Those are put back, with their space. Nothing changes most of
    -- the time, so what it was is compared as a whole first (memcmp, 0x3f03380).
    do
        local CHECK, NOT_ALLOWED, COMPARE, COLUMNS, CELLS, CELL, FILLER = 0x1286c10, 0x267f7f0, 0x3f03380, 288, 192, 8, 0xfffd
        local COLUMN = CELLS * CELL
        local was = 0
        local function changed(at, from, size)
            return game.call(game.base + COMPARE, "i(ppl)", at, from, size) ~= 0
        end
        hook(CHECK, "v(p)", function(original, cells)
            if cells == 0 or state.value("keepItems") ~= true then
                return original(cells)
            end
            if was == 0 then
                was = mem.alloc(COLUMNS * COLUMN)
            end
            mem.copy(was, cells, COLUMNS * COLUMN)
            original(cells)
            if not changed(cells, was, COLUMNS * COLUMN) then
                return
            end
            local space, back = {}, {}
            for x = 0, COLUMNS - 1 do
                for z = 0, if changed(cells + x * COLUMN, was + x * COLUMN, COLUMN) then CELLS - 1 else -1 do
                    local at = x * COLUMN + z * CELL
                    local id = mem.read("u16", was + at)
                    if id ~= mem.read("u16", cells + at) then
                        if id == FILLER then
                            table.insert(space, at)
                        elseif game.call(game.base + NOT_ALLOWED, "b(p)", was + at) then
                            mem.copy(cells + at, was + at, CELL)
                            back[at] = true
                        end
                    end
                end
            end
            for _, at in space do -- (its last two bytes: how many cells it is from the item's first)
                if back[at - mem.read("u8", was + at + 6) * COLUMN - mem.read("u8", was + at + 7) * CELL] then
                    mem.copy(cells + at, was + at, CELL)
                end
            end
        end)
    end

    -- ---- trees anywhere --------------------------------------------------------------------------------------------

    hook(0x21a7140, "b()", function(original)
        if on("treesAnywhere") then
            return true
        end
        return original()
    end)

    -- ---- partition walls and rugs outdoors -------------------------------------------------------------------------

    -- while the pockets' item options are made: a table of that call
    local pocket = game.scope()
    hook(0x307e7e0, "v()", function(original)
        if on("partitionsOutdoors") or on("outdoorRugs") then
            pocket:with({}, original)
        else
            original()
        end
    end)

    local PARTITION_KINDS = { [0x15] = true, [0x16] = true, [0x17] = true }
    hook(0x19d6a30, "b(pu)", function(original, item, kind)
        if PARTITION_KINDS[kind] and pocket:get() and on("partitionsOutdoors") then
            return false
        end
        return original(item, kind)
    end)

    -- indoors: the maps' (main + 0x4ab27a8) current one (+ 0x1f8) has a room (+ 0x90), as the patch tested
    local function indoors()
        local maps = ptr(ptr(game.base + 0x4ab27a8))
        local field = if maps ~= 0 then ptr(maps + 0x1f8) else 0
        return field ~= 0 and ptr(field + 0x90) ~= 0
    end

    local RUG_CATEGORY, RUG_CLASS, RUG_MODE = 8, 3, 6
    -- the options: a rug (category 8) gets no "place" outdoors; the indoor way asks 0x19e87f0 before its own rug option
    hook(0x19e87f0, "b()", function(original)
        local call = pocket:get()
        if call then
            call.indoors = true
        end
        return original()
    end)
    hook(0x19f4e8c, "i()", function(original)
        local category = original()
        if category == RUG_CATEGORY and on("outdoorRugs") then
            local call = pocket:get()
            if call and not call.indoors then
                return 0 -- (the options' other tests of it treat 8 as any other)
            end
        end
        return category
    end)
    -- placing it: the rug's placement class (3) and the mode its spot is tested in (6) are a furniture's (0) outdoors
    hook(0x19fb8e8, "i()", function(original)
        local class = original()
        if class == RUG_CLASS and on("outdoorRugs") and not indoors() then
            return 0
        end
        return class
    end)
    local rugSpot = game.scope()
    during(0x1440110, rugSpot, "outdoorRugs")
    hook(0x138e51c, "i(pp)", function(original, map, spot)
        if spot ~= 0 and rugSpot:get() and mem.read("u32", spot + 0x1c) == RUG_MODE and not indoors() then
            mem.write("u32", spot + 0x1c, 0)
        end
        return original(map, spot)
    end)
    -- the island editor's item list looks for a free spot itself (0x138a480: the spot it finds, what is asked: the
    -- layer +0x18), a rug's in the rugs' layer (6: 0x13c8d6c), which only rooms have: outdoors in a furniture's (0)
    hook(0x138a480, "i(pp)", function(original, found, asked)
        if asked ~= 0 and mem.read("u32", asked + 0x18) == RUG_MODE and on("outdoorRugs") and not indoors() then
            mem.write("u32", asked + 0x18, 0)
        end
        return original(found, asked)
    end)

    -- ---- level-4 cliffs --------------------------------------------------------------------------------------------

    hook(0x15f2b38, "b()", function(original)
        if on("level4") then
            return false
        end
        return original()
    end)

    local ladder, pole = game.scope(), game.scope()
    during(0x239630c, ladder, "level4")
    answer(0x15ea82c, ladder, true)
    during(0x2213d38, pole, "level4")
    answer(0x15e6984, pole, false)
    answer(0x15e63c4, pole, false)

    -- ---- terraform near trees / anywhere --------------------------------------------------------------------------

    local terrain = game.scope()
    local function rules(original)
        if on("nearTrees") or on("terraformAnywhere") then
            terrain:with(true, original)
        else
            original()
        end
    end
    hook(0x11f3250, "v()", rules)
    hook(0x11f51ac, "v()", rules)
    hook(0x11ffd88, "b(pp)", function(original, tile, of)
        local near = original(tile, of)
        if near and tile - of ~= 0x10 and terrain:get() then
            return false
        end
        return near
    end)
    -- the other tests "anywhere" skips: they run, and their answer is no (an error code: none)
    for _, at in { 0x11f7630, 0x11f8fd0, 0x11f91c0, 0x878710, 0x11f8da0 } do
        hook(at, "b()", function(original)
            local yes = original()
            if yes and terrain:get() and on("terraformAnywhere") then
                return false
            end
            return yes
        end)
    end
    hook(0x11ffbd4, "i()", function(original)
        local problem = original()
        if problem ~= 0 and terrain:get() and on("terraformAnywhere") then
            return 0
        end
        return problem
    end)

    -- ---- fences anywhere -------------------------------------------------------------------------------------------

    -- The ground test (0x877f70) comes right after the spot test in each of the three, with no call between: the spot
    -- test arms the call's table, and the next ground test (only that one: it is a common query) says no
    local placing, editing, area = game.scope(), game.scope(), game.scope()
    during(0x238ad90, placing, "fencesAnywhere")
    hook(0x21bdf4c, "b()", function(original)
        local call = placing:get()
        if call then
            original()
            call.armed = true
            return true
        end
        return original()
    end)
    answer(0x1635e9c, placing, false)
    answer(0x1636cb8, placing, false)
    answer(0x15ed290, placing, false)
    during(0x13bf2c0, editing, "fencesAnywhere")
    during(0x13da980, editing, "fencesAnywhere")
    hook(0x21beacc, "b()", function(original)
        if not on("fencesAnywhere") then
            return original()
        end
        local call = editing:get()
        if call then
            call.armed = true
        end
        return true
    end)
    hook(0x877f70, "b()", function(original)
        local call = placing:get() or editing:get()
        if call and call.armed then
            call.armed = false
            return false
        end
        return original()
    end)
    during(0x10f3270, area, "fencesAnywhere")
    answer(0x194fafc, area, true)
    answer(0x878be0, area, true)

    local STAGE_GOT, ATTR_GOT = 0x4ab6298, 0x4ac39f8

    -- ---- Slumber terraforming --------------------------------------------------------------------------------------
    -- The patch gave the placement rules' map-attribute reads (80, in these 40 functions) a copy of the table where
    -- every real-island map (bit 3) is a Slumber Island instead (bit 32 on, bit 3 off). Here the table itself is so
    -- while one of them runs, and put back after.

    local SLUMBER_RULES = {
        0x21aa0f0, 0x21aa8c0, 0x21aac60, 0x21ab398, 0x21abc68, 0x21ac180, 0x21ac8a0, 0x21ad160, 0x21af980, 0x21b2214,
        0x21b3080, 0x21b6400, 0x21b6bb0, 0x21b76c0, 0x21b7b50, 0x21b80d0, 0x21b8940, 0x21b8d90, 0x21b9360, 0x21b97bc,
        0x21bd880, 0x21be1b0, 0x21c0670, 0x21c1a90, 0x21c5210, 0x21ca1e0, 0x21cc1b0, 0x21cdafc, 0x21cf570, 0x21d0a48,
        0x21d5640, 0x21d98e0, 0x21e5f70, 0x21f112c, 0x21f17b4, 0x21f1af4, 0x21f3030, 0x21f39a0, 0x21f3db0, 0x21f6fe0,
    }
    local REAL_ISLAND, SLUMBER = 8, 1 -- bit 3 of an entry's low word, bit 32 (of its high word)
    local realMaps, realOf = {}, 0 -- the real-island entries of the table at realOf
    local function realIslandMaps(attributes)
        if attributes ~= realOf or #realMaps == 0 then -- (again while none: the table may still be filling)
            realMaps, realOf = {}, attributes
            for i = 0, 255 do
                if bit32.band(mem.read("u32", attributes + i * 8), REAL_ISLAND) ~= 0 then
                    table.insert(realMaps, attributes + i * 8)
                end
            end
        end
        return realMaps
    end

    local asSlumber = game.scope()
    local function slumberly(original, ...)
        local attributes = if on("slumberTerraform") and not asSlumber:get() then ptr(game.base + ATTR_GOT) else 0
        if attributes == 0 then
            return original(...)
        end
        local maps, low, high = realIslandMaps(attributes), {}, {}
        for i, entry in maps do
            low[i], high[i] = mem.read("u32", entry), mem.read("u32", entry + 4)
            mem.write("u32", entry, bit32.band(low[i], bit32.bnot(REAL_ISLAND)))
            mem.write("u32", entry + 4, bit32.bor(high[i], SLUMBER))
        end
        local ok, result = pcall(asSlumber.with, asSlumber, true, original, ...)
        for i, entry in maps do
            mem.write("u32", entry, low[i])
            mem.write("u32", entry + 4, high[i])
        end
        if not ok then
            error(result, 0)
        end
        return result
    end
    for _, at in SLUMBER_RULES do
        -- (main.luau hooks the house decoration reasons, 0x21cdafc, as i(p): a hook of it has to be that too)
        hook(at, if at == 0x21cdafc then "i(p)" else "v()", slumberly)
    end

    -- ---- Slumber catalog + time on the D-pad -----------------------------------------------------------------------

    local INPUT, SLUMBER_KEYS = 0xed0 + 4, 0x7 -- the player's input bits 32..34 (as a u32 from bit 32)
    local said = false
    hook(0x2268cd4, "b(p)", function(original, player)
        if not on("slumberDpad") or bit32.band(mem.read("u32", player + INPUT), SLUMBER_KEYS) == 0 then
            return original(player)
        end
        local stageAt, attrs = ptr(game.base + STAGE_GOT), ptr(game.base + ATTR_GOT)
        local stage = if stageAt ~= 0 then mem.read("s16", stageAt) else -1
        if attrs == 0 or stage < 0 or stage > 0xff then
            return original(player)
        end
        local at = attrs + stage * 8 + 4
        local was = mem.read("u32", at)
        if bit32.band(was, 1) ~= 0 then -- a Slumber Island: the game's own
            return original(player)
        end
        local ok = pcall(mem.write, "u32", at, bit32.bor(was, 1))
        if not ok then
            if not said then
                said = true
                print("Slumber catalog + time: the map attributes cannot be changed here")
            end
            return original(player)
        end
        local result = original(player)
        mem.write("u32", at, was)
        return result
    end)

    return {
        slumberDpad = {
            label = "Slumber catalog + time",
            help = "Slumber Island's catalog and its time / weather screen on the D-pad.",
            get = function() return on("slumberDpad") end,
            set = function(value) state.set("slumberDpad", value) end,
        },
        trees = {
            label = "Trees anywhere",
            help = "Plant trees anywhere.",
            get = function() return on("treesAnywhere") end,
            set = function(value) state.set("treesAnywhere", value) end,
        },
        partitions = {
            label = "Partition walls outdoors",
            help = "Place partition walls outdoors.",
            get = function() return on("partitionsOutdoors") end,
            set = function(value) state.set("partitionsOutdoors", value) end,
        },
        level4 = {
            label = "Level-4 cliffs",
            help = "Reach level-4 cliffs.",
            get = function() return on("level4") end,
            set = function(value) state.set("level4", value) end,
        },
        nearTrees = {
            label = "Terraform near trees",
            help = "Experimental: build cliffs and water right next to trees and cliffs.",
            get = function() return on("nearTrees") end,
            set = function(value) state.set("nearTrees", value) end,
        },
    }
end
