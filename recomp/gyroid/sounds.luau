-- The editor's own sounds on every console: what someone else moves, turns, builds or tears down sounds here as it does
-- for them. The game keeps those sounds in the list of the editor's cursor ("FtrEditCursor"), which is only there while
-- this console edits. A page of the game's menus plays from any list it is given: which ones, its builder says by
-- 0x3da4bd0 (the page's events, a list's name, own events or not), after 0x3da4cf4 (the page's events, a name) for each
-- thing to be played. So a page of the screen library's with nothing on it is open while others are on the island, and
-- has that list.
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

    local wanted, ours = false, 0 -- our page is about to be made; its events
    game.hook(game.base + PREPARE, "v(pp)", function(original, context, layout)
        original(context, layout)
        if wanted then
            wanted = false
            ours = ptr(context + HOLD)
            if ours ~= 0 then
                for _, name in NAMES do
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
            name = safeString(LIST) -- (instead: the lists of whole pages also hush the island while the page is there)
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
            page, wanted, ours = nil, false, 0
        end
    end
    game.onFrame(function()
        if ed.stage() and ed.together and ed.together() then
            if not page then
                page = screen.new({ passive = true, fade = 0, build = function() end })
                page:open()
            end
            wanted = page.page == nil -- (the game takes it away with the place it is in, and it is made again)
        else
            close()
        end
    end)
    game.onUnload(close)
end
