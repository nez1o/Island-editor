-- A player or a resident who is held dangles from the hand: a weight on a spring under it, that stays behind as the hand
-- moves and swings on as it stops, so the faster the hand, the further. Nothing of it is told to the others: each
-- console swings whom it shows by how they move there. Used by villagers.luau.
--
-- A body's turn is three angles (2^32 once round) at +0x2b0 around x, +0x2b4 around y, +0x2b8 around z, put together as
-- y * x * z around the feet; which way it faces is at +0x2ac, and the game copies that to +0x2b4 as the player acts.
return function(ed)
    local FACES, TURN, WHOLE = 0x2ac, 0x2b0, 2 ^ 32
    -- this port's own choices: from the hand to the feet (units); how fast it swings (radians a second: 7 is once in 0.9
    -- seconds) and how soon it calms (1: at once); the furthest it leans; the hand's own steps are smoothed over this long
    -- (seconds); upright again after being put down within this long
    local LONG, FAST, CALM, MOST, SMOOTH, UPRIGHT = 15, 7, 0.16, math.rad(75), 0.04, 0.12
    local STEP, JUMP = 1 / 120, 60 -- seconds; a hand further than this at once was put there
    local RISE = 0.05 -- seconds over which the height goes to that of the ground below: over a cliff's edge without a jump

    local function turnTo(body, x, y, z)
        for i, a in { x, y, z } do
            mem.write("u32", body + TURN + (i - 1) * 4, math.floor(a / (2 * math.pi) * WHOLE) % WHOLE)
        end
    end
    -- the body leans by this much (radians) with its feet this way (x, z); -> from the hand's foot to the body's feet
    local function lean(body, angle, dx, dz)
        local yaw = mem.read("u32", body + FACES) / WHOLE * 2 * math.pi
        local c, s = math.cos(angle), math.sin(angle)
        local cy, sy = math.cos(yaw), math.sin(yaw)
        -- (the matrix that takes "up" to (-dx s, c, -dz s) the short way, times the one of where it faces)
        local k = 1 - c
        local l = {
            { 1 - dx * dx * k, -dx * s, -dx * dz * k },
            { dx * s, c, dz * s },
            { -dx * dz * k, -dz * s, 1 - dz * dz * k },
        }
        local function at(i, j)
            local r = l[i]
            return if j == 1 then r[1] * cy - r[3] * sy elseif j == 2 then r[2] else r[1] * sy + r[3] * cy
        end
        turnTo(body, math.asin(math.clamp(-at(2, 3), -1, 1)), math.atan2(at(1, 3), at(3, 3)), math.atan2(at(2, 1), at(2, 2)))
        return vector.create(dx * s * LONG, LONG * (1 - c), dz * s * LONG)
    end
    ed.lean = lean

    local hanging = {} -- body -> actor
    local settling = {} -- body -> { angle, dx, dz, since, actor, vtable }

    -- one who is held now: hang(x, z) as often as they are put somewhere -> from there to their feet
    -- (mine: this console's own player, whom its camera follows)
    local own
    function ed.newSwing(actor, body, mine)
        settling[body], hanging[body] = nil, actor
        local last, hx, hz, bx, bz, vx, vz
        local height, heightAt
        local angle, dx, dz = 0, 0, 1
        local swing = {}
        if mine then
            own = swing
        end
        function swing.hang(x, z)
            local now = os.clock()
            swing.x, swing.z = x, z
            if not last or math.abs(x - hx) + math.abs(z - hz) > JUMP then
                last, hx, hz, bx, bz, vx, vz = now, x, z, x, z, 0, 0
            end
            local left = math.min(now - last, 0.1)
            last = now
            while left > 0 do
                local dt = math.min(left, STEP)
                left -= dt
                local k = 1 - math.exp(-dt / SMOOTH)
                hx += (x - hx) * k
                hz += (z - hz) * k
                vx += (-FAST * FAST * (bx - hx) - 2 * CALM * FAST * vx) * dt
                vz += (-FAST * FAST * (bz - hz) - 2 * CALM * FAST * vz) * dt
                bx += vx * dt
                bz += vz * dt
            end
            local ox, oz = bx - hx, bz - hz
            local far = math.sqrt(ox * ox + oz * oz)
            if far > 2 * LONG then -- (no more than it can show, so it doesn't swing on for long)
                bx, bz = hx + ox * 2 * LONG / far, hz + oz * 2 * LONG / far
                local out = (vx * ox + vz * oz) / far -- (nor pulls on outwards: that was a jolt as it came back)
                if out > 0 then
                    vx, vz = vx - out * ox / far, vz - out * oz / far
                end
            end
            if far > 1e-4 then
                dx, dz = ox / far, oz / far
            end
            angle = MOST * math.tanh(far / LONG / MOST)
            swing.off, swing.at = lean(body, angle, dx, dz), now
            return swing.off
        end
        function swing.height(y) -- where they'd be over the ground here -> where they are on the way to it
            local now = os.clock()
            if height then
                height += (y - height) * (1 - math.exp(-math.min(now - heightAt, 0.1) / RISE))
            else
                height = y
            end
            heightAt = now
            return height
        end
        function swing.speed() -- of the hand, now -> x, z (units a second)
            if not last or os.clock() - last > 0.1 then
                return 0, 0
            end
            return (swing.x - hx) / SMOOTH, (swing.z - hz) / SMOOTH
        end
        function swing.letGo() -- thrown (throws.luau turns them now) -> how they lean
            hanging[body] = nil
            if own == swing then
                own = nil
            end
            return { angle = angle, dx = dx, dz = dz }
        end
        function swing.stop() -- put down: upright again
            hanging[body] = nil
            if own == swing then
                own = nil
            end
            settling[body] = { angle, dx, dz, os.clock(), actor, mem.read("u64", actor) }
        end
        return swing
    end

    -- The camera of one who is held follows where the hand is, not the swing: 0x7cb1ac(camera's follower, Vec3f* the point
    -- of the player it follows, _), once a frame while no other camera is on
    local FOLLOW = 0x7cb1ac
    game.hook(game.base + FOLLOW, "v(ppl)", function(original, follower, point, a2)
        if own and own.off and ed.stage() and os.clock() - own.at < 0.2 then
            ed.writeVec(point, ed.readVec(point) - own.off)
        end
        original(follower, point, a2)
    end)

    local function settle(at)
        for body, s in table.clone(settling) do
            if not ed.stage() or mem.read("u64", s[5]) ~= s[6] or ed.ptr(s[5] + 0x68) ~= body then
                settling[body] = nil
            else
                local t = math.min((at - s[4]) / UPRIGHT, 1)
                lean(body, s[1] * (1 - t), s[2], s[3])
                if t >= 1 then
                    settling[body] = nil
                end
            end
        end
    end
    game.onFrame(function()
        if next(settling) then
            settle(os.clock())
        end
    end)
    game.onUnload(function()
        for body, actor in hanging do
            if ed.stage() and ed.ptr(actor + 0x68) == body then
                lean(body, 0, 0, 1)
            end
        end
        settle(math.huge)
    end)
end
