-- The mouse in the island editor (an option, "editorMouse"; only where the runtime can give a mod the mouse: Horizons'
-- game.captureMouse()). The left button is A: a click picks up and puts down, or hold and drag. Held on empty ground it is
-- R, the game's own way to select several items: a box from where it went down, all in it picked up as it is let go, put
-- down with a click (not buildings, bridges or villagers: the game looks for those there, 0x13cb84c, only in Happy Home
-- Paradise). The right button takes away while terraforming (Y), closes the item list or the camera's panel (B),
-- else, held, it turns the camera as the mouse goes left and right, and the hand stays (camera.luau). With both held the
-- mouse tilts the camera, up and down. The left stick takes the cursor back until the mouse moves again.
-- The game's hand is the pointer: the PC's is hidden and held, and only how far the mouse moves is used. So nothing is
-- lost to putting a pointer back, and coming back to the window moves nothing. The cursor is moved so that the hand
-- goes that far on the screen, by the camera's own projection (3D layer's camera, the world's bend: Horizons'
-- acnh/edit_mouse.h) on a level plane at the hand's height: cliffs and rivers it passes over do not make it jump. It is
-- put there in the editor's own cursor move, just before its bounds (0x13ce4e0, camera.luau), so the game keeps it in
-- the edit area.
return function(state, ed)
    local ptr = ed.ptr

    local LAYER_RENDERER, PROJECTION_VT = 0x59e9268, 0x4a65608 -- agl::lyr::Renderer::sInstance; PerspectiveProjection
    local WORLD_CURVE_OWNER = 0x5131900 -- [[+]+0x78]: the world's bend (+0x38 offset, +0x3c blend, +0x40 angle)
    local CURSOR = 0xa3c
    local A, B, Y, R = 0x1, 0x2, 0x8, 0x80
    local STICK_TAKES = 0.2 -- the left stick pushed past this takes the cursor back
    -- Dragging: the editor's input fill (0x13f6c90, from its update; Horizons' acnh/edit_mouse.cpp) sets its actions'
    -- bits at +0x5dc and +0x5e4; action 4 is the stick pushed, which grabs what A is held on at once (else after the
    -- hold time) and carries it. With the button held, a move of the mouse is that push, as the Switch 2 Edition's
    -- mouse makes it; let go, A is let go and the game puts it down.
    local INPUT_FILL, ACTIONS, ACTIONS2, PUSHED = 0x13f6c90, 0x5dc, 0x5e4, 0x10
    local DRAG_FROM = 4 -- touch-screen pixels the mouse goes with the button held before it drags
    -- The hand stays where the button went down until the game has what is under it (its state: 0 the plain cursor,
    -- 1 A pressed on something, 4 held): a quick drag had left the thing before the game took it. Seconds, at most.
    local PRESSED, WAIT_CURSOR, WAIT_PRESSED = 1, 0.08, 0.5
    -- The left button on empty ground (nothing under the cursor: UNDER 0, which the editor's own A goes by too): R once it
    -- is held this long (seconds) or the mouse goes DRAG_FROM, but not before SETTLE, for the editor to look at what is
    -- under the hand where it stopped. A click there does nothing.
    -- With several picked up (state 5) the game puts the cursor in their middle (0x13cb640): the mouse goes on from there.
    local HOLD, SETTLE, SEVERAL, UNDER = 0.2, 0.05, 5, 0xb58
    -- this port's own choices: the hand's easing (seconds), and the most it goes in a frame (a square is 10)
    local EASE, MOST = 0.03, 60
    local GONE = 0.15 -- seconds without the editor's cursor move: a menu is open, or the game is busy

    local function enabled()
        return game.captureMouse ~= nil and state.on("editorMouse")
    end

    -- ---- the hand on the screen ------------------------------------------------------------------------------------

    local function f32(at)
        return mem.read("f32", at)
    end

    local function cameraAndProjection()
        local r = ptr(game.base + LAYER_RENDERER)
        if r == 0 or mem.read("s32", r + 0x20) < 1 then
            return 0, 0
        end
        local layers = ptr(r + 0x28)
        local l = if layers ~= 0 then ptr(layers) else 0
        if l == 0 then
            return 0, 0
        end
        local cam, proj = ptr(l + 0x78), ptr(l + 0x80)
        local flags, view = mem.read("u16", l + 0x8a), ptr(l + 0x1f8)
        if bit32.btest(flags, 0x21) and bit32.btest(flags, 2) and view ~= 0 then
            cam, proj = view + 8, ptr(view + 0x100)
        end
        if cam == 0 or proj == 0 or ptr(proj) ~= game.base + PROJECTION_VT then
            return 0, 0
        end
        return cam, proj
    end

    -- the flat world's y, z of a point of the bent one (edit_mouse.h's uncurve)
    local function uncurve(y, z)
        local owner = ptr(game.base + WORLD_CURVE_OWNER)
        local c = if owner ~= 0 then ptr(owner + 0x78) else 0
        if c == 0 then
            return y, z
        end
        local offset, b, angle = f32(c + 0x38), f32(c + 0x3c), f32(c + 0x40)
        if b == 0 or angle == 0 then
            return y, z
        end
        local r0 = 57600 / (angle * 6.2831855)
        local r = r0 + y
        local a = 1.5707964 - math.atan2(r, z)
        local cs = math.cos(a)
        if cs == 0 then
            cs = 0.001
        end
        return y * (1 - b) + b * (r / cs - r0), b * ((a / (angle * 0.017453292)) * 160 - offset) + (1 - b) * z
    end

    -- the bent world's y, z of a point of the flat one: uncurve undone. Bent all the way (the view while playing, 1) it
    -- is a turn around the roll's middle; between that and flat (the editor's view, 0), from there by Newton's steps
    local function curve(fy, fz)
        local owner = ptr(game.base + WORLD_CURVE_OWNER)
        local c = if owner ~= 0 then ptr(owner + 0x78) else 0
        if c == 0 then
            return fy, fz
        end
        local offset, b, angle = f32(c + 0x38), f32(c + 0x3c), f32(c + 0x40)
        if b == 0 or angle == 0 then
            return fy, fz
        end
        local r0 = 57600 / (angle * 6.2831855)
        local a = math.clamp((fz + offset) / 160 * angle * 0.017453292, -1.5, 1.5) -- (on this side of the roll)
        local y, z = (r0 + fy) * math.cos(a) - r0, (r0 + fy) * math.sin(a)
        if b == 1 then
            return y, z
        end
        y, z = fy + (y - fy) * b, fz + (z - fz) * b
        for _ = 1, 8 do
            local uy, uz = uncurve(y, z)
            local yy, yz = uncurve(y + 0.01, z)
            local zy, zz = uncurve(y, z + 0.01)
            local p, q, r, s = (yy - uy) * 100, (zy - uy) * 100, (yz - uz) * 100, (zz - uz) * 100
            local det = p * s - q * r
            if not (math.abs(det) > 1e-6) then
                break
            end
            local ey, ez = fy - uy, fz - uz
            y += (s * ey - q * ez) / det
            z += (p * ez - r * ey) / det
        end
        return y, z
    end

    -- where a point of the flat world is on the 1280 x 720 touch screen: x, y, or nil behind the camera
    -- (edit_mouse.h's screen_ray the other way)
    local function screenOf(cam, proj, x, fy, fz)
        local y, z = curve(fy, fz)
        local function row(r)
            local at = cam + 8 + r * 16
            return f32(at) * x + f32(at + 4) * y + f32(at + 8) * z + f32(at + 12)
        end
        local depth = -row(2)
        if depth < 1e-3 then
            return nil
        end
        local tanHalf, aspect = f32(proj + 0xac), f32(proj + 0xb0)
        local halfRows = math.max(360, 640 / aspect)
        local nx = row(0) / depth / (tanHalf * aspect) - 2 * f32(proj + 0xb4)
        local ny = row(1) / depth / tanHalf - 2 * f32(proj + 0xb8)
        return 640 + nx * halfRows * aspect, 360 - ny * halfRows
    end

    -- for a picture over something in the world (hands.luau): as screenOf, from the camera there is
    function ed.screenOf(x, y, z)
        local cam, proj = cameraAndProjection()
        if cam == 0 then
            return nil
        end
        return screenOf(cam, proj, x, y, z)
    end

    -- From a place of the flat world towards the camera: how far along x, y and z to where the way there is `rise` higher
    -- (or to the camera), or nil. The camera is in the bent world, where the way is straight
    function ed.sight(x, fy, fz, rise)
        local cam = cameraAndProjection()
        if cam == 0 then
            return nil
        end
        local m = {}
        for i = 0, 11 do
            m[i] = f32(cam + 8 + i * 4)
        end
        local ex, ey, ez = -(m[0] * m[3] + m[4] * m[7] + m[8] * m[11]), -(m[1] * m[3] + m[5] * m[7] + m[9] * m[11]),
            -(m[2] * m[3] + m[6] * m[7] + m[10] * m[11])
        local y, z = curve(fy, fz)
        if ey <= y then
            return nil
        end
        local part = math.min(1, rise / (ey - y))
        local ty, tz = uncurve(y + (ey - y) * part, z + (ez - z) * part)
        return (ex - x) * part, ty - fy, tz - fz
    end

    -- how far on the ground is (dx, dy) on the screen, from a point of the ground: along x and z, or nil
    local function groundMove(x, z, dx, dy)
        local cam, proj = cameraAndProjection()
        if cam == 0 then
            return nil
        end
        local h = ed.groundAt(x, z)
        local sx, sy = screenOf(cam, proj, x, h, z)
        local xx, xy = screenOf(cam, proj, x + 1, h, z)
        local zx, zy = screenOf(cam, proj, x, h, z + 1)
        if not (sx and xx and zx) then
            return nil
        end
        local a, b, c, d = xx - sx, zx - sx, xy - sy, zy - sy -- the screen's x, y by a unit of the ground's x, z
        local det = a * d - b * c
        if not (math.abs(det) > 1e-3) then -- (seen edge-on, or not a number)
            return nil
        end
        local gx, gz = (d * dx - b * dy) / det, (a * dy - c * dx) / det
        local length = math.sqrt(gx * gx + gz * gz)
        if length ~= length then
            return nil
        end
        local k = if length > MOST then MOST / length else 1
        return gx * k, gz * k
    end

    -- ---- who drives the cursor -----------------------------------------------------------------------------------

    local on = false -- the mouse has the cursor (from its first move until the stick is pushed)
    -- The cursor while the mouse has it: kept here and written each frame (the game puts a resting cursor in its
    -- square's middle, which took small moves away), and after the game's bounds as they made it.
    local at = nil -- { x, z }
    local restX, restY = 0, 0 -- how far the mouse went that the hand has not yet
    local movedAt = -10 -- when the editor last moved its cursor
    local leftDown, downAt = false, -10
    local dragging = false -- the button held and the mouse moved: the stick counts as pushed
    local heldFor = 0 -- how far the mouse went since the button went down
    local waiting = false -- the hand stays, for the game to take what is under it
    local boxWaits = false -- the hand stays, for the game to start selecting there
    local landing = false -- the button was let go: the hand goes all the way at once, for the drop to be where it is
    local rightAs = 0 -- the button the right one is, from its press until it is let go
    local rightWas, turning = false, false -- ... or it turns the camera
    -- ... or tilts it, with the left one, which then does nothing else until it is let go; unless that had taken
    -- something first: it holds that through the tilt
    local tilting, spent = false, false
    -- the right button clicked twice (this port's own choices: a click is let go of within so many seconds, the mouse
    -- not further than so many pixels, and the second comes so soon after): the camera's reset
    local CLICK, CLICK_MOVES, TWICE = 0.25, 12, 0.35
    local rightAt, rightMoved, clickedAt = -10, 0, -10
    local leftAs, boxAt = 0, -10 -- and the left one (0: on empty ground, not told yet); when it became R
    local lastState = 0

    -- (the button held through one of the game's own moments, as it picks up: still the mouse's)
    -- (not with one of the game's menus over the editor, the item list: there the PC's own pointer shows and points,
    -- clicks and scrolls as in all of the game's menus)
    local function driving()
        return enabled() and ed.layout() ~= 0 and ed.map() and not ed.menuOpen and not ed.cameraOpen
            and not ed.guideOpen and not ed.menuOver()
            and (os.clock() - movedAt < GONE or ed.cursorMode() or leftDown and os.clock() - movedAt < 1)
    end

    ed.mouseEnabled = enabled

    local function letGo()
        on, at, restX, restY = false, nil, 0, 0
        leftDown, dragging, waiting, landing = false, false, false, false
        leftAs, boxWaits = 0, false
    end

    local function nothingUnder()
        return mem.read("u32", ed.layout() + UNDER) == 0
    end

    game.onFrame(function()
        local now = os.clock()
        local editing = game.captureMouse ~= nil and ed.layout() ~= 0 and ed.map() -- (not Happy Home Paradise's)
        local mine = editing and driving()
        local dx, dy, left, right = nil, nil, false, false
        if mine then
            dx, dy, left, right = game.captureMouse()
        elseif editing then
            local _
            _, _, _, left, right = game.mouse()
        end
        if not right then
            rightAs = 0
        elseif not rightWas then
            rightAs = if ed.menuOver() or ed.cameraOpen or ed.guideOpen then B elseif mine and ed.tfMode then Y else 0
            turning = mine and rightAs == 0
            if turning and now - clickedAt < TWICE then
                clickedAt = -10
                ed.resetCamera()
            else
                rightAt, rightMoved, clickedAt = if turning then now else -10, 0, -10
            end
        end
        if turning and right then
            rightMoved += math.abs(dx or 0) + math.abs(dy or 0)
        elseif rightWas and not right and now - rightAt < CLICK and rightMoved < CLICK_MOVES then
            rightAt, clickedAt = -10, now
        end
        rightWas = right == true
        if turning and not (right and mine) then
            turning = false
            ed.turnBy(nil)
        end
        if tilting and not (turning and left) then
            tilting = false
            ed.tiltBy(nil)
        end
        spent = spent and left == true
        if not dx then -- (also before the window has the mouse, and without the focus)
            letGo()
            ed.mouseButtons(rightAs)
            return
        end

        local wasDown = leftDown
        if turning and left and not tilting then
            tilting, rightAt = true, -10 -- (not a click of the right one)
            if not wasDown or leftAs == 0 then
                spent, wasDown = true, false
            end
        end
        leftDown = left == true and not spent
        local moved = math.sqrt(dx * dx + dy * dy)
        if ed.moveStick() / 32767 > STICK_TAKES then
            on, at, restX, restY = false, nil, 0, 0
        elseif moved > 0 or leftDown and not wasDown then
            on = true
        end
        if tilting then
            ed.tiltBy(dy)
        elseif turning then
            ed.turnBy(dx)
        elseif on then
            restX += dx
            restY += dy
        end
        landing = landing or wasDown and not leftDown
        if leftDown and not wasDown then
            downAt, heldFor = now, 0
            waiting = not ed.tfMode and ed.idle()
            leftAs = if waiting and nothingUnder() then 0 else A
        elseif leftDown then
            heldFor += if tilting then 0 else moved
            if leftAs == 0 then
                if not ed.idle() or not nothingUnder() then -- (there was something, now the editor has looked)
                    leftAs, downAt, waiting = A, now, ed.idle()
                elseif now - downAt >= HOLD or heldFor >= DRAG_FROM and now - downAt >= SETTLE then
                    leftAs, boxAt = R, now
                end
            end
        else
            leftAs = 0
        end
        dragging = on and leftDown and leftAs == A and not ed.tfMode and (dragging or tilting or heldFor >= DRAG_FROM)
            -- (tilting: taken at once, and put back where it was; a short press would turn it)
        if waiting then
            local s = ed.editState()
            local limit = if s == PRESSED then WAIT_PRESSED else WAIT_CURSOR
            waiting = leftDown and leftAs == A and (s == 0 or s == PRESSED) and not ed.villagerHeld and now - downAt < limit
        end
        -- (the box starts where the button went down: the hand stays until the game has started it)
        boxWaits = leftDown and ed.editState() == 0 and (leftAs == 0 or leftAs == R and now - boxAt < WAIT_CURSOR)
        ed.mouseButtons(bit32.bor(rightAs, leftAs))
    end)

    -- after the editor's input fill: while dragging, the stick counts as pushed
    game.hook(game.base + INPUT_FILL, "l(llllllll)", function(original, ...)
        local r = original(...)
        local l = ed.layout()
        if ed.takeSeason then -- (homemenu.luau)
            ed.takeSeason(l)
        end
        if dragging and l ~= 0 then
            mem.write("u32", l + ACTIONS, bit32.bor(mem.read("u32", l + ACTIONS), PUSHED))
            mem.write("u32", l + ACTIONS2, bit32.bor(mem.read("u32", l + ACTIONS2), PUSHED))
        end
        return r
    end)

    -- the editor's cursor move, just before its bounds (camera.luau calls it first): the mouse's cursor; true when it
    -- put it there
    local PREVIOUS = 0xa30 -- the cursor before this move
    function ed.mouseCursor(layout)
        if layout == 0 or layout ~= ed.layout() then
            return false
        end
        local now = os.clock()
        local dt = now - movedAt
        movedAt = now
        if not on then
            return false
        end
        local s = ed.editState()
        local severalNow = s == SEVERAL and lastState ~= SEVERAL
        lastState = s
        if not at or dt > GONE or severalNow then -- (the game may have put it elsewhere meanwhile)
            at = { mem.read("f32", layout + PREVIOUS), mem.read("f32", layout + PREVIOUS + 8) }
        end
        if not waiting and not boxWaits and (restX ~= 0 or restY ~= 0) then
            local k = 1 - math.exp(-math.min(dt, 0.05) / EASE)
            if landing or math.abs(restX) + math.abs(restY) < 0.05 then
                k = 1
            end
            local x, y = restX * k, restY * k
            landing = false
            restX -= x
            restY -= y
            local gx, gz = groundMove(at[1], at[2], x, y)
            if gx then
                at = { at[1] + gx, at[2] + gz }
            end
        end
        mem.write("f32", layout + CURSOR, at[1])
        mem.write("f32", layout + CURSOR + 8, at[2])
        return true
    end

    function ed.mouseBounded(layout) -- after the bounds: the cursor as they left it
        if at then
            at = { mem.read("f32", layout + CURSOR), mem.read("f32", layout + CURSOR + 8) }
        end
    end

    -- for the menu
    return {
        label = "Mouse in the island editor",
        help = "Click to pick up and put down, or hold and drag. Drag from empty ground to select several. Hold right click to turn the camera, right and left to tilt it, double click right to reset, the wheel zooms.",
        get = function() return state.on("editorMouse") end,
        set = function(value) state.set("editorMouse", value) end,
    }
end
