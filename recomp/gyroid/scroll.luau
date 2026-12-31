-- The mouse's middle button on the editor's item menu, as in a web browser: pressed, a mark stays there and the list
-- under it scrolls towards the pointer, the faster the further away that is; pressed again, or any other button, it
-- stops. Held down and moved, it stops as it is let go. (PC only: game.mouse() tells of that button in this port's own
-- build of the program; without it nothing here does anything.)
-- And the list's scroll bar: hold the left button on it and drag, or press anywhere along it.
-- The list (Lp::UI::ScrollBtnListCtrl) scrolls by its own request, a row an update: the fields its key handlers write
-- (main+0x3762978, 0x3762ab4) and its update (0x375fd8c) runs, as the PC program has the wheel do it.
local screen = require("@acnh/screen")

return function(ed)
    if not game.captureMouse then
        return -- (no mouse there)
    end
    local ptr = ed.ptr
    local LIST_UPDATE, SCROLL_SOUND = 0x375fd8c, 0x3765950
    local COLUMNS, BUTTONS, STATE, VERTICAL, ITEMS = 0x2e8, 0x210, 0x298, 0x30c, 0x3cc
    local BUTTON_COUNT, FOCUS_NODE, CENTRE, SIZE = 0x208, 0x218, 0x14a0, 0x14a8
    local FLAGS, KIND, DIRECTION, BY, ALTERNATE = 0x3e8, 0x3ec, 0x3f0, 0x3f4, 0x3f8
    local SCROLLING, SCROLL_TO, SCROLL_AT, SCROLL_BY = 0x418, 0x420, 0x424, 0x428
    local FIRST, LAST_FIRST, ROW, COLUMN = 0x430, 0x434, 0x440, 0x444
    local PLAY, LINE, PAGE, STILL, LOOPS = 2, 2, 3, 2, 2
    -- this port's own choices, in points of the 1280 x 720 picture: nothing scrolls this near the mark; a row a second
    -- for each STEP further, twice that at DOUBLE, three times at two of it; rows a second and an update at most (the
    -- whole list has some 2000)
    local NEAR, STEP, DOUBLE, FASTEST, AT_ONCE = 14, 10, 80, 240, 8
    local BESIDE = 24 -- still on a list this far beside it, as the wheel
    -- the scroll bar (game::UISys::ScrollBarCtrl): where its knob is, from 0 to 1, and the places it has at both, on the
    -- layout; PUT_KNOB shows it there. In a list that goes down, 1 is the top
    local BAR, BAR_VTABLES, PUT_KNOB = 0x200, { [0x49fcb50] = true, [0x4a919d0] = true }, 0x3c759c4
    local AXIS, FROM, TO, AT = 0x2b0, 0x2b4, 0x2c0, 0x2e0
    local GRAB_X, GRAB_Y = 20, 24 -- this port's own: on the bar this far beside it, on the knob this far from its middle

    local mark = nil -- { x, y, since, moved, held, list }
    local press = nil -- the left button went down here: { x, y, frames } (a list may not update on every frame)
    local drag = nil -- { list, by (the pointer from the knob's middle), at (0 the top, 1 the end), frames since its list was seen }
    local pin = nil -- { bar, list, at, left }: the knob stays in the hand; the list glides after it, also once let go
    local leftWas = true
    local x, y = 0, 0 -- the pointer
    local middleWas = false
    local due = 0 -- rows not yet asked for (down positive)
    local lastAt = os.clock()

    local function onList(l) -- the mark is in the list's columns
        local lo, hi = math.huge, -math.huge
        local buttons = ptr(l + BUTTONS)
        for k = 0, math.min(mem.read("s32", l + COLUMNS), mem.read("s32", l + BUTTON_COUNT), 32) - 1 do
            local b = ptr(buttons + k * 8)
            local node = if b ~= 0 then ptr(b + FOCUS_NODE) else 0
            if node ~= 0 then
                local middle, half = mem.read("f32", node + CENTRE), mem.read("f32", node + SIZE) / 2
                lo, hi = math.min(lo, middle - half), math.max(hi, middle + half)
            end
        end
        local at = (mark.x - 640) * 1.5
        return at >= lo - BESIDE * 1.5 and at <= hi + BESIDE * 1.5
    end

    local function ask(l, dir) -- so many rows up (below 0) or down: how many were asked for, none at the list's end
        local items, columns = mem.read("s32", l + ITEMS), mem.read("s32", l + COLUMNS)
        if columns < 1 or items < 1 then
            return 0
        end
        local down = if dir > 0 then 1 else 0
        if bit32.btest(mem.read("u8", l + FLAGS), LOOPS) then
            mem.write("s32", l + KIND, LINE)
            dir = math.sign(dir)
            mem.write("s32", l + BY, dir)
        else
            local top, cursor, turns = mem.read("s32", l + FIRST), mem.read("s32", l + ROW), false
            local way, to = mem.read("s32", l + SCROLLING), mem.read("s32", l + SCROLL_TO)
            if way ~= STILL and math.abs(mem.read("f32", l + SCROLL_BY) - mem.read("f32", l + SCROLL_AT)) > 1e-4 then
                turns = way ~= down
                if turns then
                    cursor = top + math.abs(to - cursor)
                else
                    top = to
                end
            end
            dir = if dir > 0 then math.min(dir, mem.read("s32", l + LAST_FIRST) - top) else math.max(dir, -top)
            if dir == 0 or (dir > 0) ~= (down == 1) then
                return 0
            end
            local row = math.clamp(cursor + dir, 0, (items - 1) // columns)
            if row ~= cursor + dir then
                mem.write("s32", l + ROW, if turns then to + (row - dir - top) else row - dir)
            end
            mem.write("s32", l + KIND, PAGE)
            mem.write("s32", l + BY, math.min(row * columns + mem.read("s32", l + COLUMN), items - 1))
        end
        mem.write("s32", l + DIRECTION, down)
        mem.write("u8", l + ALTERNATE, 1)
        return dir
    end

    local function barOf(l) -- its scroll bar, where it is on the screen: x, the knob's y at the top, at the end; or nil
        local bar = ptr(l + BAR)
        if bar == 0 or not BAR_VTABLES[ptr(bar) - game.base] or mem.read("u32", bar + AXIS) ~= 1 then
            return nil
        end
        local top = 360 - mem.read("f32", bar + TO + 4) / 1.5
        local bottom = 360 - mem.read("f32", bar + FROM + 4) / 1.5
        if not (bottom - top > 1) then
            return nil
        end
        return bar, 640 + mem.read("f32", bar + TO) / 1.5, top, bottom
    end

    local function dragBar(l) -- before the list's update
        local last = mem.read("s32", l + LAST_FIRST)
        if press and last > 0 then
            local bar, bx, top, bottom = barOf(l)
            if bar and math.abs(press.x - bx) <= GRAB_X and press.y >= top - GRAB_Y and press.y <= bottom + GRAB_Y then
                local knob = top + (1 - mem.read("f32", bar + AT)) * (bottom - top)
                local by = press.y - knob
                drag = { list = l, by = if math.abs(by) <= GRAB_Y then by else 0, at = 0, frames = 0 }
                press = nil
            end
        end
        if not drag or drag.list ~= l then
            return
        end
        local bar, _, top, bottom = barOf(l)
        if not bar or last < 1 then
            drag = nil
            return
        end
        drag.frames = 0
        drag.at = math.clamp((y - drag.by - top) / (bottom - top), 0, 1)
        if mem.read("s32", l + KIND) == 0 then
            -- where it is or is on its way to
            local top_ = mem.read("s32", l + FIRST)
            if mem.read("s32", l + SCROLLING) ~= STILL
                and math.abs(mem.read("f32", l + SCROLL_BY) - mem.read("f32", l + SCROLL_AT)) > 1e-4 then
                top_ = mem.read("s32", l + SCROLL_TO)
            end
            local rows = math.round(drag.at * last) - top_
            if rows ~= 0 then
                ask(l, rows)
            end
        end
    end

    game.hook(game.base + LIST_UPDATE, "v(p)", function(original, l)
        if l ~= 0 and (press or drag) and mem.read("s32", l + STATE) == PLAY and mem.read("s32", l + VERTICAL) ~= 0 then
            dragBar(l)
        end
        if mark and l ~= 0 and (mark.list == nil or mark.list == l) and mem.read("s32", l + STATE) == PLAY
            and mem.read("s32", l + VERTICAL) ~= 0 then
            if not mark.list and mem.read("s32", l + LAST_FIRST) > 0 and onList(l) then
                mark.list = l
            end
            if mark.list == l and math.abs(due) >= 1 and mem.read("s32", l + KIND) == 0 then
                local rows = math.min(math.floor(math.abs(due)), AT_ONCE)
                local dir = ask(l, if due > 0 then rows else -rows)
                if dir ~= 0 then
                    due -= dir
                    if mem.read("s32", l + KIND) == PAGE then
                        game.call(game.base + SCROLL_SOUND, "v(puu)", l, if dir > 0 then 1 else 0, 1)
                    end
                else
                    due = 0
                end
            end
        end
        original(l)
        if drag and drag.list == l then
            pin = { bar = ptr(l + BAR), list = l, at = 1 - drag.at, left = 90 }
        elseif pin and pin.list == l then
            pin.left -= 1
            local there = mem.read("s32", l + SCROLLING) == STILL
                or math.abs(mem.read("f32", l + SCROLL_BY) - mem.read("f32", l + SCROLL_AT)) < 0.5
            if there or pin.left <= 0 or mark then
                pin = nil
            end
        end
    end)
    game.hook(game.base + PUT_KNOB, "v(p)", function(original, bar) -- (the list tells its bar where it is itself)
        if pin and pin.bar == bar and bar ~= 0 then
            mem.write("f32", bar + AT, pin.at)
        end
        original(bar)
    end)

    -- The mark, in the looks of the game's own menus: a cream bubble with a teal rim, an arrow up and one down. The one
    -- it scrolls towards nods, the faster the list goes the further, and the other fades; it pops in as the game's do
    local shown = nil
    local TEAL, PAPER, SHADOW = { 46, 186, 161 }, { 255, 250, 230 }, { 70, 60, 40 } -- (as in the game's picture)
    local WIDE, HIGH, RIM, POP, NODS = 72, 104, 5, 0.16, 2.5 -- points of 1920 x 1080; seconds; nods a second
    local HAND = { N_Select_00 = true, N_Normal_00 = true, N_Drag_00 = false, N_Cursor_00 = true, N_Side_00 = false }
    local function towards() -- -1 (up) to 1 (down): how fast it scrolls
        if not mark then
            return 0
        end
        local by = y - mark.y
        return if math.abs(by) <= NEAR then 0 else math.sign(by) * math.min(1, 0.35 + math.abs(by) / 250)
    end
    local function hand(root) -- where itemmenu.luau has the game's own; its box is 100 wide
        root:part("LCursor", {
            x = function() return (x - 640) * 1.5 - 6.5 - 50 end,
            y = function() return (360 - y) * 1.5 + 6 + 50 end,
            onTop = true,
            onFrame = function(control)
                for name, is in HAND do
                    local pane = control:find(name)
                    if pane then
                        pane.visible = is
                    end
                end
            end,
        })
    end
    local held = nil -- the hand alone, while the bar is dragged (the game puts its own away while the list moves)
    local function showHand(yes)
        if held and not yes then
            held:close()
            held = nil
        elseif yes and not held then
            held = screen.new({ passive = true, sounds = false, fade = 0.05, build = hand })
            held:open()
        end
    end
    local function showMark(yes)
        if shown and not yes then
            shown:close()
            shown = nil
        elseif yes and not shown then
            local px, py = (mark.x - 640) * 1.5, (360 - mark.y) * 1.5
            local since = os.clock()
            shown = screen.new({ passive = true, sounds = false, fade = 0.05, build = function(root)
                local g = root:group({ x = px, y = py, scale = function()
                    local t = math.clamp((os.clock() - since) / POP, 0, 1)
                    return 1 + 2.7 * (t - 1) ^ 3 + 1.7 * (t - 1) ^ 2 -- (a little past its size, then back)
                end })
                hand(root)
                g:panel({ y = -4, width = WIDE + 4, height = HIGH + 4, radius = WIDE / 2 + 2, color = SHADOW, alpha = 0.25 })
                g:panel({ width = WIDE, height = HIGH, radius = WIDE / 2, color = TEAL })
                g:panel({ width = WIDE - RIM * 2, height = HIGH - RIM * 2, radius = WIDE / 2 - RIM, color = PAPER })
                g:panel({ width = 12, height = 12, radius = 6, color = TEAL })
                for _, way in { 1, -1 } do -- (up is positive here)
                    local arrow = g:group({
                        y = function()
                            local on = math.max(0, -towards() * way)
                            return way * (24 + on * 3 * (1 + math.sin(os.clock() * NODS * 2 * math.pi)))
                        end,
                        alpha = function()
                            return if towards() * way > 0 then 0.35 else 1
                        end,
                    })
                    for _, side in { 1, -1 } do -- two rounded strokes
                        arrow:panel({ x = side * 6.5, width = 22, height = 9, radius = 4.5, color = TEAL,
                            rotate = -side * way * 38 })
                    end
                end
            end })
            shown:open()
        end
    end

    game.onFrame(function()
        local now = os.clock()
        local dt = math.clamp(now - lastAt, 0, 0.1)
        lastAt = now
        if not (ed.layout() ~= 0 and ed.menuOver() and ed.map()) then
            mark, middleWas, due = nil, true, 0 -- (a press from before the menu is none of its)
            press, drag, pin, leftWas = nil, nil, nil, true
            showMark(false)
            showHand(false)
            return
        end
        local px, py, _, left, right, _, middle = game.mouse()
        if not px then
            mark, press, drag, pin = nil, nil, nil, nil
            showMark(false)
            showHand(false)
            return
        end
        x, y, middle, left = px, py, middle == true, left == true
        if left and not leftWas and not mark then
            press = { x = x, y = y, frames = 0 }
        elseif press then
            press.frames += 1
            if not left or press.frames > 6 then
                press = nil
            end
        end
        leftWas = left
        if drag then
            drag.frames += 1
            if not left or drag.frames > 20 then -- (let go of, or its list is gone)
                drag = nil
            end
        end
        local pressed = middle and not middleWas
        middleWas = middle
        if mark then
            mark.moved = mark.moved or math.abs(y - mark.y) > NEAR
            if pressed or left or right or not middle and mark.held and mark.moved then
                mark, due = nil, 0
            else
                mark.held = mark.held and middle
                local far = math.max(0, math.abs(y - mark.y) - NEAR)
                local speed = math.min(far / STEP * (1 + far / DOUBLE), FASTEST)
                if speed == 0 then
                    due = 0
                else
                    due += (if y > mark.y then speed else -speed) * dt
                    due = math.clamp(due, -AT_ONCE, AT_ONCE)
                end
                if not mark.list and now - mark.since > 0.25 then -- (no list that scrolls there)
                    mark, due = nil, 0
                end
            end
        elseif pressed then
            mark, due = { x = x, y = y, since = now, moved = false, held = true, list = nil }, 0
        end
        showMark(mark ~= nil and mark.list ~= nil)
        showHand(not shown and (drag ~= nil or pin ~= nil))
        if shown or held then
            ed.scrolledAt = now -- (itemmenu.luau: the hand stays the mouse's)
        end
    end)
    game.onUnload(function()
        showMark(false)
        showHand(false)
    end)
end
