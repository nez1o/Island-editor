-- The terraforming tools' flat icons: 1 cliffs, 2 their corners, 3 waterscaping, 4 waterfall. icons.draw(group, which, left
-- edge, top edge, size) puts one's parts in a group (pill.luau, guide.luau).
local C = {
    cliff = { 126, 190, 92 }, cliffSide = { 176, 128, 82 }, water = { 74, 156, 224 }, foam = { 255, 255, 255 },
}

-- the icons in the original's 26 by 26 units: { left, top, width, height, color, radius?, rotate? }
local ICONS = {
    { -- two-step cliff
        { 0, 11, 12, 15, "cliffSide" }, { 12, 4, 14, 22, "cliffSide" }, { 0, 8, 12, 4, "cliff" }, { 12, 0, 14, 5, "cliff" },
    },
    { -- a cliff with a round corner
        { 0, 5, 26, 21, "cliffSide", 10 }, { 13, 5, 13, 21, "cliffSide" }, { 0, 5, 13, 11, "cliffSide", 5 },
        { 0, 0, 26, 14, "cliff", 7 }, { 13, 0, 13, 14, "cliff" },
    },
    { -- a water drop over a pond
        { 9.75, 5.15, 6.5, 6.5, "water", 0, 45 }, { 6.5, 6.5, 13, 13, "water", 6.5 }, { 0, 20, 26, 6, "water", 3 },
    },
    { -- waterfall: a cliff with water down its face
        { 0, 0, 26, 5, "cliff" }, { 0, 5, 26, 16, "cliffSide" }, { 8, 2, 10, 20, "water" }, { 3, 19, 20, 7, "foam", 3 },
    },
}

local icons = {}

function icons.has(which)
    return ICONS[which] ~= nil
end

function icons.draw(group, which, left, top, size)
    local k = size / 26
    for _, part in ICONS[which] do
        local x, y, w, h, color, radius, turn = table.unpack(part)
        local props = {
            x = left + (x + w / 2) * k, y = top - (y + h / 2) * k, width = w * k, height = h * k, color = C[color], rotate = turn,
        }
        if radius and radius > 0 then
            props.radius = radius * k
            group:panel(props)
        else
            group:rect(props)
        end
    end
end

return icons
