-- The first test of Lua on the Switch: that the mod runs, every frame, and can call into the game
print(`hello from Lua on the Switch: api {game.api}, main at {string.format("0x%x", game.base)}`)

-- main+3f033b0: the core a thread runs on (cliffs.luau's CORE_NUMBER)
local core = game.call(game.base + 0x3f033b0, "u()")
print(`game.call works: the main thread is on core {core}`)

local frames, started = 0, os.clock()
game.onFrame(function()
    frames += 1
    if frames == 1 or frames == 60 or frames % 600 == 0 then
        print(`frame {frames}: {string.format("%.1f", os.clock() - started)} s since the mod started`)
    end
end)

-- A hook: the game's generic change-state (main+3dbb160, Island Editor's StateChangeHook)
local changes = 0
game.hook(game.base + 0x3dbb160, "v(pu)", function(original, machine, state)
    changes += 1
    if changes <= 5 or changes % 200 == 0 then
        print(`state change {changes}: machine {string.format("0x%x", machine)} to state {state}`)
    end
    original(machine, state)
end)
