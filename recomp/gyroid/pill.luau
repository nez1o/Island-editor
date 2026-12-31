-- Island Editor's note at the top of the picture (its app::Toast): a slip of paper with brown text, a tool's flat icon at
-- its left (1 cliffs, 2 their corners, 3 waterscaping, 4 waterfall) and, for a switch, an ON / OFF chip at its right. It fades in,
-- stays a moment and fades out, whatever the player does. pill(text, icon?, switch?)
local screen = require("@acnh/screen")
local icons = require("./icons")
local paper = require("./paper")

local U = 1.5 -- the original's units (a 720-line picture) on the screen's 1080
local H, PAD, ICON, ICON_W, SIZE = 50 * U, 22 * U, 26 * U, 34 * U, 21 * U
local CHIP_W, CHIP_H, CHIP_GAP, CHIP_END = 60 * U, 28 * U, 16 * U, 12 * U
local Y = 540 - 34 * U - H / 2 -- its middle: 34 below the top
local LETTER = 0.56 -- as the screen's texts: a letter's width, of their size
local IN, HOLD, OUT = 0.14, 1.1, 0.5
local C = {
    bg = paper.colors.note, text = paper.colors.text, on = { 56, 186, 160 }, off = { 232, 222, 198 },
    offText = { 150, 130, 100 }, white = { 255, 255, 255 },
}

local shown -- the one on screen

return function(text, icon, switch)
    if shown then
        shown:close()
    end
    local iw = if icon and icons.has(icon) then ICON_W else 0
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
            paper.piece(pill, if w > 600 then "strip" else "chip", { width = w, height = H, color = C.bg })
            if iw > 0 then
                icons.draw(pill, icon, -w / 2 + PAD - 4 * U, ICON / 2, ICON)
            end
            pill:text(text, {
                x = -w / 2 + PAD + iw + textW / 2, width = textW + 8, size = SIZE, align = "left", color = C.text,
            })
            if switch ~= nil then
                local cx = w / 2 - CHIP_END - CHIP_W / 2
                paper.piece(pill, "chip", { x = cx, width = CHIP_W, height = CHIP_H, color = if switch then C.on else C.off })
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
