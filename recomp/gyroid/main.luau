-- Gyroid's menu: Island Editor's (SlumberToggle) island switches as a Luau mod, in its own NookPhone app with the
-- original's screen and rows, then this port's own (decorate any house, from ACNH_MultiplayerDecorationUnlock, and
-- 1-bell bridges and inclines). The original's instruction patches are hooks here (rules.luau, hud.luau), its stage
-- edit is this mod's romfs. What is switched on is kept with the island and saved when the game saves. ACNH 3.0.3.
local acnh = require("@acnh")
require("@acnh/phone") -- (its icon picture in the phone's buttons, which the menu's app uses)
local tables = require("@acnh/tables")
local makeMenu = require("./menu")

-- The game's own setter of Happy Home Paradise's flags (Island Editor's HhpFlagSet, 0x2658bb8: name, value)
local types = acnh.define({
    HhpFlags = { functions = { set = "0x2658bb8 void(SafeString* name, u32 value)" } },
})

-- ---- switches: game.data of the island, a default until switched -------------------------------------------------

local DEFAULTS = { -- the original's (g_Features), but unlocking (it is for good, so asked for)
    slumberDpad = true, instantBridges = true, treesAnywhere = true, outdoorRugs = true, partitionsOutdoors = true,
    level4 = true, slumberTerraform = false, nearTrees = false, slumberWeather = true, phoneApp = true,
    fastTerraform = true, terraformSpeed = 60, slumberHud = true, islandEditor = true, unlockAll = false,
    cliffStack = true, terraformAnywhere = true, editorTerraform = true, fencesAnywhere = true,
    decorate = true, cheapBridges = true, keepItems = true, editorCamera = 1, editorZoom = 100, editorAngle = 0, editorCursorSpeed = 100, editorPlacement = 2, editorMouse = false, -- this port's own
}

local function value(name)
    local v = game.data[name]
    if v == nil then
        return DEFAULTS[name]
    end
    return v
end

-- ---- public and private builds -------------------------------------------------------------------------------------
-- The shared (public) build keeps every switch off while you play with others, local or online, as host or visitor:
-- Gyroid changes islands, and someone else's island isn't ours to change. "With others" is the game's own answer, as
-- its event query NetIsConnected (main+0xf6fa78) gives it: its session manager's state is 2 or more. (The author's
-- own build, which is never shared, keeps everything on.)
local PRIVATE = (function()
    local ok, yes = pcall(require, "./private")
    return ok and yes == true
end)()
local SESSION_MGR, CONNECTION = 0x527d558, 0x80 -- the session manager (an instance pointer), its state
local together = false -- (public build) with others now, looked at once a frame

local function withOthers()
    local mgr = mem.read("u64", game.base + SESSION_MGR)
    return mgr ~= 0 and mem.read("u32", mgr + CONNECTION) >= 2 -- (none yet at the boot: alone)
end

print(`Gyroid: the {if PRIVATE then "private" else "public"} build`)
if not PRIVATE then
    local known = nil
    game.onFrame(function()
        local ok, yes = pcall(withOthers)
        together = not ok or yes -- (an answer that can't be read counts as with others)
        if together ~= known then
            known = together
            print(if together then "with others: Gyroid's switches are off until you play alone" else "playing alone: Gyroid's switches are on")
        end
    end)
end

local function on(name)
    return not together and value(name) == true
end

local function set(name, v)
    game.data[name] = v
end

-- (shares: whether what the editor does goes to the others and theirs comes here: sync.luau)
local state = { on = on, set = set, value = value, shares = PRIVATE } -- for the features in their own files

-- ---- decorate any house (ACNH_MultiplayerDecorationUnlock's main changes) -----------------------------------------
--   House.isPlayersOwn   whose house it is: everyone's own (the patch: at 12 of its calls)
--   main+0x2569430       the player check the patch answered yes at 11 calls: yes
--   main+0x32f9b30       the check the patch made answer no: no
--   main+0x21cdafc       the reasons a house can't be decorated (1 to 4): none (0)
-- Unlike the patch, they answer every caller, not only the decorating ones, so only inside a player's house (elsewhere
-- the game's decorating guide, D-pad right / down, came up outdoors and on the title screen).

local inHouse = false -- the stage is a player's house (PlayerHouse...), looked at once a frame
local STAGE_GOT, stageKnown = 0x4ab6298, nil -- the stage's number, and the one looked up
game.onFrame(function()
    local at = mem.read("u64", game.base + STAGE_GOT)
    local number = if at ~= 0 then mem.read("s16", at) else nil
    if number ~= nil and number == stageKnown then
        return
    end
    local ok, stage = pcall(acnh.stage)
    inHouse = ok and type(stage) == "string" and string.sub(stage, 1, 11) == "PlayerHouse"
    stageKnown = if ok and type(stage) == "string" then number else nil
end)

local function decorating()
    return inHouse and on("decorate")
end

types.House.isPlayersOwn:replace(function(original, player) -- a function of House without a `this`
    if decorating() then
        return true
    end
    return original(player)
end)

game.hook(game.base + 0x2569430, "b(p)", function(original, player)
    if decorating() then
        return true
    end
    return original(player)
end)

game.hook(game.base + 0x32f9b30, "i()", function(original)
    if decorating() then
        return 0
    end
    return original()
end)

game.hook(game.base + 0x21cdafc, "i(p)", function(original, object)
    if decorating() then
        return 0
    end
    return original(object)
end)

-- ---- 1-bell bridges and inclines: the kits' Price in ItemParam (what Resident Services asks for them) ---------------

local KITS = {
    5863, 5864, 5865, 5866, 5867, 5868, 5869, 5870, -- inclines (StructureSlopeParam's items)
    5912, 5913, 5914, 5915, 5916, 5917, 5918, 5919, -- bridges (StructureBridgeTypeParam's items)
}
local prices = game.keep("prices", {}) -- the game's own, to put back
local cheapNow = nil -- what the table has now: nil before it is loaded

local function setPrices(cheap)
    local items = tables.ItemParam
    if not items then
        return false
    end
    local n = 0
    for _, id in KITS do
        local row = items:find("UniqueID", id)
        if row then
            if prices[id] == nil then
                prices[id] = row.Price
            end
            row.Price = if cheap then 1 else prices[id]
            n += 1
        end
    end
    print(`1-bell bridges and inclines: {if cheap then "on" else "off"} ({n} kits)`)
    return true
end

game.onFrame(function()
    local want = on("cheapBridges")
    if want ~= cheapNow and setPrices(want) then
        cheapNow = want
    end
end)

game.onUnload(function()
    if cheapNow then
        setPrices(false)
    end
end)

-- ---- unlock everything (Island Editor's unlock_all): the flags normal progress sets --------------------------------
-- HHP's facility / NPC story flags are left alone, as in the original: forcing them without the buildings breaks it.

local PLAYER_UNLOCKS = {
    "MainmenuEncyclopedia", "MainmenuMap", "MainmenuMydesign", "MainmenuBank", "MainmenuRecipe",
    "MainmenuRecipe_v2", "MainmenuCall", "MainmenuFriendList", "MainmenuOnlineShopping",
    "MainmenuRndDailyQuest", "MainmenuAchievement", "MainmenuChatLog", "MainmenuTips",
    "MainmenuMydesignShowcase", "MainmenuMydesignPatternPlus", "MainmenuCamera1stPersonView",
    "MainmenuUnlockMydesingPro", "UnlockMyDesignProCategory", "UnlockMydesignPro2",
    "MainmenuConstructLicense", "GetLicenseRiver", "GetLicenseCliff", "GetLicenseGrdStone",
    "GetLicenseGrdBrick", "GetLicenseGrdDarkSoil", "GetLicenseGrdStonePattern", "GetLicenseGrdSand",
    "GetLicenseGrdTile", "GetLicenseGrdWood", "GetLicenseGrdMydesign",
    "UnlockWherearen", "WHEREAREN_Unlock_AccentWall", "WHEREAREN_Unlock_ResortPlannerApp",
    "WHEREAREN_Unlock_ResortStudyApp", "WHEREAREN_Unlock_CoordinateNpcHouse",
    "WHEREAREN_Unlock_ResortPlannerAppNetwork", "WHEREAREN_Unlock_ResortPlannerAppRevisit",
    "WHEREAREN_Unlock_RoomDimming", "WHEREAREN_Unlock_DustCloth_01", "WHEREAREN_Unlock_DustCloth_02",
    "WHEREAREN_Unlock_EnvSound_01", "WHEREAREN_Unlock_EnvSound_02", "WHEREAREN_Unlock_EnvSound_03",
    "WHEREAREN_Unlock_RoomSizeModeUnlock",
}
local HHP_UNLOCKS = {
    "Unlock_Kabetasu", "Unlock_ShareHouse", "Unlock_Extension", "Unlock_MargeCatalog_DIY",
    "Unlock_MargeCatalog_General", "Unlock_ThemeFreeEdit", "Unlock_HousePhoto", "Unlock_CreateRoad",
    "Unlock_Insect", "Unlock_FlowerCatalog", "Unlock_MessageBottle", "Unlock_PillarCatalog_01",
    "Unlock_PillarCatalog_02", "Unlock_PillarCatalog_Brick", "Unlock_PillarCatalog_Concrete",
    "Unlock_PillarCatalog_Steel", "Unlock_PillarCatalog_Plain", "Unlock_PillarCatalog_Marble",
    "Unlock_Exchange", "Unlock_Donation", "Unlock_InGameSNS", "Unlock_Amiibo", "Unlock_MncBox",
    "Unlock_WorkingTable", "Unlock_MncBridgeBoat", "Unlock_ManCatalogShop", "Unlock_ManDeferredPayment",
    "Unlock_Party1", "Unlock_Party2",
}
local missing = {} -- flags this game does not have, said once

local function warnOnce(key, problem)
    if not missing[key] then
        missing[key] = true
        print(`unlock everything: {key}: {problem}`)
    end
end

local function unlockAll()
    local players = acnh.players()
    if #players == 0 then
        return
    end
    local n = 0
    for _, player in players do
        local resident = acnh.resident(player.index)
        for _, key in PLAYER_UNLOCKS do
            local ok, value = pcall(function() return resident:flag(key) end)
            if not ok then
                warnOnce(key, value)
            elseif value == 0 then
                resident:setFlag(key, 1)
                n += 1
            end
        end
    end
    for _, key in HHP_UNLOCKS do
        local ok, problem = pcall(types.HhpFlags.set, key, 1)
        if ok then
            n += 1
        else
            warnOnce(key, problem)
        end
    end
    print(`unlock everything: {n} flags set for {#players} resident(s)`)
end

types.DayChange.apply:after(function()
    if on("unlockAll") then
        unlockAll()
    end
end)

-- ---- the app: the original's screen, its rows and help texts -------------------------------------------------------

local function switch(name, label, help)
    return { label = label, help = help, get = function() return on(name) end, set = function(value) set(name, value) end }
end

-- The phone app can be switched off in the menu until the game starts again; at each start, and when it is changed,
-- the settings' Mods page (F1, the original's toggles.txt) is what counts. So the menu can't be lost where there is
-- no settings page to bring it back (the Switch: its setting is always the default, on).
local settings = game.settings({
    { "phoneApp", true, name = "Gyroid's menu in the phone", info = "The Gyroid's menu app in the NookPhone, after the game's apps" },
})
local settingNow = settings.phoneApp
set("phoneApp", settingNow)
game.onFrame(function()
    if settings.phoneApp ~= settingNow then
        settingNow = settings.phoneApp
        set("phoneApp", settingNow)
    end
end)

require("./hud")(state) -- (first: its + runs before the D-pad's Slumber bit of rules.luau)
local rules = require("./rules")(state)
local terraformRows = require("./terraform")(state)
local editorRows, openEditor = require("./editor")(state)

-- The original's rows, in its order (k_AppText, the speed after "Faster terraforming"), then this port's own
local rows = {
    rules.slumberDpad,
    switch("instantBridges", "Instant bridges & inclines", "Bridges and inclines are finished the moment you place them."),
    rules.trees,
    switch("outdoorRugs", "Rugs outdoors", "Place rugs outdoors."),
    rules.partitions,
    rules.level4,
    switch("slumberTerraform", "Slumber terraforming", "Experimental: terraform with Slumber Island's rules on your island."),
    rules.nearTrees,
    require("./weather")(state)[1],
    switch("phoneApp", "Slumber phone app", "This app. Off removes it from the phone until the game starts again; the settings' Mods page (F1 on PC) keeps it off."),
    terraformRows[1],
    terraformRows[2],
    switch("slumberHud", "Slumber HUD + build modes", "Slumber's fence / helper / bag HUD on your island, + switches the build mode."),
    editorRows[1],
    {
        label = "Unlock everything",
        help = "All phone apps, construction permits and HHP unlocks.",
        get = function() return on("unlockAll") end,
        set = function(value)
            set("unlockAll", value)
            if value then
                game.run(unlockAll)
            end
        end,
    },
    require("./cliffs")(state)[1],
    switch("terraformAnywhere", "Terraform anywhere", "Cliffs and water almost anywhere: the terraforming rules skipped, but building ground and waterfalls still count. Back up your save."),
    editorRows[2] or false, -- the mouse in the island editor (only where the runtime gives mods the mouse)
    switch("editorTerraform", "Editor terraforming", "In the island editor, D-pad down: terraform mode (+ picks cliffs / cliff corners / waterscaping / waterfall, A builds, Y takes away, hold to drag; cliffs go up and down a level a press; corners: A round, Y square)."),
    switch("fencesAnywhere", "Fences anywhere", "Place fences anywhere, also with the island editor (not on top of other items)."),
    switch("decorate", "Decorate any house", if PRIVATE then "Everyone can decorate any house, also with others on the island."
        else "Decorate any resident's house on your island, not only your own."),
    switch("cheapBridges", "1-bell bridges & inclines", "Bridge and incline kits cost 1 bell at Resident Services."),
}

for i = #rows, 1, -1 do
    if rows[i] == false then
        table.remove(rows, i)
    end
end

local menu = makeMenu(rows)

-- The two apps of their own in the phone, after the game's: each opens once the phone is put away
require("./phoneapps")({
    menu = {
        name = "Gyroid's menu",
        on = function() return on("phoneApp") end,
        open = function()
            if not menu.isOpen then
                menu:open()
            end
        end,
    },
    editor = { name = "Island Editor", on = function() return on("islandEditor") end, open = openEditor },
})

print("Gyroid's menu: loaded")
