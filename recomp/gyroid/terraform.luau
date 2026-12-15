-- Faster terraforming (Island Editor's fast_terraform): while a cliff or river tool state runs, the playing animation's
-- rate (player + 0x60 -> controller, + 0x1138 -> active slot, + 0xa8 f32, normally 1.0) is set to the speed every
-- frame; leaving the state puts it straight back to 1.0 (the game would ease it back over ~20 s from 60x).
-- The generic "start acting" state (12) is only sped up within 10 s of a terraform state.
return function(state)
    -- per-frame "exec" handlers of the tool states, (player)
    local EXEC = {
        0x229dcd8, 0x229e028, 0x229e1d0, -- cliff: ready, create, delete
        0x2294f24, 0x2295284, 0x2295428, -- river: ready, dig, bury
        0x229de80, 0x229e388, 0x22950dc, -- cliff wait (132), cliff after (135), river wait
    }
    -- their exit handlers, (player, next state)
    local EXIT = {
        0x229080c, -- start acting (12)
        0x229dd74, 0x229df1c, 0x229e0c4, 0x229e26c, 0x229e424, -- cliff: ready, wait, create, delete, after
        0x2294fc0, 0x2295178, 0x2295320, 0x22954c4, -- river: ready, wait, dig, bury
    }
    local ACT_START = 0x2290770 -- "start acting" (12), (player)

    local lastTerraform = nil -- os.clock() of the last terraform state
    local sped = nil -- the player sped up now

    local function setRate(player, rate)
        local ctrl = mem.read("u64", player + 0x60)
        if ctrl == 0 then
            return
        end
        local slot = mem.read("u64", ctrl + 0x1138)
        if slot ~= 0 then
            mem.write("f32", slot + 0xa8, rate)
        end
    end

    for _, at in EXEC do
        game.hook(game.base + at, "v(p)", function(original, player)
            original(player)
            if player ~= 0 and state.on("fastTerraform") then
                lastTerraform = os.clock()
                setRate(player, state.value("terraformSpeed"))
                sped = player
            end
        end)
    end

    game.hook(game.base + ACT_START, "v(p)", function(original, player)
        original(player)
        if player ~= 0 and state.on("fastTerraform") and lastTerraform and os.clock() - lastTerraform < 10 then
            setRate(player, state.value("terraformSpeed"))
            sped = player
        end
    end)

    for _, at in EXIT do
        game.hook(game.base + at, "v(pl)", function(original, player, nextState)
            original(player, nextState)
            if player ~= 0 and player == sped then
                setRate(player, 1.0)
                sped = nil
            end
        end)
    end

    return {
        {
            label = "Faster terraforming",
            help = "Cliff and water building plays fast, at the speed set below.",
            get = function() return state.on("fastTerraform") end,
            set = function(value) state.set("fastTerraform", value) end,
        },
        {
            label = "Terraform speed",
            help = "How fast terraforming plays while Faster terraforming is on (1x to 60x).",
            number = { min = 1, max = 60, suffix = "x", steps = { 1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20, 25, 30, 40, 50, 60 } },
            get = function() return state.value("terraformSpeed") end,
            set = function(value) state.set("terraformSpeed", value) end,
        },
    }
end
