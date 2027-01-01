-- The island editor's camera, with a panel of its own inside the editor: hold L and press X to open it, and B
-- or L and X again to close it. Up / down picks a row, left / right changes it, A turns the style or resets.
--   Zoom     40 to 200%: the camera's distance over this. On a PC the mouse's wheel and the right stick pushed up / down
--            zoom too (the game does nothing with them there); on the Switch only the panel does.
--   Angle    10 to 85 degrees, or top-down: how steeply it looks down (the game's is 50; past 90 it turns over). The mouse
--            tilts it too, moved up / down with both its buttons held (mouse.luau): down looks down more steeply.
--   Turning  Smooth: the game's own, the right stick held left / right (about 120 degrees a second, kept where it is
--            left). Snap 90 / Snap 45: each push turns it a quarter / an eighth, eased; held, again after 0.6 s, then
--            every 0.4 s. The mouse turns it too, moved left / right with its right button held (mouse.luau): the faster
--            it goes, the further.
--   While a menu is open (this panel, the item list, the build menu, ...) nothing turns or zooms but the panel's rows.
--   Cursor speed  50 to 300%: how fast the editor's cursor goes. The cursor's move (in 0x13ce120) keeps where it was
--            at +0xa30 and adds the frame's move to +0xa3c, then calls 0x13ce4e0 (its bounds and the rest): just
--            before that, the move is scaled (not the snap to the middle of a square when the stick is let go).
--   Furniture, Trees  1 tile, 1/2, 1/4, 1/8 or Anywhere: the steps each is put down in (placement.luau). The game's own are
--            1/2 for furniture and 1 tile for trees.
--   Mouse movement  On / Off: the mouse moves the cursor (mouse.luau; the same switch as in Gyroid's menu).
--   Reset    the game's view: 100%, its angle, facing north. The mouse's right button clicked twice does it too.
--   Undo, Redo  the last furniture change, taken back or done again (undo.luau).
--   Help guide  every button, page by page (guide.luau).
-- How: the editor camera's delegate (0x7cfa20, hooked in homemenu.luau) fills the camera's settings each frame: the
-- pitch at +0 (a u32 of a whole turn), the yaw at +4, the distance at +0x20 (5 at the game's zoom). Before it runs, the
-- turn it adds to the yaw is CameraGame +0x315d4, which the editor's cursor also follows (up stays away from you);
-- after it, Zoom and Angle change the distance and pitch it gave, so nothing of the game's is kept. The turn is put
-- back to north as the editor closes. Settings are kept: editorZoom, editorAngle (0: the game's), editorCamera,
-- editorCursorSpeed.
-- The fog: the sky effect that sets it (0x156e7e0) lets it start and end as far from the camera as the nearest and
-- furthest corner of a box of the flat world, which lies north of what the camera looks at (0x156f690: out, the box's size,
-- its place from there, the camera, whether the place is the world's instead; the two distances back). The game's camera
-- always looks north. Turned to the south, ours stood in that box and all was fog: there it is measured from where the
-- camera would be facing north, so the fog is as far off as the game has it, whichever way it looks.
local screen = require("@acnh/screen")
local paper = require("./paper")

local CAMERA_VTABLE, TURN = 0x4820860, 0x315d4
local PITCH, DISTANCE = 0x0, 0x20 -- in the settings the delegate fills
local WHOLE = 2 ^ 32
local STYLES, STEPS = { "Smooth", "Snap 90", "Snap 45" }, { nil, 1 / 4, 1 / 8 }
local DEAD, PUSH = 0.3, 0.6 -- the right stick: at rest under, pushed over
local FIRST, REPEAT = 0.6, 0.4 -- a snap held: the next step after, then each
local EASE = 14 -- how fast the camera follows a change (1 / seconds)
local ZOOM_MIN, ZOOM_MAX, ZOOM_STEP, ZOOM_RATE = 40, 200, 10, 1.7 -- percent; the stick held: x1.7 a second
local ANGLE_MIN, ANGLE_MAX, ANGLE_STEP, TOP_DOWN, GAME_ANGLE = 10, 85, 5, 89.5, 50 -- degrees
local SPEED_MIN, SPEED_MAX, SPEED_STEP = 50, 300, 25 -- the cursor's, percent
local CURSOR, PREVIOUS, AFTER_MOVE = 0xa3c, 0xa30, 0x13ce4e0 -- in the editor's layout; what its cursor's move calls
local FOG_RANGE, CAMERA_POS, CAMERA_AT, CAMERA_SIZE = 0x156f690, 0x38, 0x44, 0x50 -- (the camera: agl's, Vec3f)
local MOVING = 0.25 -- the left stick pushed over this: the cursor moves (else the game puts it in its square's middle)

local A, B, X, L = 0x1, 0x2, 0x4, 0x40
-- the mouse's turning, this port's own choices: turns for a pixel of 1280 moved slowly, and at most so many times that as
-- it goes faster (once more for each DRAG_FAST pixels a second); its speed and the camera's move smoothed (seconds)
local DRAG_TURN, DRAG_MOST, DRAG_FAST, DRAG_SPEED, DRAG_EASE = 0.18 / 360, 2.5, 1200, 0.05, 0.09
local WHEEL_ZOOM = 1.1 -- a notch of the wheel
local UP, DOWN, LEFT, RIGHT = 0x22000, 0x88000, 0x11000, 0x44000 -- the D-pad's or the left stick's
local NAV_FIRST, NAV_REPEAT = 0.35, 0.09
local STICK_ZOOMS = game.captureMouse ~= nil -- (only the PC versions give mods the mouse)
local TITLE = "Camera & cursor"

-- the panel: a sheet of paper as Gyroid's menu (menu.luau), small, at the left under the editor's D-pad guide
local S = 1.5
local PW, ROW, HEAD, PAD, HELP, FOOT = 380 * S, 30 * S, 48 * S, 6 * S, 30 * S, 34 * S
local BORDER = 2 * S
local ROWS = if game.captureMouse then 11 else 10 -- (the mouse's only where the runtime gives mods the mouse)
local PH = HEAD + PAD + ROWS * ROW + PAD + HELP + FOOT
local CX, CY = -960 + 40 * S + PW / 2, 540 - 360 - PH / 2
local C = {
    header = { 98, 184, 104 }, title = { 255, 255, 255 }, text = paper.colors.text, dim = paper.colors.dim,
    select = paper.colors.select, value = { 242, 140, 66 }, arrow = { 255, 226, 190 },
    key = { 114, 90, 62 }, white = { 255, 255, 255 },
}

-- A box's middle from its top left corner and size, in the panel (whose middle is 0, 0, up is more)
local function at(left, top, width, height)
    return left + width / 2 - PW / 2, PH / 2 - (top + height / 2)
end

return function(state, ed)
    local function style()
        local s = state.value("editorCamera")
        return if s == 2 or s == 3 then s else 1
    end
    local function angleSetting() -- 0: the game's
        local a = tonumber(state.value("editorAngle")) or 0
        return if a > 0 then math.clamp(a, ANGLE_MIN, TOP_DOWN) else 0
    end

    local zoom = math.clamp(tonumber(state.value("editorZoom")) or 100, ZOOM_MIN, ZOOM_MAX) -- live: the stick moves it
    local zoomMoved = false
    local shownZoom, shownAngle = nil, nil -- what the camera has now, easing to the settings
    local gameAngle = GAME_ANGLE -- the delegate's own pitch, as it last gave it

    local tilt = nil -- the mouse is tilting it: the angle asked for, set as it is let go
    local function angleTarget()
        local a = tilt or angleSetting()
        return if a > 0 then a else gameAngle
    end

    local function liveCamera(c)
        return c ~= 0 and mem.read("u64", c) == game.base + CAMERA_VTABLE
    end
    local function write(c, turns)
        mem.write("u32", c + TURN, math.floor((turns % 1) * WHOLE) % WHOLE)
    end

    -- ---- the turn, before the delegate reads it ------------------------------------------------------------------

    local angle, target = 0.0, 0.0 -- in turns
    local last, lastStyle = nil, nil
    local pushedAt, wait = nil, 0
    local camera, written, homing = 0, false, false

    local function menuUp() -- a menu is open over the editor: the view stays as it is
        return ed.menuOver() or ed.menuOpen or ed.cameraOpen or ed.guideOpen or ed.spawnBusy()
    end

    local dragged = 0 -- turns the mouse asked for that the camera has not made yet: it glides after, also once let go
    local dragSpeed, draggedAt = 0, nil
    function ed.turnBy(pixels) -- the mouse went so far with its right button held; nil: let go of (mouse.luau)
        local now = os.clock()
        if pixels then
            local dt = math.clamp(now - (draggedAt or now - 1 / 60), 0.001, 0.1)
            draggedAt = now
            dragSpeed += (math.abs(pixels) / dt - dragSpeed) * (1 - math.exp(-dt / DRAG_SPEED))
            dragged += pixels * DRAG_TURN * math.min(1 + dragSpeed / DRAG_FAST, DRAG_MOST)
            return
        end
        dragSpeed, draggedAt = 0, nil
        if style() ~= 1 then
            dragged = 0 -- (a step not reached)
        end
    end
    local tiltSpeed, tiltedAt = 0, nil
    function ed.tiltBy(pixels) -- the mouse went so far down with both its buttons held; nil: let go of (mouse.luau)
        local now = os.clock()
        if pixels then
            local dt = math.clamp(now - (tiltedAt or now - 1 / 60), 0.001, 0.1)
            tiltedAt = now
            tiltSpeed += (math.abs(pixels) / dt - tiltSpeed) * (1 - math.exp(-dt / DRAG_SPEED))
            local by = pixels * DRAG_TURN * 360 * math.min(1 + tiltSpeed / DRAG_FAST, DRAG_MOST)
            tilt = math.clamp((tilt or shownAngle or angleTarget()) + by, ANGLE_MIN, TOP_DOWN)
            return
        end
        if tilt then
            local a = if tilt > ANGLE_MAX + 2 then TOP_DOWN else math.min(math.round(tilt), ANGLE_MAX)
            state.set("editorAngle", if a == math.round(gameAngle) then 0 else a)
        end
        tilt, tiltSpeed, tiltedAt = nil, 0, nil
    end
    function ed.viewTurn() -- how far the view is turned from north, in turns
        return if liveCamera(camera) then mem.read("u32", camera + TURN) / WHOLE else 0
    end

    function ed.turnCamera(c)
        local s = style()
        local free = ed.layout() ~= 0 and not menuUp()
        if not free then
            dragged = 0
        end
        if not liveCamera(c) then
            return
        end
        local now = os.clock()
        local dt = if last then math.clamp(now - last, 0, 0.25) else 0
        last = now
        local turn = mem.read("u32", c + TURN) / WHOLE
        camera = c
        if s ~= lastStyle then -- (and as the editor opens) from where the camera is
            lastStyle, pushedAt = s, nil
            angle = turn
            target = if s == 1 then turn else math.round(turn / STEPS[s]) * STEPS[s]
        end
        if s == 1 then
            if dragged ~= 0 then
                local by = if math.abs(dragged) < 1e-4 then dragged else dragged * (1 - math.exp(-dt / DRAG_EASE))
                dragged -= by
                homing, written = false, true
                write(c, turn + by)
                return
            end
            if not homing then
                return -- the game's own
            end
            angle, target = turn, math.round(turn)
        else
            local step = STEPS[s]
            local x = ed.turnStick() / 32767
            if homing then
                homing, target = false, math.round(angle)
            elseif math.abs(dragged) >= step / 2 then
                target = math.round(target / step) * step + math.sign(dragged) * step
                dragged -= math.sign(dragged) * step
            elseif not free or math.abs(x) < DEAD then
                pushedAt = nil
            elseif math.abs(x) > PUSH and (not pushedAt or now - pushedAt >= wait) then
                target = math.round(target / step) * step + math.sign(x) * step
                wait = if pushedAt then REPEAT else FIRST
                pushedAt = now
            end
        end
        local gap = target - angle
        angle = if math.abs(gap) < 0.001 then target else angle + gap * (1 - math.exp(-EASE * dt))
        if angle == target then
            homing = false
        end
        written = true
        write(c, angle)
    end

    -- ---- zoom and angle, in what the delegate gave ---------------------------------------------------------------

    function ed.shapeCamera(params)
        local pitch = mem.read("u32", params + PITCH) / WHOLE * 360
        gameAngle = if pitch > 180 then pitch - 360 else pitch
        local z, a = shownZoom or zoom, shownAngle or angleTarget()
        if math.abs(z - 100) > 0.05 then
            mem.write("f32", params + DISTANCE, mem.read("f32", params + DISTANCE) * 100 / z)
        end
        if math.abs(a - gameAngle) > 0.01 then
            mem.write("u32", params + PITCH, math.floor((a / 360 % 1) * WHOLE) % WHOLE)
        end
    end

    local north = mem.alloc(CAMERA_SIZE) -- the camera as the fog has it: facing north, else the same
    game.hook(game.base + FOG_RANGE, "V(ppppu)", function(original, out, size, place, cam, fixed)
        if cam ~= 0 and fixed % 2 == 0 and ed.layout() ~= 0 and ed.map() then
            local x, y, z = mem.read("f32", cam + CAMERA_POS), mem.read("f32", cam + CAMERA_POS + 4), mem.read("f32", cam + CAMERA_POS + 8)
            local ax, az = mem.read("f32", cam + CAMERA_AT), mem.read("f32", cam + CAMERA_AT + 8)
            local dx, dz = x - ax, z - az
            for k = 0, CAMERA_SIZE - 8, 8 do
                mem.write("u64", north + k, mem.read("u64", cam + k))
            end
            mem.write("f32", north + CAMERA_POS, ax)
            mem.write("f32", north + CAMERA_POS + 8, az + math.sqrt(dx * dx + dz * dz))
            cam = north
        end
        return original(out, size, place, cam, fixed)
    end)

    -- ---- the panel ---------------------------------------------------------------------------------------------------

    local function setZoom(z)
        zoom = math.clamp(z, ZOOM_MIN, ZOOM_MAX)
        state.set("editorZoom", math.round(zoom))
    end
    local function stepZoom(d)
        local z = math.round(zoom * 100) / 100
        setZoom(if d > 0 then math.floor(z / ZOOM_STEP) * ZOOM_STEP + ZOOM_STEP
            else math.ceil(z / ZOOM_STEP) * ZOOM_STEP - ZOOM_STEP)
    end
    local function stepAngle(d)
        local a = angleSetting()
        local own = math.round(gameAngle) -- the game's own angle
        if a == 0 then
            a = own
        end
        if d > 0 then
            a = if a >= ANGLE_MAX then TOP_DOWN else math.min(math.floor(a / ANGLE_STEP) * ANGLE_STEP + ANGLE_STEP, ANGLE_MAX)
        else
            a = if a > ANGLE_MAX then ANGLE_MAX else math.max(math.ceil(a / ANGLE_STEP) * ANGLE_STEP - ANGLE_STEP, ANGLE_MIN)
        end
        state.set("editorAngle", if a == own then 0 else a)
    end
    local function stepStyle(d)
        state.set("editorCamera", (style() - 1 + d) % #STYLES + 1)
    end
    local function cursorSpeed()
        return math.clamp(tonumber(state.value("editorCursorSpeed")) or 100, SPEED_MIN, SPEED_MAX)
    end
    local function stepSpeed(d)
        state.set("editorCursorSpeed", math.clamp(cursorSpeed() + d * SPEED_STEP, SPEED_MIN, SPEED_MAX))
    end

    -- the cursor's speed: its move this frame, scaled before the game keeps it in bounds
    game.hook(game.base + AFTER_MOVE, "v(p)", function(original, layout)
        if ed.mouseCursor and ed.mouseCursor(layout) then -- the mouse has the cursor (mouse.luau)
            original(layout)
            ed.mouseBounded(layout)
            return
        end
        local k = cursorSpeed() / 100
        if k ~= 1 and layout ~= 0 and layout == ed.layout() and ed.moveStick() / 32767 > MOVING then
            local px, pz = mem.read("f32", layout + PREVIOUS), mem.read("f32", layout + PREVIOUS + 8)
            local x, z = mem.read("f32", layout + CURSOR), mem.read("f32", layout + CURSOR + 8)
            local dx, dz = x - px, z - pz
            local d2 = dx * dx + dz * dz
            local centred = math.abs((x - 5) % 10) < 0.001 and math.abs((z - 5) % 10) < 0.001
            if d2 > 1e-8 and d2 < 400 and not centred then
                mem.write("f32", layout + CURSOR, px + dx * k)
                mem.write("f32", layout + CURSOR + 8, pz + dz * k)
            end
        end
        return original(layout)
    end)

    function ed.resetCamera()
        setZoom(100)
        state.set("editorAngle", 0)
        dragged, homing = 0, true
    end

    local rows = {
        {
            label = "Zoom", help = if STICK_ZOOMS then "Also: the mouse wheel, or the right stick." else "How close the camera is.",
            text = function() return `{math.round(zoom)}%` end, change = stepZoom,
        },
        {
            label = "Angle", help = "Higher looks down more steeply.",
            text = function()
                local a = angleSetting()
                if a >= TOP_DOWN then
                    return "Top-down"
                end
                return `{if a > 0 then a else math.round(gameAngle)}°`
            end,
            change = stepAngle,
        },
        {
            label = "Turning", help = "Snap 90 / 45: one step per push.",
            text = function() return STYLES[style()] end, change = stepStyle, press = function() stepStyle(1) end,
        },
        {
            label = "Cursor speed", help = "How fast the cursor moves.",
            text = function() return `{cursorSpeed()}%` end, change = stepSpeed,
        },
        {
            label = "Furniture", help = "How finely furniture can be placed.",
            text = function() return ed.placement() end, change = function(d) ed.stepPlacement(d) end,
        },
        {
            label = "Trees", help = "How finely trees can be placed.",
            text = function() return ed.placement(true) end, change = function(d) ed.stepPlacement(d, true) end,
        },
        {
            label = "Reset camera", help = "The game's own view, facing north.",
            press = function() ed.resetCamera() end,
        },
        {
            label = "Undo", help = "Takes back your last change.",
            press = function() ed.undo() end,
        },
        {
            label = "Redo", help = "Does again what you took back.",
            press = function() ed.redo() end,
        },
        {
            label = "Help guide", help = "What every button does.",
            press = function() ed.openGuide() end,
        },
    }

    if game.captureMouse then -- before "Reset camera"
        local function toggle()
            state.set("editorMouse", not state.value("editorMouse"))
        end
        table.insert(rows, #rows - 3, {
            label = "Mouse movement", help = "The mouse moves the cursor and clicks.",
            text = function() return if state.value("editorMouse") then "On" else "Off" end,
            change = toggle, press = toggle,
        })
    end

    local sel = 1
    local function build(root)
        local g = root:group({ x = CX, y = CY })
        paper.sheet(g, PW, PH)
        -- header: a green piece stuck on, a little wider than the sheet
        local hx, hy = at(-5 * S, 4 * S, PW + 10 * S, HEAD - 6 * S)
        paper.piece(g, "head", { x = hx, y = hy, width = PW + 10 * S, height = HEAD - 6 * S, color = C.header })
        paper.piece(g, "tape", { x = -PW / 2 + 6 * S, y = PH / 2 - 4 * S, width = 62 * S, height = 17 * S, rotate = 38, color = paper.colors.tape })
        paper.piece(g, "flower", { x = PW / 2 - 24 * S, y = PH / 2 - HEAD / 2 - 1 * S, width = 44 * S, height = 44 * S, rotate = -12 })
        local tx, ty = at(22 * S, 0, 300 * S, HEAD)
        g:text(TITLE, { x = tx, y = ty, width = 300 * S, size = 38, align = "left", color = C.title })

        -- the rows: the yellow cursor, a line between rows, the label, its value or the A key
        local rowLeft, rowWidth = PAD + 2 * S, PW - 2 * PAD - 4 * S
        for i, row in rows do
            local top = HEAD + PAD + (i - 1) * ROW
            local isSel = function() return sel == i end
            local rx, ry = at(rowLeft, top + 2 * S, rowWidth, ROW - 4 * S)
            paper.piece(g, "strip", { x = rx, y = ry, width = rowWidth, height = ROW - 4 * S, color = C.select, visible = isSel })
            if i < #rows then
                local lx, ly = at(20 * S, top + ROW - 1, PW - 40 * S, 2)
                paper.line(g, { x = lx, y = ly, width = PW - 40 * S,
                    visible = function() return sel ~= i and sel ~= i + 1 end })
            end
            local nx, ny = at(22 * S, top, 170 * S, ROW)
            g:text(row.label, { x = nx, y = ny, width = 170 * S, size = 30, align = "left", color = C.text })
            if row.text then
                local cw = 138 * S
                local vx, vy = at(PW - 18 * S - cw, top + (ROW - 26 * S) / 2, cw, 26 * S)
                paper.piece(g, "chip", { x = vx, y = vy, width = cw, height = 26 * S, color = C.value })
                g:text(row.text, { x = vx, y = vy, width = cw - 40 * S, size = 26, align = "center", color = C.white, room = 16 })
                g:text("<", { x = vx - cw / 2 + 14 * S, y = vy, width = 20 * S, size = 26, align = "center", color = C.arrow, visible = isSel })
                g:text(">", { x = vx + cw / 2 - 14 * S, y = vy, width = 20 * S, size = 26, align = "center", color = C.arrow, visible = isSel })
            else
                local kw = 22 * S
                local kx, ky = at(PW - 18 * S - kw, top + (ROW - 22 * S) / 2, kw, 22 * S)
                g:panel({ x = kx, y = ky, width = kw, height = 22 * S, radius = 11 * S, color = C.key, visible = isSel })
                g:text("A", { x = kx, y = ky, width = kw, size = 22, align = "center", color = C.white, visible = isSel })
            end
        end

        -- the help of the row picked (one line: a text that changes doesn't wrap)
        local px, py = at(22 * S, HEAD + PAD + ROWS * ROW + PAD, PW - 44 * S, HELP)
        g:text(function() return rows[sel].help end,
            { x = px, y = py, width = PW - 44 * S, size = 22, align = "left", color = C.dim, room = 48 })

        -- the footer: its keys, right to left
        local mid = PH - FOOT / 2 - BORDER / 2
        local x = PW - 18 * S
        local function key(letter, what, wide)
            local tw = #what * 13 + 6
            x -= tw
            local wx, wy = at(x, mid - 12, tw, 24)
            g:text(what, { x = wx, y = wy, width = tw, size = 24, align = "left", color = C.text })
            local kw = math.max(22 * S, (wide or 1) * 14 + 15)
            x -= 6 * S + kw
            local kx, ky = at(x, mid - 11 * S, kw, 22 * S)
            g:panel({ x = kx, y = ky, width = kw, height = 22 * S, radius = 11 * S, color = C.key })
            g:text(letter, { x = kx, y = ky, width = kw, size = 22, align = "center", color = C.white })
            x -= 18 * S
        end
        key("B", "Close")
        key("<>", "Change", 2)
    end

    local panel = screen.new({ passive = true, sounds = false, fade = 0.12, build = build })
    local navKey, navAt, navWait = nil, 0, 0

    function ed.cameraPicked() -- the panel's row picked, while it is open (for tests)
        return if ed.cameraOpen then sel else nil
    end

    local function openPanel()
        ed.cameraOpen, sel, navKey = true, 1, nil
        ed.later(function() panel:open() end)
    end
    local function closePanel()
        ed.cameraOpen = false
        ed.later(function() panel:close() end)
    end

    local function move(key)
        if key == UP then
            sel = (sel - 2) % #rows + 1
        elseif key == DOWN then
            sel = sel % #rows + 1
        elseif rows[sel].change then
            rows[sel].change(if key == RIGHT then 1 else -1)
        end
    end

    ed.onPad(function(pressed, held)
        if not ed.cameraOpen then
            if bit32.btest(held, L) and bit32.btest(pressed, X) and ed.idle() and not ed.spawnBusy() then
                openPanel()
                ed.swallow(held)
                return true
            end
            return 0
        end
        if bit32.btest(pressed, B) or bit32.btest(held, L) and bit32.btest(pressed, X) then
            closePanel()
            ed.swallow(held) -- (what is still held isn't a new press for the game)
            return true
        end
        if bit32.btest(pressed, A) and rows[sel].press then
            rows[sel].press()
            if ed.guideOpen then
                closePanel()
                ed.swallow(held)
                return true
            end
        end
        local key = if bit32.btest(held, UP) then UP elseif bit32.btest(held, DOWN) then DOWN
            elseif bit32.btest(held, LEFT) then LEFT elseif bit32.btest(held, RIGHT) then RIGHT else nil
        local now = os.clock()
        if key ~= navKey then
            navKey, navAt, navWait = key, now, NAV_FIRST
            if key then
                move(key)
            end
        elseif key and now - navAt >= navWait then
            navAt, navWait = now, NAV_REPEAT
            move(key)
        end
        return true
    end)

    -- ---- each frame: the stick's zoom, the easing, and what goes as the editor closes ------------------------------

    local lastFrame, lastWheel = nil, nil
    game.onFrame(function()
        local now = os.clock()
        local dt = if lastFrame then math.clamp(now - lastFrame, 0, 0.25) else 0
        lastFrame = now
        if ed.layout() == 0 then
            if ed.cameraOpen then
                closePanel()
            end
            last, lastStyle, pushedAt, homing = nil, nil, nil, false
            dragged, lastWheel = 0, nil
            ed.tiltBy(nil)
            shownZoom, shownAngle = nil, nil
            ed.hideTurnStick(false)
            if written then
                written = false
                if liveCamera(camera) then
                    write(camera, 0)
                end
            end
            return
        end
        if ed.cameraOpen and ed.spawnBusy() then
            closePanel()
        end

        -- on a PC the wheel zooms, and the right stick up / down: up closer. Not with a menu open, nor does it turn then
        local locked = menuUp()
        ed.hideTurnStick(locked or style() ~= 1)
        local notches = 0
        if STICK_ZOOMS then
            local _, _, _, _, _, wheel = game.mouse()
            notches = if wheel and lastWheel then wheel - lastWheel else 0
            lastWheel = wheel or lastWheel
        end
        local y, x = ed.zoomStick() / 32767, ed.turnStick() / 32767
        if notches ~= 0 and not locked then
            zoom = math.clamp(zoom * WHEEL_ZOOM ^ notches, ZOOM_MIN, ZOOM_MAX)
            zoomMoved = true
        elseif STICK_ZOOMS and math.abs(y) > DEAD and math.abs(y) > math.abs(x) and not locked then
            zoom = math.clamp(zoom * ZOOM_RATE ^ (y * dt), ZOOM_MIN, ZOOM_MAX)
            zoomMoved = true
        elseif zoomMoved then
            zoomMoved = false
            state.set("editorZoom", math.round(zoom))
        end

        local k = 1 - math.exp(-EASE * dt)
        shownZoom = if shownZoom then shownZoom + (zoom - shownZoom) * k else zoom
        local a = angleTarget()
        shownAngle = if shownAngle then shownAngle + (a - shownAngle) * k else a
    end)
end
