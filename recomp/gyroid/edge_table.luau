-- Which cliff piece a raised tile gets, by which of its eight neighbours are lower: mask (bit 0 N, then clockwise .. 7
-- NW) + 1 -> { model, angle }. Worked out from the pieces themselves (their names count the neighbours that are filled:
-- Cliff0A alone .. Cliff7A one inner corner), each turned four ways. A corner is the square one (3C, 2C) here, as the
-- game makes them; it has a round one of each (3B, 2B: cliffs.luau).
local PIECES = { -- { model, the neighbours that are lower at angle 0 }
    { 22, 0b01010101 }, -- 0A: all four sides
    { 25, 0b01000101 }, -- 1A: three sides (W, N, E)
    { 28, 0b01000100 }, -- 2A: two opposite (W, E)
    { 29, 0b01001001 }, -- 2C: a corner (N, W) and the inner corner (SE) across it
    { 32, 0b01000001 }, -- 3C: a corner (N, W)
    { 30, 0b01001010 }, -- 3A: a side (W) and both inner corners (NE, SE) across it
    { 33, 0b01000010 }, -- 4A: a side (W) and the inner corner NE
    { 34, 0b01001000 }, -- 4B: a side (W) and the inner corner SE
    { 37, 0b01000000 }, -- 5B: a side (W)
    { 35, 0b10101010 }, -- 4C: all four inner corners
    { 36, 0b10001010 }, -- 5A: three of them (NE, SE, NW)
    { 38, 0b10001000 }, -- 6A: two across from each other (SE, NW)
    { 39, 0b00101000 }, -- 6B: two beside each other (SE, SW)
    { 40, 0b00100000 }, -- 7A: one (SW)
}

local function counts(mask) -- a corner neighbour only counts between two filled sides
    local r = 0
    for i = 0, 7 do
        if bit32.btest(mask, bit32.lshift(1, i)) and (i % 2 == 0 or not (bit32.btest(mask, bit32.lshift(1, i - 1))
            or bit32.btest(mask, bit32.lshift(1, (i + 1) % 8)))) then
            r += bit32.lshift(1, i)
        end
    end
    return r
end

local by = { [0] = { 0, 0 } }
for _, piece in PIECES do
    local mask = piece[2]
    for angle = 0, 3 do
        by[mask] = by[mask] or { piece[1], angle }
        mask = bit32.rshift(mask, 2) + mask % 4 * 0x40 -- a quarter turn: N to W, W to S
    end
end

local all = {}
for mask = 0, 255 do
    all[mask + 1] = by[counts(mask)]
end
return all
