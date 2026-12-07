-- Walk through anything, as the "Walk through Walls" cheat (Arch9SK7, Ninji): the cheat makes the first instruction of
-- a PlayerActor function, ldr w0, [x0, #0x1bf8] (what the player collides with, main+0x2219120 in 3.0.3, 0x2218410 in
-- 3.0.2), a mov w0, #-1. A hook can't change one instruction, so while it is switched on the field reads -1 for that
-- function's run and is put back after (the game's states write it, so it's never left changed). Only the player who
-- plays here; villagers and visitors still collide. Off until switched on.
local COLLIDES = 0x221910c -- PlayerActor's: from its field +0x1bf8, unless a state says otherwise
local FIELD = 0x1bf8
local CONTROLLED_BY = 0x178 -- who plays the PlayerActor (0: here)

return function(state)
    local free = false -- switched on

    game.onFrame(function()
        local want = state.on("noCollision")
        if want ~= free then
            free = want
            print(`walk through anything: {if free then "on" else "off"}`)
        end
    end)

    game.hook(game.base + COLLIDES, "u(p)", function(original, player)
        if not free or mem.read("u32", player + CONTROLLED_BY) ~= 0 then
            return original(player)
        end
        local was = mem.read("u32", player + FIELD)
        mem.write("u32", player + FIELD, 0xffffffff)
        local result = original(player)
        mem.write("u32", player + FIELD, was)
        return result
    end)

    return {
        label = "Walk through anything",
        help = "No collision for you, as the Walk through Walls cheat: walk through walls, fences, houses, trees and rocks. Others still collide.",
        get = function() return state.on("noCollision") end,
        set = function(value) state.set("noCollision", value) end,
    }
end
