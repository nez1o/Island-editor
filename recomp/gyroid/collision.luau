-- Walk through anything: while it is switched on, the player who plays here isn't pushed out of walls, fences, houses,
-- trees, rocks and the shore. ColActorComponentBgCheck's update (main+0x837350) moves an actor, pushes it out of what
-- it walked into (main+0x844ae0, called only from there, with the component's sphere at +0x280) and then puts it on
-- the ground (main+0x83ab70). Only the push is skipped, for the player: skipping the whole update let them fall through
-- the ground. Others (villagers, visitors) still collide. Off until switched on.
local PUSH = 0x844ae0 -- (the background's collision, the component's sphere)
local SPHERE = 0x280 -- where it is in ColActorComponentBgCheck
local OWNER = 0x48 -- the component's actor
local PLAYER_VTABLE, CONTROLLED_BY = 0x497f520, 0x178 -- PlayerActor's, and who plays it (0: here)

return function(state)
    local free = false -- switched on
    local playerVtable = game.base + PLAYER_VTABLE

    game.onFrame(function()
        local want = state.on("noCollision")
        if want ~= free then
            free = want
            print(`walk through anything: {if free then "on" else "off"}`)
        end
    end)

    game.hook(game.base + PUSH, "v(pp)", function(original, collision, sphere)
        if free then
            local actor = mem.read("u64", sphere - SPHERE + OWNER)
            if actor ~= 0 and mem.read("u64", actor) == playerVtable and mem.read("u32", actor + CONTROLLED_BY) == 0 then
                return
            end
        end
        return original(collision, sphere)
    end)

    return {
        label = "Walk through anything",
        help = "No collision for you: walk through walls, fences, houses, trees and rocks, and into the sea. Others still collide.",
        get = function() return state.on("noCollision") end,
        set = function(value) state.set("noCollision", value) end,
    }
end
