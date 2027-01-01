-- Island editor (Island Editor's island_editor): Happy Home Paradise's outdoor editor on your island, from its own
-- NookPhone app. The cursor goes over the whole island and the camera follows it; items go anywhere. Buildings are
-- grabbed and moved like furniture and X on a house changes its exterior (buildings.luau); D-pad left opens the build
-- menu, the game's exterior menu with Bridges / Inclines / Buildings tabs: placed at the cursor, X on a bridge or incline
-- changes its look (homemenu.luau); Y removes
-- a bridge, incline or extra shop, ZL / ZR turn and resize one you placed (structures.luau); D-pad down switches
-- terraforming on (editterra.luau). B finishes and puts you where the cursor is. Needs Happy Home Paradise. ACNH 3.0.3.
--
-- This file: opening and closing, the cursor and the camera, the controller (the game's read of the controllers,
-- 0x37ab1b0: what the editor's own presses use is hidden from the game), the editor cursor's effects and sounds, and
-- `ed`, what the other files share.
local acnh = require("@acnh")
local ui = require("@acnh/ui")

return function(state)
    local STAGE_GOT, PLAY_MODE_GOT, HHP_PLAY_MODE, MAIN_FIELD = 0x4ab6298, 0x4ac3a80, 0xe820ff3d, 1
    local MODE_GLOBAL = 0x54c04a0 -- the other play mode the editor's hover reads (+0x38)
    local LAYOUT_VTABLE, CURSOR = 0x48a6a48, 0xa3c -- FtrEditLayout; its cursor (Vec3f), copied at the others
    local CURSOR_COPIES = { 0xa30, 0xa3c, 0xa48, 0xf10 }
    local PLAYER_POS, SAVED_POS, POS_REQUEST = 0x29a0, 0xba4, 0x4c8 -- player actor: position, saved one, request
    local CONTROLLED_BY = 0x178 -- of a player actor: 0 is this console's own
    local MIN_X, MIN_Z, MAX_X, MAX_Z = 10, 10, 1430, 1270 -- the edit area
    local ISLAND_MIN_X, ISLAND_MIN_Z, ISLAND_MAX_X, ISLAND_MAX_Z = 160, 160, 1280, 1120
    local UI_MGR, UI_REQUEST, EXTERIOR_EDIT = 0x55b6f18, 0x2df7b98, 0x6f -- (mgr, scene, { player index byte }, 0)
    local MISC_PARAMS, STICK_RANGE, STICK_SPECIAL, SPEED = 0x13c9440, 0x160, 0x198, 1.25 -- cursor: 1.25x faster
    local GROUND_HEIGHT = 0x15e026c -- (unused, pos*, out attr*, flags) -> y
    -- the controllers: device +0x58, 9 blocks of 0xe98 (players 1-8, handheld), each 16 samples of 0x28 (+8 buttons,
    -- +0x10 / +0x18 the sticks), the newest first
    local NPAD_CALC, BLOCKS, BLOCK, SAMPLES, SAMPLE = 0x37ab1b0, 9, 0xe98, 16, 0x28
    -- the editor's hover, each frame in cursor mode, and the lookup just before its building check
    local HOVER, HOVER_PICK = 0x13cef20, 0x13cb958
    local XLINK_SEARCH, XLINK_EMIT, XLINK_QUERY_GOT = 0x3af5ec0, 0x3af47b0, 0x4acadf8
    local EDIT_KEYWORDS, EDIT_KEYWORD_COUNT = 0x4a4c328, 37
    local ACTOR_MGR, DELETE, BODY_VT = 0x4b93e08, 0x5fb3d0, 0x499b1a0
    local SAVE_ROOT, BUILDINGS_VIEW, LAND, FIELD_MGR = 0x5474040, 0x116cc0, 0x509d040, 0x5535578
    local BUILDING_SPAWN, SPAWNER = 0x2975a38, 0x1e08 -- (spawner, record, index) -> body handle
    local RECORD_VT_GOT, RECORD_VT2_GOT, BUILDING_KINDS_GOT = 0x4ac4608, 0x4ab2010, 0x4ab5008

    local ed = { state = state }
    state.ed = ed

    local function ptr(at) -- (a value past 2^53 comes as a string: no address, 0)
        local v = if at == 0 then 0 else mem.read("u64", at)
        return if type(v) == "number" then v else 0
    end

    local function readVec(at)
        return vector.create(mem.read("f32", at), mem.read("f32", at + 4), mem.read("f32", at + 8))
    end

    local function writeVec(at, v)
        mem.write("f32", at, v.x)
        mem.write("f32", at + 4, v.y)
        mem.write("f32", at + 8, v.z)
    end

    ed.ptr, ed.readVec, ed.writeVec = ptr, readVec, writeVec

    -- ---- where we are ------------------------------------------------------------------------------------------------

    local swapped = nil -- play modes made Happy Home Paradise's for the editor's building check: { { at, value } }

    local stageAt = 0
    local function stage() -- the main island, not Happy Home Paradise's own play
        if stageAt == 0 then -- (its place, which stays; asked many times a frame)
            stageAt = ptr(game.base + STAGE_GOT)
        end
        if stageAt == 0 or mem.read("s16", stageAt) ~= MAIN_FIELD then
            return false
        end
        if swapped then
            return true
        end
        local mode = ptr(game.base + PLAY_MODE_GOT)
        return mode == 0 or mem.read("u32", mode + 0x38) ~= HHP_PLAY_MODE
    end

    local function editorMap() -- switched on, on the main island
        return state.on("islandEditor") and stage()
    end

    ed.stage, ed.map = stage, editorMap

    function ed.playModeHash() -- the real one, also while swapped
        local mode = ptr(game.base + PLAY_MODE_GOT)
        if mode == 0 then
            return 0
        end
        for _, s in swapped or {} do
            if s[1] == mode + 0x38 then
                return s[2]
            end
        end
        return mem.read("u32", mode + 0x38)
    end

    -- what the controller's hook decides is done on the game's frame (the spawner, the screens, the sounds)
    local laterQueue = {}
    function ed.later(f)
        table.insert(laterQueue, f)
    end

    local layout, player = 0, 0
    local cursorToPlayer, opening, warpArmed, closing, pending = false, false, false, false, false
    local warpX, warpZ = 0, 0
    local stickDefault = nil
    local request = mem.alloc(32) -- { u8 player index, pad, u64[3] }
    local position = mem.alloc(16)
    local frame = 0

    local function live(l)
        return l ~= 0 and mem.read("u64", l) == game.base + LAYOUT_VTABLE
    end

    -- the editor is up: its UI sequence runs (its layout object stays as it was after it closes, and the closing warp
    -- comes after the sequence has gone: that still goes by live())
    local editing, editorSequence = false, nil
    local function editorUp()
        return editing and live(layout)
    end

    function ed.layout()
        return if editorUp() then layout else 0
    end

    function ed.cursor()
        return if editorUp() then readVec(layout + CURSOR) else nil
    end

    function ed.player()
        return player
    end

    function ed.groundAt(x, z)
        writeVec(position, vector.create(x, 0, z))
        return game.call(game.base + GROUND_HEIGHT, "f(fppl)", 0, position, 0, 0)
    end

    -- the editor is in its cursor mode (its hover runs each frame there, not while one of its menus is open)
    local cursorAt = -10
    function ed.cursorMode()
        return editorUp() and os.clock() - cursorAt < 0.15
    end

    -- our own menus and modes: the build menu, terraforming, the camera's panel (camera.luau), the help guide
    -- (guide.luau), a villager carried (villagers.luau)
    ed.menuOpen, ed.tfMode, ed.cameraOpen, ed.guideOpen, ed.villagerHeld = false, false, false, false, false
    function ed.busy()
        return ed.menuOpen or ed.tfMode or ed.cameraOpen or ed.guideOpen or ed.villagerHeld
    end

    -- Our buttons go only with the editor's plain cursor. Its hover also runs with its fence tool (+, state +0x3c0 =
    -- 0x10), while it holds something (1 pressed, 4 held) and with its item list over it (D-pad right): the game's
    -- menus over it are the UI sequences that open after its own
    local EDIT_STATE, CURSOR_STATE, FENCE_STATE = 0x3c0, 0, 0x10
    local OWN_SEQUENCES = { cCommonWipe = true, cWherearenExteriorEdit = true, InteriorGuideSeq = true,
        ModScreenSeq = true } -- (ModScreenSeq: our build menu and toasts, by the modkit)
    local menusOver = {} -- sequence address -> its name
    ui.onSequence(function(sequence, name)
        if not sequence then
            return
        end
        if name == "cWherearenExteriorEdit" then
            editing, editorSequence = true, sequence._address
            table.clear(menusOver)
        elseif editorUp() and not OWN_SEQUENCES[name] then
            menusOver[sequence._address] = name
        end
    end)
    acnh.types.SequenceBase.baseOnDeactivated:after(function(sequence)
        if not sequence then
            return
        end
        local at = sequence._address
        if at == editorSequence then
            editing, editorSequence = false, nil
            table.clear(menusOver)
        elseif menusOver[at] then
            menusOver[at] = nil
        end
    end)
    -- The editor's wipe (InteriorWipePage, layout WipeInteriorWherearenIslands): eight red columns slide over the
    -- picture and away, then rest 1192 above or below its middle, just past a 16:9 picture's edge, and are still drawn:
    -- a taller window showed them as a red band. Each is hidden while it rests.
    local REST = 1191
    local PANE_Y = 0x34 -- a pane's height (its place is at +0x30), read each frame
    local wipes = {} -- page -> its columns (or false until its panes are there)
    local used = {} -- those that have moved: there are five, one is ever used, and the others lie over the middle
    ui.pages.InteriorWipePage.onBuilt(function(page)
        wipes[page] = false
        page:onUpdate(function()
            ed.restWipes()
        end)
    end)
    acnh.types.ViewPage.destroy:after(function(view)
        for page in wipes do
            if page.view._address == view._address then
                wipes[page], used[page] = nil, nil
            end
        end
    end)
    function ed.restWipes()
        for page, columns in wipes do
            if not columns then
                local root = page:root()
                local found = {}
                for i = 0, 7 do
                    local pane = root and root:find(`P_Base_0{i}`)
                    if not pane then
                        found = nil
                        break
                    end
                    found[i + 1] = { pane = pane, hidden = false, y = pane._address + PANE_Y }
                end
                columns = found or false
                wipes[page] = columns
            end
            if columns and not used[page] then
                used[page] = mem.read("f32", columns[1].y) ~= 0 or nil
            end
            for _, column in if used[page] then columns else {} do
                local resting = math.abs(mem.read("f32", column.y)) >= REST
                if resting and not column.hidden and column.pane.visible then
                    column.pane.visible, column.hidden = false, true
                elseif not resting and column.hidden then
                    column.pane.visible, column.hidden = true, false
                end
            end
        end
    end
    game.onFrame(ed.restWipes)
    function ed.curtain() -- how far its columns are from the middle: 0 it covers all, REST it is open (or there is none)
        local least = REST
        for page in used do
            for _, column in wipes[page] or {} do
                least = math.min(least, math.abs(mem.read("f32", column.y)))
            end
        end
        return least
    end

    -- The client's theme that Happy Home Paradise's designing shows at the bottom left (WherearenThemeForCatalogLikePage,
    -- layout StorageInteriorWherearenIslandsTheme: its name over a zigzag band, "Construction Job Site" here): none on
    -- the island
    ui.pages.WherearenThemeForCatalogLikePage.onBuilt(function(page)
        page:onUpdate(function()
            local root = page:root()
            local holder = root and root.rootPane
            local pane = holder and holder.pane
            if pane then
                local show = not editorMap()
                if pane.visible ~= show then
                    pane.visible = show
                end
            end
        end)
    end)

    function ed.editState()
        return if editorUp() then mem.read("u32", layout + EDIT_STATE) else -1
    end
    function ed.idle()
        return ed.cursorMode() and not ed.busy() and ed.editState() == CURSOR_STATE and next(menusOver) == nil
    end

    function ed.fenceTool() -- its fence tool, ready to build
        return ed.cursorMode() and not ed.busy() and ed.editState() == FENCE_STATE and next(menusOver) == nil
    end

    function ed.menuOver() -- one of the game's menus is over the editor (its item list)
        return next(menusOver) ~= nil
    end

    function ed.forgetMenus()
        table.clear(menusOver)
    end
    function ed.whyBusy() -- what keeps ed.idle() from being true, for the log
        local why = { `state {ed.editState()}` }
        if not ed.cursorMode() then
            table.insert(why, "no hover")
        end
        for name, is in { menu = ed.menuOpen, terraforming = ed.tfMode, panel = ed.cameraOpen, guide = ed.guideOpen } do
            if is then
                table.insert(why, name)
            end
        end
        for _, name in menusOver do
            table.insert(why, `{name} over it`)
        end
        return table.concat(why, ", ")
    end

    -- ---- actors and the island's building records ----------------------------------------------------------------

    local function actorTable()
        local mgr = ptr(game.base + ACTOR_MGR)
        return if mgr ~= 0 then ptr(mgr + 0x1c0) else 0
    end

    function ed.actors(f) -- each live actor; f returning true stops
        local tab = actorTable()
        local arr = if tab ~= 0 then ptr(tab + 8) else 0
        if arr == 0 then
            return
        end
        for i = 0, math.min(mem.read("u32", tab), 0x1000) - 1 do
            local a = mem.read("u64", arr + i * 8)
            if a ~= 0 and bit32.band(mem.read("u32", a + 0x248), 2) == 0 and f(a) then
                return
            end
        end
    end

    function ed.lookingAt() -- where furniture is looked after: at the editor's cursor, or the player, or nil
        if editorUp() then
            return readVec(layout + CURSOR)
        end
        return if player ~= 0 then readVec(player + PLAYER_POS) else nil
    end

    function ed.actorOf(h) -- the live actor of a handle, or 0
        local tab = if h ~= 0 then actorTable() else 0
        local arr = if tab ~= 0 then ptr(tab + 8) else 0
        local i = bit32.rshift(h, 20)
        if arr == 0 or i >= mem.read("u32", tab) then
            return 0
        end
        local a = mem.read("u64", arr + i * 8)
        if a == 0 or bit32.band(mem.read("u32", a + 0x248), 2) ~= 0 or mem.read("u32", a + 0x230) ~= h then
            return 0
        end
        return a
    end

    function ed.handle(a)
        return mem.read("u32", a + 0x230)
    end

    function ed.vt(a)
        return mem.read("u64", a) - game.base
    end

    function ed.delete(a)
        game.call(game.base + DELETE, "v(p)", a)
    end

    -- The building bodies (houses, shops, bridges, inclines). Looking through every actor each frame was felt on a
    -- Switch: those known are checked each frame, and the rest of the actors are looked through a part a frame, all of
    -- them while something is being built (ed.spawnRecord).
    local PARTS_OF, BUILT_FOR = 8, 4 -- this port's own choices: frames to look through all; seconds after a building's start
    local bodies, bodiesFrame = {}, -1
    local places, order = {}, {} -- the actors' array: index -> a body there; those indices in order
    local bodyTable, bodyPart, builtAt = 0, 0, -10
    function ed.building() -- something was built just now
        return os.clock() - builtAt < BUILT_FOR
    end
    function ed.bodies()
        if bodiesFrame ~= frame then
            bodiesFrame = frame
            table.clear(bodies)
            local tab = actorTable()
            local arr = if tab ~= 0 then ptr(tab + 8) else 0
            if arr == 0 then
                table.clear(places)
                table.clear(order)
                bodyTable = 0
                return bodies
            end
            local want = game.base + BODY_VT
            local count = math.min(mem.read("u32", tab), 0x1000)
            local first, step = 0, 1
            if arr == bodyTable and not ed.building() then
                bodyPart = (bodyPart + 1) % PARTS_OF
                first, step = bodyPart, PARTS_OF
            else
                table.clear(places)
                table.clear(order)
                bodyTable = arr
            end
            local more = false
            for i = first, count - 1, step do
                local a = mem.read("u64", arr + i * 8)
                if a ~= 0 and mem.read("u64", a) == want then
                    if not places[i] then
                        table.insert(order, i)
                        more = true
                    end
                    places[i] = a
                end
            end
            if more then
                table.sort(order)
            end
            for k = #order, 1, -1 do
                local i = order[k]
                if not (i < count and mem.read("u64", arr + i * 8) == places[i] and mem.read("u64", places[i]) == want) then
                    places[i] = nil
                    table.remove(order, k)
                end
            end
            for _, i in order do
                local a = places[i]
                if bit32.band(mem.read("u32", a + 0x248), 2) == 0 then
                    table.insert(bodies, a)
                end
            end
        end
        return bodies
    end

    local function saveMain() -- the main save's data (+0x70) and its save object
        local d = ptr(game.base + SAVE_ROOT)
        if d == 0 or bit32.band(mem.read("u8", d + 0x453), 1) ~= 0 then
            return 0, 0
        end
        local x = ptr(ptr(d + 0x10))
        local data = if x ~= 0 then ptr(x + 0x20) else 0
        return (if data ~= 0 then data + 0x70 else 0), x
    end
    ed.saveMain = saveMain

    function ed.saveView(view)
        return ptr(view + 8) + mem.read("u64", view + 0x10)
    end

    -- the 47 building records of the island (0x14 bytes: u16 type, x, z (5-unit cells), rotation, look id)
    local recordsAt, recordsFrame = nil, -1
    function ed.records()
        if recordsFrame ~= frame then
            recordsFrame = frame
            local S = saveMain()
            local r = if S ~= 0 then ed.saveView(S + BUILDINGS_VIEW) else 0
            recordsAt = if r ~= 0 then r else nil
            -- (a visitor's console has no save of the island: the list of its buildings, laid out the same way)
            if S == 0 and ed.stage() then
                local first = ed.landEntry(0)
                if first ~= 0 and ed.landEntry(1) - first == 0x14 and ed.landEntry(46) - first == 46 * 0x14 then
                    recordsAt = first
                end
            end
        end
        return recordsAt
    end

    -- The save object holds the live main.dat image (+0x10) and two more (+0x18, and +0x8 -> +0x250) that saving and
    -- the end of the day write from: the building list is copied into both after each change, else a change came back
    -- after a reload. A copy is used only while its first 16 bytes are the live image's.
    function ed.syncSaveCopies()
        local S, x = saveMain()
        if S == 0 then
            return
        end
        local view = S + BUILDINGS_VIEW
        local live, off = ptr(view + 8), mem.read("u64", view + 0x10)
        if live == 0 or live ~= ptr(x + 0x10) then
            return
        end
        local inl = ptr(x + 8)
        for _, c in { ptr(x + 0x18), if inl ~= 0 then inl + 0x250 else 0 } do
            if c ~= 0 and c ~= live and mem.read("u64", c) == mem.read("u64", live)
                and mem.read("u64", c + 8) == mem.read("u64", live + 8) then
                mem.copy(c + off, live + off, 47 * 0x14)
            end
        end
    end

    -- The island's building list keeps its own copy of the records (what the game saves from): entry i is
    -- accessor->vt[0x20](accessor, i) + accessor[1], the accessor from the holder at list + 0x10
    function ed.landEntry(idx)
        local land = ptr(game.base + LAND)
        local island = if land ~= 0 then ptr(land + 0x38) else 0
        local list = if island ~= 0 then ptr(island + 0x150) else 0
        if list == 0 then
            return 0
        end
        local holder = list + 0x10
        local acc = game.call(ptr(ptr(holder)), "p(p)", holder)
        if acc == 0 then
            return 0
        end
        local vt = ptr(acc)
        if idx >= game.call(ptr(vt + 0x18), "u(p)", acc) then
            return 0
        end
        return ptr(acc + 8) + game.call(ptr(vt + 0x20), "l(pu)", acc, idx)
    end

    -- A building record for the island's spawner, from the list's entry as 0x1260490 makes it (returned through x8,
    -- which a call from here can't give): vtable, u8 +7, the type's kind (a sorted table of { u16 type, u32 kind }),
    -- second vtable, x, z, rotation, look id
    local record = mem.alloc(0x40)
    local function makeRecord(entry)
        for k = 0, 0x38, 8 do
            mem.write("u64", record + k, 0)
        end
        mem.write("u64", record, ptr(game.base + RECORD_VT_GOT) + 0x10)
        mem.write("u8", record + 8, mem.read("u8", entry + 7))
        local kind, value = mem.read("u16", entry), 0
        local kinds = ptr(ptr(game.base + BUILDING_KINDS_GOT))
        if kinds ~= 0 then
            local arr = ptr(kinds + 0x1e00)
            for i = 0, mem.read("u32", kinds + 0x1df8) - 1 do
                if mem.read("u16", arr + i * 8) == kind then
                    value = mem.read("u32", arr + i * 8 + 4)
                    break
                end
            end
        end
        mem.write("u32", record + 0xc, value)
        mem.write("u64", record + 0x10, ptr(game.base + RECORD_VT2_GOT) + 0x10)
        mem.write("s32", record + 0x18, mem.read("s16", entry + 2))
        mem.write("s32", record + 0x1c, mem.read("s16", entry + 4))
        mem.write("s32", record + 0x20, mem.read("s8", entry + 6))
        mem.write("u16", record + 0x24, mem.read("u16", entry + 8))
        return record
    end

    -- The island's building spawner builds record <idx>'s actors, as at the island's load: the new body's handle
    -- (not always one that resolves), or nil without a building list
    function ed.spawnRecord(idx)
        local field = ptr(game.base + FIELD_MGR)
        local entry = ed.landEntry(idx)
        if field == 0 or entry == 0 then
            print("island editor: no building list")
            return nil
        end
        builtAt = os.clock()
        return game.call(game.base + BUILDING_SPAWN, "u(ppu)", field + SPAWNER, makeRecord(entry), idx)
    end

    -- ---- the controller ----------------------------------------------------------------------------------------------
    -- f(pressed, held) each read, buttons as the Switch's (A 0, B 1, X 2, Y 3, left / right stick pressed 4 / 5, L 6,
    -- R 7, ZL 8, ZR 9, + 10, - 11, D-pad left 12 / up 13 / right 14 / down 15, left stick 16-19): the buttons to hide
    -- from the game, or true for all of them and the sticks
    local handlers, padHeld, swallowed = {}, 0, 0
    function ed.onPad(f)
        table.insert(handlers, f)
    end

    -- the right stick's left / right and up / down (-32767..32767, the controller pushed furthest) while the editor is
    -- up, for the camera's turning and zoom (camera.luau); its left / right is kept from the game while Gyroid turns
    local turnStick, zoomStick, moveStick, turnHidden = 0, 0, 0, false
    function ed.turnStick()
        return turnStick
    end
    function ed.moveStick() -- the left stick, how far it is pushed (0..32767)
        return moveStick
    end
    function ed.zoomStick()
        return zoomStick
    end
    function ed.hideTurnStick(yes)
        turnHidden = yes
    end

    -- buttons hidden until they are let go (held as a menu or a mode ends: the game would take them as new presses)
    function ed.swallow(mask)
        swallowed = bit32.bor(swallowed, mask)
    end

    -- buttons the mouse holds (mouse.luau): read as held by the game and by Gyroid's own handlers alike
    local mouseMask = 0
    function ed.mouseButtons(mask)
        mouseMask = mask
    end

    -- buttons the game reads as held from `from` to `to` seconds on (as if pressed then), and not before 2 reads nor
    -- for fewer than 2 (should frames be slow)
    local feeds = {}
    function ed.feed(mask, from, to)
        local now = os.clock()
        table.insert(feeds, { mask = mask, from = now + from, to = now + to, wait = 2, hold = 2 })
    end

    -- What was added to the samples is taken out again before the next read: the game leaves those of a controller that
    -- isn't there as they are, and a button added there was one held, and pressed again, from then on (L, over and over)
    local added = {} -- a sample's buttons (address) -> those added
    game.hook(game.base + NPAD_CALC, "v(plllllll)", function(original, device, ...)
        if next(added) then
            for at, bits in added do
                mem.write("u32", at, bit32.band(mem.read("u32", at), bit32.bnot(bits)))
            end
            table.clear(added)
        end
        original(device, ...)
        if device == 0 then
            return
        end
        local first = device + 0x58
        local now = 0
        for k = 0, BLOCKS - 1 do
            now = bit32.bor(now, mem.read("u32", first + k * BLOCK + 8))
        end
        if editorUp() and editorMap() and not closing then
            now = bit32.bor(now, mouseMask)
        end
        local pressed = bit32.band(now, bit32.bnot(padHeld))
        padHeld = now
        if not editorUp() or not editorMap() or closing then
            swallowed, turnStick, zoomStick, moveStick = 0, 0, 0, 0
            table.clear(feeds) -- (a press fed in just before the editor closed is not for its next opening)
            return
        end
        turnStick, zoomStick, moveStick = 0, 0, 0
        for k = 0, BLOCKS - 1 do -- (the newest sample of each)
            moveStick = math.max(moveStick, math.abs(mem.read("s32", first + k * BLOCK + 0x10)),
                math.abs(mem.read("s32", first + k * BLOCK + 0x14)))
            local x = mem.read("s32", first + k * BLOCK + 0x18)
            if math.abs(x) > math.abs(turnStick) then
                turnStick = x
            end
            local y = mem.read("s32", first + k * BLOCK + 0x1c)
            if math.abs(y) > math.abs(zoomStick) then
                zoomStick = y
            end
        end
        if turnHidden and turnStick ~= 0 then
            for k = 0, BLOCKS - 1 do
                for s = 0, SAMPLES - 1 do
                    mem.write("s32", first + k * BLOCK + s * SAMPLE + 0x18, 0)
                end
            end
        end
        local hide, sticks = 0, false
        for _, f in handlers do
            local h = f(pressed, now)
            if h == true then
                hide, sticks = 0xffffffff, true
            elseif h and h ~= 0 then
                hide = bit32.bor(hide, h)
            end
        end
        swallowed = bit32.band(swallowed, now)
        hide = bit32.bor(hide, swallowed)
        local add, clock = 0, os.clock()
        for i = #feeds, 1, -1 do
            local f = feeds[i]
            if f.wait > 0 or clock < f.from then
                f.wait -= 1
            elseif f.hold > 0 or clock < f.to then
                f.hold -= 1
                add = bit32.bor(add, f.mask)
            else
                table.remove(feeds, i)
            end
        end
        add = bit32.bor(add, bit32.band(mouseMask, bit32.bnot(hide)))
        if hide == 0 and add == 0 then
            return
        end
        local keep = bit32.bnot(hide)
        for k = 0, BLOCKS - 1 do
            local b = first + k * BLOCK
            for s = 0, SAMPLES - 1 do
                local at = b + s * SAMPLE + 8
                local v = mem.read("u32", at)
                if v ~= 0 or add ~= 0 then
                    v = bit32.band(v, keep)
                    mem.write("u32", at, bit32.bor(v, add))
                    local new = bit32.band(add, bit32.bnot(v))
                    if new ~= 0 then
                        added[at] = new
                    end
                end
                if sticks then
                    mem.write("u64", at + 8, 0)
                    mem.write("u64", at + 16, 0)
                end
            end
        end
    end)

    -- B in the cursor mode closes the editor; in one of its menus it only closes the menu (the game's closing warp
    -- check runs for both, with the cursor on the area's middle)
    local bAt = nil
    local function closedWithB()
        return bAt ~= nil and os.clock() - bAt < 5
    end
    ed.onPad(function(pressed)
        if bit32.band(pressed, 2) ~= 0 then
            bAt = if ed.idle() then os.clock() else nil
        end
        return 0
    end)

    -- ---- the editor cursor's effects and sounds (its XLink users' keywords, played as the editor plays them) -------

    local names = {} -- keyword -> its C string
    local function cstring(s)
        local at = names[s]
        if not at then
            at = mem.alloc(#s + 1)
            for i = 1, #s do
                mem.write("u8", at + i - 1, string.byte(s, i))
            end
            names[s] = at
        end
        return at
    end

    local keywords = nil -- the editor's own (its keyword table): only their lookups find its XLink objects
    local function isEditKeyword(name)
        if not keywords then
            keywords = {}
            for i = 0, EDIT_KEYWORD_COUNT - 1 do
                local p = ptr(game.base + EDIT_KEYWORDS + i * 8)
                if p ~= 0 then
                    keywords[mem.string(p, 64)] = true
                end
            end
        end
        return keywords[mem.string(name, 64)] == true
    end

    -- An XLink object sits 0x100 after its lookup context (obj + 0x30 -> +0x18 is the context again)
    local soundCtx, effectCtx, ctxLayout = 0, 0, 0
    local function objOfCtx(ctx)
        if ctx == 0 then
            return 0
        end
        local ok, obj = pcall(function()
            local a30 = ptr(ctx + 0x130)
            return if a30 ~= 0 and ptr(a30 + 0x18) == ctx then ctx + 0x100 else 0
        end)
        return if ok then obj else 0
    end

    -- The sound one is looked up only as something is pointed at, the effect one as the editor opens: both are parts of
    -- one thing, this far apart (checked as any: objOfCtx)
    local SOUND_FROM_EFFECT = 0x2148
    local function soundObj()
        if objOfCtx(soundCtx) == 0 and objOfCtx(effectCtx) ~= 0 and objOfCtx(effectCtx + SOUND_FROM_EFFECT) ~= 0 then
            soundCtx = effectCtx + SOUND_FROM_EFFECT
        end
        return objOfCtx(soundCtx)
    end

    -- The editor cursor's objects, noted when the game looks up one of its keywords (hovering or grabbing something):
    -- the sound one finds it, the effect one doesn't. The first of an editor session are kept while they live.
    -- Dragged, something is picked up and goes on a cell at once, each with its sound: heard as picked up twice. So the
    -- sound of going on a cell is left out just after (seconds: this port's own choice)
    local GRABBED, MOVED, HUSH = "家具をつかむ", "家具をつかんだ状態でユニット移動", 0.25
    local grabbedAt = -10
    game.hook(game.base + XLINK_SEARCH, "p(pp)", function(original, ctx, name)
        local asset = original(ctx, name)
        if layout ~= 0 and name ~= 0 and mem.read("u8", name) >= 0x80 and editorMap() and live(layout)
            and isEditKeyword(name) then
            if ctxLayout ~= layout then
                ctxLayout, soundCtx, effectCtx = layout, 0, 0
            end
            if asset ~= 0 then
                if objOfCtx(soundCtx) == 0 then
                    soundCtx = ctx
                end
                local keyword = mem.string(name, 64)
                if keyword == GRABBED then
                    grabbedAt = os.clock()
                elseif keyword == MOVED and os.clock() - grabbedAt < HUSH then
                    return 0
                end
            elseif objOfCtx(effectCtx) == 0 then
                effectCtx = ctx
            end
        end
        return asset
    end)

    local query, emitted = mem.alloc(0x20), mem.alloc(0x10)
    local function emit(obj, name, at, scale)
        local a30 = ptr(obj + 0x30)
        local ctx = if a30 ~= 0 then ptr(a30 + 0x18) else 0
        if ctx == 0 then
            return false
        end
        local asset = game.call(game.base + XLINK_SEARCH, "p(pp)", ctx, cstring(name))
        if asset == 0 then
            return false
        end
        mem.write("u64", query, ptr(game.base + XLINK_QUERY_GOT) + 0x10)
        mem.write("u64", query + 8, asset)
        mem.write("u64", query + 16, 0)
        mem.write("u64", emitted, 0)
        mem.write("u64", emitted + 8, 0)
        game.call(game.base + XLINK_EMIT, "l(ppp)", obj, query, emitted)
        -- an effect plays where it's told: the event gets a position, a scale and flag 4 (use them)
        local ev = ptr(emitted)
        if at and ev ~= 0 and mem.read("u32", ev + 0x20) == mem.read("u32", emitted + 8) then
            writeVec(ev + 0xa8, at)
            writeVec(ev + 0xb4, vector.create(scale, scale, scale))
            mem.write("u32", ev + 0x184, bit32.bor(mem.read("u32", ev + 0x184), 4))
        end
        return true
    end

    -- An effect (smoke) and / or a sound of the editor cursor's at a spot, played in the next frame
    local fxQueue = {}
    function ed.fx(effect, sound, at, scale)
        if #fxQueue < 8 then
            table.insert(fxQueue, { effect = effect, sound = sound, at = at, scale = scale or 2.5 })
        end
    end

    -- The dust of a cliff another player changed: the editor's cursor and its smoke are only there while this console
    -- edits, but every player has a white cloud of their own (the effect list's user "Player": what comes when something
    -- is crafted; the cliff tool's own cloud is as brown as the soil), played through this console's player: their XLink
    -- part (actor +0x80) has the user at +0x2b0 (set up: bit 0 of +0x2a8), with its effects' object at +0x1550 (ready: 5
    -- at 0x10 before; 0x3739180 makes it; the sounds' is at +0x14a8). It is about 16 wide at scale 1, a square is 10.
    local CLOUD, CLOUD_SCALE, CLOUD_UP = "作業台：完成煙", 0.8, 3
    local ACTOR_XLINK, XLINK_SET_UP, XLINK_USER, USER_EFFECTS = 0x80, 0x2a8, 0x2b0, 0x1550
    local PLAYER_AT = 0x29a0
    local dustTold = false
    function ed.dust(at)
        if ed.layout() ~= 0 and objOfCtx(effectCtx) ~= 0 then
            ed.fx("道造成煙：四角", nil, at, 0.7) -- (editing too: the editor's own)
        elseif #fxQueue < 8 then
            table.insert(fxQueue, { dust = true, at = at })
        end
    end
    local function playDust(at)
        for _, p in acnh.actors("PlayerActor") do
            local part = if p:isLocal() then ptr(p._address + ACTOR_XLINK) else 0
            local user = if part ~= 0 and bit32.btest(mem.read("u8", part + XLINK_SET_UP), 1) then ptr(part + XLINK_USER) else 0
            if user ~= 0 then
                local obj = if mem.read("u32", user + USER_EFFECTS - 0x10) == 5 then ptr(user + USER_EFFECTS) else 0
                if obj ~= 0 and emit(obj, CLOUD, vector.create(at.x, at.y + CLOUD_UP, at.z), CLOUD_SCALE) then
                    return true
                end
            end
        end
        return false
    end

    -- A sound someone's own list has: this console's player has the terraforming ones (CliffMake, RiverDigOut, ...)
    local USER_SOUNDS = 0x14a8
    local function soundOf(actor, name) -- (on the game's frame) -> played
        local part = if actor ~= 0 then ptr(actor + ACTOR_XLINK) else 0
        local user = if part ~= 0 and bit32.btest(mem.read("u8", part + XLINK_SET_UP), 1) then ptr(part + XLINK_USER) else 0
        if user == 0 or mem.read("u32", user + USER_SOUNDS - 0x10) ~= 5 then
            return false
        end
        local sounds = ptr(user + USER_SOUNDS)
        return sounds ~= 0 and emit(sounds, name)
    end
    ed.soundOf = soundOf
    local EARSHOT = 250 -- this port's own choice: further than this from the player nothing is heard (a square is 10)
    -- A sound another player's change makes here: the one the editor makes for them, from the editor itself while this
    -- console edits (its player's list sleeps then: 4, not 5), else from its list (sounds.luau)
    local EDITORS = { CliffMake = "道造成煙：四角", CliffBreak = "道造成消失煙", RiverDigOut = "道造成煙：角丸",
        RiverBury = "道造成煙：戻す", WaterFallMake = "道造成煙：角丸", WaterFallBury = "道造成煙：戻す", PickUp = "家具をつかむ",
        Drop = "家具をはなす", Rotate = "90度回転させる", Move = "家具をつかんだ状態でユニット移動" }
    function ed.soundAt(name, at)
        for _, p in acnh.actors("PlayerActor") do
            if p:isLocal() then
                local here = readVec(p._address + PLAYER_AT)
                if ed.layout() ~= 0 then -- (editing: from where the editor looks)
                    here = ed.cursor()
                end
                if math.abs(here.x - at.x) + math.abs(here.z - at.z) >= EARSHOT then
                    return false
                end
                if ed.layout() ~= 0 and EDITORS[name] then
                    local s = soundObj()
                    if s ~= 0 and emit(s, EDITORS[name]) then
                        return true
                    end
                end
                return EDITORS[name] ~= nil and ed.editorSound(EDITORS[name]) or soundOf(p._address, name)
            end
        end
        return false
    end

    -- Something chosen in the item list goes straight to its place while the list stays open, which the game does without
    -- a sound: it has the one of furniture put down
    local heardPut = nil
    local function newItemSound()
        local put = ed.askedPut -- (sync.luau)
        if put ~= heardPut then
            heardPut = put
            if ed.layout() ~= 0 and ed.editState() < FENCE_STATE then -- (a fence has the game's)
                ed.fx(nil, "家具をはなす", ed.cursor())
            end
        end
    end

    local function runFx()
        for _, r in fxQueue do
            if r.dust and not playDust(r.at) and not dustTold then
                dustTold = true
                print("island editor: no dust to show for another player's cliff")
            end
            if r.effect then
                local e = objOfCtx(effectCtx)
                if e ~= 0 then
                    emit(e, r.effect, vector.create(r.at.x, r.at.y + 8, r.at.z), r.scale)
                end
            end
            if r.sound then
                local s = soundObj()
                if s ~= 0 then
                    emit(s, r.sound)
                end
            end
        end
        table.clear(fxQueue)
    end

    -- ---- the editor itself -----------------------------------------------------------------------------------------

    local function atCentre() -- closing puts the cursor on the area's middle first
        if not live(layout) then
            return false
        end
        local c = readVec(layout + CURSOR)
        return math.abs(c.x - (MIN_X + MAX_X) / 2) < 1 and math.abs(c.z - (MIN_Z + MAX_Z) / 2) < 1
    end

    -- the editor's stick ranges (normal, and the slower one while holding): each value from the parameter's vfunc 0xf0
    local function stickParam(params, off)
        local obj = params + off
        return game.call(mem.read("u64", mem.read("u64", obj) + 0xf0), "p(p)", obj)
    end

    local function setCursorSpeed(l, fast)
        if l == 0 then
            return
        end
        local params = game.call(game.base + MISC_PARAMS, "p(p)", l)
        if params == 0 then
            return
        end
        local v = { stickParam(params, STICK_RANGE), stickParam(params, STICK_SPECIAL) }
        if v[1] == 0 or v[2] == 0 then
            return
        end
        if not stickDefault then
            stickDefault = {
                { mem.read("f32", v[1]), mem.read("f32", v[1] + 4) },
                { mem.read("f32", v[2]), mem.read("f32", v[2] + 4) },
            }
        end
        local k = if fast then SPEED else 1
        for i = 1, 2 do
            mem.write("f32", v[i], stickDefault[i][1] * k)
            mem.write("f32", v[i] + 4, stickDefault[i][2] * k)
        end
    end

    -- where B puts the player: the cursor before it was re-centred, on the island's ground
    ed.editorClosed = false -- the editor closed with B (its warp ran): what waits for that runs now
    local function dry(x, z) -- ground to stand on: over the surf, not a river's or pond's water (3 over a level)
        local h = ed.groundAt(x, z)
        return h > -8 and (math.floor(h + 100.5) - 100) % 15 ~= 3
    end

    local function inBuilding(x, z) -- a house or shop there (a bridge or incline is fine to stand on)
        return if ed.houseAt then ed.houseAt(x, z) else 0
    end

    function ed.standable(x, z) -- a player can be put here
        return x > ISLAND_MIN_X and x < ISLAND_MAX_X and z > ISLAND_MIN_Z and z < ISLAND_MAX_Z
            and dry(x, z) and not ed.wallAt(x, z)
    end

    local function warpTarget()
        if not editorMap() or not warpArmed or not atCentre() or not closedWithB() then
            return nil
        end
        warpArmed = false
        local x = math.clamp(warpX, ISLAND_MIN_X + 5, ISLAND_MAX_X - 5)
        local z = math.clamp(warpZ, ISLAND_MIN_Z + 5, ISLAND_MAX_Z - 5)
        local b = inBuilding(x, z)
        if b ~= 0 then -- not onto a house's or shop's roof: in front of its door
            local p = readVec(b + 0x7f0)
            x, z = p.x, math.min(p.z + 30, ISLAND_MAX_Z - 5)
        end
        if not dry(x, z) then -- the sea (the sand is at -4, the surf at -12) or a river: the nearest dry spot
            local found = false
            for r = 5, 60, 5 do
                for k = 0, 15 do
                    local a = k * math.pi / 8 -- north first: away from the beach
                    local tx = math.clamp(x + r * math.sin(a), ISLAND_MIN_X + 5, ISLAND_MAX_X - 5)
                    local tz = math.clamp(z - r * math.cos(a), ISLAND_MIN_Z + 5, ISLAND_MAX_Z - 5)
                    if dry(tx, tz) and inBuilding(tx, tz) == 0 then
                        x, z, found = tx, tz, true
                        break
                    end
                end
                if found then
                    break
                end
            end
        end
        local c = vector.create(x, ed.groundAt(x, z), z)
        if player ~= 0 then
            writeVec(player + SAVED_POS, c)
            local req = ptr(player + POS_REQUEST)
            if req ~= 0 then
                writeVec(req + 0x2e8, c)
                mem.write("u8", req + 0x2e4, 1)
                mem.write("u8", req + 0x2e5, 1)
                mem.write("u8", req + 0x2e6, 1)
            end
        end
        ed.editorClosed = true
        print(`island editor: player moved to the cursor ({math.floor(x)}, {math.floor(z)})`)
        return c
    end

    -- the editor is allowed on the main island
    -- As it opens (0x13c9c08) the editor may first show Happy Home Paradise's guide to its buttons (0x13c9540: the
    -- layout, which text; no = it goes on without), here each time: not on the island
    local starting = false
    game.hook(game.base + 0x13c9c08, "v(p)", function(original, l)
        starting = editorMap()
        local ok, problem = pcall(original, l)
        starting = false
        if not ok then
            error(problem, 0)
        end
    end)
    game.hook(game.base + 0x13c9540, "b(pu)", function(original, l, text)
        if starting then
            print(`island editor: guide {text} left out`)
            return false
        end
        if editorMap() then
            print(`island editor: guide {text} asked for`)
        end
        return original(l, text)
    end)
    -- The item list's guides (furniture-selection tips and the like): each has a check whether it is still to be shown,
    -- which asks for a mark in Happy Home Paradise's save; without that save they came each time. Not on the island
    for _, check in { 0x3453048, 0x3453208, 0x34533c4, 0x34534b8, 0x345359c, 0x3453680, 0x345377c, 0x345385c } do
        game.hook(game.base + check, "b(p)", function(original, x)
            if editorMap() then
                return false
            end
            return original(x)
        end)
    end
    -- The item list (0x3444280 fills it; the items it offers, a bit each, at +0x1069a0) has what Happy Home Paradise
    -- unlocked, and nothing when that save isn't there: a visitor, and an island that hasn't got it. Here it offers
    -- every item, put in where the fill asks for the player's flag (its lists are together then, its own sorting out
    -- still to come: outdoors 0x3451b90 leaves out what can't stand there). Which are real items is read from the
    -- game's item table as it is loaded ([main+4ac0428]: the first id +0x1f8, how many +0x1d8, a row each +0x1e0): a
    -- row's +0x34 says whether the catalogue has it (for sale, or not for sale), +0x70 its kind; both are names' CRC32.
    -- Of those the catalogue hasn't: nature's kinds, and the kinds that are there as furniture when they are put down
    -- outdoors (each item tried; the rest, like wallpaper, money or villagers' clothes, shows nothing there)
    local FILL, FLAG_GET, OFFERED, OFFERED_SIZE = 0x3444280, 0x264bce0, 0x1069a0, 0x754
    local ITEMS_GOT, ITEM_ROW, ITEM_IDS = 0x4ac0428, 548, 15000
    local ROW_CATALOGUE, ROW_KIND, ROW_ID = 0x34, 0x70, 0x118
    local function crc32(s)
        local c = 0xffffffff
        for i = 1, #s do
            c = bit32.bxor(c, string.byte(s, i))
            for _ = 1, 8 do
                c = bit32.bxor(bit32.rshift(c, 1), if bit32.btest(c, 1) then 0xedb88320 else 0)
            end
        end
        return bit32.bnot(c)
    end
    local CATALOGUE = { [crc32("Sale")] = true, [crc32("NotForSale")] = true }
    local NATURE = {}
    for _, kind in { "Flower", "FlowerBud", "FlowerSeed", "Tree", "Bush", "BushSeedling", "VegeTree", "VegeSeedling",
        "Vegetable", "Fruit", "Turnip", "Mushroom", "Fish", "Insect", "DiveFish", "ShellDrift", "CraftMaterial", "Ore",
        "StarPiece", "Feather" } do
        NATURE[crc32(kind)] = true
    end
    local SHOWS = {}
    for _, kind in { "Accessory", "Axe", "Bag", "Bottoms", "Bromide", "Cap", "ChangeStick", "CommonFabricObject",
        "CommonFabricRug", "CommonFabricTexture", "Counter", "DoorDeco", "DummyFtr", "DummyHowtoBook",
        "DummyRecipe", "EventObjFtr", "FishingRod", "FlowerShower", "Ftr", "FtrWall", "HarvestDish", "Helmet",
        "HousePost", "JuiceFuzzyapple", "Ladder", "Lantern", "LicenseItem", "Megaphone", "MyDesignObject",
        "MyDesignTexture", "Net", "Ocarina", "OnePiece", "OneRoomBox", "Pillar", "Poster", "Rug", "RugMyDesign",
        "Shoes", "ShopTorso", "SmartPhone", "SoySet", "SubToolGeneric", "Tops", "WoodenStickTool" } do
        SHOWS[crc32(kind)] = true
    end
    local NEVER = { [2563] = true, [10918] = true, [10919] = true, [11094] = true } -- of those kinds, but don't show
    -- Not offered: what doesn't show on the island either (each looked at): the seats of the game's shops and rooms, which
    -- are only places to sit, and a demo's mile card. (What shows but had no picture in the list has one of this mod's romfs,
    -- tools/item_icons.py.) One that is on the island already can still be moved
    local INVISIBLE = {
        [1085] = true, [4794] = true, [6814] = true, [6815] = true, [6823] = true, [6824] = true, [6897] = true,
        [7223] = true, [7293] = true, [8822] = true, [9043] = true, [9653] = true, [12112] = true,
        [12212] = true, [14473] = true, [14474] = true, [14622] = true, [14898] = true,
    }
    local everyItem = nil -- the bits, a word each 32 items; how many are on; by id, whether one that shows is an extra
    local function allItems()
        if everyItem then
            return everyItem
        end
        local items = ptr(ptr(game.base + ITEMS_GOT))
        local rows = if items ~= 0 then ptr(items + 0x1e0) else 0
        if rows == 0 then
            return nil
        end
        local first, count = mem.read("u16", items + 0x1f8), mem.read("u32", items + 0x1d8)
        local words, n, checked, shows = {}, 0, false, {}
        for i = 0, math.min(count, ITEM_IDS - first) - 1 do
            local row, id = ptr(rows + i * 8), first + i
            if row ~= 0 then
                if not checked then -- (a row's first word: how far back its table's head is; +4 there a row's size)
                    checked = true
                    local back = mem.read("u32", row)
                    local size = if back ~= 0 then mem.read("u32", row - back + 4) else 0
                    if size ~= ITEM_ROW then
                        print(`island editor: the item table isn't as thought (rows of {size})`)
                        return nil
                    end
                end
                local listed = CATALOGUE[mem.read("u32", row + ROW_CATALOGUE)]
                local kind = mem.read("u32", row + ROW_KIND)
                if mem.read("u16", row + ROW_ID) == id and (listed or NATURE[kind] or SHOWS[kind] and not NEVER[id]) then
                    if SHOWS[kind] and not NEVER[id] then
                        shows[id] = not listed
                    end
                    if not INVISIBLE[id] then
                        local w = id // 32
                        words[w] = bit32.bor(words[w] or 0, bit32.lshift(1, id % 32))
                        n += 1
                    end
                end
            end
        end
        if n > 0 then
            everyItem = { words = words, n = n, shows = shows }
        end
        return everyItem
    end

    -- Its tabs outdoors ([main+566cb44], 9 numbers, set as the game starts) have none for rugs (7) and one for what a
    -- Happy Home Paradise client asked for (0x77): on the island that one is the rugs'. What can't stand outdoors is
    -- left out by 0x3451b90 (the item; true: it stays): rugs stay in, found as their tab finds them (0x3317bf4), and so
    -- does all that shows. What the game wouldn't list is in "Other" too (its test: 0x331ae24). For an item that is
    -- picked it asks why that can't be put down (0x3357ed0, 0: it can; what hangs on a wall can't): all that shows can
    local OUTDOOR_TABS, TAB_ORDER, TAB_RUGS, STANDS_OUTDOORS, IS_RUG = 0x566cb44, 0x77, 7, 0x3451b90, 0x3317bf4
    local IN_OTHER, WHY_NOT = 0x331ae24, 0x3357ed0
    local filling, inFill, rugs, gamesOwn = 0, false, 0, false
    local function rugTab(on)
        local at = game.base + OUTDOOR_TABS
        local is, want = mem.read("u32", at), if on then TAB_RUGS else TAB_ORDER
        if is ~= want and (is == TAB_ORDER or is == TAB_RUGS) then
            mem.write("u32", at, want)
        end
    end
    game.hook(game.base + STANDS_OUTDOORS, "b(p)", function(original, item)
        if original(item) then
            return true
        end
        if gamesOwn then
            return false
        end
        if item ~= 0 and everyItem and everyItem.shows[mem.read("u16", item)] ~= nil and (inFill or editorMap()) then
            return true
        end
        if item ~= 0 and (inFill or editorMap()) and game.call(game.base + IS_RUG, "b(pp)", 0, item) then
            rugs += 1
            return true
        end
        return false
    end)
    function ed.standsOutdoors(item) -- as the game has it
        local was = gamesOwn
        gamesOwn = true
        local ok, r = pcall(game.call, game.base + STANDS_OUTDOORS, "b(p)", item)
        gamesOwn = was
        return ok and r
    end
    game.hook(game.base + IN_OTHER, "b(pp)", function(original, this, item)
        if original(this, item) then
            return true
        end
        if item == 0 or not everyItem or not (inFill or editorMap()) then
            return false
        end
        local extra = everyItem.shows[mem.read("u16", item)]
        return extra or extra == false and not ed.standsOutdoors(item)
    end)
    game.hook(game.base + WHY_NOT, "u(pu)", function(original, item, where)
        local why = original(item, where)
        local shows = why ~= 0 and item ~= 0 and everyItem ~= nil and everyItem.shows[mem.read("u16", item)] ~= nil
        return if shows and editorMap() then 0 else why
    end)
    game.hook(game.base + FILL, "l(plll)", function(original, page, ...)
        inFill = page ~= 0 and editorMap()
        filling, rugs = if inFill then page else 0, 0
        rugTab(inFill)
        local ok, r = pcall(original, page, ...)
        if inFill then
            print(`island editor: item list, {rugs} rugs in it`)
        end
        filling, inFill = 0, false
        if not ok then
            error(r, 0)
        end
        return r
    end)
    game.hook(game.base + FLAG_GET, "u(pp)", function(original, who, key)
        if filling ~= 0 and who == filling + 0x1f8 then
            local page = filling
            filling = 0
            local all = allItems()
            for w, bits in if all then all.words else {} do
                local at = page + OFFERED + w * 4
                if w * 4 < OFFERED_SIZE then
                    mem.write("u32", at, bit32.bor(mem.read("u32", at), bits))
                end
            end
            print(`island editor: item list, player {mem.read("u8", who)}, mode {mem.read("u32", page + 0x23c)}: {if all then all.n else "no"} items offered`)
        end
        return original(who, key)
    end)
    game.hook(game.base + 0x13e44ac, "b()", function(original) return editorMap() or original() end)
    game.hook(game.base + 0x32fa3b0, "b()", function(original) return editorMap() or original() end)

    -- its area: the whole island
    game.hook(game.base + 0x13b8fc4, "v(pp)", function(original, min, max)
        if min ~= 0 and max ~= 0 and editorMap() then
            writeVec(min, vector.create(MIN_X, 0, MIN_Z))
            writeVec(max, vector.create(MAX_X, 0, MAX_Z))
            return
        end
        original(min, max)
    end)

    -- it starts
    game.hook(game.base + 0x13c97d0, "v(plllllll)", function(original, l, ...)
        warpArmed, closing, bAt, ed.editorClosed = false, false, nil, false
        layout = l
        table.clear(menusOver)
        cursorToPlayer = editorMap()
        if not cursorToPlayer then
            setCursorSpeed(l, false) -- rooms keep the normal speed
        end
        original(l, ...)
    end)

    -- its cursor is centred: on opening it goes to the player; on closing where it was is kept
    game.hook(game.base + 0x13d5d30, "v(p)", function(original, l)
        if warpArmed and l == layout and live(l) then
            local c = readVec(l + CURSOR)
            warpX, warpZ = c.x, c.z
            if closedWithB() then
                closing = true -- the camera keeps looking here, not at the re-centred cursor
            end
        end
        original(l)
        if cursorToPlayer and l == layout and player ~= 0 and live(l) and editorMap() then
            cursorToPlayer, opening = false, false
            local p = readVec(player + PLAYER_POS)
            local x = math.clamp(p.x, MIN_X + 5, MAX_X - 5)
            local z = math.clamp(p.z, MIN_Z + 5, MAX_Z - 5)
            local c = vector.create(math.floor(x / 10) * 10 + 5, 0, math.floor(z / 10) * 10 + 5)
            for _, off in CURSOR_COPIES do
                writeVec(l + off, c)
            end
        end
    end)

    -- Items go anywhere, and on top of anything. The game's fit test of the furniture in the hand (0x137e7e0: its actor,
    -- the layer it finds, where) tries the ground (0), then on top of what is there (1), which only a small thing on a
    -- table's top passes. Where it says no: on the ground where that is free, whatever it is, else on top of what is
    -- there: its height is the top of what is under it (ItemParam has one for nearly all furniture). The island has
    -- these two layers and no more, and what is put where its layer is taken is lost (the layer's put, 0x11e5290,
    -- refuses it, after the hand let go). So where both are taken, or the ground is and something stands on it, the game's
    -- own no counts: it stops where there is room, or stays in the hand.
    do
        local ONE_FURNITURE, KIND, GROUP = 1, 0x18, 0xe8 -- of the hand: what it holds, how many more
        local FITS, FOOTPRINT = 0x137e7e0, 0x137e698 -- (actor, area, where): the cells it would take: + 0x10 to + 0x20
        local ON_IT, ON_IT_COUNT, BODY, POSITION, YAW = 0x2f0, 0x300, 0x68, 0x278, 0x2b4
        local WHERE_AT, WHERE_YAW, WHERE_LAYER, CELL = 8, 0x14, 0x18, 5
        local rect, there = mem.alloc(0x30), mem.alloc(0x20)
        local placing = game.scope()
        local alone, refused = false, false

        local function free(index, x1, z1, x2, z2)
            for x = x1, x2 do
                for z = z1, z2 do
                    if ed.taken(index, x, z) then
                        return false
                    end
                end
            end
            return true
        end
        local function area(actor, where)
            game.call(game.base + FOOTPRINT, "v(ppp)", actor, rect, where)
            return mem.read("s32", rect + 0x10), mem.read("s32", rect + 0x14), mem.read("s32", rect + 0x20), mem.read("s32", rect + 0x24)
        end
        local function roomOnIt(actor, where) -- also for what stands on it, which may reach over its edges
            local count = mem.read("u32", actor + ON_IT_COUNT)
            local body = ptr(actor + BODY)
            if count == 0 or body == 0 then
                return true
            end
            local at, reach = ed.readVec(body + POSITION), 0
            local ring = actor + ON_IT
            local node = ptr(ring + 8)
            for _ = 1, math.min(count, 16) do
                local on = if node ~= 0 and node ~= ring then ed.actorOf(mem.read("u32", node - 8)) else 0
                local its = if on ~= 0 then ptr(on + BODY) else 0
                if its ~= 0 then
                    local p = ed.readVec(its + POSITION)
                    mem.write("u64", there, mem.read("u64", where))
                    ed.writeVec(there + WHERE_AT, p)
                    mem.write("u32", there + WHERE_YAW, mem.read("u32", its + YAW))
                    mem.write("u32", there + WHERE_LAYER, 1)
                    local x1, z1, x2, z2 = area(on, there)
                    local half = math.max(x2 - x1, z2 - z1) * CELL / 2 + CELL / 2
                    reach = math.max(reach, math.max(math.abs(p.x - at.x), math.abs(p.z - at.z)) + half)
                end
                node = if node ~= 0 then ptr(node + 8) else 0
            end
            local x, z = mem.read("f32", where + WHERE_AT), mem.read("f32", where + WHERE_AT + 8)
            reach -= 0.5
            return free(1, math.floor((x - reach) / CELL), math.floor((z - reach) / CELL),
                math.floor((x + reach) / CELL), math.floor((z + reach) / CELL))
        end
        local function layerFor(actor, where) -- 0, 1, or nil: no room
            if mem.read("u32", where + WHERE_LAYER) > 1 then
                return 0
            end
            local x1, z1, x2, z2 = area(actor, where)
            if free(0, x1, z1, x2, z2) then
                return if roomOnIt(actor, where) then 0 else nil
            end
            local onTop = alone and mem.read("u32", actor + ON_IT_COUNT) == 0 and free(1, x1, z1, x2, z2)
            return if onTop then 1 else nil
        end

        game.hook(game.base + FITS, "b(ppp)", function(original, actor, layer, where)
            local fits = original(actor, layer, where)
            if not placing:get() or fits and roomOnIt(actor, where) then
                return fits
            end
            local on = layerFor(actor, where)
            if on then
                mem.write("u32", layer, on)
            else
                refused = true
            end
            return on ~= nil
        end)
        -- Turned where it stands, or turned, pushed or pulled by the player (all 0x1375430: the actor and all that is on
        -- it, how far, how turned), the game asks its spot test (0x138e51c: 9 = it fits) for each thing, after it took it
        -- out of its cells. There too: it fits where its cells are free, whatever is there or under it. Its cells: the
        -- item's own for how it is turned (0x19fb7fc), from the cell asked for. For the player that is so for what is on
        -- top, and for what the game has no place for outdoors; the rest isn't pushed into rivers or walls.
        local MOVE, SPOT_TEST, ITEM_CELLS, SPOT_FITS = 0x1375430, 0x138e51c, 0x19fb7fc, 9
        local SPOT_X, SPOT_Z, SPOT_TURNED, SPOT_LAYER = 0x10, 0x14, 0x18, 0x1c
        local turning, size, first = game.scope(), nil, nil
        game.hook(game.base + MOVE, "b(pppppuu)", function(original, actor, ...)
            if actor == 0 or not editorMap() then
                return original(actor, ...)
            end
            local anywhere = editorUp() or not ed.standsOutdoors(actor + 0x288)
            return turning:with(if anywhere then 0 else 1, original, actor, ...) -- the first layer where it goes anywhere
        end)
        game.hook(game.base + ITEM_CELLS, "v(ppu)", function(original, item, cells, turned)
            original(item, cells, turned)
            if size == false then
                size = { mem.read("s32", cells + 0x20), mem.read("s32", cells + 0x24) }
            end
        end)
        game.hook(game.base + SPOT_TEST, "i(pp)", function(original, map, spot)
            if not turning:get() and first ~= false then
                return original(map, spot)
            end
            size = false
            local result = original(map, spot)
            local its = size
            size = nil
            local layer = mem.read("u32", spot + SPOT_LAYER)
            if not its or layer > 1 then
                return result
            end
            local x, z = mem.read("s32", spot + SPOT_X), mem.read("s32", spot + SPOT_Z)
            local cells = { x, z, x + its[1], z + its[2] }
            if first == false then
                first = { cells = cells, turned = mem.read("u32", spot + SPOT_TURNED) }
                return result
            end
            local from = turning:get()
            return if layer >= from and free(layer, table.unpack(cells)) then SPOT_FITS else result
        end)
        -- Put there from the item list (0x138a480: finds the spot for what is asked), it goes where the cursor is, the
        -- first spot it tries: on the ground where that is free, else on top of what is there. Only where both are taken
        -- it is the game's own search, which goes on to the nearest spot it likes.
        local FIND_SPOT, ASKED_LAYER, FOUND_LAYER = 0x138a480, 0x18, 0x24
        game.hook(game.base + FIND_SPOT, "i(pp)", function(original, found, asked)
            if not editorMap() or mem.read("u32", asked + ASKED_LAYER) > 1 then
                return original(found, asked)
            end
            first = false
            local result = original(found, asked)
            local spot = first
            first = nil
            local layer = if not spot then nil
                elseif free(0, table.unpack(spot.cells)) then 0
                elseif free(1, table.unpack(spot.cells)) then 1
                else nil
            if not layer then
                return result
            end
            mem.write("u64", found, mem.read("u64", asked))
            mem.write("s32", found + SPOT_X, spot.cells[1])
            mem.write("s32", found + SPOT_Z, spot.cells[2])
            mem.write("u32", found + SPOT_TURNED, spot.turned)
            mem.write("u32", found + FOUND_LAYER, layer)
            return SPOT_FITS
        end)
        game.hook(game.base + 0x13ea4c0, "u(plllllll)", function(original, holder, ...)
            if holder == 0 or not editorMap() then
                return original(holder, ...)
            end
            refused, alone = false, false
            if mem.read("u32", holder + KIND) == ONE_FURNITURE then
                alone = mem.read("s32", holder + GROUP) <= 0
                placing:with(true, original, holder, ...)
            else
                ed.overTile(holder, select(2, ...), original, ...) -- (a tree: placement.luau)
            end
            local yes = if refused then 0 else 1
            if mem.read("u8", holder + 0x88) ~= 0 then
                mem.write("u8", holder + 0x78, yes)
            end
            return yes
        end)
    end

    -- The cursor's own height is always 0, so the camera stayed down as the cursor went up a cliff. It looks at the
    -- height of the land there instead, eased, as it goes up and down with the player.
    local RISE = 5 -- the ease, per second
    local eyeHeight, eyeAt = nil, 0
    local function raised(p) -- where to look, for the cursor at p
        local want, now = ed.landHeight(p.x, p.z), os.clock()
        want = math.max(want, ed.deckHeight(p.x, p.z) or want) -- (on a bridge: its deck, not the river under it)
        eyeHeight = if eyeHeight then want + (eyeHeight - want) * math.exp(-RISE * math.clamp(now - eyeAt, 0, 0.25)) else want
        eyeAt = now
        return vector.create(p.x, eyeHeight, p.z)
    end

    -- the camera looks at the cursor (at the player until the cursor is there)
    game.hook(game.base + 0x7f9070, "V()", function(original)
        if not editorMap() then
            return original()
        end
        local held = ed.spawnCamera and ed.spawnCamera() -- a build menu opens or is open: the camera stays
        if held then
            return raised(held)
        end
        if live(layout) then
            setCursorSpeed(layout, true)
        end
        if live(layout) and not opening and not cursorToPlayer then
            local c = readVec(layout + CURSOR)
            local centre = atCentre()
            if not warpArmed or not centre then
                warpX, warpZ, closing = c.x, c.z, false
            elseif closedWithB() then
                closing = true -- re-centred on closing: the camera stays on the last spot
            end
            warpArmed = true
        end
        if (opening or cursorToPlayer or not live(layout)) and player ~= 0 then
            local p = readVec(player + PLAYER_POS) - vector.create(0, ed.flightHigh(player), 0) -- (not up with them)
            eyeHeight, eyeAt = p.y, os.clock() -- (goes on from there)
            return p
        end
        if not live(layout) then
            return original() - vector.create(0, if player ~= 0 then ed.flightHigh(player) else 0, 0)
        end
        local c = readVec(layout + CURSOR)
        if closing then
            return raised(vector.create(warpX, 0, warpZ))
        end
        return raised(c)
    end)

    -- closing: no warp wipe, the player is put at the cursor at once
    game.hook(game.base + 0x15dc334, "u()", function(original)
        if not editorMap() then
            return original()
        end
        if warpArmed and bAt and atCentre() then
            local c = warpTarget()
            if c and player ~= 0 then
                writeVec(player + PLAYER_POS, c)
            end
        end
        return 0
    end)

    game.hook(game.base + 0x2309d50, "V(llllllll)", function(original, ...)
        local c = warpTarget()
        if c then
            return c
        end
        return original(...)
    end)

    -- The editor's hover each frame (cursor mode). Its building check (0x13cfd60) runs only in Happy Home Paradise's
    -- play mode: from the lookup just before it (the one asked with kind 0) to the building lookup it makes
    -- (0x13d0308, buildings.luau), both play modes it may read say Happy Home Paradise's
    local inHover = 0
    function ed.inHover()
        return inHover ~= 0
    end

    function ed.swapOff()
        if swapped then
            for _, s in swapped do
                mem.write("u32", s[1], s[2])
            end
            swapped = nil
        end
    end

    local function swapOn()
        if swapped then
            return
        end
        swapped = {}
        for _, obj in { game.base + MODE_GLOBAL, ptr(game.base + PLAY_MODE_GOT) } do
            if obj ~= 0 and not (swapped[1] and swapped[1][1] == obj + 0x38) then
                table.insert(swapped, { obj + 0x38, mem.read("u32", obj + 0x38) })
                mem.write("u32", obj + 0x38, HHP_PLAY_MODE)
            end
        end
    end

    game.hook(game.base + HOVER, "v(plllllll)", function(original, l, ...)
        if l == 0 or l ~= layout or not live(l) or not editorMap() then
            return original(l, ...)
        end
        cursorAt = os.clock()
        inHover = l
        original(l, ...)
        inHover = 0
        ed.swapOff()
    end)

    game.hook(game.base + HOVER_PICK, "u(ppppuull)", function(original, l, q, at, kind, a4, a5, a6, a7)
        local gate = inHover ~= 0 and l == inHover and kind ~= 0 and kind ~= l + 0xb28 and mem.read("u32", kind) == 0
        local r = original(l, q, at, kind, a4, a5, a6, a7)
        if gate and bit32.band(r, 1) == 0 then
            swapOn()
        end
        -- L changes between what is on the ground and what is on top of it, where the game finds something on top in the
        -- cells of what is pointed at (0x13d21cc). It asks for items with their first cell there (a4 0): one that reaches
        -- over the edge was not found, and there was no L to go back to it. So any cell of an item counts there (a4 1).
        -- Others ask like it (e.g. to pick several, where that would take one twice): only it has its three so in a row.
        if a4 == 0 and inHover == 0 and bit32.band(r, 1) == 0 and l ~= 0 and l == layout and kind == q - 4
            and at == q + 0x188 and mem.read("u32", kind) == 1 and editorMap() then
            r = original(l, q, at, kind, 1, a5, a6, a7)
        end
        return r
    end)

    -- L to what is on the ground (event 0x12 of 0x13ca580): the game leaves the cursor where it is, on the part of the
    -- thing on top that reaches over the edge too, where there is nothing under it: L did nothing. It goes to the middle
    -- of what is under it then, as the game does it the other way (+ 0xb30: how far the cursor goes at the next hover).
    do
        local EVENT, TO_GROUND, POINTED, STANDS_ON = 0x13ca580, 0x12, 0xbcc, 0x2d4
        local MOVE, BODY, POSITION, CELL = 0xb30, 0x68, 0x278, 5
        game.hook(game.base + EVENT, "v(pp)", function(original, l, event)
            original(l, event)
            if l == 0 or l ~= layout or event == 0 or mem.read("u32", event) ~= TO_GROUND or not editorMap() then
                return
            end
            local top = ed.actorOf(mem.read("u32", l + POINTED))
            local under = if top ~= 0 then mem.read("u32", top + STANDS_ON) else 0
            local a = ed.actorOf(under)
            local body = if a ~= 0 then ptr(a + BODY) else 0
            local at = readVec(l + CURSOR)
            if body ~= 0 and ed.standing(math.floor(at.x / CELL), math.floor(at.z / CELL)) ~= under then
                local to = readVec(body + POSITION)
                writeVec(l + MOVE, vector.create(to.x - at.x, 0, to.z - at.z))
            end
        end)
    end

    -- the player's button handler: the player is free; the app asked for the editor
    game.hook(game.base + 0x2268cd4, "b(p)", function(original, p)
        local mine = p ~= 0 and mem.read("u32", p + CONTROLLED_BY) == 0 -- (not another console's player)
        if mine then
            player = p
        end
        if pending and mine then
            pending = false
            local mgr = ptr(game.base + UI_MGR)
            if editorMap() and mgr ~= 0 then
                local index = mem.read("u8", p + 0x1ee8)
                mem.write("u8", request, if index < 8 then index else 0xff)
                opening = true
                game.call(game.base + UI_REQUEST, "v(pupu)", mgr, EXTERIOR_EDIT, request, 0)
                if ed.flyUp then
                    ed.flyUp(p) -- they go up and vanish (others.luau)
                end
                print("island editor: opened")
            else
                print("island editor: only on your island, with the switch on")
            end
        end
        return original(p)
    end)

    game.onFrame(function()
        frame += 1
        ed.swapOff() -- (never past the hover)
        if #laterQueue > 0 then
            local run = laterQueue
            laterQueue = {}
            for _, f in run do
                local ok, problem = pcall(f)
                if not ok then
                    print(`island editor: {problem}`)
                end
            end
        end
        newItemSound()
        if #fxQueue > 0 then
            runFx()
        end
    end)

    require("./motion")(ed)
    require("./buildings")(ed)
    require("./structures")(ed)
    require("./homemenu")(ed)
    require("./editterra")(ed)
    require("./camera")(state, ed)
    require("./guide")(ed)
    require("./swing")(ed)
    require("./throws")(ed)
    require("./villagers")(ed)
    require("./sounds")(ed)
    ed.shares = state.shares
    require("./sync")(ed)
    require("./others")(ed)
    local mouseOption = require("./mouse")(state, ed)
    require("./items")(ed)
    require("./placement")(state, ed)
    require("./itemmenu")(ed)
    require("./paper").menus(ed)
    require("./scroll")(ed)
    require("./names")(ed)
    require("./presents")(ed)
    require("./builds")(ed)
    require("./squares")(ed)
    require("./shapes")(ed)
    require("./points")(ed)
    require("./hands")(ed)
    require("./undo")(ed)

    local function open() -- what the app does (also for tests)
        pending = true
    end

    return {
        {
            label = "Island editor app",
            help = "Happy Home Paradise's outdoor editor on your island: place items anywhere, move houses (needs HHP).",
            get = function() return state.on("islandEditor") end,
            set = function(value) state.set("islandEditor", value) end,
        },
        if game.captureMouse then mouseOption else nil,
    }, open, ed
end
