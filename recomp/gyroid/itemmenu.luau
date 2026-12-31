-- The mouse in the game's menus: the editor's item menu (D-pad right), the NookPhone, the pockets and all others with the
-- game's hand. That hand is the pointer there: it
-- goes where the mouse goes, over the items, between them and up to the tabs, instead of from item to item; the PC's
-- own arrow is hidden meanwhile. What is under it is still chosen as before (the program moves the menu's cursor to
-- the item the mouse is over). The pad has the hand back as soon as it moves the cursor. A click on a tab opens it.
-- (PC only: game.mouse, and for the hand game.hidePointer, which this port's own build of the program has.)
local ui = require("@acnh/ui")

return function(ed)
    if not game.mouse then
        return
    end
    local ptr = ed.ptr
    local function f32(at)
        return mem.read("f32", at)
    end

    -- ---- the hand ------------------------------------------------------------------------------------------------
    -- One sequence has it for every menu (SelectCursorSeq). Each frame (PUT_HAND) it puts it at the item the cursor is
    -- on, or, with OWN_PLACE set, at a place it is given on the layout, for that frame; the hand hangs at the lower
    -- right corner of a frame of FRAME's size there. The fingertip is that far from the corner (as drawn in the middle
    -- of its small swing). Some things have the hand point at them from their left (an answer in a talk): which it is to
    -- be, TURN tells as the cursor comes to one (1 up, 2 sideways), until PUT_HAND has turned it
    local PUT_HAND = 0x3101008
    local NODE, OWN_PLACE, PLACE, FRAME = 0x218, 0x270, 0x274, 0x27c
    local TIP_X, TIP_Y = 6.5, -6
    local TURN, SIDEWAYS, SIDE_X, SIDE_Y = 0x268, 2, -4, 0

    if game.hidePointer then
        local sideways = false
        local follows, lastX, lastY, lastWheel, usedAt, node = false, nil, nil, 0, 0, 0
        -- this port's own: the cursor went elsewhere this long after the mouse was used: by the pad. (A click on a tab
        -- has the game fill the list anew, and its cursor goes to the first item then.)
        local PAD_FROM = 0.6
        -- Whether the game's hand is there: as PUT_HAND itself tells, before it puts it anywhere (what its cursor is on
        -- is the last of those on that page, has a place, and the hand isn't being taken away)
        local HIDES, OWNER, COUNT, LAST, ON_PANE = 0x26c, 0x18, 0x18, 0x20, 0x14c8
        local function handUp(at)
            local on = ptr(at + NODE)
            if on == 0 or mem.read("u8", at + HIDES) ~= 0 or ptr(on + ON_PANE) == 0 then
                return false
            end
            local owner = ptr(on + OWNER)
            local last = if owner ~= 0 and mem.read("u32", owner + COUNT) ~= 0 then ptr(ptr(owner + LAST)) else 0
            return last ~= 0 and ptr(last + 0x10) == on
        end
        -- Something carried goes from place to place with the game's hand (an item in the pockets), so the hand is left to the
        -- game while it is closed: how far its GRAB animation is, 0 open, 1 closed
        local PAGE, OTHER_HAND, PAGE_HAND, GRAB, PLAYED, FRAME_NOW = 0x210, 0x220, 0x570, 0x210, 8, 0x20
        local function closed(at)
            local hand = ptr(at + OTHER_HAND)
            hand = if hand ~= 0 then hand else ptr(ptr(at + PAGE) + PAGE_HAND)
            local grab = if hand ~= 0 then ptr(hand + GRAB) else 0
            local played = if grab ~= 0 then ptr(grab + PLAYED) else 0
            return played ~= 0 and mem.read("f32", played + FRAME_NOW) > 0
        end
        -- (only around that function: with OWN_PLACE already set, a list that gets its cursor back doesn't show the
        -- hand again)
        game.hook(game.base + PUT_HAND, "v(p)", function(original, at)
            local turn = mem.read("u32", at + TURN)
            if turn ~= 0 then
                sideways = turn == SIDEWAYS
            end
            -- (a list racing by selects things and lets go of them, and the hand comes and goes: scroll.luau has one of its
            -- own as long as it scrolls. This one waits out of the picture, and is the mouse's again after)
            local now = os.clock()
            local scrolls = now - (ed.scrolledAt or -1) < 0.1
            if scrolls then
                follows, usedAt = true, now
            end
            local x, y, left, wheel, middle, _ = nil, nil, nil, nil, nil, nil
            if scrolls or handUp(at) then
                x, y, _, left, _, wheel, middle = game.mouse()
            end
            if not x then
                if now - usedAt >= PAD_FROM then -- (not for the moments a list has no cursor)
                    follows, lastX = false, nil
                end
                return original(at)
            end
            if lastX and (x ~= lastX or y ~= lastY) then -- (from the mouse's first move in the menu)
                follows, usedAt = true, now
            elseif left or middle or wheel ~= lastWheel then
                usedAt = now
            end
            lastX, lastY, lastWheel = x, y, wheel
            local on = ptr(at + NODE)
            if on ~= node then
                follows = follows and now - usedAt < PAD_FROM
                node = on
            end
            local away = if scrolls then 4000 else 0
            local own = mem.read("u8", at + OWN_PLACE) -- (not 0: the game has a place of its own for it)
            local ours = scrolls or follows and not closed(at) and own == 0
            if ours then
                mem.write("u8", at + OWN_PLACE, 1)
                mem.write("f32", at + PLACE, (x - 640) * 1.5 - (if sideways then SIDE_X else TIP_X) + away)
                mem.write("f32", at + PLACE + 4, (360 - y) * 1.5 - (if sideways then SIDE_Y else TIP_Y))
                mem.write("f32", at + FRAME, 0)
                mem.write("f32", at + FRAME + 4, 0)
                game.hidePointer()
            end
            original(at)
            if ours then
                mem.write("u8", at + OWN_PLACE, own) -- (while the hand comes or goes, the game leaves that to later)
            end
        end)
    end

    -- ---- the tabs ------------------------------------------------------------------------------------------------
    -- WherearenStorageSeq's own tab control, and what the L and R buttons do with it (0x3036230): so many tabs on
    -- (0x3037830, no further than the last), then, if it went anywhere, it is told from which and which way (0x30379f0)
    local TABS, TABS_VTABLE = 0x1c258, 0x4a03940
    local STEP, TOLD, WHICH = 0x3037830, 0x30379f0, 0x30377a0
    local FIRST, NODE, COUNT, INDEX, KEY_R = 0x10, 0x1c, 0x28, 0x34, 0x48
    local ENABLED, ROOT_PANE, PANE = 0xbc, 0x1d0, 8
    local BACK, ON = 1, 2
    local MATRIX_X, MATRIX_Y = 0x7c, 0x8c
    -- of the 1280 x 720 picture: half a tab's room (they are 98 of the layout's units apart), and up and down
    local HALF, UP, DOWN = 98 / 3, 38, 34

    local function tabAt(tabs, x, y) -- 0 for the first, or nil
        local item = ptr(tabs + FIRST)
        for i = 0, math.min(mem.read("s32", tabs + COUNT), 32) - 1 do
            if item == 0 or item == tabs + 8 then
                return nil
            end
            local holder = ptr(item - mem.read("s32", tabs + NODE) + ROOT_PANE)
            local pane = if holder ~= 0 then ptr(holder + PANE) else 0
            if pane ~= 0 then
                local tx, ty = 640 + f32(pane + MATRIX_X) / 1.5, 360 - f32(pane + MATRIX_Y) / 1.5
                if math.abs(x - tx) <= HALF and y >= ty - UP and y <= ty + DOWN then
                    return i
                end
            end
            item = ptr(item + 8)
        end
        return nil
    end

    -- where the game does it itself: as the page takes its input (Page.manipulateImpl), after its cursor and buttons.
    -- (Later in the frame the hand saw the list without a cursor, and went out)
    local INPUT = 0x3c58d24
    local pages = {} -- the item list's page -> its sequence
    local wasDown = true
    ui.pages.WherearenStoragePage.onBuilt(function(page)
        page:onUpdate(function(sequence)
            pages[page.view._address] = sequence and sequence._address
        end)
    end)
    game.hook(game.base + INPUT, "v(ppb)", function(original, page, input, blocked)
        original(page, input, blocked)
        local sequence = pages[page]
        if not sequence then
            return
        end
        local x, y, _, left = game.mouse()
        local pressed = left == true and not wasDown
        wasDown = left == true
        if not x or not pressed or blocked or ed.layout() == 0 or not ed.map() or not ed.menuOver() then
            return
        end
        local tabs = sequence + TABS
        if ptr(tabs) ~= game.base + TABS_VTABLE then
            return
        end
        local key = ptr(tabs + KEY_R)
        if key == 0 or mem.read("u8", key + ENABLED) == 0 then -- (the game takes no L or R now)
            return
        end
        local to, from = tabAt(tabs, x, y), mem.read("s32", tabs + INDEX)
        if to and to ~= from then
            local which = game.call(game.base + WHICH, "i(p)", tabs)
            if game.call(game.base + STEP, "i(pi)", tabs, to - from) ~= 0 then
                game.call(game.base + TOLD, "v(piii)", tabs, which, from, if to > from then ON else BACK)
            end
        end
    end)
end
