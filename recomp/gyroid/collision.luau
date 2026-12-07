-- Walk through anything, as the "Walk through Walls" cheat (Arch9SK7, Ninji): the cheat makes the first instruction of
-- a PlayerActor function, ldr w0, [x0, #0x1bf8] (what the player collides with, main+0x2219120 in 3.0.3, 0x2218410 in
-- 3.0.2), a mov w0, #-1. A hook can't change one instruction, so while it is switched on the field reads -1 for that
-- function's run and is put back after (the game's states write it, so it's never left changed). Only the player who
-- plays here; villagers and visitors still collide. Off until switched on.
-- With it on, L takes you up and R back down, onto roofs or over anything: the height stays as you walk, never below
-- the ground. The game puts the player on the ground every frame before their ColActorComponentBgCheck's update
-- (main+0x837350), which adds its pending move to the position: a move up to the height is added there.
local COLLIDES = 0x221910c -- PlayerActor's: from its field +0x1bf8, unless a state says otherwise
local FIELD = 0x1bf8
local CONTROLLED_BY = 0x178 -- who plays the PlayerActor (0: here)
local UPDATE, OWNER, MOVE = 0x837350, 0x48, 0x5078 -- BgCheck's update, its actor, its pending move (vec3)
local BODY, Y = 0x68, 0x278 + 4 -- the actor's body, its position's y
local UP, DOWN = 0x40, 0x80 -- L, R (the controllers' buttons)
local SPEED, TOP = 0.5, 150 -- up or down a frame, the most above the ground (a house's roof is about 25 up)
local STEADY = { wait = true, move = true, turn = true } -- where L and R take the player up and down

local acnh = require("@acnh")

return function(state)
    local free = false -- switched on
    local player = nil -- who plays here (an address)
    local ground = nil -- the height the game put them at, this frame
    local height = nil -- the height they are held at, nil on the ground
    local steady = false -- L and R are ours (as of the frame before): the player walks or stands, with no menu up
    local kept = 0 -- L and R hidden from the game until let go

    -- The controller's read (editor.luau): L and R aren't the game's while they take the player up and down (the game's
    -- L walks facing one way, its R opens the keyboard)
    state.hidePad = function(now)
        kept = bit32.band(kept, now)
        if steady then
            kept = bit32.bor(kept, bit32.band(now, UP + DOWN))
        end
        return kept
    end

    game.onFrame(function()
        local want = state.on("noCollision")
        if want ~= free then
            free = want
            print(`walk through anything: {if free then "on" else "off"}`)
        end
        steady = false
        local actor = if free then acnh.player() else nil
        local address = actor and actor._address
        if address ~= player then
            player, ground, height = address, nil, nil
        end
        if not actor or not ground then
            return
        end
        local ok, name = pcall(actor.state, actor)
        if not ok then
            return
        end
        name = tostring(name)
        if string.find(name, "swim") or string.find(name, "dive") or string.find(name, "Water") then
            height = nil -- (in the sea)
            return
        end
        if not STEADY[name] or (state.editing and state.editing()) or (state.menuOpen and state.menuOpen()) then
            return
        end
        steady = true
        local pad = 0
        for _, held in state.pads or {} do
            pad = bit32.bor(pad, held)
        end
        local up, down = bit32.btest(pad, UP), bit32.btest(pad, DOWN)
        if up ~= down then
            local h = if up then math.min((height or ground) + SPEED, ground + TOP) else (height or ground) - SPEED
            height = if h > ground then h else nil
        end
    end)

    game.hook(game.base + COLLIDES, "u(p)", function(original, actor)
        if not free or mem.read("u32", actor + CONTROLLED_BY) ~= 0 then
            return original(actor)
        end
        local was = mem.read("u32", actor + FIELD)
        mem.write("u32", actor + FIELD, 0xffffffff)
        local result = original(actor)
        mem.write("u32", actor + FIELD, was)
        return result
    end)

    game.hook(game.base + UPDATE, "v(p)", function(original, component)
        if not player or mem.read("u64", component + OWNER) ~= player then
            return original(component)
        end
        local y = mem.read("f32", mem.read("u64", player + BODY) + Y)
        ground = y
        if height and height > y then
            mem.write("f32", component + MOVE + 4, height - y)
        end
        return original(component)
    end)

    return {
        label = "Walk through anything",
        help = "Walk through walls, fences, houses, trees and rocks (the Walk through Walls cheat). L takes you up and R back down, onto roofs, instead of their usual use.",
        get = function() return state.on("noCollision") end,
        set = function(value) state.set("noCollision", value) end,
    }
end
