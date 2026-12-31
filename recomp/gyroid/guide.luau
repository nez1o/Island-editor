-- The island editor's help guide: a sheet of crumpled paper with every button of the editor, a page for each thing to do. Hold L
-- and press - to open it (keyboard: Q + Esc), or its row in the Camera & cursor panel; left / right, L / R or A turns the
-- page, B closes it. On a PC the keyboard's keys (as the game comes) are at the right, and the mouse has a page of its own:
-- a left click turns the page, a right click closes. While it is open the editor gets no buttons.
-- Few parts: with a few hundred more (dots on the paper) the game had no room left to draw all of a frame's menus, and
-- parts of its own went missing.
local screen = require("@acnh/screen")
local sprite = require("./sprite")
local icons = require("./icons")
local pill = require("./pill")
local paper = require("./paper")

local PC = game.captureMouse ~= nil -- (only the PC versions give mods the mouse)
local A, B, L, R, MINUS = 0x1, 0x2, 0x40, 0x80, 0x800
local LEFT, RIGHT = 0x11000, 0x44000 -- the D-pad's or the left stick's
local FRESH = 0.2 -- seconds: what opened it doesn't turn its page
local HINT_AFTER = 1.5 -- seconds into the first editor of a session: the note that says how to open it
local HINT = if PC then "Need help? Hold L and press - for the guide (keyboard: Q + Esc)" else "Need help? Hold L and press - for the guide"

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
        { "", "how finely furniture is placed," },
        { "", "and Reset camera" },
    },
    {
        title = "Undo and finish", color = { 236, 110, 134 },
        { "L + ZL", "Undo", "Q + Z" },
        { "L + ZR", "Redo", "Q + C" },
        { "L + -", "This guide", "Q + Esc" },
        { "-", "The game's button hints on / off", "Esc" },
        { "B", "Finish", "Shift" },
    },
}
if PC then
    table.insert(PAGES, {
        title = "Mouse", color = { 56, 186, 160 }, wide = true,
        { "Left click", "Pick up, put down" },
        { "Hold left", "Drag a thing to its new place" },
        { "Hold left", "On empty ground: select several" },
        { "Hold right", "Move left / right: turn the camera" },
        { "Right x 2", "Double click: reset the camera" },
        { "Wheel", "Zoom" },
        { "Right click", "Terraforming: take away" },
        { "Right click", "In a menu: close it" },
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

    local function build(root)
        local g = root:group({ y = function() -- a small hop as it opens
            local t = math.min(clock / 0.28, 1)
            return -40 * (1 - t) ^ 2 + 14 * math.sin(math.pi * t) * (1 - t)
        end })
        paper.sheet(g, W, H)
        -- the title on a piece in the page's colour, a little wider than the sheet; tape and a flower
        local hx, hy = at(-7 * S, 6 * S, W + 14 * S, HEAD - 6 * S)
        paper.piece(g, "head", { x = hx, y = hy, width = W + 14 * S, height = HEAD - 6 * S,
            color = function() return PAGES[page].color end })
        paper.piece(g, "tape", { x = -W / 2 + 4 * S, y = H / 2 - 4 * S, width = 74 * S, height = 20 * S, rotate = 38, color = paper.colors.tape })
        paper.piece(g, "flower", { x = W / 2 - 34 * S, y = H / 2 - HEAD / 2 - 2 * S, width = 58 * S, height = 58 * S,
            rotate = function() return 8 * math.sin(clock * 1.6) end })

        -- the gyroid, which hops as the page turns (and now and then by itself)
        local px = 3
        local gw, gh = sprite.width * px, sprite.height * px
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
                        frame:rect({ x = (c - 1 + run / 2 - sprite.width / 2) * px, y = (sprite.height / 2 - r + 0.5) * px,
                            width = run * px, height = px, color = col })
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
            paper.piece(g, "leaf", { x = dx, y = dy, width = 28 * S, height = 28 * S,
                color = PAGES[n].color, alpha = function() return if page == n then 1 else 0.4 end })
        end
        local x = W - 22 * S
        local function key(letter, what)
            local tw = wide(what, 24) + 6
            x -= tw
            local wx, wy = at(x, mid - 12, tw, 24)
            g:text(what, { x = wx, y = wy, width = tw, size = 24, align = "left", color = C.text })
            local kw = math.max(22 * S, #letter * 14 + 15)
            x -= 6 * S + kw
            local kx, ky = at(x, mid - 11 * S, kw, 22 * S)
            g:panel({ x = kx, y = ky, width = kw, height = 22 * S, radius = 11 * S, color = C.key })
            g:text(letter, { x = kx, y = ky, width = kw, size = 22, align = "center", color = C.white })
            x -= 16 * S
        end
        key("B", "Close")
        key("<>", "Page")
    end

    local book = screen.new({
        passive = true, sounds = false, fade = 0.12, build = build,
        onUpdate = function(seconds) clock += seconds end,
    })

    local openedAt = 0
    function ed.openGuide()
        ed.guideOpen, page, clock, turnedAt, openedAt = true, 1, 0, -10, os.clock()
        ed.later(function() book:open() end)
    end
    local function close()
        ed.guideOpen = false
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
            page = (page - 1 + way) % #PAGES + 1
            turnedAt = clock
        end
        return true
    end)

    local since, hinted = nil, false
    game.onFrame(function()
        if ed.layout() == 0 then
            since = nil
            if ed.guideOpen then
                close()
            end
            return
        end
        if ed.guideOpen and ed.spawnBusy() then
            close()
        end
        since = since or os.clock()
        if not hinted and os.clock() - since > HINT_AFTER and ed.idle() then
            hinted = true
            pill(HINT)
        end
    end)
end
