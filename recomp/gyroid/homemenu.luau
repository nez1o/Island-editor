-- The build menu of the island editor (Island Editor's spawn menu and its Bridges / Inclines / Buildings tabs): Happy
-- Home Paradise's house exterior menu (scene WherearenIslandsCustomHome) with three more tabs. D-pad left opens it at
-- the cursor (on a borrowed house: the hover answers one for a moment and an X is fed in), on the Bridges tab: a pick
-- there places that bridge, incline or shop at the cursor, the menu staying open. X on a bridge or incline opens it on
-- that one's tab: a pick changes its look. This mod's romfs has the menu's tab buttons and pictures (Layout_HouseShape-
-- Icon_B / S / H) and the names (String: STR_CategoryName 1290-1292, the cells' names with how many are left).
--   0x3036870 (strip, desc)   the tab strip is built from a descriptor { count 5, entries of 0x70 }: ours has 8
--   0x340abf0 / 0x30358c0     the menu binds its tab buttons (params +0x14 = how many): 8
--   0x3033694 (button, kind)  a tab's icon: our kinds get the layout's Pattern frames 5-7
--   0x2fe5370 (bar, count)    the bar's CategoryNum animation at frame count - 1 (also 5 tabs in Happy Home Paradise)
--   0x3036ca0 (strip, -, tab) the first tab
--   0x340de50 (menu)          the grid is filled for the tab (+0x1c290): our cell counts
--   0x340d5b0 (menu, event)   a cell's picture (op 0): ours from the romfs
--   0x340b370 (menu, event)   a cell's name bubble: our tabs as the roof tab with made-up ids (61000 + ...)
--   0x340c1d0 (menu, event)   A on a cell
--   0x13f6c90 (actions)       the editor's input fill (hooked in mouse.luau): its D-pad left, the Season menu, is taken out
-- The camera stays where it was for a spawn menu (no close-up of the borrowed house).
local ui = require("@acnh/ui")
local pill = require("./pill")

return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    local base = game.base

    local HOME_TAB_DESC, ENTRY = 0x4a33ed0, 0x70
    local TAB_INDEX, GRID_COUNT, NAME_LIST = 0x1c290, 0x1c1f0, 0x1c4e0
    local ANIM_QUERY_GOT, SAFE_STRING_GOT, NONE_ITEM_GOT = 0x4ac4f00, 0x4ab2020, 0x4ab37e0
    local ICON_LOAD, CELL_FRAME, ICON_KIND = 0x3312d40, 0x340d350, 0x1b
    local BRIDGES, INCLINES, BUILDINGS, TABS = 5, 6, 7, 8
    local KINDS = { [0x7f] = BRIDGES, [0x7e] = INCLINES, [0x7d] = BUILDINGS }
    local EXTRA = { { BRIDGES, 0x7f, "1290" }, { INCLINES, 0x7e, "1291" }, { BUILDINGS, 0x7d, "1292" } }
    local CELLS = { [BRIDGES] = 8, [INCLINES] = 8, [BUILDINGS] = 10 }
    local LETTERS = { [BRIDGES] = "B", [INCLINES] = "S", [BUILDINGS] = "H" }
    local NAMES_FROM = { [BRIDGES] = 61000, [INCLINES] = 62000, [BUILDINGS] = 63000 }
    local LEFT, X_KEY, A = 0x1000, 0x4, 0x1

    local function hook(at, signature, f)
        game.hook(base + at, signature, f)
    end

    local spawn = { armed = false, mode = false, at = -10, cam = nil, body = 0 }
    ed.spawn = spawn
    local function spawnWithin(from, to)
        local d = os.clock() - spawn.at
        return d >= from and d < to
    end
    function ed.spawnBusy()
        return spawn.armed or spawn.mode
    end

    -- ---- the tab strip ---------------------------------------------------------------------------------------------

    local desc = mem.alloc(16)
    local entries = mem.alloc(TABS * ENTRY)
    local homeStrip, barDone, barDoneCount, tab0Current = 0, 0, 0, -1
    local homeMenu = 0

    local function copy(to, from, bytes) -- (in u32s: a u64 past 2^53 would come back as a text)
        for k = 0, bytes - 4, 4 do
            mem.write("u32", to + k, mem.read("u32", from + k))
        end
    end

    local function homeTabs(gameDesc) -- the game's five, then ours (copies of the roof tab with their kind and label)
        local count, from = mem.read("u64", gameDesc), ptr(gameDesc + 8)
        if count ~= 5 or from == 0 then
            return gameDesc
        end
        copy(entries, from, 5 * ENTRY)
        for _, x in EXTRA do
            local e = entries + x[1] * ENTRY
            copy(e, from + ENTRY, ENTRY)
            mem.write("u32", e + 8, x[2])
            mem.write("u64", e + 0x18, e + 0x24) -- FixedSafeString<64> at +0x10: its text in its own buffer
            for k = 0, 0x3c, 4 do
                mem.write("u32", e + 0x24 + k, 0)
            end
            for k = 1, #x[3] do
                mem.write("u8", e + 0x23 + k, string.byte(x[3], k))
            end
            mem.write("u8", e + 0x68, 1)
        end
        mem.write("u64", desc, TABS)
        mem.write("u64", desc + 8, entries)
        return desc
    end

    hook(0x3036870, "v(pp)", function(original, strip, d)
        if d == base + HOME_TAB_DESC and strip ~= 0 then
            homeStrip, barDone, tab0Current = strip, 0, -1
            if ed.map() then
                d = homeTabs(d)
            end
        end
        original(strip, d)
    end)

    local binding = game.scope()
    hook(0x340abf0, "v(pp)", function(original, menu, layout)
        if ed.map() then
            binding:with(true, original, menu, layout)
        else
            original(menu, layout)
        end
    end)
    hook(0x30358c0, "v(pp)", function(original, strip, params)
        if params ~= 0 and binding:get() and mem.read("u32", params + 0x14) == 5 then
            mem.write("u32", params + 0x14, TABS)
        end
        original(strip, params)
    end)

    -- an animation's frame: its query object { vtable, id } picks one (9 the icon's pattern, 0x14 the layout's)
    local query = mem.alloc(16)
    local function animQuery(anim, id, slot)
        mem.write("u64", query, ptr(base + ANIM_QUERY_GOT) + 0x10)
        mem.write("u32", query + 8, id)
        mem.write("u32", query + 12, 0)
        game.call(ptr(ptr(anim) + slot), "v(pp)", anim, query)
    end

    hook(0x3033694, "v(pu)", function(original, button, kind)
        original(button, kind)
        local tab = KINDS[kind]
        local anim = if tab and button ~= 0 then ptr(button + 600) else 0
        if anim == 0 or ptr(anim + 8) == 0 then
            return
        end
        local frames = ptr(anim + 24)
        animQuery(anim, 9, 0x20)
        local max = game.call(ptr(frames + 0xb0), "f(p)", ptr(anim + 8))
        animQuery(anim, 0x14, 0x18)
        game.call(ptr(frames + 0x158), "v(fp)", if tab <= max then tab else 0, ptr(anim + 8))
    end)

    local function homeBar()
        return if homeStrip ~= 0 then ptr(homeStrip + 0x20) else 0
    end

    local function barCount(bar, count, force) -- the bar laid out for <count> tabs
        if bar == 0 or bar ~= homeBar() or count < 1 or count > TABS then
            return
        end
        if not force and bar == barDone and count == barDoneCount then
            return
        end
        barDone, barDoneCount = bar, count
        local anim = ptr(bar + 0x208)
        if anim == 0 or ptr(anim + 8) == 0 then
            return
        end
        animQuery(anim, 0x14, 0x18)
        game.call(ptr(ptr(anim + 24) + 0x158), "v(fp)", count - 1, ptr(anim + 8))
    end

    local function ourBar(menu)
        if menu ~= 0 and menu + 0x1c260 == homeStrip then
            barCount(homeBar(), mem.read("u32", homeStrip + 0x28), false)
        end
    end

    hook(0x2fe5370, "v(puu)", function(original, bar, count, selected)
        original(bar, count, selected)
        barCount(bar, count, true)
    end)

    -- Our eight tabs at the game's spacing (98, as its five have) make the bar 824 wide, past the screen's right edge
    -- (its R cut off). So with ours the bar (N_Category_02) is drawn smaller around its middle (W_CategoryBase_00, at
    -- 440, 430 in it), within the menu's frame below it, as the game's menus with more tabs have smaller ones
    local BAR_SCALE, BAR_MIDDLE_X, BAR_MIDDLE_Y = 0.82, 440, 430
    local barAsBuilt = setmetatable({}, { __mode = "k" }) -- page -> N_Category_02's own place
    ui.pages.WherearenIslandsCustomHomePage.onBuilt(function(page)
        page:onUpdate(function()
            local root = page:root()
            local bar = root and root:find("N_Category_02")
            if not bar then
                return
            end
            local at = barAsBuilt[page]
            if not at then
                at = bar.translate
                barAsBuilt[page] = at
            end
            local ours = homeStrip ~= 0 and ed.map() and mem.read("u32", homeStrip + 0x28) > 5
            local s = if ours then BAR_SCALE else 1
            if math.abs(bar.scale.x - s) > 0.001 then
                bar.translate = vector.create(at.x + BAR_MIDDLE_X * (1 - s), at.y + BAR_MIDDLE_Y * (1 - s), at.z)
                bar.scale = vector.create(s, s, 0)
                bar.moved = true
            end
        end)
    end)

    -- ---- what the menu is on ---------------------------------------------------------------------------------------

    local onRecord, onKind = nil, 0 -- the bridge / incline the menu was opened on (X), its record type

    function ed.menuOn(body) -- the exterior menu read the design of this building (0 for a house)
        if spawn.armed then
            spawn.armed, spawn.mode = false, true
            print("island editor: build menu opened")
        end
        local kind = if body ~= 0 then ed.structureOf(body) else 0
        if kind ~= 0 then
            onRecord, onKind = ed.recordOf(body), kind
        else
            onRecord, onKind = nil, 0
        end
        return kind ~= 0
    end

    local function tabOpen()
        return homeMenu ~= 0 and ed.map() and mem.read("s32", homeMenu + TAB_INDEX) >= BRIDGES
    end
    function ed.menuKeepsHouse() -- a house pick in the menu is not for the house
        return spawn.mode or tabOpen() or onRecord ~= nil
    end

    local function currentLook(tab) -- the grid's index of the look of the one the menu is on, or -1
        if onRecord == nil then
            return -1
        end
        if (tab == BRIDGES and onKind == 26) or (tab == INCLINES and onKind == 27) then
            local look = ed.lookOf(onRecord)
            return if look then look - 1 else -1
        end
        return -1
    end

    hook(0x3036ca0, "v(ppu)", function(original, strip, owner, first)
        if strip ~= 0 and strip == homeStrip and ed.map() then
            if spawn.mode or spawn.armed then
                first = BRIDGES
            elseif onRecord ~= nil then
                first = if onKind == 27 then INCLINES else BRIDGES
            end
        end
        original(strip, owner, first)
    end)

    hook(0x340b120, "v(pp)", function(original, menu, arg)
        if menu ~= 0 and ed.map() then
            homeMenu = menu
            ourBar(menu)
        end
        original(menu, arg)
    end)

    -- ---- the grid --------------------------------------------------------------------------------------------------

    local function fill(menu)
        ourBar(menu)
        local tab = mem.read("s32", menu + TAB_INDEX)
        if CELLS[tab] then
            mem.write("u32", menu + GRID_COUNT, CELLS[tab])
        end
        -- the current look (the card with the tick) and where the cursor starts: the grid reads tab 0's current item,
        -- so on our tabs that holds ours, and its own value again on the game's tabs
        local tab0 = menu + 0x1c1f4
        if tab >= BRIDGES then
            local now = math.max(currentLook(tab), 0)
            if tab0Current < 0 then
                tab0Current = mem.read("s32", tab0)
            end
            mem.write("s32", tab0, now)
            mem.write("s32", menu + 0x1c254, now)
            mem.write("s32", menu + 0x1c258, now)
        elseif tab0Current >= 0 then
            mem.write("s32", tab0, tab0Current)
            tab0Current = -1
        end
    end

    hook(0x340de50, "v(p)", function(original, menu)
        if menu ~= 0 and ed.map() then
            fill(menu)
        end
        original(menu)
    end)

    local names = {} -- "B0" ... as C strings
    local function nameOf(tab, i)
        local key = `{LETTERS[tab]}{i % 10}`
        if not names[key] then
            local at = mem.alloc(4)
            mem.write("u8", at, string.byte(key, 1))
            mem.write("u8", at + 1, string.byte(key, 2))
            mem.write("u8", at + 2, 0)
            names[key] = at
        end
        return names[key]
    end
    local safeString = mem.alloc(16)

    hook(0x340d5b0, "v(pp)", function(original, menu, event)
        if menu == 0 or event == 0 or not ed.map() then
            return original(menu, event)
        end
        ourBar(menu)
        local tab = mem.read("s32", menu + TAB_INDEX)
        if tab < BRIDGES or mem.read("s32", event) ~= 0 then
            return original(menu, event)
        end
        local cell = mem.read("u32", event + 4)
        local idx = mem.read("s32", ptr(event + 16) + 0xc) + cell
        local slot = -1
        if idx >= 0 and idx < mem.read("s32", menu + GRID_COUNT) then
            for k = 0, 0x10d do -- the menu's 270 picture slots (+0x2a0, 0x1a8 each): a free one
                local s = menu + 0x2a0 + k * 0x1a8
                if mem.read("s32", s + 0x1a0) == 0 and bit32.band(mem.read("u8", s + 0x18), 2) == 0 then
                    mem.write("u64", safeString, ptr(base + SAFE_STRING_GOT) + 0x10)
                    mem.write("u64", safeString + 8, nameOf(tab, idx))
                    game.call(base + ICON_LOAD, "v(pppu)", s, safeString, ptr(base + NONE_ITEM_GOT), ICON_KIND)
                    slot = k
                    break
                end
            end
        end
        game.call(base + CELL_FRAME, "v(fpu)", 0, menu, idx)
        local n = mem.read("u32", menu + 0x238)
        local entry = ptr(menu + 0x240) + (if cell < n then cell else 0) * 0x20
        if mem.read("s32", entry + 8) ~= slot then
            mem.write("s32", entry + 8, slot)
            if slot ~= -1 then
                mem.write("s32", entry + 0x18, 1)
            end
        end
    end)

    local ids = mem.alloc(32)
    hook(0x340b370, "v(pp)", function(original, menu, event)
        local tab = if menu ~= 0 and ed.map() then mem.read("u32", menu + TAB_INDEX) else 0
        if not CELLS[tab] then
            return original(menu, event)
        end
        local count, list = mem.read("u32", menu + NAME_LIST), mem.read("u64", menu + NAME_LIST + 8)
        local left = math.clamp(ed.spacesLeft(), 0, 47)
        for i = 0, CELLS[tab] - 1 do
            mem.write("u16", ids + i * 2, NAMES_FROM[tab] + i * 50 + left)
        end
        mem.write("u32", menu + TAB_INDEX, 1)
        mem.write("u32", menu + NAME_LIST, CELLS[tab])
        mem.write("u64", menu + NAME_LIST + 8, ids)
        local ok, problem = pcall(original, menu, event)
        mem.write("u32", menu + TAB_INDEX, tab)
        mem.write("u32", menu + NAME_LIST, count)
        mem.write("u64", menu + NAME_LIST + 8, list)
        if not ok then
            error(problem, 0)
        end
    end)

    -- ---- A on a cell -----------------------------------------------------------------------------------------------

    local refill = 0 -- a menu whose grid is filled again next frame (the tick goes to the new look)

    local function s32(v) -- a u32 as s32
        return if v >= 0x80000000 then v - 0x100000000 else v
    end

    local function pickedIndex(menu, event) -- the game's own index math of the cell pressed, or -1
        local owner = ptr(menu + 0x220)
        local list = if owner ~= 0 then ptr(owner + 0x578) else 0
        if list == 0 then
            return -1
        end
        local cell, n, cells = ptr(event + 8), mem.read("s32", list + 0x208), ptr(list + 0x210)
        local slot = -1
        for i = 0, n - 1 do
            if cells ~= 0 and ptr(cells + i * 8) == cell then
                slot = i
                break
            end
        end
        if slot < 0 then
            return -1
        end
        local cols = mem.read("s32", list + 0x2e8)
        local top = mem.read("s32", list + 0x430) - mem.read("s32", list + 0x438)
        local row = if cols ~= 0 then slot // cols else 0
        if bit32.band(mem.read("u8", list + 1000), 2) == 0 then
            top += row
        else
            local lim = mem.read("u32", list + 0x434)
            local adj = if s32(lim) < top then -(lim + 1) else 0
            if top < 0 then
                adj = s32(lim + 1)
            end
            local i3 = top + row + adj
            local wrap = mem.read("s32", list + 0x3d0)
            local i4 = if wrap <= i3 then wrap else 0
            if i3 > -1 then
                wrap = -i4
            end
            top = wrap + i3
        end
        local idx = top * cols - row * cols + slot
        if idx < 0 or idx >= mem.read("s32", list + 0x3cc) then
            return -1
        end
        return idx
    end

    hook(0x340c1d0, "v(pp)", function(original, menu, event)
        local tab = if menu ~= 0 and event ~= 0 and ed.map() then mem.read("s32", menu + TAB_INDEX) else -1
        if tab >= BRIDGES then
            local idx = pickedIndex(menu, event)
            if spawn.mode or (onRecord == nil and spawnWithin(0, 10)) then -- a spawn menu: placed at the cursor now
                if idx >= 0 then
                    ed.later(function()
                        ed.place(tab - BRIDGES + 1, idx + 1)
                    end)
                end
            elseif tab == BUILDINGS then
                ed.later(function() pill("D-pad left opens this menu to place one") end)
            elseif idx >= 0 and onRecord ~= nil and onKind == (if tab == BRIDGES then 26 else 27) then
                local record = onRecord
                ed.later(function()
                    ed.applyLook(record, idx + 1)
                    refill = menu
                end)
            elseif idx >= 0 then
                ed.later(function()
                    pill(`Point at a{if tab == BRIDGES then " bridge" else "n incline"} and press X to change it`)
                end)
            end
        end
        original(menu, event)
    end)

    -- ---- the camera stays for a spawn menu --------------------------------------------------------------------------

    local camera, zoom, offset = 0, nil, nil
    -- the editor camera's zoom (a blend of presets, a Vec3 back): kept as it was before the menu
    hook(0x7cfa20, "V(pp)", function(original, owner, params)
        local ours = owner ~= 0 and params ~= 0 and ed.turnCamera ~= nil and ed.layout() ~= 0 and ed.map()
        if ours then
            ed.turnCamera(ptr(owner + 8)) -- its turn (camera.luau), just before this reads it
        end
        local v = original(owner, params)
        if ours and not ed.spawnBusy() then
            ed.shapeCamera(params) -- its zoom and angle (camera.luau), in what this filled
        end
        if owner == 0 or not ed.map() then
            return v
        end
        camera = ptr(owner + 8)
        if ed.spawnBusy() then
            return zoom or v
        end
        zoom = v
        return v
    end)
    -- its point: the look-at plus an offset (*(camera + 8) + 0x30920), which the menu's close-up changes
    hook(0x7d10d4, "v(pp)", function(original, cam, out)
        original(cam, out)
        if cam == 0 or out == 0 or not ed.map() then
            return
        end
        local inner = ptr(cam + 8)
        if inner == 0 then
            return
        end
        local off = readVec(inner + 0x30920)
        if ed.spawnBusy() then
            if offset then
                writeVec(out, readVec(out) + offset - off)
            end
            return
        end
        offset = off
    end)
    -- the menu's close-up: the camera's state machine (+0x408) to its demo state (0x22)
    hook(0x3dbb160, "v(pu)", function(original, machine, to)
        if to == 0x22 and camera ~= 0 and machine == camera + 0x408 and ed.spawnBusy() and ed.map() then
            return
        end
        original(machine, to)
    end)

    function ed.spawnCamera() -- where the camera looks while a spawn menu opens or is open, else nil
        if spawn.armed and not spawnWithin(0, 0.8) then
            spawn.armed, spawn.body = false, 0 -- no menu came of it
            print("island editor: build menu did not open")
        end
        if not ed.spawnBusy() then
            return nil
        end
        local c = ed.cursor()
        if spawn.mode and c and spawn.cam then
            local dx, dz = c.x - spawn.cam.x, c.z - spawn.cam.z
            if dx * dx + dz * dz > 144 then -- the cursor moves again: the menu is closed
                spawn.mode, spawn.body = false, 0
                return nil
            end
        end
        return spawn.cam
    end

    -- ---- the buttons -----------------------------------------------------------------------------------------------

    function ed.openSpawn()
        spawn.at, spawn.armed, spawn.mode, spawn.cam = os.clock(), true, false, ed.cursor()
        ed.feed(X_KEY, 0.06, 0.11) -- the editor opens its menu on the (borrowed) house under the cursor
    end

    -- The editor's own D-pad left is Happy Home Paradise's Season menu: its action 0x26, a bit of the actions held
    -- (layout +0x5dc) and just pressed (+0x5e4). The press is hidden from the game below, but the game reads the
    -- controller on another thread and could have it first. So the action never reaches the editor (stopping its mode
    -- alone left the menu coming up); a press that came to it only opens the build menu from here.
    local HELD, PRESSED, SEASON = 0x5dc + 4, 0x5e4 + 4, bit32.lshift(1, 0x26 - 32)
    local MODE, FLOOR, CEILING = 0x378, 3, 5 -- the editor's mode: 3-5 its cursor, others its menus
    function ed.takeSeason(l) -- just after the editor's input fill
        if l == 0 or not ed.map() then
            return
        end
        local pressed, held = mem.read("u32", l + PRESSED), mem.read("u32", l + HELD)
        if not bit32.btest(bit32.bor(pressed, held), SEASON) then
            return
        end
        mem.write("u32", l + PRESSED, bit32.band(pressed, bit32.bnot(SEASON)))
        mem.write("u32", l + HELD, bit32.band(held, bit32.bnot(SEASON)))
        local mode = mem.read("s32", l + MODE)
        if not bit32.btest(pressed, SEASON) or spawnWithin(0, 0.4) or ed.spawnBusy() then
            return
        end
        local opens = mode >= FLOOR and mode <= CEILING and ed.editState() == 0 and not ed.busy()
        print(`island editor: D-pad left came through the game (mode {mode}, {ed.whyBusy()}){if opens then "" else ": left"}`)
        if opens then
            ed.forgetMenus() -- (none is over the editor in this mode)
            ed.openSpawn()
        end
    end

    ed.onPad(function(pressed, held)
        local cursor = ed.cursorMode()
        if cursor and spawn.mode and spawnWithin(0.3, math.huge) then
            spawn.mode, spawn.body = false, 0
        end
        ed.menuOpen = ed.spawnBusy()
        if not cursor or not ed.idle() or bit32.btest(held, A) then
            return 0
        end
        if bit32.btest(pressed, LEFT) and not spawnWithin(0, 0.4) then
            ed.openSpawn()
            ed.swallow(LEFT) -- until let go: held on, the game would take it (its Season menu)
            return LEFT
        end
        if bit32.btest(pressed, X_KEY) and not bit32.btest(held, 0x40) then -- (with L: camera.luau)
            local body = ed.hoveredBody()
            if body ~= 0 and ed.structureOf(body) == 0 and not ed.hasExterior(body) then
                ed.later(function() pill("Only houses have an exterior to change") end)
                ed.swallow(X_KEY)
                return X_KEY
            end
        end
        return 0
    end)

    -- the house borrowed for a spawn menu: any house of the island (not a bridge, incline or placed shop)
    function ed.spawnHouse()
        if spawn.body ~= 0 and table.find(ed.bodies(), spawn.body) then -- still there (a vtable test can't tell)
            return spawn.body
        end
        local found, other = 0, 0
        for _, a in ed.bodies() do
            if ed.structureOf(a) == 0 and ed.removableOf(a) == 0 then
                if ed.hasExterior(a) then
                    found = a
                    break
                elseif other == 0 then
                    other = a
                end
            end
        end
        spawn.body = if found ~= 0 then found else other
        return spawn.body
    end

    function ed.spawning() -- the hover answers the borrowed house (just after D-pad left)
        return spawn.armed and spawnWithin(0, 0.3)
    end

    function ed.borrowed(body)
        return body ~= 0 and body == spawn.body and ed.spawnBusy()
    end

    game.onFrame(function()
        if refill ~= 0 then
            local m = refill
            refill = 0
            if m == homeMenu and ed.map() and mem.read("s32", m + TAB_INDEX) >= BRIDGES then
                game.call(base + 0x340de50, "v(p)", m)
            end
        end
        if homeMenu ~= 0 and not ed.map() then
            homeMenu = 0
        end
    end)
end
