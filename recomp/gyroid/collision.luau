-- Walk through anything, as the "Walk through Walls" cheat (Arch9SK7, Ninji): the cheat makes the first instruction of
-- a PlayerActor function, ldr w0, [x0, #0x1bf8] (what the player collides with, main+0x2219120 in 3.0.3, 0x2218410 in
-- 3.0.2), a mov w0, #-1. A hook can't change one instruction, so while it is switched on the field reads -1 for that
-- function's run and is put back after (the game's states write it, so it's never left changed). Only the player who
-- plays here; villagers and visitors still collide. Off until switched on.
-- With it on, walking into a building takes you up onto its roof and walking off its edge brings you back down, with
-- no buttons: the roofs are the tops of the buildings' own models (roofs.luau). (Doors don't take you in while it is
-- on, as with the cheat.) The game puts the player on the ground every frame before their ColActorComponentBgCheck's
-- update (main+0x837350), which adds its pending move to the position: a move up to the height they're held at is
-- added there. (Standing, the game puts them right on the ground; walking, at most 1.05 lower than they were.)
local COLLIDES = 0x221910c -- PlayerActor's: from its field +0x1bf8, unless a state says otherwise
local FIELD = 0x1bf8
local CONTROLLED_BY = 0x178 -- who plays the PlayerActor (0: here)
local UPDATE, OWNER, MOVE = 0x837350, 0x48, 0x5078 -- BgCheck's update, its actor, its pending move (vec3)
local BODY, POS = 0x68, 0x278 -- the actor's body, its position (vec3)
local RISE, FALL, STEP = 4, 1, 3 -- up a frame; down a frame (the game's own pace, a little under); followed down as is
local STEADY = { wait = true, move = true, turn = true } -- where a roof under the player is followed

local acnh = require("@acnh")
local makeRoofs = require("./roofs")

return function(state)
    local roofs = makeRoofs()
    local free = false -- switched on
    local player = nil -- who plays here (an address)
    local held = nil -- the height they are held at (on a roof or coming down from one), nil when the game has them

    game.onFrame(function()
        local want = state.on("noCollision")
        if want ~= free then
            free = want
            print(`walk through anything: {if free then "on" else "off"}`)
        end
        local actor = if free then acnh.player() else nil
        local address = actor and actor._address
        if address ~= player then
            player, held = address, nil
        end
        if not actor then
            roofs.clear()
            return
        end
        local body = mem.read("u64", address + BODY)
        local x, y, z = mem.read("f32", body + POS), mem.read("f32", body + POS + 4), mem.read("f32", body + POS + 8)
        pcall(roofs.update, x, z) -- (a building's memory that went away is none)
        local ok, name = pcall(actor.state, actor)
        if not ok then
            return
        end
        name = tostring(name)
        if string.find(name, "swim") or string.find(name, "dive") or string.find(name, "Water") then
            held = nil -- (in the sea)
            return
        end
        if not STEADY[name] then
            return -- (doing something: kept where they are)
        end
        local found, top = pcall(roofs.height, x, z)
        top = if found then top else nil
        if top and top > y then -- up onto it
            held = math.min(top, y + RISE)
        elseif top and y - top <= STEP then -- along it
            held = top
        elseif top or held then -- above it, or off its edge: down, until the ground has them
            held = math.max(top or -math.huge, y - FALL)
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
        if not held or not player or mem.read("u64", component + OWNER) ~= player then
            return original(component)
        end
        local y = mem.read("f32", mem.read("u64", player + BODY) + POS + 4)
        if held > y then
            mem.write("f32", component + MOVE + 4, held - y)
        elseif y > held + 0.01 then
            held = nil -- (the ground is higher: the game has them)
        end
        return original(component)
    end)

    return {
        label = "Walk through anything",
        help = "Walk through walls, fences, houses, trees and rocks (the Walk through Walls cheat). Walk into a building to go up onto its roof.",
        get = function() return state.on("noCollision") end,
        set = function(value) state.set("noCollision", value) end,
    }
end
