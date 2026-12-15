-- The "Gyroid's menu" screen, as Island Editor draws it (source/program/slumber_app.cpp): cream paper with faint dots in
-- a brown frame, a leaf-green header with the title and a hopping gyroid, the switches in a list (the game's yellow
-- cursor, teal ON, orange numbers), the help of the one picked, and the buttons in the footer. Up / down picks, A
-- switches, left / right sets off / on or changes a number, L / R pages, B closes. Units are the original's 720p ones,
-- drawn 1.5x, its 1080p size.
local screen = require("@acnh/screen")
local sprite = require("./sprite")

local S = 1.5
local W, H = 600 * S, 520 * S
local RADIUS, BORDER = 18 * S, 2 * S
local HEADER_H = 64 * S
local LIST_TOP, ROW_H, VISIBLE = 72 * S, 44 * S, 8
local HELP_TOP, FOOTER_TOP = 430 * S, 484 * S
local CURSOR_UPDATE, CURSOR_HIDES = 0x3101008, 0x26c -- SelectCursorSeq's update and its `hides`

local C = {
    border = { 150, 116, 74 }, bg = { 250, 244, 226 }, dots = { 243, 234, 208 },
    headerTop = { 124, 204, 118 }, headerBottom = { 82, 170, 96 }, title = { 255, 255, 255 },
    subtitle = { 226, 246, 214 }, text = { 114, 90, 62 }, dim = { 160, 138, 106 },
    select = { 255, 226, 100 }, selectEdge = { 242, 192, 58 }, line = { 236, 226, 200 },
    on = { 56, 186, 160 }, off = { 232, 222, 198 }, offSel = { 246, 214, 120 },
    offText = { 150, 130, 100 }, value = { 242, 140, 66 }, arrow = { 255, 226, 190 },
    track = { 238, 228, 204 }, thumb = { 202, 170, 118 }, footer = { 242, 232, 206 },
    key = { 114, 90, 62 }, white = { 255, 255, 255 }, ink = { 92, 58, 34 }, noteFill = { 255, 248, 226 },
    glow = { 255, 236, 120 },
}

-- A box's middle from its top left corner and size, in the panel (whose middle is 0, 0, up is more)
local function at(left, top, width, height)
    return left + width / 2 - W / 2, H / 2 - (top + height / 2)
end

local function mix(a, b, t)
    return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end

-- Pixel art as runs of one colour: rows of characters, `colour(ch)` nil for clear, drawn with `px` pixels a cell
-- around the middle of `parent`
local function pixels(parent, rows, colour, px)
    local h, w = #rows, #rows[1]
    for r, line in rows do
        local c = 1
        while c <= w do
            local ch = string.sub(line, c, c)
            local col = colour(ch, c, r)
            local run = 1
            while c + run <= w and colour(string.sub(line, c + run, c + run), c + run, r) == col do
                run += 1
            end
            if col then
                parent:rect({
                    x = (c - 1 + run / 2 - w / 2) * px, y = (h / 2 - (r - 1) - 0.5) * px,
                    width = run * px, height = px, color = col,
                })
            end
            c += run
        end
    end
end

-- The gyroid's animation from the clock (BobNow): 8 steps of 0.2 s, a hop each half, the arms swapping every hop,
-- a blink on some loops
local HOP = { 0, 1, 2, 1 }
local SWAY = { 0, -1, 0, 1 }
local function animation(clock)
    local period = 1.6
    local step = math.floor((clock % period) / 0.2)
    local loop = math.floor(clock / period)
    local blink = step == 0 and (loop % 5 == 0 or loop % 5 == 2)
    local hop = HOP[step % 4 + 1]
    local sway = if step < 4 then SWAY[step % 4 + 1] else -SWAY[step % 4 + 1]
    local pose = math.floor(step / 4)
    local wiggle = 0
    if blink then
        wiggle = if math.floor((clock % 0.2) / 0.05) % 2 == 1 then 1 else -1
    end
    return hop, sway, pose, blink, wiggle
end

-- rows: { label, help, get(), set(value), number = { min, max, step } for a number }; title, subtitle
return function(rows, options)
    options = options or {}
    local selected, first = 1, 1
    local clock, sparkleAt = 0, -10
    local buttons = {}
    local menu

    local function hasBar()
        return #rows > VISIBLE
    end

    local function changed()
        sparkleAt = clock
    end

    local function pick(index)
        index = math.clamp(index, 1, #rows)
        if buttons[index] then
            menu:focus(buttons[index])
        end
    end

    local function nudge(row, way)
        local steps = row.number and row.number.steps
        if steps then -- the next or previous of a list of values (the original's speeds)
            local now, value = row.get(), nil
            for i = if way > 0 then 1 else #steps, if way > 0 then #steps else 1, way do
                if (way > 0 and steps[i] > now) or (way < 0 and steps[i] < now) then
                    value = steps[i]
                    break
                end
            end
            if value then
                row.set(value)
                changed()
            end
        elseif row.number or row.choices then
            local n = row.number or { min = 1, max = #row.choices, step = 1 }
            local value = math.clamp(row.get() + way * (n.step or 1), n.min, n.max)
            if value ~= row.get() then
                row.set(value)
                changed()
            end
        else
            local value = way > 0
            if value ~= row.get() then
                row.set(value)
                changed()
            end
        end
    end

    local function build(root)
        local panel = root:group({})
        panel:panel({ width = W, height = H, radius = RADIUS, color = C.border })
        panel:panel({ width = W - 2 * BORDER, height = H - 2 * BORDER, radius = RADIUS - BORDER, color = C.bg })

        -- header: the rounded top, then bands for the gradient
        do
            local x, y = at(BORDER, BORDER, W - 2 * BORDER, 2 * RADIUS)
            panel:panel({ x = x, y = y, width = W - 2 * BORDER, height = 2 * RADIUS, radius = RADIUS - BORDER, color = C.headerTop })
            local from, to, bands = BORDER + RADIUS - BORDER, HEADER_H, 12
            local step = (to - from) / bands
            for k = 0, bands - 1 do
                local top = from + k * step
                local bx, by = at(BORDER, top, W - 2 * BORDER, step + 1)
                panel:rect({ x = bx, y = by, width = W - 2 * BORDER, height = step + 1,
                    color = mix(C.headerTop, C.headerBottom, (top + step / 2 - BORDER) / (HEADER_H - BORDER)) })
            end
            local tx, ty = at(26 * S, 10 * S, 380 * S, 44 * S)
            panel:text(options.title or "Gyroid's menu", { x = tx, y = ty, width = 380 * S, size = 46, align = "left", color = C.title })
        end

        -- faint polka dots on the paper
        do
            local gy = 0
            for yy = HEADER_H / S + 14, FOOTER_TOP / S - 6, 32 do
                for xx = 14 + (gy % 2) * 16, W / S - 10, 32 do
                    local dx, dy = at(xx * S - 3, yy * S - 3, 6, 6)
                    panel:panel({ x = dx, y = dy, width = 6, height = 6, radius = 3, color = C.dots })
                end
                gy += 1
            end
        end

        -- the gyroid, its notes and sparkles, with "made by" beside them (GyroidPlace, DrawNotes, DrawSparkles)
        do
            local px = 3
            local gw, gh = sprite.width * px, sprite.height * px
            local left, top = W - 24 * S - gw, (HEADER_H + BORDER - gh) / 2
            local cx, cy = at(left, top, gw, gh)
            local palette = sprite.palette
            local function colour(ch)
                local k = tonumber(ch)
                return if k then palette[k] else nil
            end
            for f, rows in sprite.frames do
                local frame = panel:group({
                    x = function() local _, sway = animation(clock) return cx + sway * px end,
                    y = function() local hop = animation(clock) return cy + hop * px end,
                    visible = function()
                        local _, _, pose, blink = animation(clock)
                        return if blink then f == 3 else f == pose + 1
                    end,
                })
                pixels(frame, rows, colour, px)
            end

            -- two music notes left of the gyroid, bouncing in counter-time
            local notesLeft = left - (17 + 2) * px
            local note = sprite.note
            local function isOn(c, r)
                return r >= 1 and r <= #note and c >= 1 and c <= #note[1] and string.sub(note[r], c, c) == "X"
            end
            local padded = {}
            for r = 0, #note + 1 do
                local line = ""
                for c = 0, #note[1] + 1 do
                    if isOn(c, r) then
                        line ..= "X"
                    elseif isOn(c - 1, r) or isOn(c + 1, r) or isOn(c, r - 1) or isOn(c, r + 1) then
                        line ..= "o"
                    else
                        line ..= "."
                    end
                end
                table.insert(padded, line)
            end
            local function noteColour(ch)
                return if ch == "X" then C.noteFill elseif ch == "o" then C.ink else nil
            end
            local nw, nh = #padded[1] * px, #padded * px
            for k = 1, 2 do
                local g = panel:group({
                    x = function()
                        local _, _, _, _, wig = animation(clock)
                        local col = if k == 1 then 10 + wig else 1 - wig
                        local nx = notesLeft + px + col * px - px
                        return (at(nx, 0, nw, nh))
                    end,
                    y = function()
                        local hop, _, pose, _, wig = animation(clock)
                        local rise = if pose == 0 then hop else 2 - hop
                        local topY = BORDER + px * 2
                        local row = if k == 1 then 2 - rise - (if wig ~= 0 then 1 else 0)
                            else 14 - (2 - rise) + (if wig ~= 0 then 1 else 0)
                        local _, y = at(0, topY + row * px - px, nw, nh)
                        return y
                    end,
                })
                pixels(g, padded, noteColour, px)
            end

            -- sparkles when a setting changes: four twinkles, one after another, a "+", a star, a "+"
            local twinkles = { { 3, 1, 0 }, { 21, 3, 1 }, { 26, 14, 2 }, { -2, 11, 3 } }
            for _, t in twinkles do
                local tx, ty = at(left + t[1] * px, top + t[2] * px, px, px)
                local function phase()
                    local p = math.floor((clock - sparkleAt) / 0.1)
                    return if p >= 0 and p < 6 then p - t[3] else -1
                end
                for _, big in { false, true } do
                    local arm = if big then 2 else 1
                    local g = panel:group({ x = tx, y = ty, visible = function()
                        local k = phase()
                        return k >= 0 and k <= 2 and (k == 1) == big
                    end })
                    for d = 1, arm do
                        local col = if d == arm and big then C.glow else C.white
                        for _, o in { { -d, 0 }, { d, 0 }, { 0, -d }, { 0, d } } do
                            g:rect({ x = o[1] * px, y = o[2] * px, width = px, height = px, color = col })
                        end
                    end
                    if big then
                        for _, o in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
                            g:rect({ x = o[1] * px, y = o[2] * px, width = px, height = px, color = C.glow })
                        end
                    end
                    g:rect({ width = px, height = px, color = C.white })
                end
            end

            local sx, sy = at(notesLeft - 6 * S - 300 * S, 26 * S, 300 * S, 20 * S)
            panel:text(options.subtitle or "made by saiplatano", { x = sx, y = sy, width = 300 * S, size = 24, align = "right", color = C.subtitle })
        end

        -- the list: the yellow cursor, a line between rows, the label, its switch or number
        local right = W - (if hasBar() then 34 else 24) * S
        local listLeft, listWidth = 12 * S, right + 10 * S - 12 * S
        local lx, ly = at(listLeft, LIST_TOP, listWidth, ROW_H * VISIBLE)
        local list = panel:scroll({ x = lx, y = ly, width = listWidth, height = ROW_H * VISIBLE, gap = 0 })
        table.clear(buttons)
        for i, row in rows do
            local isNumber = row.number ~= nil or row.choices ~= nil
            local ctl = if row.choices then 150 * S elseif isNumber then 104 * S else 62 * S
            local b
            b = list:button({
                width = listWidth, height = ROW_H,
                onFocus = function()
                    selected = i
                    if i < first then
                        first = i
                    elseif i > first + VISIBLE - 1 then
                        first = i - VISIBLE + 1
                    end
                end,
                onPress = function()
                    if row.choices then -- the next choice, round to the first
                        row.set(row.get() % #row.choices + 1)
                        changed()
                    elseif not isNumber then
                        row.set(not row.get())
                        changed()
                    end
                end,
                onLeft = function() nudge(row, -1) end,
                onRight = function() nudge(row, 1) end,
            })
            buttons[i] = b
            local isSel = function() return selected == i end
            -- the cursor: a darker rim, a bright fill
            b:panel({ width = listWidth, height = ROW_H - 6 * S, radius = 14 * S, color = C.selectEdge, visible = isSel })
            b:panel({ width = listWidth - 2 * BORDER, height = ROW_H - 6 * S - 2 * BORDER, radius = 14 * S - BORDER, color = C.select, visible = isSel })
            if i < #rows then
                b:rect({ x = (26 * S - listLeft + right) / 2 - listWidth / 2, y = -ROW_H / 2 + 1, width = right - 26 * S, height = 2, color = C.line,
                    visible = function() return selected ~= i and selected ~= i + 1 end })
            end
            local labelLeft, labelWidth = 28 * S - listLeft, right - ctl - 16 * S - 28 * S
            b:text(row.label, { x = labelLeft + labelWidth / 2 - listWidth / 2, width = labelWidth, size = 32, align = "left", color = C.text })
            local ctlX = right - listLeft - ctl / 2 - listWidth / 2
            if isNumber then
                b:panel({ x = ctlX, width = ctl, height = 28 * S, radius = 14 * S, color = C.value })
                b:text(function()
                    if row.choices then
                        return row.choices[row.get()] or ""
                    end
                    return `{row.get()}{row.number.suffix or ""}`
                end, { x = ctlX, width = ctl - 40 * S, size = 26, align = "center", color = C.white, room = 16 })
                b:text("<", { x = ctlX - ctl / 2 + 14 * S, width = 20 * S, size = 26, align = "center", color = C.arrow, visible = isSel })
                b:text(">", { x = ctlX + ctl / 2 - 14 * S, width = 20 * S, size = 26, align = "center", color = C.arrow, visible = isSel })
            else
                b:panel({ x = ctlX, width = ctl, height = 28 * S, radius = 14 * S, color = function()
                    return if row.get() then C.on elseif selected == i then C.offSel else C.off
                end })
                b:text(function() return if row.get() then "ON" else "OFF" end, { x = ctlX, width = ctl, size = 26, align = "center", room = 3,
                    color = function() return if row.get() then C.white else C.offText end })
            end
        end

        -- the scroll bar
        if hasBar() then
            local trackTop, trackHeight, trackWidth = LIST_TOP + 6 * S, VISIBLE * ROW_H - 12 * S, 6 * S
            local tx, ty = at(W - 20 * S, trackTop, trackWidth, trackHeight)
            panel:panel({ x = tx, y = ty, width = trackWidth, height = trackHeight, radius = trackWidth / 2, color = C.track })
            local thumbHeight = math.max(24 * S, trackHeight * VISIBLE / #rows)
            panel:panel({ x = tx, width = trackWidth, height = thumbHeight, radius = trackWidth / 2, color = C.thumb, y = function()
                local t = (first - 1) / math.max(1, #rows - VISIBLE)
                local _, y = at(0, trackTop + (trackHeight - thumbHeight) * t, trackWidth, thumbHeight)
                return y
            end })
        end

        -- the help of the row picked
        do
            local lx2, ly2 = at(20 * S, HELP_TOP, W - 40 * S, 2)
            panel:rect({ x = lx2, y = ly2, width = W - 40 * S, height = 2, color = C.line })
            local hx, hy = at(28 * S, HELP_TOP + 8 * S, W - 56 * S, 44 * S)
            panel:text(function() return rows[selected] and rows[selected].help or "" end,
                { x = hx, y = hy, width = W - 56 * S, size = 24, align = "left", wrap = true, color = C.dim, room = 160 })
        end

        -- the footer: the buttons, right to left, and "L / R  Page"
        do
            local fx, fy = at(BORDER, FOOTER_TOP, W - 2 * BORDER, H - BORDER - RADIUS - FOOTER_TOP)
            panel:rect({ x = fx, y = fy, width = W - 2 * BORDER, height = H - BORDER - RADIUS - FOOTER_TOP, color = C.footer })
            local bx, by = at(BORDER, H - BORDER - 2 * RADIUS, W - 2 * BORDER, 2 * RADIUS)
            panel:panel({ x = bx, y = by, width = W - 2 * BORDER, height = 2 * RADIUS, radius = RADIUS - BORDER, color = C.footer })
            local mid = FOOTER_TOP + (H - BORDER - FOOTER_TOP) / 2
            local x = W - 24 * S
            local function key(letter, what, wide, visible)
                local tw = #what * 11 + 6
                x -= tw
                local tx2, ty2 = at(x, mid - 12, tw, 24)
                panel:text(what, { x = tx2, y = ty2, width = tw, size = 24, align = "left", color = C.text, visible = visible })
                local kw = math.max(22 * S, (wide or 1) * 14 + 15)
                x -= 6 * S + kw
                local kx, ky = at(x, mid - 11 * S, kw, 22 * S)
                panel:panel({ x = kx, y = ky, width = kw, height = 22 * S, radius = 11 * S, color = C.key, visible = visible })
                panel:text(letter, { x = kx, y = ky, width = kw, size = 22, align = "center", color = C.white, visible = visible })
                x -= 18 * S
            end
            key("B", "Close")
            key("A", "Switch")
            -- left / right: "Change" on a number, "Off / On" on a switch (the original's footer)
            local function isNumber()
                local row = rows[selected]
                return row ~= nil and (row.number ~= nil or row.choices ~= nil)
            end
            local from = x
            key("<>", "Change", 2, isNumber)
            x = from
            key("<>", "Off / On", 2, function() return not isNumber() end)
            local px2, py2 = at(24 * S, mid - 12, 200 * S, 24)
            panel:text("L / R  Page", { x = px2, y = py2, width = 200 * S, size = 24, align = "left", color = C.dim })
        end

        menu:key("l", false, function() pick(selected - VISIBLE) end, { repeats = true })
        menu:key("r", false, function() pick(selected + VISIBLE) end, { repeats = true })
        pick(selected)
    end

    menu = screen.new({
        build = build,
        onUpdate = function(seconds)
            clock += seconds
        end,
        guides = false, -- the original has its keys in its own footer, and no bar of the game's
        passive = options.passive, -- only to look at (tests)
    })

    -- No hand: the row's yellow bar is the cursor. The game's cursor (SelectCursorSeq) puts its hand away in its update
    -- when its `hides` is set (0x3101030), which pointing it at another button clears: it is set before each update.
    game.hook(game.base + CURSOR_UPDATE, "v(p)", function(original, cursor)
        if menu.isOpen and not options.passive then
            mem.write("u8", cursor + CURSOR_HIDES, 1)
        end
        return original(cursor)
    end)
    return menu
end
