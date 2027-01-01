-- The editor's own sounds on every console: what someone else moves, turns, builds or tears down sounds here as it does
-- for them. The game keeps those sounds in the list of the editor's cursor ("FtrEditCursor"), which is only there while
-- this console edits. A page of the game's menus plays from any list it is given: which ones, its builder says by
-- 0x3da4bd0 (the page's events, a list's name, own events or not), after 0x3da4cf4 (the page's events, a name) for each
-- thing to be played. So a page of the screen library's with nothing on it is open while others are on the island, and
-- has that list.
-- A second page like it is open while someone is held or thrown, with the list of their voice: the game has one for each
-- kind of villager ("Doubutsugo_Genki", ...), with every sound of their speech in it, and picks it by the villager's row
-- in its table of them (0x1b003f0). Hitting the ground they say "ohu", which is oof as the game's language has it.
local screen = require("@acnh/screen")

return function(ed)
    local ptr = ed.ptr
    local PREPARE, HOLD = 0x3c72b50, 0x18 -- (what a page's builder makes for its sounds, the layout's name); its events
    local ADD_EVENT, ADD_LIST = 0x3da4cf4, 0x3da4bd0
    local LIST = "FtrEditCursor"
    -- what is played: the editor's names for it (editor.luau: EDITORS), and moved by a cell
    local NAMES = { "家具をつかむ", "家具をはなす", "90度回転させる", "道造成煙：四角", "道造成煙：角丸", "道造成煙：戻す", "道造成消失煙",
        "家具をつかんだ状態でユニット移動", "橋坂外観変更" }
    local ONE_OF = { ["家具をつかんだ状態でユニット移動"] = 4 } -- (a group: silent by its own name, each of it isn't)
    for name, count in ONE_OF do
        for i = 0, count - 1 do
            table.insert(NAMES, `{name}_0{i}`)
        end
    end

    local strings = {}
    local function safeString(s) -- a sead::SafeString: { vtable, const char* }
        local at = strings[s]
        if not at then
            at = mem.alloc(0x10 + #s + 1)
            for i = 1, #s do
                mem.write("u8", at + 0x10 + i - 1, string.byte(s, i))
            end
            mem.write("u8", at + 0x10 + #s, 0)
            mem.write("u64", at + 8, at + 0x10)
            strings[s] = at
        end
        mem.write("u64", at, ptr(game.base + 0x4ab2020) + 0x10) -- (as villagers.luau's)
        return at
    end

    -- the list with the voice of someone, by their name in the game ("cat00/AIC:Outdoor"), as the game finds it
    local VOICES, VOICE_COUNT, PLAYERS_VOICE = 0x4997a28, 8, 1 -- (a player's: this port's own choice; the game has none)
    local VILLAGERS_GOT, KINDS_GOT, HASH, FIND_ROW = 0x4ab4138, 0x4ab6a50, 0x5bd550, 0x69e770
    local OOF, SOON = "ohu", 0.3 -- (a page is made this long after they were picked up: it is felt on a Switch)
    local query = mem.alloc(0x10)
    local function textAt(at)
        local letters = {}
        for i = 0, 63 do
            local c = mem.read("u8", at + i)
            if c == 0 then
                break
            end
            letters[i + 1] = string.char(c)
        end
        return table.concat(letters)
    end
    local function kindOf(name)
        local villagers = ptr(ptr(game.base + VILLAGERS_GOT))
        if villagers == 0 then
            return 0
        end
        local id = ptr(safeString(string.match(name, "^[^/]*") or name) + 8)
        mem.write("u32", query, game.call(game.base + HASH, "u(pu)", id, 0))
        local row = game.call(game.base + FIND_ROW, "p(pp)", villagers, query)
        if row == 0 then
            return 0
        end
        -- (how far into its table it is stands before each row: the table's head has the rows, their size, the columns)
        local back = mem.read("u32", row)
        local head = row - back
        local size, columns = mem.read("u32", head + 4), mem.read("u16", head + 8)
        if back == 0 or size == 0 or columns == 0 or mem.read("u32", head) == 0 then
            return 0
        end
        local first = head + columns * 8 + (if mem.read("u8", head + 10) == 0 then 0xc else 0x1c)
        local index, kinds = (row - first) // size, ptr(game.base + KINDS_GOT)
        if index < 0 or index >= mem.read("u32", head) or index >= mem.read("u32", kinds) then
            return 0
        end
        local kind = mem.read("u16", ptr(kinds + 8) + index * 2)
        return if kind < VOICE_COUNT then kind else 0
    end
    function ed.voiceOf(name, player)
        return textAt(ptr(game.base + VOICES + (if player then PLAYERS_VOICE else kindOf(name)) * 8))
    end

    local wanted, ours = nil, 0 -- the names for our page that is about to be made; its events
    local list = LIST -- and its list
    game.hook(game.base + PREPARE, "v(pp)", function(original, context, layout)
        original(context, layout)
        if wanted then
            local names = wanted
            wanted = nil
            ours = ptr(context + HOLD)
            if ours ~= 0 then
                for _, name in names do
                    game.call(game.base + ADD_EVENT, "p(pp)", ours, safeString(name))
                end
            else
                print("sounds: the page has no sounds")
            end
        end
    end)
    game.hook(game.base + ADD_LIST, "v(ppu)", function(original, hold, name, own)
        if hold ~= 0 and hold == ours then
            ours = 0
            name = safeString(list) -- (instead: the lists of whole pages also hush the island while the page is there)
        end
        original(hold, name, own)
    end)

    local page, told = nil, false
    -- one of NAMES, on a console that isn't editing -> played
    function ed.editorSound(name)
        if not page or not page.page then
            return false
        end
        if ONE_OF[name] then
            name = `{name}_0{math.random(0, ONE_OF[name] - 1)}`
        end
        local played = page:sound(name)
        if not played and not told then
            told = true
            print(`sounds: nothing for {name}`)
        end
        return played
    end
    local function close()
        if page then
            page:close()
            page, wanted, ours = nil, nil, 0
        end
    end
    local voice, speaks = nil, nil -- the page with a voice, and whose list it has
    local oofAt = nil -- asked for, and not said yet
    local function hush()
        if voice then
            voice:close()
            voice, speaks, wanted, ours = nil, nil, nil, 0
        end
    end
    function ed.oof()
        oofAt = os.clock()
    end
    local function speak()
        local who = ed.speaker
        if not (who and ed.stage() and ed.someoneHeld and ed.someoneHeld()) then
            ed.speaker, oofAt = nil, nil
            return hush()
        end
        if not who.voice then
            who.voice = ed.voiceOf(who[1], who[2])
        end
        if voice and speaks ~= who.voice then
            hush()
        end
        if not voice then
            if os.clock() - who[3] < SOON or (page and not page.page) then -- (one page at a time)
                return
            end
            speaks = who.voice
            voice = screen.new({ passive = true, fade = 0, build = function() end })
            voice:open()
        end
        if not voice.page then
            wanted, list = { OOF }, speaks
        elseif oofAt then
            if os.clock() - oofAt < 0.3 and not voice:sound(OOF) and not told then
                told = true
                print(`sounds: no {OOF} in {speaks}`)
            end
            oofAt = nil
        end
    end
    game.onFrame(function()
        if ed.stage() and ed.together and ed.together() then
            if not page then
                page = screen.new({ passive = true, fade = 0, build = function() end })
                page:open()
            end
            if page.page == nil then -- (the game takes it away with the place it is in, and it is made again)
                wanted, list = NAMES, LIST
                hush()
            else
                wanted = nil
            end
        else
            close()
        end
        speak()
    end)
    game.onUnload(function()
        hush()
        close()
    end)
end
