-- The mouse in the island editor (an option, "editorMouse"; only where the runtime gives mods the mouse: Horizons'
-- game.mouse()). The cursor moves with the mouse, as far as the ground under the pointer did, and the left button is A:
-- a click picks up and puts down. The left stick takes the cursor back until the mouse moves again.
-- The point under the pointer is Horizons' home-decorating mouse's (acnh/edit_mouse.h): the 3D layer's camera and
-- projection make a ray, the world's bend is undone, and here the ray goes on to the ground's real height (the
-- game's height query), so cliffs and rivers are where they look. The cursor is put there in the editor's own cursor
-- move, just before its bounds (0x13ce4e0, camera.luau), so the game keeps it in the edit area.
return function(state, ed)
    local ptr = ed.ptr

    local LAYER_RENDERER, PROJECTION_VT = 0x59e9268, 0x4a65608 -- agl::lyr::Renderer::sInstance; PerspectiveProjection
    local WORLD_CURVE_OWNER = 0x5131900 -- [[+]+0x78]: the world's bend (+0x38 offset, +0x3c blend, +0x40 angle)
    local CURSOR = 0xa3c
    local A = 0x1
    local STICK_TAKES = 0.2 -- the left stick pushed past this takes the cursor back
    local TOP, BOTTOM = 70, -10 -- heights the ray is searched between (the highest cliff is 45)
    local STEPS, HALVINGS = 24, 8
    -- Dragging: the editor's input fill (0x13f6c90, from its update; Horizons' acnh/edit_mouse.cpp) sets its actions'
    -- bits at +0x5dc and +0x5e4; action 4 is the stick pushed, which grabs what A is held on at once (else after the
    -- hold time) and carries it. With the button held, a move of the mouse is that push, as the Switch 2 Edition's
    -- mouse makes it; let go, A is let go and the game puts it down.
    local INPUT_FILL, ACTIONS, ACTIONS2, PUSHED = 0x13f6c90, 0x5dc, 0x5e4, 0x10
    local DRAG_FROM = 4 -- touch-screen pixels the pointer goes with the button held before it drags

    local function enabled()
        return game.mouse ~= nil and state.on("editorMouse")
    end

    -- ---- where the pointer is on the ground ----------------------------------------------------------------------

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

    -- the ray through a point of the 1280 x 720 touch screen: origin, direction (edit_mouse.h's screen_ray)
    local function ray(px, py)
        local cam, proj = cameraAndProjection()
        if cam == 0 then
            return nil
        end
        local near, tanHalf, aspect = f32(proj + 0x98), f32(proj + 0xac), f32(proj + 0xb0)
        local off0, off1 = f32(proj + 0xb4), f32(proj + 0xb8)
        local halfRows = math.max(360, 640 / aspect)
        local nx, ny = (px - 640) / (halfRows * aspect), (360 - py) / halfRows
        local h = 2 * near * tanHalf
        local v0, v1, v2 = h * aspect * 0.5 * (nx + 2 * off0), h * 0.5 * (ny + 2 * off1), -near
        local function m(r, c)
            return f32(cam + 8 + (r * 4 + c) * 4)
        end
        local o, d = {}, {}
        local len = 0
        for i = 0, 2 do
            o[i + 1] = -(m(0, 3) * m(0, i) + m(1, 3) * m(1, i) + m(2, 3) * m(2, i))
            d[i + 1] = m(0, i) * v0 + m(1, i) * v1 + m(2, i) * v2
            len += d[i + 1] * d[i + 1]
        end
        len = math.sqrt(len)
        if len == 0 or len ~= len then
            return nil
        end
        return o, { d[1] / len, d[2] / len, d[3] / len }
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

    -- how far above the ground the ray is at t (below: < 0); and the flat point there
    local function above(o, d, t)
        local x, y, z = o[1] + t * d[1], o[2] + t * d[2], o[3] + t * d[3]
        local fy, fz = uncurve(y, z)
        return fy - ed.groundAt(x, fz), x, fz
    end

    -- the ground under the pointer: x, z, or nil
    local function groundUnder(px, py)
        local o, d = ray(px, py)
        if not o or d[2] > -1e-4 then -- looking up or along: nothing below
            return nil
        end
        local t0 = math.max(0, (TOP - o[2]) / d[2])
        local t1 = (BOTTOM - o[2]) / d[2]
        if not (t1 > t0) then
            return nil
        end
        local lo, hi = t0, nil
        local step = (t1 - t0) / STEPS
        for k = 1, STEPS do
            local t = t0 + k * step
            if above(o, d, t) <= 0 then
                hi = t
                break
            end
            lo = t
        end
        if not hi then -- (nothing found: the plane at height 0)
            hi = t1
        end
        for _ = 1, HALVINGS do
            local mid = (lo + hi) / 2
            if above(o, d, mid) <= 0 then
                hi = mid
            else
                lo = mid
            end
        end
        local _, x, z = above(o, d, hi)
        if x ~= x or z ~= z or math.abs(x) > 1e5 or math.abs(z) > 1e5 then
            return nil
        end
        return x, z
    end

    -- the bent world's y, z of a point of the flat one: uncurve undone (a few steps; it moves points by little)
    local function curve(fy, fz)
        local y, z = fy, fz
        for _ = 1, 6 do
            local uy, uz = uncurve(y, z)
            y += fy - uy
            z += fz - uz
        end
        return y, z
    end

    -- where a point of the ground is on the 1280 x 720 touch screen: x, y, or nil (screen_ray the other way)
    local function screenOf(gx, gz)
        local cam, proj = cameraAndProjection()
        if cam == 0 then
            return nil
        end
        local y, z = curve(ed.groundAt(gx, gz), gz)
        local p = { gx, y, z }
        local function m(r, c)
            return f32(cam + 8 + (r * 4 + c) * 4)
        end
        local q = {}
        for r = 0, 2 do
            q[r + 1] = m(r, 0) * p[1] + m(r, 1) * p[2] + m(r, 2) * p[3] + m(r, 3)
        end
        if q[3] > -1e-3 then -- behind the camera
            return nil
        end
        local tanHalf, aspect = f32(proj + 0xac), f32(proj + 0xb0)
        local off0, off1 = f32(proj + 0xb4), f32(proj + 0xb8)
        local nx = (q[1] / -q[3]) / (tanHalf * aspect) - 2 * off0
        local ny = (q[2] / -q[3]) / tanHalf - 2 * off1
        local halfRows = math.max(360, 640 / aspect)
        local sx, sy = nx * halfRows * aspect + 640, 360 - ny * halfRows
        if sx ~= sx or sy ~= sy then
            return nil
        end
        return sx, sy
    end

    -- ---- who drives the cursor -----------------------------------------------------------------------------------

    local on = false -- the mouse has the cursor (from its first move until the stick is pushed)
    local lastMoves = nil
    -- The cursor moves as far as the ground under the pointer moved, both points found with this frame's view: the
    -- editor's camera follows the cursor, so the ground under a resting pointer keeps changing, and the cursor put
    -- there ran off with the camera. Kept here and written each frame while the mouse has it (the game puts a
    -- resting cursor in its square's middle, which took small moves away); after the game's bounds, kept as they made it.
    local at = nil -- { x, z }: the cursor, while the mouse has it
    local lastX, lastY = nil, nil -- the pointer's previous point
    local warped = false -- it was put on the hand last frame (no move of the mouse's own, then)
    local leftDown = false
    local dragging = false -- the button held and the mouse moved: the stick counts as pushed
    local heldFor = 0 -- how far the pointer went since the button went down

    local function driving()
        return enabled() and ed.layout() ~= 0 and ed.cursorMode() and not ed.menuOpen and not ed.cameraOpen
    end

    game.onFrame(function()
        local wasDown = leftDown
        leftDown = false
        if not driving() then
            on, lastMoves, at, lastX, lastY, warped, dragging = false, nil, nil, nil, nil, false, false
            ed.mouseButtons(0)
            return
        end
        local x, y, moves, left = game.mouse()
        if not x then
            ed.mouseButtons(0)
            return
        end
        local moved = lastMoves ~= nil and moves ~= lastMoves
        lastMoves = moves
        if moved or (left and not wasDown) then
            if not on then
                local c = ed.cursor()
                at = if c then { c.x, c.z } else nil
            end
            on = true
        elseif ed.moveStick() / 32767 > STICK_TAKES then
            on, at = false, nil
        end
        local still = warped and math.abs(x - lastX) <= 0.5 and math.abs(y - lastY) <= 0.5
        warped = false
        local step = if lastX and not still then math.sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2) else 0
        heldFor = if left and wasDown then heldFor + step else 0
        dragging = on and left == true and wasDown and (dragging or heldFor >= DRAG_FROM)
        if on and at and lastX and not still and (x ~= lastX or y ~= lastY) then
            local ax, az = groundUnder(lastX, lastY)
            local bx, bz = groundUnder(x, y)
            if ax and bx then
                at = { at[1] + bx - ax, at[2] + bz - az }
            end
        end
        lastX, lastY = x, y
        if on and at then
            -- the PC's pointer hidden and kept on the game's hand: the game's hand is the pointer, and as the camera
            -- follows the cursor the pointer comes back with it, never stuck at the window's edge
            if game.hideMouse then
                game.hideMouse()
            end
            local sx, sy = screenOf(at[1], at[2])
            if sx and game.moveMouse and (math.abs(sx - x) > 0.5 or math.abs(sy - y) > 0.5) then
                game.moveMouse(sx, sy)
                lastX, lastY, warped = sx, sy, true
            end
        end
        if on then
            leftDown = left == true
        end
        ed.mouseButtons(if leftDown then A else 0)
    end)

    -- after the editor's input fill: while dragging, the stick counts as pushed
    game.hook(game.base + INPUT_FILL, "l(llllllll)", function(original, ...)
        local r = original(...)
        local l = ed.layout()
        if dragging and l ~= 0 then
            mem.write("u32", l + ACTIONS, bit32.bor(mem.read("u32", l + ACTIONS), PUSHED))
            mem.write("u32", l + ACTIONS2, bit32.bor(mem.read("u32", l + ACTIONS2), PUSHED))
        end
        return r
    end)

    -- the editor's cursor move, just before its bounds (camera.luau calls it first): the mouse's cursor; true when it
    -- put it there
    function ed.mouseCursor(layout)
        if not on or not at or layout ~= ed.layout() then
            return false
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
        help = "The cursor follows the mouse; click to pick up and put down, or hold and drag. The left stick takes the cursor back.",
        get = function() return state.on("editorMouse") end,
        set = function(value) state.set("editorMouse", value) end,
    }
end
