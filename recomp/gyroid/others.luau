-- Others on the island while someone uses the island editor. The game's editor is made for one player: the state it
-- puts its player in (PlayerActor state 97, interiorModeVisibleOff: enter main+23097e0, leave main+230a150) hides every
-- other player too, as it starts, on each console, and as it ends takes only their "keep hidden" mark away, not
-- showing them again. So on the console of someone who isn't editing, that hid its own player, for good.
-- Here: when another console's player starts or stops editing, everyone else is left as they were; when this console's
-- player stops, those it hid are shown again.
local acnh = require("@acnh")

return function(ed)
    local ptr = ed.ptr
    local ENTER, LEAVE = 0x23097e0, 0x230a150 -- (player, request) and (player, next state, request)
    local LOOK, STATES, CONTROLLED_BY, INDEX = 0x60, 0x70, 0x178, 0x1ee8 -- controlled by: 0 is this console
    local STATE = 0x280 -- in the state machine: the player's state now
    local HIDDEN, PARTS = 0x5f02, 0xc1f4 -- of the look: the "keep hidden" mark; a bit for each of its 12 parts shown
    local ALL_PARTS = 0xfff
    local SET_VISIBLE = 0x4e8 -- the look's virtual (look, bool): all its parts
    local EDITING, EDITING_LAST = 96, 98
    local POSITION = 0x29a0

    local function isLocal(player)
        return mem.read("u32", player + CONTROLLED_BY) == 0
    end

    local function stateOf(player)
        local machine = ptr(player + STATES)
        return if machine ~= 0 then mem.read("s32", machine + STATE) else -1
    end

    local function shown(look)
        return bit32.band(mem.read("u32", look + PARTS), ALL_PARTS) ~= 0
    end

    local function show(look)
        game.call(ptr(ptr(look) + SET_VISIBLE), "v(pu)", look, 1)
    end

    -- everyone but `player`: { look, mark, shown }
    local function others(player)
        local list = {}
        for _, actor in acnh.actors("PlayerActor") do
            local at = actor._address
            local look = if at ~= player then ptr(at + LOOK) else 0
            if look ~= 0 then
                table.insert(list, { player = at, look = look, mark = mem.read("u8", look + HIDDEN), shown = shown(look) })
            end
        end
        return list
    end

    local function putBack(list)
        for _, o in list do
            mem.write("u8", o.look + HIDDEN, o.mark)
            if o.shown and not shown(o.look) then
                show(o.look)
                print(`others: player {mem.read("u8", o.player + INDEX)} shown again`)
            end
        end
    end

    -- Whoever starts editing goes up into the air and vanishes there, and comes down again as they stop, on every
    -- console: the state hides and shows them at once. Up they dangle and down they land with the animations of a player
    -- held, and are kept still as one held is (villagers.luau). The game takes where their body is for where they are, and
    -- the other way round, so both are written, counted from the ground each frame, not from where they are; the camera
    -- stays down (editor.luau: ed.flightHigh).
    -- On the console of the one who edits the editor's curtain covers it all: there they go up as the editor is asked for
    -- (editor.luau), about 0.9 s before, and tell the others, who see it then too. Up there they stay out of sight until
    -- the state hides them. And the curtain is still closed as the state ends: they come down once it opens (InteriorWipe,
    -- editor.luau: ed.curtain), and tell the others that too.
    local BODY, BODY_POSITION = 0x68, 0x278
    -- this port's own choices: how high (out of the picture); seconds going up, coming down; how open the curtain is as they
    -- come (of 1191), and seconds it is waited for
    local UP, UP_FOR, DOWN_FOR, OPEN, OPENS = 80, 0.85, 0.42, 350, 3
    local OPENS_WITHIN = 6 -- seconds: gone up and no editor opened: down again
    local STANDS = 12 -- further than this from the ground they aren't where they stand (this port's own choice)
    local FLIGHT = 7 -- the message (sync.luau): { u8 up (1), down again (0) or done editing and down now (2) }
    local flying = {} -- player -> { look, body, up, since, floor, high, state }
    local gone = {} -- a player gone up, their editor not open yet -> { look, since }
    local coming = {} -- a player done editing, out of sight until they come down -> { look, since, state }
    local called = {} -- whose "down now" came before their editing ended -> when
    ed.floating = ed.floating or {}

    local function setVisible(look, visible)
        game.call(ptr(ptr(look) + SET_VISIBLE), "v(pu)", look, if visible then 1 else 0)
    end
    local function floorAt(p) -- the height they stand at there
        local ground = ed.groundAt(p.x, p.z)
        ground = math.max(ground, ed.deckHeight and ed.deckHeight(p.x, p.z) or ground)
        return if math.abs(p.y - ground) < STANDS then p.y else ground
    end
    local function placeAt(player, f, high)
        local p = ed.readVec(player + POSITION)
        f.high = high
        p = vector.create(p.x, (if f.up then f.floor else floorAt(vector.create(p.x, f.floor, p.z))) + high, p.z)
        ed.writeVec(f.body + BODY_POSITION, p)
        ed.writeVec(player + POSITION, p)
    end
    local function same(player, f)
        return ptr(player + LOOK) == f.look and ptr(player + BODY) == f.body
    end
    local function stopFlying(player)
        local f = flying[player]
        flying[player] = nil
        ed.floating[player] = nil
        if f and same(player, f) then
            if f.up then
                setVisible(f.look, false)
            end
            placeAt(player, f, 0)
            if ed.setFree and f.still then
                ed.setFree(player)
            end
        end
    end
    local function fly(player, up)
        stopFlying(player)
        local look, body = ptr(player + LOOK), ptr(player + BODY)
        if look == 0 or body == 0 then
            return
        end
        local f = { look = look, body = body, up = up, since = os.clock(), floor = floorAt(ed.readVec(player + POSITION)) }
        f.still = not (up and isLocal(player)) -- (this console's own goes on into the editor: the game has them)
        flying[player] = f
        placeAt(player, f, if up then 0 else UP)
        if up or not shown(look) then
            show(look)
        end
        if ed.playSequence then
            ed.playSequence(player, "CommonCharaEditPinched")
        end
        ed.floating[player] = f.still or nil
    end
    local function tellFlight(up)
        if ed.tell and ed.together and ed.together() then
            ed.tell(FLIGHT, function(at)
                mem.write("u8", at, up)
            end)
        end
    end
    local function goUp(player)
        fly(player, true)
        gone[player] = { look = ptr(player + LOOK), since = os.clock() }
    end
    function ed.flyUp(player) -- (this console's, as the editor is asked for)
        goUp(player)
        tellFlight(1)
    end
    function ed.flightHigh(player) -- how high over the ground they are now
        local f = flying[player]
        return if f then f.high else 0
    end
    local function hearFlight(from, at, number)
        if not ed.stage() or not ed.newer(`flight {from}`, number) then
            return
        end
        for _, actor in acnh.actors("PlayerActor") do
            local player = actor._address
            if mem.read("u8", player + INDEX) == from and not isLocal(player) then
                local state = stateOf(player)
                local edits = state >= EDITING and state <= EDITING_LAST
                if mem.read("u8", at) == 2 then
                    if coming[player] then
                        coming[player] = nil
                        fly(player, false)
                    elseif edits then
                        called[player] = os.clock()
                    end
                elseif mem.read("u8", at) == 1 then
                    if not edits and not flying[player] and not gone[player] then
                        print(`others: player {from} goes up`)
                        goUp(player)
                    end
                elseif not edits and gone[player] then
                    gone[player] = nil
                    fly(player, false)
                end
            end
        end
    end
    game.onFrame(function()
        if ed.hear and not ed.hear[FLIGHT] then
            ed.hear[FLIGHT] = hearFlight
        end
        for player, g in table.clone(gone) do
            if not ed.stage() or ptr(player + LOOK) ~= g.look then
                gone[player] = nil
            elseif os.clock() - g.since > OPENS_WITHIN then
                gone[player] = nil
                fly(player, false)
                if isLocal(player) then
                    tellFlight(0)
                end
            elseif not flying[player] and shown(g.look) then
                setVisible(g.look, false)
            end
        end
        for player, c in table.clone(coming) do
            local waited = os.clock() - c.since
            if not ed.stage() or ptr(player + LOOK) ~= c.look then
                coming[player], ed.floating[player] = nil, nil
            elseif isLocal(player) and ed.curtain() >= OPEN or waited > OPENS then
                coming[player] = nil
                if isLocal(player) then
                    tellFlight(2)
                end
                fly(player, false)
            else
                if shown(c.look) then
                    setVisible(c.look, false)
                end
                c.state = ed.keepStill(player, c.state)
            end
        end
        for player, f in table.clone(flying) do
            local t = (os.clock() - f.since) / (if f.up then UP_FOR else DOWN_FOR)
            if not ed.stage() or not same(player, f) then
                flying[player] = nil
                ed.floating[player] = nil
            elseif t >= 1 then
                stopFlying(player)
                if not f.up then -- (free at once: they may walk on)
                    if ed.landPlayer then
                        ed.landPlayer(player)
                    end
                    if not ed.soundOf(player, "Land") then
                        ed.soundAt("Drop", ed.readVec(player + POSITION))
                    end
                end
            else
                if f.still and ed.keepStill then
                    f.state = ed.keepStill(player, f.state)
                end
                placeAt(player, f, if f.up then UP * t * t else UP * (1 - t) ^ 1.5)
            end
        end
    end)

    local hidByUs = {} -- the players this console's own editing hid

    game.hook(game.base + ENTER, "v(pp)", function(original, player, request)
        if player == 0 or not ed.stage() then
            return original(player, request)
        end
        local mine = isLocal(player)
        if mine then
            stopFlying(player)
        end
        coming[player], called[player] = nil, nil
        local before = others(player)
        original(player, request)
        if mine then
            gone[player] = nil
            hidByUs = before
            return
        end
        print(`others: player {mem.read("u8", player + INDEX)} edits the island`)
        if ed.expectHand then
            ed.expectHand(mem.read("u8", player + INDEX))
        end
        local f = flying[player]
        if f and f.up then
            show(f.look) -- (on the way up: goes on)
        elseif not gone[player] then
            fly(player, true) -- (their word didn't come first)
        end
        gone[player] = nil
        putBack(before)
    end)

    game.hook(game.base + LEAVE, "v(pup)", function(original, player, nextState, request)
        if player == 0 or not ed.stage() then
            hidByUs = {}
            return original(player, nextState, request)
        end
        stopFlying(player)
        gone[player] = nil
        local before = others(player)
        original(player, nextState, request)
        if isLocal(player) or not called[player] then
            coming[player] = { look = ptr(player + LOOK), since = os.clock() }
            ed.floating[player] = true
            setVisible(ptr(player + LOOK), false)
        else
            fly(player, false)
        end
        called[player] = nil
        if not isLocal(player) then
            print(`others: player {mem.read("u8", player + INDEX)} stopped editing`)
            putBack(before)
            return
        end
        local hid = {} -- (someone may have left meanwhile: only those still here)
        for _, o in hidByUs do
            hid[o.player] = o.shown
        end
        hidByUs = {}
        for _, o in before do
            local state = stateOf(o.player)
            if hid[o.player] and not shown(o.look) and not gone[o.player] and (state < EDITING or state > EDITING_LAST) then
                show(o.look)
            end
        end
    end)

    -- Furniture another player pushes, pulls or turns by hand. Its actor (states 6 and 7: entered 0x13ab790 and
    -- 0x13ac120, updated 0x13abb30 and 0x13ac4c0) goes along with that player each frame while they are at it
    -- (0x244db44: player states 76, 80, 84). The furniture's word gets here before theirs, and then it is put where it
    -- ends at once, a jump, unless it waits for them (+0xab0), which the game doesn't always ask for and does for 8
    -- frames only. Here it always waits, up to a second; the game does the rest
    local ENTERS, MOVES, IS_MOVING = { 0x13ab790, 0x13ac120 }, { 0x13abb30, 0x13ac4c0 }, 0x244db44
    local MOVER, WAITING = 0x848, 0xab0 -- of the furniture: who moves it, waiting for them
    local LONGEST = 1 -- seconds
    local waits = {} -- furniture: { since when, whether the game itself waits }
    local function byAnother(furniture)
        local mover = mem.read("u8", furniture + MOVER)
        for _, actor in acnh.actors("PlayerActor") do
            if mem.read("u8", actor._address + INDEX) == mover then
                return not isLocal(actor._address)
            end
        end
        return false
    end
    for _, at in ENTERS do
        game.hook(game.base + at, "v(p)", function(original, furniture)
            ed.quietly(original, furniture)
            waits[furniture] = nil
            if ed.stage() and byAnother(furniture) then
                waits[furniture] = { os.clock(), mem.read("u8", furniture + WAITING) ~= 0 }
                mem.write("u8", furniture + WAITING, 1)
            end
        end)
    end
    for _, at in MOVES do
        game.hook(game.base + at, "v(p)", function(original, furniture)
            local w = waits[furniture]
            if not w then
                return original(furniture)
            end
            local waited = os.clock() - w[1]
            local begun = game.call(game.base + IS_MOVING, "b(p)", furniture + MOVER)
            if not begun and waited < LONGEST then
                return -- (it stays where it was)
            end
            waits[furniture] = nil
            print(`others: furniture moved by player {mem.read("u8", furniture + MOVER)} `
                .. `{if begun then "slides" else "jumps"} after {math.floor(waited * 1000)} ms (the game waits: {w[2]})`)
            if not begun then
                mem.write("u8", furniture + WAITING, 0)
            end
            ed.quietly(original, furniture)
        end)
    end
end
