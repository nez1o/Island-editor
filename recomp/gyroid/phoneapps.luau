-- The Gyroid's menu and the Island Editor in the NookPhone's first page, where Island Editor puts them (main.cpp, "The
-- Slumber phone app" and the island editor's app), with none of the game's files changed. The phone lists those of its
-- 18 apps that are unlocked (0x2e5a0e0) and has no Nook Miles (6) once Nook Miles+ (7) is, and only one of DIY Recipes
-- (3) and DIY Recipes+ (4): the apps take those places. A button shows its app's frame of the "Type" animation (showPage
-- sets it from a read-only table): ours are set again after it, the Gyroid's menu 4 (old Critterpedia's, which no app
-- has now: the cursor's orange tile) with the original's terracotta tile and its hopping gyroid on top (its frames:
-- Model/Layout_GyroidApp_<n>), the Island Editor 17, Happy Home Network's. The phone's title says their names. Choosing
-- one runs the app's handler (0x49dff58, by id), which puts the phone away and opens ours instead, as the original's do.
local acnh = require("@acnh")
local ui = require("@acnh/ui")

local types = acnh.types

local UNLOCKED, BADGE, HANDLERS = 0x2e5a0e0, 0x2e5fff8, 0x49dff58
local MILES, MILES_PLUS, DIY, DIY_PLUS = 6, 7, 3, 4
local EVENT_DECIDE, CLOSE_PHONE = 1, 8 -- the handler's result + 8: put the phone away
-- a button's animations (+0x2f0): the first is "Type"; its frame setter is [[it + 0x18] + 0x158] on [it + 8] (0x2e5b258)
local ANIMATIONS, SET_FRAME = 0x2f0, 0x158
local ICON, GAME_ICON, NON_SELECT, SELECT = "P_ModIcon_00", "P_Icon_00", "N_NonSelect_00", "N_Select_00"
local TILE, BOOK_GROUP, BOOK, BOOK_ICONS = "P_ModBase_00", "N_Book", "P_Book_00", "N_Icon_Book"
local ICON_SIZE, ICON_SCALE, ICON_FRAMES = 148, 0.71, 10 -- the game's icon: 148 at 0.71 in N_NonSelect_00
local TILE_SCALE, TILE_COLOR = 0.9, { 214, 150, 92 } -- P_Base_00's, and the original's "gyroid clay" for frame 4
-- with the cursor, the original's icon is P_Book_00: 148 at 0.82, its bottom middle at (0, y), y and its tilt as the
-- cursor's loop (SelectLoop) moves them, in N_Icon_Book (which the cursor's Select grows from 0.9 to 1.05)
local FOCUS_SCALE = 0.82

-- the menu's button: a tile of its own over the game's (whose colour the "Type" animation sets), drawn under our icon. The
-- game's frame 4 critters (shown with the cursor, under N_Icon_Book) go: no app of the game's has that frame any more.
ui.onLayout("LMenuDeviceBtn", function(layout)
    local tile = layout:copy("P_Base_00", TILE, nil, ICON)
    tile.visible = false
    layout:pane(BOOK_ICONS).visible = false
end)

-- apps.menu, apps.editor: { name, on(), open() }
return function(apps)
    local function ptr(at)
        local v = if at == 0 then 0 else mem.read("u64", at)
        return if type(v) == "number" then v else 0
    end

    local function odd(v) -- bit 0 of a u64 result
        if type(v) == "string" then
            v = tonumber(string.sub(v, -1), 16) or 0
        end
        return v % 2 == 1
    end

    apps.menu.frame, apps.editor.frame = 4, 17

    local slots = {} -- by the app's id: ours that is there now

    -- An app of ours in the place of the game's app `id`, or (nil) the game's own again. (Its name label stays the
    -- game's: other code looks labels up in its own way. The phone's title is set when ours has the cursor.)
    local function place(id, app)
        slots[id] = app
    end

    -- A button's "Type" frame, as showPage sets it
    local function setType(button, frame)
        local animation = ptr(ptr(button._address + ANIMATIONS))
        local setter = if animation ~= 0 then ptr(ptr(animation + 0x18) + SET_FRAME) else 0
        if setter ~= 0 then
            game.call(setter, "v(pf)", ptr(animation + 8), frame)
        end
    end

    -- The phone's title for ours (as the modkit's phone does it for its apps: a "modkit:" text)
    local TITLE_UNITS = 64
    local titleAt = mem.alloc(TITLE_UNITS * 2)
    types.MenuDeviceSeq.showTitle:replace(function(original, sequence, index)
        local entry = index >= 0 and index < sequence.count and sequence.entries[index]
        local app = entry and slots[entry.app]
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

    -- Unlocked: Nook Miles is the menu while Nook Miles+ is; the hidden DIY app is the editor
    game.hook(game.base + UNLOCKED, "l(pi)", function(original, player, id)
        if id == MILES then
            local ours = apps.menu.on() and odd(original(player, MILES_PLUS))
            place(MILES, if ours then apps.menu else nil)
            if ours then
                return 1
            end
        elseif id == DIY or id == DIY_PLUS then
            local slot = if apps.editor.on() then (if odd(original(player, DIY_PLUS)) then DIY else DIY_PLUS) else nil
            place(DIY, if slot == DIY then apps.editor else nil)
            place(DIY_PLUS, if slot == DIY_PLUS then apps.editor else nil)
            if id == slot then
                return 1
            end
        end
        return original(player, id)
    end)

    -- No red dot (Nook Miles' rewards) nor "new" on ours
    game.hook(game.base + BADGE, "u(pi)", function(original, menu, id)
        if slots[id] then
            return 0
        end
        return original(menu, id)
    end)

    -- What was chosen in the phone: its handlers are the game's (DIY's two may be one function)
    local decided
    types.MenuDeviceSeq.updatePlay:before(function(sequence)
        if sequence.event == EVENT_DECIDE then
            local index = sequence.eventIndex
            local entry = index >= 0 and index < sequence.count and sequence.entries[index]
            decided = entry and entry.app
        end
    end)

    local hooked = {}
    for _, id in { MILES, DIY, DIY_PLUS } do
        local handler = ptr(game.base + HANDLERS + id * 8)
        if handler ~= 0 and not hooked[handler] then
            hooked[handler] = true
            game.hook(handler, "v(pp)", function(original, result, player)
                local app = decided and slots[decided]
                decided = nil
                if not app then
                    return original(result, player)
                end
                mem.write("u8", result + CLOSE_PHONE, 1)
                print(`phone: {app.name} opened`)
                app.open()
            end)
        end
    end

    -- ---- the gyroid that hops in the menu's icon (BobNow: 8 steps of 0.2 s, a blink on some loops) -----------------

    local function frameNow()
        local clock = os.clock()
        local step = math.floor((clock % 1.6) / 0.2)
        local loop = math.floor(clock / 1.6)
        if step == 0 and (loop % 5 == 0 or loop % 5 == 2) then
            return if math.floor((clock % 0.2) / 0.05) % 2 == 1 then 9 else 8 -- eyes shut, notes wiggling
        end
        return step -- pose * 4 + hop step
    end

    local textures = {}
    local function textureOf(n)
        textures[n] = textures[n] or ui.texture(`Layout_GyroidApp_{n}`)
        return textures[n]
    end

    local shown = {} -- by button address: the grid's buttons that show the menu: { button, texture }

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
            local app = entry and slots[entry.app]
            if app then
                setType(button, app.frame)
            end
            if app == apps.menu then
                shown[button._address] = shown[button._address] or { button = button }
            elseif shown[button._address] then
                shown[button._address] = nil
                giveBack(button)
            end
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
            for k = 0, ICON_FRAMES - 1 do
                textureOf(k)
            end
            local n = frameNow()
            for _, it in shown do
                local button = it.button
                local icon, gameIcon, tile = button:find(ICON), button:find(GAME_ICON), button:find(TILE)
                local still, focused = button:find(NON_SELECT), button:find(SELECT)
                local group, icons, book = button:find(BOOK_GROUP), button:find(BOOK_ICONS), button:find(BOOK)
                local texture = textureOf(n)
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
                -- the tile: N_NonSelect_00's place and size, which the cursor's animations fade into N_Select_00's
                local k, at = still.scale.x, still.translate
                tile.scale = vector.create(k * TILE_SCALE, k * TILE_SCALE, 0)
                tile.translate, tile.alpha = at, still.alpha
                local colour = tile:material(0).white
                colour[0], colour[1], colour[2] = TILE_COLOR[1], TILE_COLOR[2], TILE_COLOR[3]
                tile.visible, tile.moved = true, true
                -- the gyroid: where the game's icon is, and with the cursor where the original's P_Book_00 is
                local t = focused.alpha / 255
                local kf, atf = focused.scale.x, focused.translate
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
                icon.translate = vector.create(lerp(at.x, x1, t), lerp(at.y, y1, t), 0)
                icon.rotate = vector.create(0, 0, tilt * t)
                icon.alpha = math.min(255, still.alpha + focused.alpha)
                icon.visible, icon.moved = true, true
            end
        end)
    end)

    return {
        -- whether an app of ours is in the phone now
        placed = function(app)
            for _, there in slots do
                if there == app then
                    return true
                end
            end
            return false
        end,
    }
end
