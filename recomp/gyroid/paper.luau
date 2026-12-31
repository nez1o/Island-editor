-- What the mod's menus are made of: crumpled paper with torn edges, and pieces cut from white paper that take any colour,
-- tape and stickers. Two pictures of the mod's romfs (Model/Layout_IslandPaper_0 and _1, drawn by tools/paper_art.py).
-- Until they are loaded, or without them, plain round boxes of the same colours are there instead.
local ui = require("@acnh/ui")

local SHEET, PIECES = "Layout_IslandPaper_0", "Layout_IslandPaper_1"
local W, H = 1230, 780 -- both pictures'
local SHEET_EDGE = 14 -- clear round the sheet, for its shadow
-- in the second picture: left, top, width, height, how much of that is clear all round (paper_art.py has the same)
local KINDS = {
    head = { 10, 10, 1210, 140, 9 }, strip = { 10, 170, 1210, 90, 8 }, chip = { 10, 280, 520, 90, 8 },
    tape = { 560, 280, 300, 90, 6 }, leaf = { 10, 390, 160, 160, 0 }, flower = { 190, 390, 160, 160, 0 },
}
local STITCH = { 10, 570, 1210, 12 }

local paper = {
    colors = {
        bg = { 250, 240, 216 }, text = { 104, 78, 50 }, dim = { 140, 112, 78 }, line = { 196, 168, 124 },
        note = { 255, 249, 232 }, select = { 255, 222, 104 }, tape = { 255, 236, 150 }, tape2 = { 170, 226, 214 },
    },
}

local loaded = false
function paper.ready()
    if not loaded then
        local sheet, pieces = ui.texture(SHEET), ui.texture(PIECES) -- (both asked for at once)
        loaded = sheet ~= nil and pieces ~= nil
    end
    return loaded
end

-- the plain box there while the pictures aren't
local function plain(g, props, radius)
    local shown = props.visible
    g:panel({
        x = props.x, y = props.y, width = props.width, height = props.height, radius = radius, color = props.color,
        visible = function()
            if loaded then
                return false
            end
            return if type(shown) == "function" then shown() else shown ~= false
        end,
    })
end

-- the menu's sheet, in the middle of `g`; a tall one is the picture turned on its side
function paper.sheet(g, width, height)
    paper.ready()
    plain(g, { width = width, height = height, color = paper.colors.bg }, 26)
    local long, short = math.max(width, height), math.min(width, height)
    g:image({
        texture = SHEET, width = long * W / (W - 2 * SHEET_EDGE), height = short * H / (H - 2 * SHEET_EDGE),
        rotate = if height > width then 90 else 0,
    })
end

-- a piece, `props` as a panel's (its size is the paper's, the shadow is outside)
function paper.piece(g, kind, props)
    paper.ready()
    local k = KINDS[kind]
    if kind == "head" or kind == "strip" or kind == "chip" then
        plain(g, props, math.min(props.height / 2, 18))
    end
    local clear = 2 * k[5]
    local own = table.clone(props)
    own.radius = nil
    own.texture = PIECES
    own.uv = { x = k[1] / W, y = k[2] / H, width = k[3] / W, height = k[4] / H }
    own.width, own.height = props.width * k[3] / (k[3] - clear), props.height * k[4] / (k[4] - clear)
    return g:image(own)
end

-- a pencil's dashed line; x, y its middle
function paper.line(g, props)
    local own = table.clone(props)
    own.texture, own.color, own.height = PIECES, props.color or paper.colors.line, STITCH[4]
    own.uv = { x = STITCH[1] / W, y = STITCH[2] / H, width = math.min(props.width, STITCH[3]) / W, height = STITCH[4] / H }
    return g:image(own)
end

-- The game's own two menus in the editor, the item list and the build menu, on paper too: a picture more in their layout,
-- under all, there in place of their glass and its rim. Only in the editor: elsewhere they are as the game has them
local UNDER, LIKE, GLASS, RIMS = "P_IslandPaper_00", "P_TakumiLogo_00", "W_Base_00", { "W_Base_00", "W_Frame_00", "W_Frame_01" }
local MENUS = {
    WherearenStoragePage = { "StorageInteriorWherearenIslands", -6 },
    WherearenIslandsCustomHomePage = { "WherearenIslandsCustomHome", -14 },
}
-- the glass's pane is larger than what is seen of it: that, measured on the screen (its middle: this far right, and up as
-- in MENUS)
local SEEN_W, SEEN_H, SEEN_X = 768, 828, 7

function paper.menus(ed)
    for class, menu in MENUS do
        ui.onLayout(menu[1], function(layout)
            local under, glass = layout:copy(LIKE, UNDER, nil, GLASS), layout:pane(GLASS)
            under.visible, under.alpha = false, 255
            under.translate = glass.translate + vector.create(SEEN_X, menu[2], 0)
            under.size = vector.create(SEEN_W * W / (W - 2 * SHEET_EDGE), SEEN_H * H / (H - 2 * SHEET_EDGE))
        end)
        ui.pages[class].onBuilt(function(page)
            local dressed = false
            page:onUpdate(function()
                local root = page:root()
                local under = root and root:find(UNDER)
                if not under then
                    return
                end
                local here = ed.layout() ~= 0 and ed.map() and paper.ready()
                if here and not dressed then
                    local material = under:material(0)
                    for i = 0, 3 do
                        material.black[i], material.white[i] = 0, 255
                    end
                    here = under:show(ui.texture(SHEET))
                    dressed = here
                end
                if under.visible ~= here then
                    under.visible = here
                end
                for _, name in RIMS do
                    local pane = root:find(name)
                    if pane and pane.visible == here then
                        pane.visible = not here
                    end
                end
            end)
        end)
    end
end

return paper
