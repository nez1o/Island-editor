-- The island editor's help guide: a sheet of crumpled paper with every button of the editor, a page for each thing to do. Hold L
-- and press - to open it (keyboard: Q + Esc), or its row in the Camera & cursor panel; left / right, L / R or A turns the
-- page, B closes it. A button beside the game's own at the bottom right (Turn Guide Off, Camera, Finish) says so all the time,
-- and one beside that has Undo and Redo with their keys (undo.luau), each pale while there is nothing to undo or redo.
-- On a PC the keyboard's keys (as the game comes) are at the right, and the mouse has a page of its own: the middle button
-- opens the guide and closes it; in it the game's hand is the pointer: a click on a leaf shows that page, on < and > the
-- next, on Close or the cross closes, the wheel turns pages, a right click closes. While it is open the editor gets no buttons.
-- Few parts: with a few hundred more (dots on the paper) the game had no room left to draw all of a frame's menus, and
-- parts of its own went missing.
local screen = require("@acnh/screen")
local sprite = require("./sprite")
local icons = require("./icons")
local paper = require("./paper")

-- the parts of the game's hand that show
local HAND = { N_Select_00 = true, N_Normal_00 = true, N_Drag_00 = false, N_Cursor_00 = true, N_Side_00 = false }
local PC = game.captureMouse ~= nil -- (only the PC versions give mods the mouse)
local A, B, L, R, MINUS = 0x1, 0x2, 0x40, 0x80, 0x800
local LEFT, RIGHT = 0x11000, 0x44000 -- the D-pad's or the left stick's
local FRESH = 0.2 -- seconds: what opened it doesn't turn its page
-- The button: on the 1920 x 1080 of a layout, from its middle. The game's own three start at 111 right, 498 down of it
-- (measured on the screen), 58 high; other languages' are longer, so it is a little away
local BUTTON_RIGHT, BUTTON_Y, BUTTON_H = 92, -498, 56
local BUTTON_GAP, PALE = 22, 0.4 -- between the two; how much of one shows that would do nothing

local S = 1.5
local W, H = 684 * S, 490 * S
local BORDER, HEAD, FOOT = 3 * S, 66 * S, 44 * S
local TOP, ROW, ROWS = 78 * S, 44 * S, 8
local KEY_H, KEYS_LEFT, TEXT_LEFT, PC_W = 28 * S, 22 * S, 172 * S, 130 * S
local C = {
    title = { 255, 255, 255 }, text = paper.colors.text, dim = paper.colors.dim,
    key = { 114, 90, 62 }, white = { 255, 255, 255 }, pad = { 176, 152, 118 }, cap = { 255, 252, 242 },
    capEdge = { 214, 198, 164 },
}

-- A page: title, its header's colour, its rows: { keys, what they do, the keyboard's }. In the keys: "+" between two
-- held together, "/" between two of which either; dpad:up ..., stick:left / right, and icon:1-4 the tools' (pill.luau).
local PAGES = {
    {
        title = "Moving things", color = { 98, 184, 104 },
        { "Hold A", "Pick up, let go to put down", "Space" },
        { "A", "Turn it", "Space" },
        { "Y", "Remove it", "F" },
        { "ZL / ZR", "Copy furniture", "Z / C" },
        { "Hold R", "Select several things", "E" },
        { "L", "Switch the layer", "Q" },
        { "+", "Furniture or fences", "Enter" },
        { "stick:left", "Move the hand", "W A S D" },
    },
    {
        title = "Adding new things", color = { 242, 140, 66 },
        { "dpad:right", "Item list: furniture and more", "Right" },
        { "dpad:left", "Bridges, inclines and shops", "Left" },
        { "X", "On a house: change its outside", "X" },
        { "X", "On a bridge or incline: its look", "X" },
        { "ZL", "Turn a bridge you placed", "Z" },
        { "ZR", "Resize a bridge you placed", "C" },
        { "Hold A", "Carry a house or a villager", "Space" },
    },
    {
        title = "Shaping the land", color = { 150, 122, 214 },
        { "dpad:down", "Terraforming on or off", "Down" },
        { "+", "Next tool", "Enter" },
        { "icon:1", "Cliffs: A higher, Y lower", "Space / F" },
        { "icon:2", "Corners: A round, Y square", "Space / F" },
        { "icon:3", "Water: A adds, Y takes away", "Space / F" },
        { "icon:4", "Waterfall: A adds, Y takes away", "Space / F" },
        { "Hold A", "Keep going as you move", "Space" },
    },
    {
        title = "Camera and view", color = { 74, 156, 224 },
        { "stick:right", if PC then "Turn, and zoom up / down" else "Turn left / right", "I J K L" },
        { "dpad:up", "Time of day and weather", "Up" },
        { "L + X", "Camera & cursor panel", "Q + X" },
        { "", "In it: zoom, angle, cursor speed," },
        { "", "how finely things are placed," },
        { "", "and Reset camera" },
    },
    {
        title = "Undo and finish", color = { 236, 110, 134 },
        { "L + ZL", "Undo", "Q + Z" },
        { "L + ZR", "Redo", "Q + C" },
        { "L + -", if PC then "This guide (or middle click)" else "This guide", "Q + Esc" },
        { "-", "The game's button hints on / off", "Esc" },
        { "B", "Finish", "Shift" },
    },
}
if PC then
    table.insert(PAGES, {
        title = "Mouse", color = { 56, 186, 160 }, wide = true,
        { "Left click", "Pick up, put down" },
        { "Hold left", "Drag a thing; from empty ground: select several" },
        { "Hold right", "Move left / right: turn the camera" },
        { "Hold both", "Move up / down: tilt the camera" },
        { "Right x 2", "Double click: reset the camera" },
        { "Wheel", "Zoom" },
        { "Right click", "Terraforming: take away" },
        { "Middle", "Click the wheel: this guide" },
    })
end

-- A box's middle from its top left corner and size, in the book (whose middle is 0, 0, up is more)
local function at(left, top, width, height)
    return left + width / 2 - W / 2, H / 2 - (top + height / 2)
end

local function wide(text, size)
    return #text * size * 0.56
end

-- the keys of a row, from `left`, their middle at `mid` from the top; `caps`: as the keyboard's, light with an edge;
-- `whole`: one key says it all
local function keysOf(g, text, left, mid, caps, whole)
    local x = left
    local function word(s, color, size)
        local w = wide(s, size) + 8
        local cx, cy = at(x, mid - size / 2, w, size)
        g:text(s, { x = cx, y = cy, width = w, size = size, align = "center", color = color })
        x += w
    end
    local function key(s)
        local size = if caps then 22 else 25
        local w = math.max(KEY_H, wide(s, size) + (if #s > 1 then 34 else 26))
        local cx, cy = at(x, mid - KEY_H / 2, w, KEY_H)
        if caps then
            g:panel({ x = cx, y = cy, width = w, height = KEY_H, radius = 7 * S, color = C.capEdge })
            g:panel({ x = cx, y = cy + 2, width = w - 6, height = KEY_H - 9, radius = 6 * S, color = C.cap })
        else
            g:panel({ x = cx, y = cy, width = w, height = KEY_H, radius = KEY_H / 2, color = C.key })
        end
        g:text(s, { x = cx, y = if caps then cy + 2 else cy, width = w, size = size, align = "center",
            color = if caps then C.text else C.white })
        x += w + 6
    end
    local function dpad(way)
        local arm, cx, cy = 13 * S, at(x, mid - 19 * S, 38 * S, 38 * S)
        g:panel({ x = cx, y = cy, width = 3 * arm, height = arm, radius = 4 * S, color = C.pad })
        g:panel({ x = cx, y = cy, width = arm, height = 3 * arm, radius = 4 * S, color = C.pad })
        local dx = if way == "left" then -1 elseif way == "right" then 1 else 0
        local dy = if way == "up" then 1 elseif way == "down" then -1 else 0
        g:panel({ x = cx + dx * arm, y = cy + dy * arm, width = arm, height = arm, radius = 4 * S, color = C.key })
        x += 38 * S + 8
        word("D-pad", C.dim, 22)
    end
    local function stick(which)
        local size = 34 * S
        local cx, cy = at(x, mid - size / 2, size, size)
        g:panel({ x = cx, y = cy, width = size, height = size, radius = size / 2, color = C.pad })
        g:panel({ x = cx, y = cy, width = size - 9 * S, height = size - 9 * S, radius = (size - 9 * S) / 2, color = C.key })
        g:text(if which == "left" then "L" else "R", { x = cx, y = cy, width = size, size = 24, align = "center", color = C.white })
        x += size + 8
        word("Stick", C.dim, 22)
    end
    if whole then
        key(text)
        return
    end
    local kind, what = string.match(text, "^(%a+):(%w+)$")
    if kind == "dpad" then
        dpad(what)
        return
    elseif kind == "stick" then
        stick(what)
        return
    elseif kind == "icon" then
        local size = 30 * S
        icons.draw(g, tonumber(what), x + 2 * S - W / 2, H / 2 - mid + size / 2, size)
        return
    end
    for part in string.gmatch(text, "%S+") do
        if text ~= part and (part == "+" and x > left or part == "/") then
            x -= 2
            word(part, C.dim, 24)
        elseif part == "Hold" and not caps then
            word("Hold", C.dim, 22)
        else
            key(part)
        end
    end
end

return function(ed)
    local page, clock, turnedAt = 1, 0, -10
    -- the pointer in the book (from its middle, up is more), or nil; what can be clicked: { left, bottom, right, top, does }
    local px, py = nil, nil
    local places = {}
    local function over(n)
        local p = places[n]
        return p ~= nil and px ~= nil and px >= p[1] and py >= p[2] and px <= p[3] and py <= p[4]
    end
    local function clickable(x, y, width, height, does) -- its middle and size -> its number
        table.insert(places, { x - width / 2, y - height / 2, x + width / 2, y + height / 2, does })
        return #places
    end
    local function turn(way)
        page = (page - 1 + way) % #PAGES + 1
        turnedAt = clock
    end
    local close

    local function build(root)
        local g = root:group({ y = function() -- a small hop as it opens
            local t = math.min(clock / 0.28, 1)
            return -40 * (1 - t) ^ 2 + 14 * math.sin(math.pi * t) * (1 - t)
        end })
        paper.sheet(g, W, H)
        table.clear(places)
        -- the title on a piece in the page's colour, a little wider than the sheet; tape and a flower
        local hx, hy = at(-7 * S, 6 * S, W + 14 * S, HEAD - 6 * S)
        paper.piece(g, "head", { x = hx, y = hy, width = W + 14 * S, height = HEAD - 6 * S,
            color = function() return PAGES[page].color end })
        paper.piece(g, "tape", { x = -W / 2 + 4 * S, y = H / 2 - 4 * S, width = 74 * S, height = 20 * S, rotate = 38, color = paper.colors.tape })
        paper.piece(g, "flower", { x = W / 2 - 34 * S, y = H / 2 - HEAD / 2 - 2 * S, width = 58 * S, height = 58 * S,
            rotate = function() return 8 * math.sin(clock * 1.6) end })

        -- the gyroid, which hops as the page turns (and now and then by itself)
        local dot = 3
        local gw, gh = sprite.width * dot, sprite.height * dot
        local gx, gy = at(20 * S, (HEAD + BORDER - gh) / 2, gw, gh)
        local function hop()
            local t = clock - turnedAt
            if t > 0.5 then
                t = clock % 3.2
            end
            return if t < 0.5 then math.abs(math.sin(t / 0.25 * math.pi)) else 0
        end
        for f = 1, 2 do
            local frame = g:group({ x = gx, y = function() return gy + 6 * hop() end,
                visible = function() return (if hop() > 0.5 then 2 else 1) == f end })
            for r, line in sprite.frames[f] do
                local c = 1
                while c <= sprite.width do
                    local ch = string.sub(line, c, c)
                    local run = 1
                    while c + run <= sprite.width and string.sub(line, c + run, c + run) == ch do
                        run += 1
                    end
                    local col = sprite.palette[tonumber(ch) or -1]
                    if col then
                        frame:rect({ x = (c - 1 + run / 2 - sprite.width / 2) * dot, y = (sprite.height / 2 - r + 0.5) * dot,
                            width = run * dot, height = dot, color = col })
                    end
                    c += run
                end
            end
        end
        local titleLeft = 34 * S + gw
        local tx, ty = at(titleLeft, 0, 400 * S, HEAD)
        g:text(function() return PAGES[page].title end,
            { x = tx, y = ty, width = 400 * S, size = 44, align = "left", color = C.title, room = 32 })
        local nx, ny = at(W - 196 * S, 0, 126 * S, HEAD)
        g:text(function() return `{page} / {#PAGES}` end,
            { x = nx, y = ny, width = 126 * S, size = 28, align = "right", color = C.title, room = 8 })

        -- the pages
        for n, p in PAGES do
            local here = g:group({ visible = function() return page == n end })
            for i, row in p do
                if type(i) == "number" then
                    local top = TOP + (i - 1) * ROW
                    local textLeft = if row[1] == "" then TEXT_LEFT + 14 * S else TEXT_LEFT
                    if i > 1 and row[1] ~= "" then
                        local lx, ly = at(22 * S, top - 1, W - 44 * S, 2)
                        paper.line(here, { x = lx, y = ly, width = W - 44 * S })
                    end
                    if row[1] ~= "" then
                        keysOf(here, row[1], KEYS_LEFT, top + ROW / 2, false, p.wide)
                    end
                    local width = W - textLeft - 20 * S - (if PC and row[3] then PC_W + 6 * S else 0)
                    local wx, wy = at(textLeft, top, width, ROW)
                    here:text(row[2], { x = wx, y = wy, width = width, size = 28, align = "left", color = C.text })
                    if PC and row[3] then
                        keysOf(here, row[3], W - 20 * S - PC_W, top + ROW / 2, true)
                    end
                end
            end
        end

        -- the footer: a leaf for each page, and its keys at the right
        local mid = H - FOOT / 2 - BORDER / 2
        for n in PAGES do
            local dx, dy = at(18 * S + (n - 1) * 27 * S, mid - 14 * S, 28 * S, 28 * S)
            local me = clickable(dx, dy, 27 * S, FOOT, function()
                if page ~= n then
                    page, turnedAt = n, clock
                end
            end)
            paper.piece(g, "leaf", { x = dx, y = function() return if over(me) then dy + 5 * S else dy end,
                width = 28 * S, height = 28 * S,
                color = PAGES[n].color, alpha = function() return if page == n or over(me) then 1 else 0.4 end })
        end
        local x = W - 22 * S
        local function key(letter, what, does)
            local tw = if what then wide(what, 24) + 6 else 0
            local kw = math.max(22 * S, #letter * 14 + 15)
            local right = x
            x -= tw
            if what then
                local wx, wy = at(x, mid - 12, tw, 24)
                g:text(what, { x = wx, y = wy, width = tw, size = 24, align = "left", color = C.text })
                x -= 6 * S
            end
            x -= kw
            local ax, ay = at(x - 5 * S, mid - FOOT / 2, right - x + 10 * S, FOOT)
            local me = clickable(ax, ay, right - x + 10 * S, FOOT, does)
            local kx, ky = at(x, mid - 11 * S, kw, 22 * S)
            g:panel({ x = kx, y = ky, width = kw, height = 22 * S, radius = 11 * S,
                color = function() return if over(me) then PAGES[page].color else C.key end })
            g:text(letter, { x = kx, y = ky, width = kw, size = 22, align = "center", color = C.white })
            x -= 16 * S
        end
        key("B", "Close", function() close() end)
        key(">", nil, function() turn(1) end)
        x += 8 * S
        local pw = wide("Page", 24) + 6
        x -= pw
        local wx, wy = at(x, mid - 12, pw, 24)
        g:text("Page", { x = wx, y = wy, width = pw, size = 24, align = "center", color = C.text })
        x -= 8 * S
        key("<", nil, function() turn(-1) end)

        if PC then -- the cross, and the hand: the game's own, at the mouse (as scroll.luau has it)
            local cx, cy = at(W - 30 * S, -10 * S, 34 * S, 34 * S)
            local me = clickable(cx, cy, 40 * S, 40 * S, function() close() end)
            g:panel({ x = cx, y = cy, width = 34 * S, height = 34 * S, radius = 17 * S, color = C.white })
            g:panel({ x = cx, y = cy, width = 28 * S, height = 28 * S, radius = 14 * S,
                color = function() return if over(me) then { 236, 92, 92 } else C.key end })
            for _, a in { 45, -45 } do
                g:panel({ x = cx, y = cy, width = 17 * S, height = 4 * S, radius = 2 * S, rotate = a, color = C.white })
            end
            root:part("LCursor", {
                x = function() return (px or 4000) - 6.5 - 50 end,
                y = function() return (py or 4000) + 6 + 50 end,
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
    end

    local book = screen.new({
        passive = true, sounds = false, fade = 0.12, build = build,
        onUpdate = function(seconds) clock += seconds end,
    })

    local openedAt = 0
    local told = false
    function ed.openGuide()
        if ed.shares and not told then -- (the public build never has other players in the editor)
            told = true
            table.insert(PAGES[2], { "", "(a player let go in a swing flies!)" })
        end
        ed.guideOpen, page, clock, turnedAt, openedAt = true, 1, 0, -10, os.clock()
        ed.later(function() book:open() end)
    end
    function close()
        ed.guideOpen, px, py = false, nil, nil
        ed.later(function() book:close() end)
    end
    function ed.guidePage(n) -- the page shown, or shows that one (for tests)
        page = n or page
        return if ed.guideOpen then page else nil
    end

    ed.onPad(function(pressed, held)
        if not ed.guideOpen then
            if bit32.btest(held, L) and bit32.btest(pressed, MINUS) and (ed.idle() or ed.tfMode or ed.fenceTool())
                and not ed.cameraOpen and not ed.spawnBusy() then
                ed.openGuide()
                ed.swallow(held)
                return true
            end
            return 0
        end
        if os.clock() - openedAt < FRESH then
            return true
        end
        if bit32.btest(pressed, B + MINUS) then
            close()
            ed.swallow(held) -- (what is still held isn't a new press for the game)
            return true
        end
        local way = if bit32.btest(pressed, bit32.bor(RIGHT, R, A)) then 1 elseif bit32.btest(pressed, bit32.bor(LEFT, L)) then -1 else 0
        if way ~= 0 then
            turn(way)
        end
        return true
    end)

    -- the button beside the game's own: its keys and what it is; a mouse with its wheel lit, where that opens it too
    local function buildUndo(root, right)
        local h, textSize, keySize = 34, 26, 18
        local steps = {
            { "Undo", if PC then { "Q", "Z" } else { "L", "ZL" }, function() return (ed.undoSteps()) > 0 end },
            { "Redo", if PC then { "Q", "C" } else { "L", "ZR" }, function() return select(2, ed.undoSteps()) > 0 end },
        }
        local w = 20
        for _, s in steps do
            s.keys, s.wide = {}, wide(s[1], textSize) + 4
            for i, k in s[2] do
                s.keys[i] = math.max(h, wide(k, keySize) + 14)
                w += s.keys[i]
            end
            w += 20 + 7 + s.wide + 20
        end
        local g = root:group({ x = right - w / 2, y = BUTTON_Y })
        paper.piece(g, "chip", { width = w, height = BUTTON_H, color = paper.colors.note })
        local x = -w / 2 + 20
        for _, s in steps do
            local one = g:group({ alpha = function() return if s[3]() then 1 else PALE end })
            for i, k in s[2] do
                if i > 1 then
                    one:text("+", { x = x + 10, width = 20, size = 22, align = "center", color = C.dim })
                    x += 20
                end
                one:panel({ x = x + s.keys[i] / 2, width = s.keys[i], height = h, radius = 8, color = C.key })
                one:text(k, { x = x + s.keys[i] / 2, width = s.keys[i], size = keySize, align = "center", color = C.white })
                x += s.keys[i]
            end
            x += 7
            one:text(s[1], { x = x + s.wide / 2, width = s.wide, size = textSize, align = "left", color = C.text })
            x += s.wide + 20
        end
    end
    local function buildButton(root)
        local keys = if PC then { "Q", "Esc" } else { "L", "-" }
        local label = "Help Guide"
        local textW, gap, h = wide(label, 30) + 4, 8, 38
        local w = 24 + textW + 20
        local widths = {}
        for i, k in keys do
            widths[i] = math.max(h, wide(k, 20) + 16)
            w += widths[i] + (if i > 1 then 24 else gap)
        end
        if PC then
            w += 26 + 22
        end
        buildUndo(root, BUTTON_RIGHT - w - BUTTON_GAP)
        local g = root:group({ x = BUTTON_RIGHT - w / 2, y = BUTTON_Y })
        paper.piece(g, "chip", { width = w, height = BUTTON_H, color = paper.colors.note })
        paper.piece(g, "flower", { x = -w / 2 + 2, y = BUTTON_H / 2 - 6, width = 34, height = 34, rotate = -12 })
        local x = -w / 2 + 24
        for i, k in keys do
            if i > 1 then
                g:text("+", { x = x + 12, width = 24, size = 24, align = "center", color = C.dim })
                x += 24
            end
            g:panel({ x = x + widths[i] / 2, width = widths[i], height = h, radius = 9, color = C.key })
            g:text(k, { x = x + widths[i] / 2, width = widths[i], size = 20, align = "center", color = C.white })
            x += widths[i]
        end
        if PC then
            x += 22
            g:text("/", { x = x - 11, width = 20, size = 24, align = "center", color = C.dim })
            g:panel({ x = x + 13, width = 26, height = h, radius = 13, color = C.key })
            g:panel({ x = x + 13, y = 8, width = 7, height = 14, radius = 3.5, color = paper.colors.select })
            x += 26
        end
        x += gap
        g:text(label, { x = x + textW / 2, width = textW, size = 30, align = "left", color = C.text })
    end
    local button = nil
    local function showButton(yes)
        if button and not yes then
            button:close()
            button = nil
        elseif yes and not button then
            button = screen.new({ passive = true, sounds = false, fade = 0.12, build = buildButton })
            button:open()
        end
    end

    -- the mouse: in the editor its middle button opens the guide; in the guide it points
    local lastMoves, lastWheel, leftWas, middleWas = nil, nil, true, true
    local function mouse()
        local x, y, moves, left, _, wheel, middle = game.mouse()
        if not x then
            px, py = nil, nil
            return
        end
        left, middle = left == true, middle == true
        local clicked, pressed = left and not leftWas, middle and not middleWas
        local notches = if lastWheel then wheel - lastWheel else 0
        local moved = moves ~= lastMoves
        leftWas, middleWas, lastWheel, lastMoves = left, middle, wheel, moves
        if not ed.guideOpen then
            if pressed and ed.mouseEnabled() and (ed.idle() or ed.tfMode or ed.fenceTool()) and not ed.cameraOpen
                and not ed.spawnBusy() then
                ed.openGuide()
                px, py = (x - 640) * 1.5, (360 - y) * 1.5
            end
            return
        end
        if game.hidePointer then
            game.hidePointer()
        end
        if moved or clicked or px then -- (there from its first move: with a pad there is none in the way)
            px, py = (x - 640) * 1.5, (360 - y) * 1.5
        end
        if os.clock() - openedAt < FRESH then
            return
        end
        if pressed then
            close()
        elseif clicked then
            for n, p in places do
                if over(n) then
                    p[5]()
                    break
                end
            end
        elseif notches ~= 0 then
            turn(if notches < 0 then 1 else -1)
        end
    end

    game.onFrame(function()
        if ed.layout() == 0 then
            showButton(false)
            if ed.guideOpen then
                close()
            end
            return
        end
        if ed.guideOpen and ed.spawnBusy() then
            close()
        end
        if PC then
            mouse()
        end
        showButton(ed.map() and not ed.guideOpen and not ed.cameraOpen and not ed.menuOpen and not ed.menuOver()
            and not ed.spawnBusy() and (ed.idle() or ed.tfMode or ed.fenceTool() or button ~= nil and ed.editState() <= 1))
    end)
end
