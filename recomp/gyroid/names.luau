-- Names for the items the game has none for (event furniture, shop stands, custom-design clothes and the like: in the
-- island editor's item list their bubble was empty). They are this mod's own, not the game's, and in English only. Where
-- the game has a name in the language it runs in, that one stays, but for a few that are the developers' notes. Only in
-- the editor: elsewhere the game may count on an empty name (a custom design's own title).
return function(ed)
    -- game::ItemNameText::make(name, item, loader): writes the singular and the plural, UTF-16, each in room for 128
    local MAKE, SINGULAR, PLURAL, ROOM = 0x1b0bafc, 0x18, 0x1f8, 0x20
    local NAMES = {
        [747] = "retro windmill", [748] = "ABD", [1098] = "aroma pot with yellow smoke",
        [1121] = "museum café chair", [1137] = "small hotel stand", [1138] = "medium hotel stand",
        [2622] = "small wooden stand", [2623] = "medium wooden stand",
        [4228] = "custom-design easel", [4229] = "custom-design wall panel",
        [4287] = "custom-design collared dress", [4288] = "custom-design dress shirt",
        [5397] = "smartphone", [5530] = "custom-design long-sleeve dress", [5656] = "wall-item display stand",
        [5709] = "yellow and blue balloons", [5725] = "green and pink balloons", [5726] = "red and green balloons",
        [5822] = "custom-design brimmed cap", [5836] = "custom-design knit cap", [5837] = "custom-design brimmed hat",
        [5884] = "round wooden stool", [6813] = "low-back concert chair", [7210] = "custom-design sleeveless shirt",
        [7410] = "sold sign", [8228] = "custom-design short-sleeve tee", [8251] = "custom-design tank top",
        [8252] = "custom-design sweater", [8253] = "custom-design hoodie", [8254] = "custom-design coat",
        [8367] = "custom-design box dress", [8368] = "custom-design long dress",
        [8369] = "custom-design balloon-hem dress", [8370] = "custom-design round dress", [8372] = "custom-design robe",
        [8605] = "small market stand", [8606] = "medium market stand",
        [9552] = "custom-design short-sleeve dress", [9553] = "custom-design sleeveless dress",
        [9554] = "custom-design long-sleeve shirt", [9555] = "custom-design short-sleeve shirt",
        [9556] = "custom-design sleeveless tee", [9557] = "custom-design horned hat", [9558] = "custom-design round hat",
        [9587] = "face-paint display head", [11129] = "hammer", [12201] = "green bench", [12209] = "washtub",
        [12210] = "clothesline", [12229] = "outdoor stone oven", [12532] = "Bunny Day egg balloons",
        [12631] = "small shop stand", [12632] = "medium shop stand", [12634] = "shop wall-item display stand",
        [12740] = "museum stamp stand", [13059] = "custom-design ground tile", [13129] = "custom-design face cutout",
        [13218] = "aroma pot with purple smoke", [13280] = "custom-design uchiwa fan", [13281] = "custom-design flag",
        [13286] = "custom-design umbrella", [13352] = "stacked pumpkin lanterns", [13359] = "ceiling-item display stand",
        [13437] = "two-tone smartphone", [13538] = "Turkey Day kitchen counter",
        [13539] = "green Turkey Day kitchen counter", [13540] = "Turkey Day candles", [13541] = "green Turkey Day candles",
        [13542] = "Turkey Day cloche", [13598] = "rounded custom-design face cutout", [13710] = "driftwood",
        [13789] = "Turkey Day table", [13790] = "green Turkey Day table", [13837] = "large Christmas tree",
        [14033] = "office locker", [14260] = "resort sold sign", [14341] = "resort wall-item display stand",
        [14535] = "bongos", [14623] = "fabric rug", [14624] = "fabric sleeveless shirt", [14625] = "fabric easel",
        [14626] = "fabric wall panel", [14705] = "parasol table", [14717] = "dark low-back chair",
        [14735] = "straw parasol", [14798] = "cardboard boxes", [14802] = "potted plumeria", [14815] = "exercise radio",
        [14827] = "red camping lantern", [14835] = "bubble machine", [14874] = "round orange chair",
        [14892] = "orange smartphone", [14899] = "café cuckoo clock",
    }
    local INSTEAD = { -- of the developers' own notes
        [525] = "red moving box (3x2)", [526] = "red moving box (3x1)", [12806] = "red moving box (1x1)",
        [12807] = "red moving box (2x1)", [12808] = "red moving box (2x2)", [12809] = "red moving box (3x3)",
        [13800] = "clam chowder", [13801] = "pumpkin pie", [13802] = "meunière",
        [13803] = "gratin",
    }

    local function write(name, at, text)
        local to, room = mem.read("u64", name + at), mem.read("s32", name + at + 8)
        if to == 0 or room < ROOM then
            return
        end
        local n = 0
        for _, code in utf8.codes(text) do
            if n >= room - 1 then
                break
            end
            mem.write("u16", to + n * 2, code)
            n += 1
        end
        mem.write("u16", to + n * 2, 0)
    end

    game.hook(game.base + MAKE, "v(ppp)", function(original, name, item, loader)
        local id = if item ~= 0 then mem.read("u16", item) else 0
        original(name, item, loader)
        local instead = INSTEAD[id]
        local text = instead or NAMES[id]
        if not text or name == 0 or ed.layout() == 0 then
            return
        end
        for _, at in { SINGULAR, PLURAL } do
            local now = mem.read("u64", name + at)
            if instead or now ~= 0 and mem.read("u16", now) == 0 then
                write(name, at, text)
            end
        end
    end)
end
