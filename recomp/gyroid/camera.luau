-- Island editor: how the right stick turns its camera, a choice in Gyroid's menu ("Editor camera").
--   Smooth   the game's own: hold the stick left / right and the camera goes round the cursor
--   Snap 90  each push turns it a quarter (held, it turns again after 0.6 s, then every 0.4 s)
--   Snap 45  the same by eighths
-- The edit camera adds a turn of its own to its angle (camera +0x315d4, a u32 where 2^32 is a whole turn; its zoom
-- 0x7cfa20 reads it at 0x7cff50), which the game moves with the stick's left / right; the editor's cursor goes by it
-- too (0x13cd7ec: up stays away from you). For a snap, Gyroid writes the turn just before the zoom reads it
-- (homemenu.luau's hook) and the game doesn't get the stick's left / right. Each opening starts from the game's turn,
-- set on the nearest step; on closing the turn goes back to 0, for the game's other cameras.
local CAMERA_VTABLE, TURN = 0x4820860, 0x315d4 -- CameraGame; its turn
local WHOLE = 2 ^ 32
local STEPS = { nil, 1 / 4, 1 / 8 } -- by style: a push's turn
local DEAD, PUSH = 0.3, 0.6 -- the stick: let go below, a push from (of its range)
local FIRST, REPEAT = 0.6, 0.4 -- held: seconds to the next step, then between steps
local EASE = 14 -- how fast a snap reaches its step (1 - e^(-EASE t) of the way)

return function(state, ed)
    local angle, target = 0.0, 0.0 -- turns
    local last = nil -- os.clock() of the last frame turned, nil before the first of an opening
    local pushedAt, wait = nil, 0 -- when the stick last made a step (nil once let go), the time to the next
    local camera, written = 0, false -- the camera the turn was written to; a turn is on it

    local function style()
        local s = state.value("editorCamera")
        return if s == 2 or s == 3 then s else 1
    end

    local function liveCamera(c)
        return c ~= 0 and mem.read("u64", c) == game.base + CAMERA_VTABLE
    end

    local function write(c, turns)
        mem.write("u32", c + TURN, math.floor((turns % 1) * WHOLE) % WHOLE)
    end

    -- each frame of the edit camera, before it reads its turn (homemenu.luau)
    function ed.turnCamera(c)
        local s = style()
        local free = ed.layout() ~= 0 and not ed.spawnBusy() -- (no build menu over it: that one gets the stick)
        ed.hideTurnStick(s ~= 1 and free)
        if s == 1 or not liveCamera(c) then
            return
        end
        local step = STEPS[s]
        local now = os.clock()
        if not last then -- the game's turn on the nearest step
            angle = math.round(mem.read("u32", c + TURN) / WHOLE / step) * step
            target = angle
        end
        local dt = if last then math.clamp(now - last, 0, 0.25) else 0
        last = now
        local x = ed.turnStick() / 32767
        if not free or math.abs(x) < DEAD then
            pushedAt = nil
        elseif math.abs(x) > PUSH and (not pushedAt or now - pushedAt >= wait) then
            target = math.round(target / step) * step + math.sign(x) * step -- (right: the game's way)
            wait = if pushedAt then REPEAT else FIRST
            pushedAt = now
        end
        local gap = target - angle
        angle = if math.abs(gap) < 0.001 then target else angle + gap * (1 - math.exp(-EASE * dt))
        camera, written = c, true
        write(c, angle)
    end

    game.onFrame(function()
        if ed.layout() ~= 0 then
            return
        end
        -- not in the editor (closed, or not opened yet): the next opening starts afresh, and no turn is left behind
        last, pushedAt = nil, nil
        ed.hideTurnStick(false)
        if written then
            written = false
            if liveCamera(camera) then
                write(camera, 0)
            end
        end
    end)

    return {
        label = "Editor camera",
        help = "How the right stick turns the island editor's camera. Smooth: the game's own, hold it left or right. Snap 90: each push turns it a quarter. Snap 45: an eighth.",
        choices = { "Smooth", "Snap 90", "Snap 45" },
        get = function() return style() end,
        set = function(value) state.set("editorCamera", value) end,
    }
end
