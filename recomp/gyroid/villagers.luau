-- Villagers in the island editor: the editor points at, picks up and puts down a resident as it does a building
-- (a stand-in edit component, buildings.luau): its own hand, sounds and buttons. This file moves the villager.
-- Everyone out on the island: the residents (an NpcActor named "<id>/AIC:Outdoor"), the special ones (named the same
-- way with another AIC: Gulliver, Resetti, ...) and other players. Where they are put isn't saved: they walk on from there, and the game places them itself when the
-- island loads again. An actor's body (+0x68) has its position at +0x278; while one is held, it is written each
-- frame (a little above the ground, where the cursor took it). Picked up they dangle and put down they land, with
-- the animations Happy Home Paradise plays when you move a villager in a home (NpcAIWherearenEditState:
-- main+1dc8710 and +1dc89d4 play CommonCharaEditPinched / CommonCharaEditLand by name on the villager's animation
-- player; HumanActorLook, a player's look too).
-- With others on the island a grab goes to them (sync.luau): who, and where they are held, a few times a second; there
-- they are carried along the same way, gliding between. A player is moved by their own console, which alone says where
-- they are, and only put where one can stand. A player let go of while the hand moves is thrown (throws.luau).
local acnh = require("@acnh")

return function(ed)
    local ptr, readVec, writeVec = ed.ptr, ed.readVec, ed.writeVec
    local BODY, POSITION, FACES = 0x68, 0x278, 0x2ac -- (which way it faces: swing.luau)
    local X = 0x4
    local OVER_FEET = vector.create(0, 15, 0) -- the hand, over someone who hangs still (hands.luau's)
    local REACH, LIFT = 7, 5 -- picked up within this of the cursor (a square is 10), held this high
    local LOOK_EVERY = 0.1 -- seconds between looks for who is out and about
    local PLAYER_POS, PLAYER_INDEX, STATES, STATE = 0x29a0, 0x1ee8, 0x70, 0x280 -- of a player
    local EDITING, EDITING_LAST = 96, 98 -- a player's states in the editor (others.luau)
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
    local ours = false -- an animation of this file is being started

    local function playSequence(actor, name, a, b, c) -- on the game's frame
        local player = if actor ~= 0 then ptr(actor + ANIM_PLAYER) else 0
        if player == 0 then
            return
        end
        mem.write("u64", safeString, ptr(game.base + SAFE_STRING_VT_GOT) + 0x10)
        mem.write("u64", safeString + 8, cstring(name))
        ours = true
        local ok, problem = pcall(game.call, game.base + PLAY_SEQUENCE, "v(ppuuu)", player, safeString, a or 6, b or 0, c or 0)
        ours = false
        if not ok then
            error(problem, 0)
        end
    end

    ed.playSequence = playSequence

    local function landing(actor)
        local seat = mem.read("s32", actor + SEAT)
        return if seat == 3 then "CommonCharaEditLandBed" elseif seat == 1 then "CommonCharaEditLandChair"
            else "CommonCharaEditLand"
    end

    local residents = {} -- { actor, vtable, body, name, player }: everyone out, looked for every LOOK_EVERY
    local lookedAt, lookAt = -10, "npcs" -- when, and at whom
    local held = nil -- { actor, vtable, body, from (where picked up), at (where it is carried), name, player }
    local others = {} -- who other players hold: the holder's index -> { actor, vtable, body, at, shown, name, player, since }
    local thrown = {} -- who flies, or isn't up again yet: actor -> { vtable, body, player, throw, since, to, hit }

    local function bodyOf(actor)
        return if actor ~= 0 then ptr(actor + BODY) else 0
    end

    local seen = {} -- the special ones named in the log
    local names = {} -- an npc's address -> { its handle, its name }
    local function everyone(f, only) -- (only: "npcs" or "players") each one out and about, its name (a player's: their index) and whether it is a player
        for _, npc in if only == "players" then {} else acnh.actors("NpcActor") do
            local a = npc._address
            local known, h = names[a], mem.read("u32", a + 0x230) -- (its handle: another actor there has another)
            local name = if known and known[1] == h then known[2] else npc.name:text()
            if not known or known[1] ~= h then
                names[a] = if name ~= "" then { h, name } else nil
            end
            if string.find(name, "/AIC:", 1, true) and bodyOf(a) ~= 0 then
                f(a, name, false)
            end
        end
        for _, p in if only == "npcs" then {} else acnh.actors("PlayerActor") do
            local a = p._address
            if bodyOf(a) ~= 0 then
                f(a, tostring(mem.read("u8", a + PLAYER_INDEX)), true, p:isLocal())
            end
        end
    end
    local function inEditor(player)
        local machine = ptr(player + STATES)
        local state = if machine ~= 0 then mem.read("s32", machine + STATE) else EDITING
        return state >= EDITING and state <= EDITING_LAST
    end

    local function look()
        lookAt = if lookAt == "npcs" then "players" else "npcs" -- (both at once was felt on a Switch)
        local list, players = {}, lookAt == "players"
        for _, r in residents do
            if (r[5] == true) ~= players then
                table.insert(list, r)
            end
        end
        residents = list
        everyone(function(a, name, player, mine)
            if player and (mine or inEditor(a)) then
                return
            end
            if not player and not seen[name] and not string.find(name, "/AIC:Outdoor", 1, true) then
                seen[name] = true
                print(`villagers: {name} is here`)
            end
            table.insert(residents, { a, mem.read("u64", a), bodyOf(a), name, player })
        end, lookAt)
    end

    -- The game moves a body on after it was put somewhere: a push (+0x294, there: +0x2c8) by its weight and by whom it
    -- touches (slot 0x78 of its vtable adds it: 0x1f07c98 a resident's, 0x602010 a player's), and out of what it is in
    -- (slot 0x100: 0x602480, 0x22315cc). One who is held was pulled down and aside by those, each frame anew. So their
    -- body has a copy of its vtable then, in which these two do nothing (0x5f7ac4 is a slot of it that only returns).
    local PUSHED, MOVED, NOTHING = 0x2c8, 0x290, 0x5f7ac4
    local VTABLE_SIZE, BEFORE, MOVES = 0x300, 0x10, { 0x78, 0x100 }
    local copies = {} -- a vtable -> its copy
    local stilled = {} -- a body -> { its vtable, actor, the actor's vtable }
    local function still(body, actor)
        if stilled[body] then
            return
        end
        local vtable = mem.read("u64", body)
        local copy = copies[vtable]
        if not copy then
            local block = mem.alloc(VTABLE_SIZE)
            for i = 0, VTABLE_SIZE - 8, 8 do
                mem.write("u64", block + i, mem.read("u64", vtable - BEFORE + i))
            end
            copy = block + BEFORE
            for _, slot in MOVES do
                mem.write("u64", copy + slot, game.base + NOTHING)
            end
            copies[vtable] = copy
        end
        stilled[body] = { vtable, actor, mem.read("u64", actor) }
        mem.write("u64", body, copy)
    end
    local function unstill(body)
        local s = stilled[body]
        stilled[body] = nil
        if s and mem.read("u64", s[2]) == s[3] and bodyOf(s[2]) == body and mem.read("u64", body) == copies[s[1]] then
            mem.write("u8", body + PUSHED, 0) -- (what gathered meanwhile)
            mem.write("u64", body, s[1])
        end
    end
    game.onUnload(function()
        if ed.stage() then
            for body in table.clone(stilled) do
                unstill(body)
            end
        end
    end)

    -- held by another player, or thrown: not to be picked up too
    local function taken(a)
        if thrown[a] then
            return true
        end
        for _, o in others do
            if o.actor == a then
                return true
            end
        end
        return false
    end

    -- While held they do nothing of their own: a villager's thinking each frame (0x1da4730: its AI, the actor at +8;
    -- called once, from the NpcActor's own frame, 0x1d45b88) is left out, so they don't walk off, turn or start
    -- something else; and no other animation takes the dangling one's place (a player's comes from their states)
    local THINK, AI_ACTOR = 0x1da4730, 8
    ed.floating = {} -- players going up or coming down (others.luau): kept still as if held -> true
    local function anyHeld()
        return held ~= nil or next(others) ~= nil or next(ed.floating) ~= nil or next(thrown) ~= nil
    end
    local function isHeld(actor)
        return actor ~= 0 and ((held ~= nil and held[1] == actor) or ed.floating[actor] == true or taken(actor))
    end
    game.hook(game.base + THINK, "v(p)", function(original, ai)
        if anyHeld() and ai ~= 0 and isHeld(ptr(ai + AI_ACTOR)) then
            return
        end
        original(ai)
    end)
    local leftOut = {} -- a player held -> the animation their states last asked for: { name, 3 numbers }
    local standing = {} -- a player just landed -> { look, when to stand }
    local function textOf(name)
        local at, text = ptr(name + 8), {}
        for i = 0, 63 do
            local c = if at ~= 0 then mem.read("u8", at + i) else 0
            if c == 0 then
                break
            end
            text[i + 1] = string.char(c)
        end
        return table.concat(text)
    end
    game.hook(game.base + PLAY_SEQUENCE, "b(ppuuu)", function(original, look, name, ...)
        if not ours and look ~= 0 then
            if held and ptr(held[1] + ANIM_PLAYER) == look then
                leftOut[held[1]] = if held[7] then { textOf(name), ... } else nil
                return false
            end
            for _, o in others do
                if ptr(o.actor + ANIM_PLAYER) == look then
                    leftOut[o.actor] = if o.player then { textOf(name), ... } else nil
                    return false
                end
            end
            for a, w in thrown do
                if ptr(a + ANIM_PLAYER) == look then
                    leftOut[a] = if w.player then { textOf(name), ... } else nil
                    return false
                end
            end
            for player in ed.floating do
                if ptr(player + ANIM_PLAYER) == look then
                    leftOut[player] = { textOf(name), ... }
                    return false
                end
            end
            for player, s in standing do
                if s[1] == look then
                    standing[player] = nil -- (they do something already)
                    break
                end
            end
        end
        return original(look, name, ...)
    end)

    -- A player's states run on by themselves: standing (5) turns to walking (12) with the stick, and each sets the
    -- animation. Each state's update does nothing while bit 24 of the player's flags (+0x17cc, so bit 0 of +0x17cf) is
    -- set, which the game works out again every frame (0x22101a4), then asks what the state is like (0x2274304): set
    -- there while they are held. A state that is entered all the same (told by their console) starts the dangling again.
    local STATE_LOOKUP, PAUSED, SPEED, SPEED_WANTED = 0x2274304, 0x17cf, 0x1820, 0x1844
    game.hook(game.base + STATE_LOOKUP, "p(p)", function(original, player)
        if anyHeld() and isHeld(player) then
            mem.write("u8", player + PAUSED, bit32.bor(mem.read("u8", player + PAUSED), 1))
        end
        return original(player)
    end)
    local function stateOf(player)
        local machine = ptr(player + STATES)
        return if machine ~= 0 then mem.read("s32", machine + STATE) else -1
    end
    local function keepStill(player, state) -- each frame while held; -> the state they are in
        mem.write("u8", player + PAUSED, bit32.bor(mem.read("u8", player + PAUSED), 1))
        mem.write("f32", player + SPEED, 0)
        mem.write("f32", player + SPEED_WANTED, 0)
        local now = stateOf(player)
        if state and state ~= now then
            playSequence(player, "CommonCharaEditPinched")
        end
        return now
    end
    local function setFree(player)
        mem.write("u8", player + PAUSED, bit32.band(mem.read("u8", player + PAUSED), 0xfe))
    end
    ed.keepStill, ed.setFree = keepStill, setFree

    -- A player on the ground again, no longer held. The landing ends in its last picture, arms out, and a player who
    -- only stands (state 5) starts no animation until they walk: so the standing one is started after it, as the game
    -- does ("PlayerWait", 6, 1, 0). One whose console has them walking or something else already: goes on with that
    local STANDING, LANDS_FOR = 5, 0.35 -- (seconds of the landing shown: this port's own choice)
    function ed.landPlayer(player)
        local last = leftOut[player]
        leftOut[player], standing[player] = nil, nil
        if stateOf(player) ~= STANDING and last then
            return playSequence(player, last[1], last[2], last[3], last[4])
        end
        playSequence(player, "CommonCharaEditLand")
        standing[player] = { ptr(player + ANIM_PLAYER), os.clock() + LANDS_FOR }
    end
    function ed.standPlayer(player) -- up again after a throw: standing, or what their console has them do
        local last = leftOut[player]
        leftOut[player] = nil
        if stateOf(player) ~= STANDING and last then
            playSequence(player, last[1], last[2], last[3], last[4])
        else
            playSequence(player, "PlayerWait", 6, 1, 0)
        end
    end
    local function standUp()
        for player, s in table.clone(standing) do
            if not ed.stage() or ptr(player + ANIM_PLAYER) ~= s[1] or isHeld(player) then
                standing[player] = nil
            elseif os.clock() >= s[2] then
                standing[player] = nil
                if stateOf(player) == STANDING then
                    playSequence(player, "PlayerWait", 6, 1, 0)
                end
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

    function ed.villagerHand(a) -- where the hand has them: they swing under it
        return if held and held[1] == a then held[5] else ed.villagerPos(a)
    end

    function ed.villagerAt(x, z) -- the resident nearest (x, z) within REACH, or 0
        local best, bestD = 0, REACH * REACH
        for _, r in residents do
            if mem.read("u64", r[1]) == r[2] and bodyOf(r[1]) == r[3] and not taken(r[1]) then
                local p = readVec(r[3] + POSITION)
                local d = (p.x - x) ^ 2 + (p.z - z) ^ 2
                if d < bestD then
                    best, bestD = r[1], d
                end
            end
        end
        return best
    end

    local function front()
        return if ed.layout() ~= 0 then ed.viewTurn() else 0
    end
    local function put(actor, body, player, at, lift, swing) -- (swing: swing.luau's, of one who is held)
        if lift > 0 and not player then -- a resident held faces the front: whoever looks here
            mem.write("u32", body + FACES, math.floor(front() * 2 ^ 32) % 2 ^ 32)
        end
        local y = ed.groundAt(at.x, at.z) + lift
        local p = vector.create(at.x, if swing then swing.height(y) else y, at.z)
        if swing then
            p += swing.hang(at.x, at.z)
            mem.write("u8", body + PUSHED, 0)
            mem.write("f32", body + MOVED, 0)
        end
        writeVec(body + POSITION, p)
        if player then
            writeVec(actor + PLAYER_POS, p)
        end
    end
    local function place(at, lift)
        put(held[1], held[3], held[7], at, lift, if lift > 0 then held[9] else nil)
    end

    -- to the others: { u8 held (1), thrown (2) or put down (0), u8 a player, u8 the name's length, f32 x at +4, f32 z at +8, the
    -- name at +12, u16 when that was at +68 }. Thrown: x and z are where they end up (a console with a version before 1.9
    -- puts them there), and at +70 and +72 is how far from there they were let go of (s16, in 32nds). While held, one still waiting is replaced by the next, and says where it
    -- is as it is sent. There they are carried along the same way (motion.luau)
    local HELD_MESSAGE, NAME_AT, NAME_MOST, STAMP_AT, THROWN_AT, FINE = 2, 12, 56, 68, 70, 32
    local TELL_EVERY, GONE = 0.05, 6 -- seconds; seconds without word
    local toldAt = -10
    local function tell(h, holding, to) -- (to: thrown there)
        if not (ed.tell and ed.together and ed.together()) then
            return
        end
        toldAt = os.clock()
        local name, player = string.sub(h[6], 1, NAME_MOST), h[7]
        ed.tell(HELD_MESSAGE, function(at)
            mem.write("u8", at, if holding then 1 elseif to then 2 else 0)
            mem.write("u8", at + 1, if player then 1 else 0)
            mem.write("u8", at + 2, #name)
            local x, z = h[5].x, h[5].z
            if to then
                mem.write("s16", at + THROWN_AT, math.round((x - to.x) * FINE))
                mem.write("s16", at + THROWN_AT + 2, math.round((z - to.z) * FINE))
                x, z = to.x, to.z
            end
            mem.write("f32", at + 4, x)
            mem.write("f32", at + 8, z)
            mem.write("u16", at + STAMP_AT, ed.stamp())
            for i = 1, #name do
                mem.write("u8", at + NAME_AT + i - 1, string.byte(name, i))
            end
        end, if holding then name else nil)
    end

    function ed.villagerGrab(a)
        local who = nil
        for _, r in residents do
            if r[1] == a then
                who = r
            end
        end
        if not who or taken(a) then
            return false
        end
        local at = ed.villagerPos(a)
        held = { a, who[2], who[3], at, at, who[4], who[5], nil, ed.newSwing(a, who[3]) }
        still(who[3], a)
        if who[5] then
            ed.speaker = { who[4], true, os.clock() } -- (sounds.luau: their voice, for a throw)
        end
        place(at, LIFT)
        playSequence(a, "CommonCharaEditPinched")
        print(`villagers: {if who[5] then "player " else ""}{who[4]} picked up`)
        tell(held, true)
        return true
    end

    function ed.villagerMove(a, dx, dz)
        if held and held[1] == a then
            held[5] = vector.create(held[4].x + dx, held[4].y, held[4].z + dz)
            place(held[5], LIFT)
        end
    end

    local function land(actor, player)
        if player then
            ed.landPlayer(actor)
        else
            playSequence(actor, landing(actor))
        end
        if not ed.soundOf(actor, "Land") then -- (their own feet, else as furniture put down)
            ed.soundAt("Drop", ed.villagerPos(actor))
        end
    end
    local function putDown(at)
        local h = held
        if h and ed.villagerAlive(h[1]) then
            if h[7] and ed.standable and not ed.standable(at.x, at.z) then
                at = h[4] -- (a player: not into water or a house)
            end
            place(at, 0)
            h[9].stop()
            unstill(h[3])
            if h[7] then
                setFree(h[1])
            end
            land(h[1], h[7])
            h[5] = at
            tell(h, false)
        end
        held = nil
    end

    -- thrown: from where they hang to `to`
    local function throw(actor, body, player, swing, to)
        thrown[actor] = { vtable = mem.read("u64", actor), body = body, player = player, to = to, since = os.clock(),
            throw = ed.newThrow(body, readVec(body + POSITION), to, swing.letGo()) }
        ed.soundAt("Drop", to)
    end
    local function fly()
        local now = os.clock()
        for a, w in table.clone(thrown) do
            if not ed.stage() or mem.read("u64", a) ~= w.vtable or bodyOf(a) ~= w.body then
                thrown[a] = nil
                stilled[w.body] = nil
                continue
            end
            local t = now - w.since
            local p = w.throw.at(math.min(t, w.throw.done))
            writeVec(w.body + POSITION, p)
            mem.write("u8", w.body + PUSHED, 0)
            if w.player then
                writeVec(a + PLAYER_POS, p)
                keepStill(a)
            end
            if t >= w.throw.flown and not w.hit then
                w.hit = true
                playSequence(a, "PlayerFallDown")
                if ed.oof then
                    ed.oof()
                end
                if not ed.soundOf(a, "Tumble") then
                    ed.soundAt("Drop", p)
                end
            end
            if t >= w.throw.done then
                thrown[a] = nil
                ed.lean(w.body, 0, 0, 1)
                unstill(w.body)
                if w.player then
                    setFree(a)
                    ed.standPlayer(a)
                end
            end
        end
    end
    function ed.villagerThrown(a) -- they fly, or aren't up again yet
        return thrown[a] ~= nil
    end

    function ed.villagerDrop(a)
        if held and held[1] == a and ed.villagerAlive(a) then
            local h = held
            local to = if h[7] then ed.throwTo(h[5], h[9].speed()) else nil -- (residents are only put down)
            if to then
                held = nil
                print(`villagers: player {h[6]} thrown`)
                throw(a, h[3], h[7], h[9], to)
                tell(h, false, to)
                return
            end
        end
        if held and held[1] == a then
            if not held[7] and ed.movedPerson then -- (undo.luau; a player goes where they like)
                ed.movedPerson(a, held[2], held[4], held[5])
            end
            putDown(held[5])
        end
    end
    function ed.putPerson(a, vt, at) -- a resident put there, by undo.luau; whether it could
        if held or mem.read("u64", a) ~= vt or not ed.villagerAlive(a) or not ed.villagerGrab(a) then
            return false
        end
        putDown(vector.create(at.x, held[4].y, at.z))
        return true
    end

    function ed.villagerCancel(a)
        if held and held[1] == a then
            putDown(held[4])
        end
    end

    -- ---- those other players hold --------------------------------------------------------------------------------

    local function alive(o)
        return mem.read("u64", o.actor) == o.vtable and bodyOf(o.actor) == o.body
    end
    local function letGo(from)
        local o = others[from]
        others[from] = nil
        if o and alive(o) then
            if o.to and o.swing and o.player then
                return throw(o.actor, o.body, o.player, o.swing, o.to)
            end
            if o.swing then
                o.swing.stop()
            end
            put(o.actor, o.body, o.player, o.to or o.at, 0)
            unstill(o.body)
            if o.player then
                setFree(o.actor)
            end
            land(o.actor, o.player)
        end
    end
    local function hearHeld(from, at, number)
        if not ed.stage() then
            return
        end
        local late = not ed.newer(`held {from}`, number) -- (an older one, after a newer: of use only on the way)
        local how, player = mem.read("u8", at), mem.read("u8", at + 1) == 1
        local holding = how == 1
        local letters = {}
        for i = 1, math.min(mem.read("u8", at + 2), NAME_MOST) do
            letters[i] = string.char(mem.read("u8", at + NAME_AT + i - 1))
        end
        local name = table.concat(letters)
        local x, z = mem.read("f32", at + 4), mem.read("f32", at + 8)
        if not (x > 0 and x < 1440 and z > 0 and z < 1280) then
            return
        end
        local to = nil
        if how == 2 then -- (thrown there, from here)
            to = vector.create(x, 0, z)
            x += mem.read("s16", at + THROWN_AT) / FINE
            z += mem.read("s16", at + THROWN_AT + 2) / FINE
        end
        local o = others[from]
        if late then
            if o and o.name == name and o.player == player and holding then
                o.track.add(mem.read("u16", at + STAMP_AT), vector.create(x, 0, z), 0)
            end
            return
        end
        if o and (o.name ~= name or o.player ~= player or not alive(o)) then
            letGo(from)
            o = nil
        end
        if not o then
            everyone(function(a, itsName, isPlayer, mine)
                if o or isPlayer ~= player or string.sub(itsName, 1, NAME_MOST) ~= name or taken(a)
                    or (held and held[1] == a) or (mine and inEditor(a)) then
                    return
                end
                o = { actor = a, vtable = mem.read("u64", a), body = bodyOf(a), name = name, player = player,
                    at = vector.create(x, 0, z), mine = mine }
                local p = readVec(o.body + POSITION)
                o.track = ed.newTrack(vector.create(p.x, 0, p.z), 0)
            end)
            if not o then
                print(`villagers: {name}, held by player {from}, isn't here`)
                return
            end
            o.swing = ed.newSwing(o.actor, o.body, o.mine)
            still(o.body, o.actor)
            if player then
                ed.speaker = { name, true, os.clock() }
            end
            others[from] = o
            playSequence(o.actor, "CommonCharaEditPinched")
            ed.soundAt("PickUp", o.at)
            print(`villagers: {if player then "player " else ""}{name} picked up by player {from}`)
        end
        o.at, o.since = vector.create(x, 0, z), os.clock()
        o.track.add(mem.read("u16", at + STAMP_AT), o.at, 0, not holding)
        o.down, o.to = not holding, to -- (let go of once it is there)
        if not holding then
            print(`villagers: {if player then "player " else ""}{name} {if to then "thrown" else "put down"} by player {from}`)
        end
    end

    -- everyone held now: f(who holds them (a player's index), actor, body, a player, here (this console holds them))
    local function handOf(swing) -- (the hand stays where it is as they swing)
        return if swing and swing.off then OVER_FEET - swing.off else nil
    end
    function ed.eachHeld(f)
        if held and ed.villagerAlive(held[1]) then
            f(ed.me and ed.me() or 0, held[1], held[3], held[7], true, handOf(held[9]))
        end
        for from, o in others do
            if alive(o) then
                f(from, o.actor, o.body, o.player, false, handOf(o.swing))
            end
        end
    end

    function ed.someoneHeld() -- or in the air (sounds.luau: their voice is there meanwhile)
        return held ~= nil or next(others) ~= nil or next(thrown) ~= nil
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

    local function carryOthers()
        local now = os.clock()
        for from, o in table.clone(others) do
            if not ed.stage() or not alive(o) then
                if o.player and alive(o) then
                    setFree(o.actor)
                end
                if ed.stage() then
                    unstill(o.body)
                end
                stilled[o.body] = nil
                others[from] = nil
            elseif now - o.since > GONE then -- (the holder left, or their word doesn't come)
                letGo(from)
            else
                local p, _, there = o.track.now()
                put(o.actor, o.body, o.player, p, LIFT, o.swing)
                if o.player then
                    o.state = keepStill(o.actor, o.state)
                end
                if o.down and there then
                    letGo(from)
                end
            end
        end
    end

    game.onFrame(function()
        if ed.hear and not ed.hear[HELD_MESSAGE] then
            ed.hear[HELD_MESSAGE] = hearHeld
        end
        carryOthers()
        if next(thrown) then
            fly()
        end
        if next(standing) then
            standUp()
        end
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
                stilled[held[3]] = nil
                held = nil
            else
                place(held[5], LIFT) -- (its own walking would move it)
                if held[7] then
                    held[8] = keepStill(held[1], held[8])
                end
                if os.clock() - toldAt >= TELL_EVERY then
                    tell(held, true)
                end
            end
        end
        if os.clock() - lookedAt >= LOOK_EVERY then
            lookedAt = os.clock()
            look()
        end
    end)
end
