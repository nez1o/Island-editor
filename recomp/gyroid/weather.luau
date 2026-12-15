-- Slumber weather (Island Editor's slumber_weather), without its code patches: Slumber Island's time screen (on the
-- D-pad with "Slumber catalog + time") has a weather button (0x2cacf14, page + 0x10 = 0 sunny / 1 cloudy) that stores
-- the pick in the environment manager and copies one of two ready-made records (sunny "Fine07", rain "Rain08") into
-- the active weather. On your island those records are not built (only arriving on a Slumber Island builds them): they
-- are built just before it, with the builders the arrival uses. A map load puts the island's own weather back: the pick
-- is made again when the map changes (the original patched that load instead), until the switch is off or the game
-- closes.
return function(state)
    local ENV = 0x4ca7238 -- the environment manager's pointer
    local RECORDS, REC_SIZE = 0x65838, 0x14c -- [0] sunny, [1] cloudy (rain / snow)
    local BUILD = { 0x27e2220, 0x27e24f0 }
    local PICK = 0x2cacf14
    local STAGE_GOT, ATTR_GOT = 0x4ab6298, 0x4ac39f8 -- the current map's id (s16); the maps' u64 attributes
    local NAMES = { [0] = "sunny", [1] = "rain / snow" }

    local picked = nil -- what was picked on the time screen: 0 sunny, 1 cloudy
    local page = mem.alloc(0x40)
    local applying = false

    local function ptr(at) -- (a value past 2^53 comes as a string: no address, 0)
        local v = if at == 0 then 0 else mem.read("u64", at)
        return if type(v) == "number" then v else 0
    end

    local function stageId()
        local p = ptr(game.base + STAGE_GOT)
        return if p == 0 then -1 else mem.read("s16", p)
    end

    local function isSlumber(stage) -- attribute bit 32: a Slumber Island, which keeps its own pick
        local table = ptr(game.base + ATTR_GOT)
        if table == 0 or stage < 0 or stage > 0xff then
            return false
        end
        return bit32.band(mem.read("u32", table + stage * 8 + 4), 1) ~= 0
    end

    local function build()
        local env = ptr(game.base + ENV)
        if env == 0 then
            return false
        end
        for i = 0, 1 do
            local record = env + RECORDS + i * REC_SIZE
            if mem.read("u16", record) == 0 then -- not built yet (its year is set once it is)
                for k = 0, REC_SIZE - 4, 4 do
                    mem.write("u32", record + k, 0)
                end
                game.call(game.base + BUILD[i + 1], "v(p)", record)
            end
        end
        return true
    end

    -- the time screen's button: on your island, with the records it needs, and kept
    game.hook(game.base + PICK, "v(p)", function(original, at)
        if not applying and state.on("slumberWeather") and not isSlumber(stageId()) and build() then
            picked = mem.read("u8", at + 0x10)
            print(`Slumber weather: {NAMES[picked] or picked} on this island`)
        end
        return original(at)
    end)

    local function apply()
        if not build() then
            return
        end
        mem.write("u8", page + 0x10, picked)
        applying = true
        game.call(game.base + PICK, "v(p)", page)
        applying = false
    end

    -- a map's load puts its own weather back over a few frames: the pick is made 30 and 120 frames after it changes
    local frame, seen, changedAt = 0, nil, nil
    game.onFrame(function()
        frame += 1
        local stage = stageId()
        if stage ~= seen then
            seen, changedAt = stage, frame
        end
        if picked == nil or not changedAt or not state.on("slumberWeather") then
            return
        end
        local since = frame - changedAt
        if (since == 30 or since == 120) and stage >= 0 and not isSlumber(stage) then
            apply()
        end
    end)

    return {
        {
            label = "Slumber weather",
            help = "Pick sunny or rain / snow for your island on the Slumber time screen.",
            get = function() return state.on("slumberWeather") end,
            set = function(value)
                state.set("slumberWeather", value)
                if not value then
                    picked = nil -- the island's own again from the next map change
                end
            end,
        },
    }
end
