-- The hand that holds someone, on every console: the glove of the island editor is part of the editor, so only the one
-- who edits has it. Here the others see one too, over the villager or player held (villagers.luau says who): the game's
-- menu cursor as it drags something (the layout LCursor, its pane N_Drag_00), with a small face of whoever holds them:
-- the game's own player icon (the layout LPlayerIcon), which it draws of how that player looks now. The one who holds
-- sees the editor's own hand, with the face at it.
-- What someone else points at has the game's square here as it has there (points.luau), in a color of their own, and their
-- face at it. Each player has one page for all of it, kept as long as they are at it: making it is felt on a
-- Switch.
-- The icon's control (PlayerIconCtrl) is used as the game's own pages do: 0x301d2a0 (control, { another's loaded parts
-- or none, frames it fades in }) once, 0x301d710 (control, a player's index), then 0x301d7d4 (control) each frame.
local acnh = require("@acnh")
local screen = require("@acnh/screen")

return function(ed)
    local ptr = ed.ptr
    local ICON_VTABLE, ICON_PREPARE, ICON_PLAYER, ICON_UPDATE = 0x4a01d18, 0x301d2a0, 0x301d710, 0x301d7d4
    local ICON_FADE = 8 -- frames, as the game's pages
    local POSITION = 0x278 -- of a body
    -- this port's own choices: how high over where they stand the hand is (a square is 10; a player's hat is at about
    -- this in the game's picture), how big it and the face are, and where on it the face is
    local HEAD, HAND, FACE, FACE_X, FACE_Y = 15, 1.6, 0.5, 34, 30
    local OVER_HEAD = vector.create(0, HEAD, 0)
    local CORNER = 50 -- the layout's pictures are at the lower right corner of its box of 100 x 100
    -- (N_Select_00: hidden by its opening animation until the game's cursor goes somewhere)
    local PANES = { N_Select_00 = true, N_Normal_00 = true, N_Drag_00 = true, N_Cursor_00 = false, N_Side_00 = false }

    -- each player's color, by their number (this port's own choice: none is the teal of the game's own frame)
    local COLORS = { [0] = { 255, 140, 50 }, { 120, 130, 255 }, { 255, 110, 170 }, { 250, 205, 50 }, { 110, 200, 70 },
        { 70, 175, 245 }, { 235, 75, 75 }, { 185, 110, 235 } }
    local PAPER = { 255, 250, 230 }
    function ed.colorOf(player)
        return COLORS[player % 8]
    end
    -- points of a layout's 1920 x 1080: the ring around the face, the face over the square; seconds the face takes to go to
    -- the next thing, and to come and go; a page nobody needs is kept
    local RING, OVER_FRAME, GLIDE, FADE, KEEP = 80, 36, 0.05, 0.08, 60

    local shown = {} -- who -> { screen, here, the hand: actor, body, hand, building, held (frame), the frame: at, to, ... }
    local args = mem.alloc(0x20)
    local told = {}
    local function tellOnce(what)
        if not told[what] then
            told[what] = true
            print(`hands: {what}`)
        end
    end

    local frame = 0
    local function onLayout(x, y, z) -- on the 1920 x 1080 of a layout, from its middle, or nil
        local sx, sy = ed.screenOf(x, y, z)
        if not sx or sx ~= sx or sy ~= sy or math.abs(sx) > 5000 or math.abs(sy) > 5000 then
            return nil
        end
        return (sx - 640) * 1.5, (360 - sy) * 1.5
    end

    -- once a frame, before anything of the page is asked for: where all of it is
    local function work(h)
        if h.worked == frame then
            return h
        end
        h.worked = frame
        local now = os.clock()
        local dt = math.clamp(now - (h.now or now), 0, 0.1)
        h.now = now
        h.handX = nil
        if h.held == frame and (h.building or ptr(h.actor + 0x68) == h.body) then
            local p = ed.readVec(h.body + POSITION) + (h.hand or OVER_HEAD)
            h.handX, h.handY = onLayout(p.x, p.y, p.z)
        end
        local to = if h.held ~= frame and h.points == frame then h.to else nil
        h.alpha = math.clamp((h.alpha or 0) + (if to then dt else -dt) / FADE, 0, 1)
        if to then
            if not h.at or h.alpha <= 0 then
                h.at = table.clone(to)
            end
            local k = 1 - math.exp(-dt / GLIDE)
            for i = 1, 5 do
                h.at[i] += (to[i] - h.at[i]) * k
            end
        end
        h.face = false
        if h.at and h.alpha > 0 then
            local x0, z0, x1, y = h.at[1], h.at[2], h.at[3], h.at[5]
            local corners = {}
            for i, c in { { x0, z0 }, { x1, z0 } } do
                local x, cy = onLayout(c[1], y, c[2])
                if not x then
                    return h
                end
                corners[i] = { x, cy }
            end
            h.face = true
            h.faceX = (corners[1][1] + corners[2][1]) / 2 -- (over the middle of the far side)
            h.faceY = (corners[1][2] + corners[2][2]) / 2 + OVER_FRAME
        elseif h.alpha <= 0 then
            h.at = nil
        end
        return h
    end

    local function make(from, h)
        local color = ed.colorOf(from)
        local ready = false -- the icon was told who
        return screen.new({
            passive = true,
            fade = 0.1,
            sounds = false, -- (the screen library's own choice hushes the island's sounds while it is open)
            build = function(root)
                ready = false
                local g = root:group({
                    x = function() return work(h).handX or h.faceX or 0 end,
                    y = function() return if work(h).handX then h.handY else h.faceY or 0 end,
                    visible = function() return work(h).handX ~= nil or h.face == true end,
                })
                local function atHand(x) -- (at the hand's side, or over the frame's middle)
                    return function() return if work(h).handX then x else 0 end
                end
                for _, disc in { { RING, color }, { RING - 12, PAPER } } do
                    g:panel({ x = atHand(FACE_X), y = atHand(FACE_Y), width = disc[1], height = disc[1], radius = disc[1] / 2,
                        color = disc[2], onTop = true })
                end
                g:part("LPlayerIcon", {
                    x = atHand(FACE_X), y = atHand(FACE_Y), scale = FACE, onTop = true,
                    onFrame = function(control)
                        local at = control._address
                        if mem.read("u64", at) ~= game.base + ICON_VTABLE then
                            tellOnce("the face isn't the game's player icon here")
                            return
                        end
                        if not ready then
                            ready = true
                            mem.write("u64", args, 0)
                            mem.write("u32", args + 8, ICON_FADE)
                            mem.write("u8", args + 0x10, from)
                            game.call(game.base + ICON_PREPARE, "v(pp)", at, args)
                            game.call(game.base + ICON_PLAYER, "v(pp)", at, args + 0x10)
                        end
                        game.call(game.base + ICON_UPDATE, "v(p)", at)
                    end,
                })
                if not h.here then
                    g:part("LCursor", {
                        x = -CORNER * HAND, y = CORNER * HAND, scale = HAND,
                        visible = function() return work(h).handX ~= nil end,
                        onFrame = function(control)
                            for name, is in PANES do
                                local pane = control:find(name)
                                if pane then
                                    pane.visible = is
                                else
                                    tellOnce(`the hand has no {name}`)
                                end
                            end
                        end,
                    })
                end
            end,
        })
    end

    local function close(from)
        local h = shown[from]
        shown[from] = nil
        h.screen:close()
    end
    local function pageOf(from, here)
        local h = shown[from]
        if h and h.here ~= here then
            close(from)
            h = nil
        end
        if not h then
            h = { here = here }
            h.screen = make(from, h)
            shown[from] = h
            h.screen:open()
        end
        h.usedAt = os.clock()
        return h
    end
    function ed.expectHand(from) -- another player starts editing: their page is made now, not as they first grab something
        pageOf(from, false)
    end

    game.onFrame(function()
        frame += 1
        if ed.eachHeld and ed.stage() then
            local function see(from, actor, body, _, here, hand, building)
                if here and not ed.together() then
                    return -- (alone: whose hand it is needs no telling)
                end
                local h = pageOf(from, here == true)
                h.actor, h.body, h.hand, h.building, h.held = actor, body, hand, building, frame
            end
            ed.eachHeld(see)
            if ed.eachHeldItem then
                ed.eachHeldItem(function(from, actor, body, hand)
                    see(from, actor, body, false, false, hand)
                end)
            end
            if ed.eachHeldPresent then
                ed.eachHeldPresent(function(from, body, hand)
                    see(from, body, body, false, false, hand, true)
                end)
            end
            if ed.eachHeldBuilding then
                ed.eachHeldBuilding(function(from, actor, body, hand)
                    see(from, actor, body, false, false, hand, true)
                end)
            end
            if ed.eachPointed then
                ed.eachPointed(function(from, to)
                    local h = pageOf(from, false)
                    h.to, h.points = to, frame
                end)
            end
        end
        for from, h in table.clone(shown) do
            if not ed.stage() or not ed.together() or os.clock() - h.usedAt > KEEP then
                close(from)
            end
        end
    end)
    game.onUnload(function()
        for from in table.clone(shown) do
            close(from)
        end
    end)
end
