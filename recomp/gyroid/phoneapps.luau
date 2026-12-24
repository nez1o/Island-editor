-- The Gyroid's menu and the Island Editor: two apps of their own in the NookPhone, after the game's, none of whose apps
-- they take (and none of the game's files changed). The phone lists those of the game's apps that are unlocked (ids up
-- to 17; 16 at most at once: no Nook Miles once Nook Miles+ is, one of DIY Recipes and DIY Recipes+), 9 a page: with
-- ours 18, two pages. As modkit's phone.luau does for its apps (ids from 100; ours are from 200): room in the list
-- when there is too little, ours appended before the pager shows it (while their switch is on), the phone's title their
-- names. A button shows its app's frame of the "Type" animation (showPage sets it from a read-only table by id): ours 4
-- (old Critterpedia's, which no app has now: the cursor's orange tile), under a tile of their own colour and their own
-- icon, animated: the gyroid that hops (Model/Layout_GyroidApp_<n>) and the island whose palm sways while the pencil
-- draws (Model/Layout_IslandEditorApp_<n>, the repo's tools/editor_app_icon.py). Choosing one puts the phone away (as B
-- does) and opens ours once it is.
local acnh = require("@acnh")
local ui = require("@acnh/ui")

local types = acnh.types

local BADGE = 0x2e5fff8 -- an app's red dot or "new" (by id): none on ours
local FIRST_ID, PER_PAGE = 200, 9
local EVENT_NONE, EVENT_BACK, EVENT_DECIDE = -1, 0, 1 -- MenuDeviceSeq.event
local TYPE_FRAME = 4
-- a button's animations (+0x2f0): the first is "Type"; its frame setter is [[it + 0x18] + 0x158] on [it + 8] (0x2e5b258)
local ANIMATIONS, SET_FRAME = 0x2f0, 0x158
local ICON, GAME_ICON, NON_SELECT, SELECT = "P_ModIcon_00", "P_Icon_00", "N_NonSelect_00", "N_Select_00"
local TILE, BOOK_GROUP, BOOK, BOOK_ICONS = "P_ModBase_00", "N_Book", "P_Book_00", "N_Icon_Book"
-- with the cursor, frame 4's tile is N_Book's P_Base_Book (N_Select_00), orange: the Select animation grows it from 0.9
-- to 1, the Decide one from 0.6 to 1, SelectLoop pulses its colours. Ours covers it, a lighter shade of the app's colour.
local BOOK_BASE, LIGHTER = "P_Base_Book", 0.25
local ICON_SIZE, ICON_SCALE = 148, 0.71 -- the game's icon: 148 at 0.71 in N_NonSelect_00
local TILE_SCALE = 0.9 -- P_Base_00's
-- with the cursor, the original's icon is P_Book_00: 148 at 0.82, its bottom middle at (0, y), y and its tilt as the
-- cursor's loop (SelectLoop) moves them, in N_Icon_Book (which the cursor's Select grows from 0.9 to 1.05)
local FOCUS_SCALE = 0.82
-- The mouse's wheel turns the grid's page (Horizons' game.mouse() counts its notches): the play state's update
-- (0x2e5eeec) goes a page back on event 2 and on on event 3, and not past the first or the last. PAGE is the page it
-- goes to, SHOWN the one it last showed (0x2e5fdc4 makes them the same once it is there).
local EVENT_PREVIOUS, EVENT_NEXT, PAGE, SHOWN = 2, 3, 0x2e8, 0x30c
local WHEEL_REST = 0.15 -- seconds between two pages: this port's own choice, for a fast wheel
local WAIT = 8 -- seconds a chosen app waits for the phone to be put away

-- our buttons: a tile of their own over the game's (whose colour the "Type" animation sets), drawn under our icon. The
-- game's frame 4 critters (shown with the cursor, under N_Icon_Book) go: no app of the game's has that frame any more.
ui.onLayout("LMenuDeviceBtn", function(layout)
    local tile = layout:copy("P_Base_00", TILE, nil, ICON)
    tile.visible = false
    layout:pane(BOOK_ICONS).visible = false
end)

-- The gyroid's hop (BobNow): 8 steps of 0.2 s, poses 0-7, eyes shut and notes wiggling (8, 9) at the start of some loops
local function gyroidNow(clock)
    local step = math.floor((clock % 1.6) / 0.2)
    local loop = math.floor(clock / 1.6)
    if step == 0 and (loop % 5 == 0 or loop % 5 == 2) then
        return if math.floor((clock % 0.2) / 0.05) % 2 == 1 then 9 else 8
    end
    return step
end

-- The island's: 8 pictures of 0.2 s
local function islandNow(clock)
    return math.floor(clock / 0.2) % 8
end

-- apps.menu, apps.editor: { name, on(), open() }
return function(apps)
    local list = { apps.menu, apps.editor }
    apps.menu.color, apps.menu.icon, apps.menu.frames, apps.menu.frameNow = { 214, 150, 92 }, "Layout_GyroidApp_", 10, gyroidNow
    apps.editor.color, apps.editor.icon, apps.editor.frames, apps.editor.frameNow =
        { 86, 182, 194 }, "Layout_IslandEditorApp_", 8, islandNow
    local byId = {}
    for i, app in list do
        app.id, app.textures = FIRST_ID + i - 1, {}
        byId[app.id] = app
    end

    local function ptr(at)
        local v = if at == 0 then 0 else mem.read("u64", at)
        return if type(v) == "number" then v else 0
    end

    -- ---- in the list --------------------------------------------------------------------------------------------

    -- Room for `more` entries after the game's: its array is made larger only when it has to be
    local function makeRoom(sequence, more)
        local needed = sequence.count + more
        if sequence.capacity < needed then
            local made = mem.alloc(needed * 8)
            mem.copy(made, sequence.entriesAt, sequence.count * 8)
            sequence.entriesAt, sequence.capacity = made, needed
            print(`phone: room made for {needed} apps`)
        end
        local free, have = sequence.free, 0
        while free and have < more do
            have += 1
            free = free.next
        end
        for _ = have + 1, more do
            local entry = types.PhoneEntry.new()
            entry.next = sequence.free
            sequence.free = entry
        end
    end

    local appearing
    local told -- what the log says of the list

    types.MenuDeviceSeq.enterAppear:before(function(sequence)
        appearing = sequence
    end)

    types.MenuDeviceSeq.enterAppear:after(function()
        appearing = nil
    end)

    -- Between what makes the list and what shows it
    types.PhonePager.start:before(function(pager, config)
        local sequence = appearing
        if not sequence or sequence.pager ~= pager then
            return
        end
        local wanted = {}
        for _, app in list do
            if app.on() then
                table.insert(wanted, app)
            end
        end
        if #wanted == 0 then
            return
        end
        makeRoom(sequence, #wanted)
        for _, app in wanted do
            local entry = sequence.free
            sequence.free = entry.next
            entry.all = 0
            entry.app = app.id
            sequence.entries[sequence.count] = entry
            sequence.count += 1
        end
        local pages = (sequence.count - 1) // PER_PAGE + 1
        config.pages = math.min(pages, pager.pageCapacity)
        local said = `{sequence.count - #wanted} + {#wanted}/{sequence.capacity}/{pages}/{pager.pageCapacity}`
        if said ~= told then -- (once, and when it changes)
            told = said
            print(`phone: {sequence.count - #wanted} apps of the game's and {#wanted} of ours (room for {sequence.capacity}), {pages} pages of the {pager.pageCapacity} it can have`)
        end
    end)

    -- No red dot nor "new" on ours (the game's would be read past its own)
    game.hook(game.base + BADGE, "u(pi)", function(original, menu, id)
        if byId[id] then
            return 0
        end
        return original(menu, id)
    end)

    -- The phone's title for ours (as the modkit's phone does it for its apps: a "modkit:" text)
    local TITLE_UNITS = 64
    local titleAt = mem.alloc(TITLE_UNITS * 2)
    types.MenuDeviceSeq.showTitle:replace(function(original, sequence, index)
        local entry = index >= 0 and index < sequence.count and sequence.entries[index]
        local app = entry and byId[entry.app]
        local page = app and ui.pageOf(sequence)
        if not page then
            return original(sequence, index)
        end
        local parts = page:root().parts
        for i = 0, parts.textCount - 1 do
            local title = parts.texts[i]
            if title.pane and title.pane.pane.name == "T_Title_00" then
                local target = types.TextTarget.temp()
                target.control = title
                mem.setutf16(titleAt, TITLE_UNITS, app.name)
                types.TextTarget.set(target, "MenuDevice", `modkit:{titleAt}`)
            end
        end
    end)

    -- ---- chosen ---------------------------------------------------------------------------------------------------

    local shown = {} -- by button address: the grid's buttons that show ours: { button, app, index, texture }
    local chosen -- { app, at }: opened once the phone is put away

    -- What was chosen in the phone: ours puts it away, as B does (the game's handlers, by id, have none for ours)
    types.MenuDeviceSeq.updatePlay:before(function(sequence)
        if sequence.event ~= EVENT_DECIDE then
            return
        end
        local index = sequence.eventIndex
        local entry = index >= 0 and index < sequence.count and sequence.entries[index]
        local app = entry and byId[entry.app]
        if not app then
            return
        end
        sequence.event, sequence.eventIndex = EVENT_BACK, EVENT_NONE
        for _, it in shown do
            if it.index == index and it.button:isDecide() then
                it.button:cancelDecide()
            end
        end
        chosen = { app = app, at = os.clock() }
    end)

    local function phoneAway()
        local menus = types.MenuSequences.instance()
        local device = menus and menus.device
        if not device then
            return true
        end
        local ok, now = pcall(device.state, device)
        return ok and now == "idle"
    end

    game.onFrame(function()
        if not chosen then
            return
        end
        if phoneAway() then
            local app = chosen.app
            chosen = nil
            print(`phone: {app.name} opened`)
            app.open()
        elseif os.clock() - chosen.at > WAIT then
            chosen = nil
        end
    end)

    -- ---- drawn ----------------------------------------------------------------------------------------------------

    -- A button's "Type" frame, as showPage sets it
    local function setType(button, frame)
        local animation = ptr(ptr(button._address + ANIMATIONS))
        local setter = if animation ~= 0 then ptr(ptr(animation + 0x18) + SET_FRAME) else 0
        if setter ~= 0 then
            game.call(setter, "v(pf)", ptr(animation + 8), frame)
        end
    end

    -- (nil while it loads: asked again)
    local function textureOf(app, n)
        local found = app.textures[n]
        if not found then
            found = ui.texture(app.icon .. n)
            app.textures[n] = found
        end
        return found
    end

    local function giveBack(button)
        local icon, tile, gameIcon = button:find(ICON), button:find(TILE), button:find(GAME_ICON)
        if gameIcon and not gameIcon.visible then
            gameIcon.visible = true
        end
        if icon then
            icon.visible = false
        end
        if tile then
            tile.visible = false
        end
    end

    types.MenuDeviceSeq.showPage:after(function(sequence, at)
        local page = at[0]
        for i = 0, page.count - 1 do
            local button = page.buttons[i]
            local index = sequence.pager:indexOf(button)
            local entry = index >= 0 and index < sequence.count and sequence.entries[index]
            local app = entry and byId[entry.app]
            local was = shown[button._address]
            if app then
                setType(button, TYPE_FRAME)
                if was and was.app == app then
                    was.index = index
                else
                    shown[button._address] = { button = button, app = app, index = index }
                end
            elseif was then
                shown[button._address] = nil
                giveBack(button)
            end
        end
    end)

    local wheelWas, turned, turnedAt = nil, 0, -10 -- all it had turned; the part of a notch so far (a trackpad's)
    local function wheelEvent(sequence)
        if not game.mouse then
            return nil
        end
        local _, _, _, _, _, wheel = game.mouse()
        local now = os.clock()
        local by = if wheel and wheelWas then wheel - wheelWas else 0
        wheelWas = wheel
        if by * turned < 0 or by == 0 and now - turnedAt > 1 then
            turned = 0
        end
        turned += by
        local at = sequence._address
        if math.abs(turned) < 0.999 or sequence.event ~= EVENT_NONE or sequence.pages < 2 or now - turnedAt < WHEEL_REST
            or mem.read("s32", at + PAGE) ~= mem.read("s32", at + SHOWN) then
            turned = math.clamp(turned, -1, 1) -- (one page waits, not a whole spin)
            return nil
        end
        local event = if turned > 0 then EVENT_PREVIOUS else EVENT_NEXT
        turned, turnedAt = 0, now
        return event
    end
    types.MenuDeviceSeq.enterPlay:before(function() -- (what it turned while the phone was away is not for it)
        wheelWas, turned = nil, 0
    end)
    types.MenuDeviceSeq.updatePlay:before(function(sequence)
        local event = wheelEvent(sequence)
        if event then
            sequence.event = event
        end
    end)

    local function lerp(a, b, t)
        return a + (b - a) * t
    end

    -- (The phone's page is built while the game boots, when nothing can load yet: the textures load once it shows ours.)
    ui.pages.MenuDevicePage.onBuilt(function(page)
        table.clear(shown)
        page:onUpdate(function()
            if next(shown) == nil then
                return
            end
            local clock = os.clock()
            for _, it in shown do
                local app, button = it.app, it.button
                for k = 0, app.frames - 1 do
                    textureOf(app, k)
                end
                local icon, gameIcon, tile = button:find(ICON), button:find(GAME_ICON), button:find(TILE)
                local still, focused = button:find(NON_SELECT), button:find(SELECT)
                local group, icons, book = button:find(BOOK_GROUP), button:find(BOOK_ICONS), button:find(BOOK)
                local texture = textureOf(app, app.frameNow(clock))
                if not (icon and tile and still and focused and texture) then
                    continue
                end
                if it.texture ~= texture and icon:show(texture) then
                    it.texture = texture
                end
                if not it.texture then
                    continue
                end
                if gameIcon and gameIcon.visible then
                    gameIcon.visible = false
                end
                -- the tile: P_Base_00's place and size (N_NonSelect_00), which the cursor's animations turn into
                -- P_Base_Book's (N_Select_00)
                local t = focused.alpha / 255
                local k, place = still.scale.x, still.translate
                local kf, atf = focused.scale.x, focused.translate
                local s0, s1, bx, by = k * TILE_SCALE, kf * TILE_SCALE, atf.x, atf.y
                local base = group and button:find(BOOK_BASE)
                if base then
                    local kg = kf * group.scale.x
                    s1 = kg * base.scale.x
                    bx = atf.x + kf * group.translate.x + kg * base.translate.x
                    by = atf.y + kf * group.translate.y + kg * base.translate.y
                end
                local size = lerp(s0, s1, t)
                tile.scale = vector.create(size, size, 0)
                tile.translate = vector.create(lerp(place.x, bx, t), lerp(place.y, by, t), 0)
                tile.alpha = math.min(255, still.alpha + focused.alpha)
                local colour, lit = tile:material(0).white, LIGHTER * t
                colour[0] = math.floor(lerp(app.color[1], 255, lit) + 0.5)
                colour[1] = math.floor(lerp(app.color[2], 255, lit) + 0.5)
                colour[2] = math.floor(lerp(app.color[3], 255, lit) + 0.5)
                tile.visible, tile.moved = true, true
                -- the icon: where the game's is, and with the cursor where the original's P_Book_00 is
                local x1, y1, k1, tilt = atf.x, atf.y, kf * TILE_SCALE, 0
                if group and icons and book then
                    tilt = book.rotate.z
                    local half, r = ICON_SIZE * FOCUS_SCALE / 2, math.rad(tilt)
                    local cx, cy = -math.sin(r) * half, book.translate.y + math.cos(r) * half -- its middle
                    local gb, kb, gi, ki = group.translate, group.scale.x, icons.translate, icons.scale.x
                    x1 = atf.x + kf * (gb.x + kb * (gi.x + ki * cx))
                    y1 = atf.y + kf * (gb.y + kb * (gi.y + ki * cy))
                    k1 = kf * kb * ki
                end
                local scale = lerp(k * ICON_SCALE, k1 * FOCUS_SCALE, t)
                icon.size = vector.create(ICON_SIZE, ICON_SIZE)
                icon.scale = vector.create(scale, scale, 0)
                icon.translate = vector.create(lerp(place.x, x1, t), lerp(place.y, y1, t), 0)
                icon.rotate = vector.create(0, 0, tilt * t)
                icon.alpha = math.min(255, still.alpha + focused.alpha)
                icon.visible, icon.moved = true, true
            end
        end)
    end)
end
