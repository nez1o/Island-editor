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
    -- what is written to the log while another edits
    local INPUT_LOCKED, STICK_ENABLED, STICK, POSITION, LOOK_EVERY = 0x17ac, 0x12f8, 0xeec, 0x29a0, 0.25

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

    local hidByUs = {} -- the players this console's own editing hid

    game.hook(game.base + ENTER, "v(pp)", function(original, player, request)
        if player == 0 or not ed.stage() then
            return original(player, request)
        end
        local before = others(player)
        original(player, request)
        if isLocal(player) then
            hidByUs = before
        else
            print(`others: player {mem.read("u8", player + INDEX)} edits the island`)
            putBack(before)
        end
    end)

    game.hook(game.base + LEAVE, "v(pup)", function(original, player, nextState, request)
        if player == 0 or not ed.stage() then
            hidByUs = {}
            return original(player, nextState, request)
        end
        local before = others(player)
        original(player, nextState, request)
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
            if hid[o.player] and not shown(o.look) and (state < EDITING or state > EDITING_LAST) then
                show(o.look)
            end
        end
    end)

    -- While another edits, how this console's player is, each time it changes: what keeps them from moving isn't known
    local lookedAt, last = 0, nil
    game.onFrame(function()
        local now = os.clock()
        if now - lookedAt < LOOK_EVERY then
            return
        end
        lookedAt = now
        if not ed.stage() then
            last = nil
            return
        end
        local me, editor = 0, 0
        for _, actor in acnh.actors("PlayerActor") do
            local at = actor._address
            local state = stateOf(at)
            if isLocal(at) then
                me = at
            elseif state >= EDITING and state <= EDITING_LAST then
                editor = at
            end
        end
        if me == 0 or editor == 0 then
            last = nil
            return
        end
        local look = ptr(me + LOOK)
        local stick = math.abs(mem.read("f32", me + STICK)) + math.abs(mem.read("f32", me + STICK + 4)) > 0.2
        local line = `state {stateOf(me)}, locked {mem.read("u8", me + INPUT_LOCKED)}, stick on {mem.read("u8", me + STICK_ENABLED)}, `
            .. `stick pushed {stick}, shown {look ~= 0 and shown(look)}, at {mem.read("f32", me + POSITION) // 10}, {mem.read("f32", me + POSITION + 8) // 10}`
        if line ~= last then
            last = line
            print(`others: while player {mem.read("u8", editor + INDEX)} edits, you: {line}`)
        end
    end)
end
