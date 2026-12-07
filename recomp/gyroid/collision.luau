-- Walk through anything: the update of the player's ColActorComponentBgCheck (main+0x837350, its vtable's +0x78), the
-- check that keeps an actor on the ground and out of walls, fences, houses, trees, cliffs and water, is skipped for the
-- player who plays here while it is switched on. Others (villagers, visitors) still collide. Off until switched on.
local UPDATE = 0x837350 -- ColActorComponentBgCheck's update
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

    game.hook(game.base + UPDATE, "v(p)", function(original, component)
        if free then
            local actor = mem.read("u64", component + OWNER)
            if actor ~= 0 and mem.read("u64", actor) == playerVtable and mem.read("u32", actor + CONTROLLED_BY) == 0 then
                return
            end
        end
        return original(component)
    end)

    return {
        label = "Walk through anything",
        help = "No collision for you: walk through walls, fences, houses, trees, cliffs and water. Others still collide.",
        get = function() return state.on("noCollision") end,
        set = function(value) state.set("noCollision", value) end,
    }
end
