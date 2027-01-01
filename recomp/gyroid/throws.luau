-- A player let go of while the hand moves is thrown (residents are only put down): they fly on that way, turn over in the air, hit the ground, fall flat
-- and pick themselves up. Where it starts and where it ends says all of it, so every console shows the same throw.
-- The fall and the getting up are the game's own (the animation of a player who trips, "PlayerFallDown"). Used by
-- villagers.luau.
return function(ed)
    local FACES, WHOLE, ROUND = 0x2ac, 2 ^ 32, 2 * math.pi
    -- this port's own choices. The hand is at least this fast (units a second; a square is 10), they come this many
    -- seconds' worth of it far, this far at most, and nearer than this is only put down
    local SPEED, REACH, FARTHEST, NEAREST = 60, 0.5, 90, 15
    local LOOK, WALL = 4, 14 -- looked at every so many units on the way; ground this much over the start is a cliff's side
    local HIT, BOUNCED = 0.8, 0.94 -- how much of the way is flown, and is done after the bounce
    local BOUNCE, SLIDE, FLAT = 0.24, 0.3, 0.32 -- seconds: the bounce; the slide; the turn runs out in the game's fall
    local ROLL = 45 -- one that far turns over once on the way
    local MIDDLE, THICK = 7, 4 -- the middle of a body over its feet, and over the ground as it lies
    local FALLEN = 1.85 -- seconds from the hit until they stand again (measured: the animation's length)
    ed.throwSeconds = FALLEN

    -- let go of at `at` with the hand this fast -> where they end up, or nil: only put down there. Never in water or a
    -- house, nor through a house or up a cliff
    function ed.throwTo(at, vx, vz)
        local speed = math.sqrt(vx * vx + vz * vz)
        if speed < SPEED or not ed.standable then
            return nil
        end
        local far, dx, dz = math.min(speed * REACH, FARTHEST), vx / speed, vz / speed
        local ground, best = ed.groundAt(at.x, at.z), nil
        for d = LOOK, far, LOOK do
            local x, z = at.x + dx * d, at.z + dz * d
            if ed.groundAt(x, z) > ground + WALL or ed.wallAt(x, z) then
                break
            elseif d >= NEAREST and ed.standable(x, z) then
                best = vector.create(x, at.y, z)
            end
        end
        return best
    end

    -- the way from where they hang (the feet) to where they end up; `hung`: how they lean there (swing.luau's let go)
    function ed.newThrow(body, from, to, hung)
        local way = vector.create(to.x - from.x, 0, to.z - from.z)
        local far = math.max(vector.magnitude(way), 0.01)
        local dx, dz = way.x / far, way.z / far
        local flown = math.clamp(0.42 + far / 230, 0.45, 0.8) -- seconds in the air
        local high = 6 + far * 0.17
        local over = math.rad(90) + (if far > ROLL then ROUND else 0)
        local hit = vector.create(from.x + way.x * HIT, 0, from.z + way.z * HIT)
        local low = ed.groundAt(hit.x, hit.z)
        local yaw0 = mem.read("u32", body + FACES) / WHOLE * ROUND
        local turn = (math.atan2(dx, dz) - yaw0 + math.pi) % ROUND - math.pi
        local lx, lz = hung.angle * hung.dx, hung.angle * hung.dz
        local up = vector.create(-hung.dx * math.sin(hung.angle), math.cos(hung.angle), -hung.dz * math.sin(hung.angle))
        local start = from + up * MIDDLE
        local throw = { flown = flown, done = flown + FALLEN }

        -- this long after they were let go -> where their feet are (the body is turned)
        function throw.at(t)
            local lean, along, y
            if t < flown then
                local u = t / flown
                lean, along = over * u, HIT * u
                y = start.y + (low + THICK - start.y) * u + 4 * high * u * (1 - u)
            else
                local s = t - flown
                lean = math.rad(90) * (1 - math.min(s / FLAT, 1)) ^ 2
                if s < BOUNCE then
                    local u = s / BOUNCE
                    along = HIT + (BOUNCED - HIT) * u
                    y = 4 * (1.5 + far * 0.02) * u * (1 - u)
                else
                    local u = math.min((s - BOUNCE) / SLIDE, 1)
                    along, y = BOUNCED + (1 - BOUNCED) * (1 - (1 - u) ^ 2), 0
                end
            end
            -- (how they hung runs out as the turn, head first, sets in)
            local k = 1 - math.min(t / 0.15, 1)
            local ax, az = -dx * lean + lx * k, -dz * lean + lz * k
            local angle = math.sqrt(ax * ax + az * az)
            local ox, oz = -dx, -dz
            if angle > 1e-4 then
                ox, oz = ax / angle, az / angle
            end
            mem.write("u32", body + FACES, math.floor((yaw0 + turn * math.min(t / flown * 2, 1)) / ROUND * WHOLE) % WHOLE)
            ed.lean(body, angle, ox, oz)
            local s, c = math.sin(angle), math.cos(angle)
            local x, z
            if t < flown then
                x, z = start.x + (hit.x - start.x) * (t / flown), start.z + (hit.z - start.z) * (t / flown)
            else
                x, z = from.x + way.x * along, from.z + way.z * along
                y += ed.groundAt(x, z) + THICK * math.abs(s) + MIDDLE * math.abs(c)
            end
            return vector.create(x + ox * s * MIDDLE, y - c * MIDDLE, z + oz * s * MIDDLE)
        end
        return throw
    end
end
