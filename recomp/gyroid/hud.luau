-- Slumber HUD + build modes (Island Editor's slumber_hud), without its code patches. ACNH 3.0.3.
-- The mod's romfs/Stage/Game/MainField.byml lists Slumber Island's resident HUD scene (CloudIslandModeChange: the
-- top-right fence / helper / bag icons with "+") for the main island too; with the switch off its creator (0x32d8b70)
-- makes none there. The rest happens outside a Slumber Island only, with the switch on:
--   +                  the player's buttons (0x2268cd4) switch the build mode (0x24394e8: pocket / fence / path) and
--                      take the press (input bit 0x12), unless the Island Designer app has it (helmet on, not path)
--   X                  the button request for the pockets (0x2df7b98, request 0) is the fence picker (0xed) in fence
--                      mode and the path picker (0xe9) in path mode, as Slumber Island's (map bit 1 is asked there too)
--   picking one        the picker's choice (0x2436850) is Slumber Island's (0x2436b90): a fence goes into the fence
--                      slot and the hand. In path mode Slumber's sets the mode to pocket and takes the helmet off: the
--                      mode and the slot it wrote are put back before its next step (0x2438e78), the helmet after it
--   free fences        placing one in fence mode (0x238c3b0) keeps the fence in the hand (the map has the Slumber bit
--                      for that call: its only test of it); picking one up (0x238d900) gives none back (request
--                      + 0x37 bit 0, as Slumber Island's)
--   the designer       with the helmet on outside path mode the HUD closes: its page update (0x2c52ce0) asks for
--                      "disappear", its idle state (0x2c51f14) waits. In path mode the helmet is on too: MainScreen's
--                      Island Designer "+" box (L_Road_00, 0x2dfb010) is kept hidden under the HUD
return function(state)
    local on = state.on
    local base = game.base

    local function hook(at, signature, f) game.hook(base + at, signature, f) end
    local function ptr(at) -- (a value past 2^53 comes as a string: no address, 0)
        local v = if at == 0 then 0 else mem.read("u64", at)
        return if type(v) == "number" then v else 0
    end

    local STAGE_GOT, ATTR_GOT, PLAY_MODE_GOT = 0x4ab6298, 0x4ac39f8, 0x4ac3a80
    local SLUMBER_PLAY_MODE = 0xdb5d97b8 -- the play mode's hash (+0x38) on a Slumber Island
    local PLAYERS_GOT, PLAYER_SIZE, VALID, MODE = 0x4ab4fb8, 0x13f0, 0x13d4, 0x13b8 -- players array; build mode s32
    local PLAYER_INDEX, NEXT_MODE = 0x2482d8c, 0x24394e8
    local FLAG_GET, FLAG_SET, NAME_GOT = 0x264bce0, 0x264bfe8, 0x4ab2020
    local HELMET_NAME, HELMET_HOLDER = 0x3fe017d, 0x53f5728 -- "EquipLicenseHelmet"; the picker's holder of it
    local POCKET, FENCE_PICKER, PATH_PICKER = 0, 0xed, 0xe9
    local INPUT, PLUS = 0xed0, 0x40000 -- the player's input bits; + (bit 0x12)
    local FENCE, PATH = 1, 2

    -- the current map's attribute entry (u64), 0 when none
    local function stageEntry()
        local stageAt, attributes = ptr(base + STAGE_GOT), ptr(base + ATTR_GOT)
        local stage = if stageAt ~= 0 then mem.read("s16", stageAt) else -1
        return if attributes == 0 or stage < 0 or stage > 0xff then 0 else attributes + stage * 8
    end

    local function slumberMap(entry)
        return entry ~= 0 and bit32.band(mem.read("u32", entry + 4), 1) ~= 0
    end

    -- the switch on, on a map that is no Slumber Island: that map's attribute entry
    local function active()
        if not on("slumberHud") then
            return nil
        end
        local entry = stageEntry()
        return if entry == 0 or slumberMap(entry) then nil else entry
    end

    -- a player's entry in the players array, from its index byte (player + 0x1ee8, or a copy)
    local function playerEntry(idx)
        if mem.read("u8", idx) > 7 then
            return nil
        end
        local i = game.call(base + PLAYER_INDEX, "u(pu)", idx, 1)
        local players = ptr(ptr(base + PLAYERS_GOT))
        if i > 7 or players == 0 then
            return nil
        end
        local entry = players + i * PLAYER_SIZE
        return if mem.read("u8", entry + VALID) ~= 0 then entry else nil
    end

    local function buildMode(idx)
        local entry = playerEntry(idx)
        return if entry then mem.read("s32", entry + MODE) else -1
    end

    -- the Island Designer helmet (player flag EquipLicenseHelmet), read as the game's UI does
    local holder = 0
    local function helmetOn(idx)
        if holder == 0 then
            holder = mem.alloc(16)
            mem.write("u64", holder, ptr(base + NAME_GOT) + 0x10)
            mem.write("u64", holder + 8, base + HELMET_NAME)
        end
        return game.call(base + FLAG_GET, "u(pp)", idx, holder) ~= 0
    end

    -- path mode puts the helmet on too: only outside it is the helmet the designer app
    local function designer(idx)
        return helmetOn(idx) and buildMode(idx) ~= PATH
    end

    -- ---- the HUD's scene: always on a Slumber Island, elsewhere with the switch ----------------------------------------

    hook(0x32d8b70, "p(pu)", function(original, manager, index)
        local mode = ptr(base + PLAY_MODE_GOT)
        if on("slumberHud") or slumberMap(stageEntry()) or (mode ~= 0 and mem.read("u32", mode + 0x38) == SLUMBER_PLAY_MODE) then
            return original(manager, index)
        end
        return 0
    end)

    -- ---- + switches the build mode --------------------------------------------------------------------------------------

    local localIdx = mem.alloc(8) -- a copy of the local player's index byte (0xff: none yet)
    mem.write("u8", localIdx, 0xff)
    hook(0x2268cd4, "b(p)", function(original, player)
        mem.write("u8", localIdx, mem.read("u8", player + 0x1ee8))
        local input = mem.read("u32", player + INPUT)
        if bit32.band(input, PLUS) ~= 0 and active() then
            local idx = player + 0x1ee8
            if not designer(idx) and game.call(base + NEXT_MODE, "b(puuu)", idx, mem.read("u32", player + 0x230), 1, 1) then
                mem.write("u32", player + INPUT, bit32.band(mem.read("u32", player + INPUT), bit32.bnot(PLUS)))
            end
        end
        return original(player)
    end)

    -- ---- X: the fence / path picker -----------------------------------------------------------------------------------

    hook(0x2df7b98, "v(pu)", function(original, manager, request) -- (the UI manager, whose player is at + 0x1f8)
        if request == POCKET then
            local entry = active()
            if entry and bit32.band(mem.read("u32", entry), 2) ~= 0 then
                local idx = manager + 0x1f8
                local player = playerEntry(idx)
                local mode = if player and mem.read("u8", player + 0x13d6) ~= 0 then mem.read("s32", player + MODE) else 0
                if (mode == FENCE or mode == PATH) and not designer(idx) then
                    request = if mode == FENCE then FENCE_PICKER else PATH_PICKER
                end
            end
        end
        original(manager, request)
    end)

    local keepPath = game.scope()
    hook(0x2436850, "b(ppuuu)", function(original, idx, item, a3, a4, a5)
        if not active() then
            return original(idx, item, a3, a4, a5)
        end
        local player = playerEntry(idx)
        local keep = nil
        if player and mem.read("s32", player + MODE) == PATH then
            keep = { player = player, slot = mem.read("u32", player + 0x13bc), empty = mem.read("u16", item) == 0xfffe }
        end
        local SLUMBER_PICK, a4, a5 = base + 0x2436b90, bit32.band(a4, 1), bit32.band(a5, 1)
        if not keep then
            return game.call(SLUMBER_PICK, "b(ppuuu)", idx, item, a3, a4, a5)
        end
        local picked = keepPath:with(keep, game.call, SLUMBER_PICK, "b(ppuuu)", idx, item, a3, a4, a5)
        if picked then
            game.call(base + FLAG_SET, "v(ppu)", idx, base + HELMET_HOLDER, 1)
        end
        return picked
    end)

    -- Slumber's path pick, after it set the mode to pocket: as if it had not (what pocket mode wrote, put back)
    hook(0x2438e78, "v()", function(original)
        local keep = keepPath:get()
        if keep then
            mem.write("s32", keep.player + MODE, PATH)
            mem.write("u32", keep.player + 0x13bc, keep.slot)
            if keep.empty then
                mem.write("u32", keep.player + 0x13c8, 0)
            end
        end
        original()
    end)

    -- ---- free fences ----------------------------------------------------------------------------------------------------

    hook(0x238c3b0, "v(p)", function(original, player)
        local entry = active()
        if not entry or buildMode(player + 0x1ee8) ~= FENCE then
            return original(player)
        end
        local high = mem.read("u32", entry + 4)
        mem.write("u32", entry + 4, bit32.bor(high, 1))
        local ok, problem = pcall(original, player)
        mem.write("u32", entry + 4, high)
        if not ok then
            error(problem, 0)
        end
    end)

    hook(0x238d900, "v(pp)", function(original, idx, request)
        if request == 0 or not active() or buildMode(idx) ~= FENCE then
            return original(idx, request)
        end
        local was = mem.read("u8", request + 0x37)
        mem.write("u8", request + 0x37, bit32.bor(was, 1))
        local ok, problem = pcall(original, idx, request)
        mem.write("u8", request + 0x37, was)
        if not ok then
            error(problem, 0)
        end
    end)

    -- ---- the Island Designer app ----------------------------------------------------------------------------------------

    local OPEN, DISAPPEAR = 3, 4 -- the HUD page's states (+0x1b0); its requested next one (+0x1f0, by bit 0 of +0x200)
    local function designerHas(page)
        return active() ~= nil and designer(page + 0x1f8)
    end

    hook(0x2c52ce0, "v(p)", function(original, page)
        if designerHas(page) then
            local request = page + 0x1f0 + bit32.band(mem.read("u8", page + 0x200), 1) * 4
            if mem.read("u32", page + 0x1b0) == OPEN and mem.read("s32", request) == -1 then
                mem.write("s32", request, DISAPPEAR)
            end
        end
        original(page)
    end)

    hook(0x2c51f14, "v(p)", function(original, page)
        if not designerHas(page) then
            original(page)
        end
    end)

    -- MainScreen's designer box (its part L_Road_00 at +0x260; PartsCtrl.rootPane +0x1d0, PaneAccessor.pane +8,
    -- Pane flags +0x58 with bit 0 visible), hidden while in path mode. Shown again at once when the helmet stays on,
    -- else after its own "out" has played (30 frames), so it does not slide out over the HUD.
    local boxOn, boxHidden, since = 0, false, 0
    local said = false
    local function boxPane(screen)
        local control = ptr(screen + 0x260)
        local accessor = if control ~= 0 then ptr(control + 0x1d0) else 0
        local pane = if accessor ~= 0 then ptr(accessor + 8) else 0
        if pane ~= 0 and mem.string(pane + 0xb0, 24) ~= "L_Road_00" then
            if not said then
                said = true
                print(`Slumber HUD: MainScreen's designer box is not where it was ({mem.string(pane + 0xb0, 24)})`)
            end
            return 0
        end
        return pane
    end
    local function setVisible(pane, visible)
        local flags = mem.read("u8", pane + 0x58)
        mem.write("u8", pane + 0x58, if visible then bit32.bor(flags, 1) else bit32.band(flags, 0xfe))
    end

    hook(0x2dfb010, "v(p)", function(original, screen)
        original(screen)
        if screen ~= boxOn then -- another MainScreen: nothing hidden on it yet
            boxOn, boxHidden = screen, false
        end
        local hide, helmet = false, false
        if mem.read("u8", localIdx) <= 7 and active() then
            helmet = helmetOn(localIdx)
            hide = helmet and buildMode(localIdx) == PATH
        end
        if not hide and not boxHidden then
            return
        end
        local pane = boxPane(screen)
        if pane == 0 then
            return
        end
        if hide then
            setVisible(pane, false)
            boxHidden, since = true, 0
        else
            since += 1
            if helmet or since >= 30 or not on("slumberHud") then
                setVisible(pane, true)
                boxHidden = false
            end
        end
    end)
end
