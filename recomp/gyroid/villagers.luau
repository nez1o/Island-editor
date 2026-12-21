-- Villagers in the island editor: the editor points at, picks up and puts down a resident as it does a building
-- (a stand-in edit component, buildings.luau): its own hand, sounds and buttons. This file moves the villager.
-- Only residents out and about (an NpcActor named "<id>/AIC:Outdoor"): the special ones (Gulliver, Kapp'n, ...) keep
-- to their scripts. Where they are put isn't saved: they walk on from there, and the game places them itself when the
-- island loads again. An actor's body (+0x68) has its position at +0x278; while one is held, it is written each
-- frame (a little above the ground, where the cursor took it). Picked up they dangle and put down they land, with
-- the animations Happy Home Paradise plays when you move a villager in a home (NpcAIWherearenEditState:
-- main+1dc8710 and +1dc89d4 play CommonCharaEditPinched / CommonCharaEditLand by name on the villager's animation
-- player).
local acnh = require("@acnh")

return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    local BODY, POSITION = 0x68, 0x278
    local X = 0x4
    local REACH, LIFT = 7, 5 -- picked up within this of the cursor (a square is 10), held this high
    local LOOK_EVERY = 0.1 -- seconds between looks for the residents out and about
    -- main+16081d0(player, const sead::SafeString&, 6, 0, 0): an animation sequence by name, as the home editor
    -- calls it; a SafeString is { vtable ([main+4ab2020] + 0x10), const char* }. The player is the actor's +0x60.
    local PLAY_SEQUENCE, SAFE_STRING_VT_GOT, ANIM_PLAYER = 0x16081d0, 0x4ab2020, 0x60
    local SEAT = 0x750 -- what the villager sits on: 1 a chair, 3 a bed (the home editor's landing picks by it)

    local cstrings = {}
    local function cstring(s)
        local at = cstrings[s]
        if not at then
            at = mem.alloc(#s + 1)
            for i = 1, #s do
                mem.write("u8", at + i - 1, string.byte(s, i))
            end
            mem.write("u8", at + #s, 0)
            cstrings[s] = at
        end
        return at
    end
    local safeString = mem.alloc(0x10)

    local function playSequence(actor, name) -- on the game's frame
        local player = if actor ~= 0 then ptr(actor + ANIM_PLAYER) else 0
        if player == 0 then
            return
        end
        mem.write("u64", safeString, ptr(game.base + SAFE_STRING_VT_GOT) + 0x10)
        mem.write("u64", safeString + 8, cstring(name))
        game.call(game.base + PLAY_SEQUENCE, "v(ppuuu)", player, safeString, 6, 0, 0)
    end

    local function landing(actor)
        local seat = mem.read("s32", actor + SEAT)
        return if seat == 3 then "CommonCharaEditLandBed" elseif seat == 1 then "CommonCharaEditLandChair"
            else "CommonCharaEditLand"
    end

    local residents = {} -- { actor, vtable, body }: residents out and about, looked for every LOOK_EVERY
    local lookedAt = -10
    local held = nil -- { actor, vtable, body, from (where picked up), at (where it is carried) }

    local function bodyOf(actor)
        return if actor ~= 0 then ptr(actor + BODY) else 0
    end

    local function look()
        residents = {}
        for _, npc in acnh.actors("NpcActor") do
            local a = npc._address
            local body = bodyOf(a)
            if body ~= 0 and string.find(npc.name:text(), "/AIC:Outdoor", 1, true) then
                table.insert(residents, { a, mem.read("u64", a), body })
            end
        end
    end

    -- the actor is a resident still (not gone, nor something else in its place)
    function ed.villagerAlive(a)
        if held and held[1] == a then
            return mem.read("u64", a) == held[2] and bodyOf(a) == held[3]
        end
        for _, r in residents do
            if r[1] == a then
                return mem.read("u64", a) == r[2] and bodyOf(a) == r[3]
            end
        end
        return false
    end

    function ed.villagerPos(a)
        return readVec(bodyOf(a) + POSITION)
    end

    function ed.villagerAt(x, z) -- the resident nearest (x, z) within REACH, or 0
        local best, bestD = 0, REACH * REACH
        for _, r in residents do
            if mem.read("u64", r[1]) == r[2] and bodyOf(r[1]) == r[3] then
                local p = readVec(r[3] + POSITION)
                local d = (p.x - x) ^ 2 + (p.z - z) ^ 2
                if d < bestD then
                    best, bestD = r[1], d
                end
            end
        end
        return best
    end

    local function place(at, lift)
        writeVec(held[3] + POSITION, vector.create(at.x, ed.groundAt(at.x, at.z) + lift, at.z))
    end

    function ed.villagerGrab(a)
        held = { a, mem.read("u64", a), bodyOf(a), ed.villagerPos(a), ed.villagerPos(a) }
        place(held[5], LIFT)
        playSequence(a, "CommonCharaEditPinched")
        return true
    end

    function ed.villagerMove(a, dx, dz)
        if held and held[1] == a then
            held[5] = vector.create(held[4].x + dx, held[4].y, held[4].z + dz)
            place(held[5], LIFT)
        end
    end

    local function putDown(at)
        if held and ed.villagerAlive(held[1]) then
            place(at, 0)
            playSequence(held[1], landing(held[1]))
        end
        held = nil
    end

    function ed.villagerDrop(a)
        if held and held[1] == a then
            putDown(held[5])
        end
    end

    function ed.villagerCancel(a)
        if held and held[1] == a then
            putDown(held[4])
        end
    end

    function ed.villagerUnder() -- the resident the hand is on, or 0 (for tests)
        local c = ed.cursor()
        return if c then ed.villagerAt(c.x, c.z) else 0
    end

    -- X on a villager: no exterior menu (that is a house's)
    ed.onPad(function(pressed)
        if bit32.btest(pressed, X) and ed.pointingAtVillager and ed.pointingAtVillager() then
            return X
        end
        return 0
    end)

    game.onFrame(function()
        if ed.layout() == 0 then -- the editor closed: one held is put down where it was carried
            if held then
                putDown(held[5])
                if ed.villagerLetGo then
                    ed.villagerLetGo()
                end
            end
            residents = {}
            return
        end
        if held then
            if not ed.villagerAlive(held[1]) then
                held = nil
            else
                place(held[5], LIFT) -- (its own walking would move it)
            end
        end
        if os.clock() - lookedAt >= LOOK_EVERY then
            lookedAt = os.clock()
            look()
        end
    end)
end
