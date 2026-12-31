-- Faster terraforming (Island Editor's fast_terraform): while a cliff or river tool state runs, the playing animation's
-- rate (player + 0x60 -> controller, + 0x1138 -> active slot, + 0xa8 f32, normally 1.0) is set to the speed every
-- frame; leaving the state puts it straight back to 1.0 (the game would ease it back over ~20 s from 60x).
-- (Only those: the original's list had filling a hole with the shovel (53) as "river: ready", the ring menu's message
-- (131) as "cliff: ready", and walking (12) for 10 s after any of them: who had dug ran off much too fast. Which state
-- is which: the modkit's PlayerActor, from the game's own table of them.)
return function(state)
    -- per-frame "exec" handlers of the tool states, (player)
    local EXEC = {
        0x229de80, 0x229e028, 0x229e1d0, 0x229e388, -- cliff: ready (132), ready wait, create, delete (135)
        0x22950dc, 0x2295284, 0x2295428, 0x22955e0, -- river: ready (54), ready wait, dig, bury (57)
    }
    -- their exit handlers, (player, next state)
    local EXIT = {
        0x229df1c, 0x229e0c4, 0x229e26c, 0x229e424, -- cliff: the same four
        0x2295178, 0x2295320, 0x22954c4, 0x229567c, -- river: the same four
    }

    local sped = {} -- the players sped up now (several terraform at once with others on the island)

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
                setRate(player, state.value("terraformSpeed"))
                sped[player] = true
            end
        end)
    end

    for _, at in EXIT do
        game.hook(game.base + at, "v(pl)", function(original, player, nextState)
            original(player, nextState)
            if player ~= 0 and sped[player] then
                setRate(player, 1.0)
                sped[player] = nil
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
