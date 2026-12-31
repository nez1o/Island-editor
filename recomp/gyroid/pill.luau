-- Island Editor's note at the top of the picture (its app::Toast): a cream pill with brown text, a tool's flat icon at
-- its left (1 cliffs, 2 their corners, 3 waterscaping, 4 waterfall) and, for a switch, an ON / OFF chip at its right. It fades in,
-- stays a moment and fades out, whatever the player does. pill(text, icon?, switch?)
local screen = require("@acnh/screen")

local U = 1.5 -- the original's units (a 720-line picture) on the screen's 1080
local H, PAD, ICON, ICON_W, SIZE = 50 * U, 22 * U, 26 * U, 34 * U, 21 * U
local CHIP_W, CHIP_H, CHIP_GAP, CHIP_END = 60 * U, 28 * U, 16 * U, 12 * U
local Y = 540 - 34 * U - H / 2 -- its middle: 34 below the top
local LETTER = 0.56 -- as the screen's texts: a letter's width, of their size
local IN, HOLD, OUT = 0.14, 1.1, 0.5
local C = {
    bg = { 250, 244, 226 }, text = { 114, 90, 62 }, on = { 56, 186, 160 }, off = { 232, 222, 198 },
    offText = { 150, 130, 100 }, white = { 255, 255, 255 },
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

local shown -- the one on screen

return function(text, icon, switch)
    if shown then
        shown:close()
    end
    local iw = if icon and ICONS[icon] then ICON_W else 0
    local textW = (utf8.len(text) or #text) * SIZE * LETTER
    local w = PAD + iw + textW + (if switch ~= nil then CHIP_GAP + CHIP_W + CHIP_END else PAD)
    local made, node, time, leaving = nil, nil, 0, false
    made = screen.new({
        passive = true,
        sounds = false, -- (the screen library's own choice hushes the island's sounds while it is open)
        fade = IN,
        build = function(root)
            local pill = root:group({ y = Y })
            node = pill
            pill:panel({ width = w, height = H, radius = H / 2, color = C.bg })
            if iw > 0 then
                local k, left, top = ICON / 26, -w / 2 + PAD - 4 * U, ICON / 2
                for _, part in ICONS[icon] do
                    local x, y, pw, ph, color, radius, turn = table.unpack(part)
                    local props = {
                        x = left + (x + pw / 2) * k, y = top - (y + ph / 2) * k, width = pw * k, height = ph * k,
                        color = C[color], rotate = turn,
                    }
                    if radius and radius > 0 then
                        props.radius = radius * k
                        pill:panel(props)
                    else
                        pill:rect(props)
                    end
                end
            end
            pill:text(text, {
                x = -w / 2 + PAD + iw + textW / 2, width = textW + 8, size = SIZE, align = "left", color = C.text,
            })
            if switch ~= nil then
                local cx = w / 2 - CHIP_END - CHIP_W / 2
                pill:panel({ x = cx, width = CHIP_W, height = CHIP_H, radius = CHIP_H / 2, color = if switch then C.on else C.off })
                pill:text(if switch then "ON" else "OFF", {
                    x = cx, width = CHIP_W, size = 15 * U, color = if switch then C.white else C.offText,
                })
            end
        end,
        onUpdate = function(passed)
            time += passed
            if not leaving and node and time > IN + HOLD then
                leaving = true
                node:tween({ alpha = 0 }, OUT, "linear", function()
                    made:close()
                end)
            elseif time > IN + HOLD + OUT + 0.5 then -- (should the tween not end)
                made:close()
            end
        end,
        onClose = function()
            shown = if shown == made then nil else shown
        end,
    })
    shown = made
    made:open()
end
