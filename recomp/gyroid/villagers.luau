-- Villagers in the island editor: with the hand on one, hold A to pick them up, and they come along with the cursor;
-- let go of A to put them down there. Only residents out and about (an NpcActor named "<id>/AIC:Outdoor"): the
-- special ones (Gulliver, Kapp'n, ...) keep to their scripts. Where they are put isn't saved: they walk on from there,
-- and the game places them itself when the island loads again. An actor's body (+0x68) has its position at +0x278;
-- while one is held, it is written each frame (a little above the ground under the cursor). The first time of a
-- session the hand is on one, a pill says so.
local acnh = require("@acnh")
local pill = require("./pill")

return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    local BODY, POSITION = 0x68, 0x278
    local A = 0x1
    local REACH, LIFT = 7, 5 -- picked up within this of the cursor (a square is 10), held this high
    local LOOK_EVERY = 0.1 -- seconds between looks for a villager under the hand

    local under, held, heldVtable, heldBody = 0, 0, 0, 0 -- actor addresses
    local lookedAt, lastCursor = -10, nil
    local hinted = false

    local function bodyOf(actor)
        return if actor ~= 0 then ptr(actor + BODY) else 0
    end

    local function nearest(c)
        local best, bestD = 0, REACH * REACH
        for _, npc in acnh.actors("NpcActor") do
            local body = bodyOf(npc._address)
            if body ~= 0 and string.find(npc.name:text(), "/AIC:Outdoor", 1, true) then
                local p = readVec(body + POSITION)
                local d = (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2
                if d < bestD then
                    best, bestD = npc._address, d
                end
            end
        end
        return best
    end

    function ed.villagerUnder() -- the resident the hand is on, or 0 (for tests)
        return under
    end

    local function stillThere() -- the one held is the same actor (not gone, nor something else in its place)
        return held ~= 0 and mem.read("u64", held) == heldVtable and bodyOf(held) == heldBody
    end

    local function place(c, lift)
        writeVec(heldBody + POSITION, vector.create(c.x, ed.groundAt(c.x, c.z) + lift, c.z))
    end

    local function putDown(c)
        if c and stillThere() then
            place(c, 0)
        end
        held, heldVtable, heldBody, under, ed.villagerHeld = 0, 0, 0, 0, false
    end

    ed.onPad(function(pressed, now)
        if held ~= 0 then
            if not bit32.btest(now, A) then
                ed.later(function() putDown(ed.cursor() or lastCursor) end)
            end
            return A -- (the game never sees this A)
        end
        if under ~= 0 and bit32.btest(pressed, A) and ed.idle() then
            held, heldVtable, heldBody = under, mem.read("u64", under), bodyOf(under)
            ed.villagerHeld = heldBody ~= 0
            if not ed.villagerHeld then
                held = 0
                return 0
            end
            return A
        end
        return 0
    end)

    game.onFrame(function()
        if ed.layout() == 0 then
            if held ~= 0 then
                putDown(lastCursor)
            end
            under, lastCursor = 0, nil
            return
        end
        local c = ed.cursor()
        if c then
            lastCursor = c
        end
        if held ~= 0 then
            if not stillThere() then
                held, heldVtable, heldBody, ed.villagerHeld = 0, 0, 0, false
            elseif c then
                place(c, LIFT)
            end
        elseif c and os.clock() - lookedAt >= LOOK_EVERY then
            lookedAt = os.clock()
            under = if ed.idle() then nearest(c) else 0
            if under ~= 0 and not hinted then
                hinted = true
                pill("Hold A to pick up this villager")
            end
        end
    end)
end
