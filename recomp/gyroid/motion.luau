-- How something another player carries moves here. Their console says where it is some 20 times a second, each time with
-- the time it was there; the words get here after a while that is never quite the same, so putting it where the last one
-- said gave steps, and guessing on from it gave bumps. Here they are kept with their times and played back evenly, as
-- far behind as nearly all of the last ones needed: on a curve through them, always in one piece.
-- No game code: used by items.luau, builds.luau, villagers.luau and presents.luau.
return function(ed)
    local WHOLE = 2 ^ 32 -- once round
    -- this port's own choices, in seconds: how much further behind than the fastest word at most; how fast that may
    -- change (a second); carried on past the last word at most; how fast a correction fades (1 / seconds)
    local MOST, CHANGE, PAST, FADE = 0.3, 0.15, 0.12, 10
    -- and behind the time most words (this part of them) needed: a little while the words come evenly (some 0.05 to
    -- 0.07 apart), more as soon as some go missing (the time between two, this many times, less this; within these two)
    local NEARLY, GAPS, LESS, LEAST_ROOM, MOST_ROOM = 0.8, 3, 0.2, 0.01, 0.08
    local LAGS = 30 -- words looked back at
    local SETTLE = 0.06 -- seconds it takes at least to where it is put down
    local START = 0.08 -- seconds before the first word it was still where it stood

    function ed.stamp() -- the time as it is told: ms in 16 bits
        return math.floor(os.clock() * 1000) % 0x10000
    end

    local function nearlyAll(times, part)
        local sorted = table.clone(times)
        table.sort(sorted)
        return sorted[math.ceil(#sorted * part)]
    end
    local function slope(a, b)
        local dt = b.t - a.t
        return (b.p - a.p) / dt, (b.yaw - a.yaw) / dt
    end
    local function even(a, b) -- the slope at a point between slopes a and b: none where it turns back
        return if a * b <= 0 then 0 else 2 * a * b / (a + b)
    end
    local function evenVector(a, b)
        return vector.create(even(a.x, b.x), even(a.y, b.y), even(a.z, b.z))
    end

    local function value(list, t) -- on the curve at time t -> where, how it is turned
        local n = #list
        if t <= list[1].t then
            return list[1].p, list[1].yaw
        end
        local last = list[n]
        if t >= last.t then
            if last.final or n < 2 then
                return last.p, last.yaw
            end
            local v = slope(list[n - 1], last)
            return last.p + v * math.min(t - last.t, PAST), last.yaw
        end
        local i = n - 1
        while list[i].t > t do
            i -= 1
        end
        local a, b = list[i], list[i + 1]
        local v, w = slope(a, b)
        local va, wa, vb, wb = v, w, v, w
        if i > 1 then
            local u, x = slope(list[i - 1], a)
            va, wa = evenVector(u, v), even(x, w)
        end
        if i + 1 < n then
            local u, x = slope(b, list[i + 2])
            vb, wb = evenVector(v, u), even(w, x)
        end
        local h = b.t - a.t
        local s = (t - a.t) / h
        local s2, s3 = s * s, s * s * s
        local h1, h2, h3, h4 = 2 * s3 - 3 * s2 + 1, s3 - 2 * s2 + s, 3 * s2 - 2 * s3, s3 - s2
        return a.p * h1 + va * (h2 * h) + b.p * h3 + vb * (h4 * h), a.yaw * h1 + wa * h2 * h + b.yaw * h3 + wb * h4 * h
    end

    -- A track: from where it stands (and how it is turned) now
    function ed.newTrack(p, yaw)
        local list, lags, gaps = {}, {}, {}
        local behind, wanted = 0, 0 -- how far behind their time (with the difference of the two clocks) it is played
        local played, asked = -math.huge, 0
        local offP, offYaw = vector.zero, 0 -- the correction still fading
        local track = {}

        -- where it was at their time `stamp`; final: put down there
        function track.add(stamp, at, turn, final)
            local now = os.clock()
            local t = stamp / 1000
            local last = list[#list]
            local beforeP, beforeYaw = p, yaw
            if last then
                beforeP, beforeYaw = value(list, played)
                t = last.t + ((stamp - last.stamp + 0x8000) % 0x10000 - 0x8000) / 1000
                turn = last.yaw + ((turn - last.yaw + WHOLE / 2) % WHOLE - WHOLE / 2)
                if last.final then
                    if t <= last.t then
                        return
                    end
                    last.final = nil -- (picked up again)
                end
            else
                turn = yaw + ((turn - yaw + WHOLE / 2) % WHOLE - WHOLE / 2)
                list[1] = { t = t - START, stamp = (stamp - START * 1000) % 0x10000, p = p, yaw = yaw }
            end
            table.insert(lags, now - t)
            if #lags > LAGS then
                table.remove(lags, 1)
            end
            if last and t > last.t then
                table.insert(gaps, t - last.t)
                if #gaps > LAGS then
                    table.remove(gaps, 1)
                end
            end
            local room = math.clamp((if #gaps > 0 then nearlyAll(gaps, NEARLY) else 0) * GAPS - LESS, LEAST_ROOM, MOST_ROOM)
            wanted = math.min(nearlyAll(lags, NEARLY) + room, math.min(table.unpack(lags)) + MOST)
            if not last then
                behind, played, asked = wanted, now - wanted, now
            end
            if t <= played and not final then
                return -- (too late to be of use)
            end
            local i = #list
            while i > 0 and list[i].t > t do
                i -= 1
            end
            if final then -- (nothing comes after it)
                t = math.max(t, played + SETTLE, list[#list].t)
                i = #list
            end
            local one = { t = t, stamp = stamp, p = at, yaw = turn, final = final or nil }
            if i > 0 and one.t - list[i].t < 0.001 then
                list[i] = one
            else
                table.insert(list, i + 1, one)
            end
            local afterP, afterYaw = value(list, played)
            offP += beforeP - afterP
            offYaw += beforeYaw - afterYaw
        end

        -- now -> where, how it is turned (0 to 2^32), whether it has come to where it was put down
        function track.now()
            local now = os.clock()
            if #list == 0 then
                return p, yaw % WHOLE, false
            end
            local dt = math.clamp(now - asked, 0, 0.25)
            asked = now
            behind += math.clamp(wanted - behind, -CHANGE * dt, CHANGE * dt)
            played = math.max(played, now - behind)
            while list[3] and list[3].t < played do
                table.remove(list, 1)
            end
            local k = math.exp(-FADE * dt)
            offP *= k
            offYaw *= k
            local at, turn = value(list, played)
            local last = list[#list]
            local there = last.final == true and played >= last.t and vector.magnitude(offP) < 0.3
            if there then
                offP, offYaw = vector.zero, 0
            end
            return at + offP, (turn + offYaw) % WHOLE, there
        end

        function track.behind() -- seconds between the slowest and the fastest word, and how many
            local least, most = math.huge, -math.huge
            for _, lag in lags do
                least, most = math.min(least, lag), math.max(most, lag)
            end
            return if #lags > 0 then most - least else 0, #lags
        end
        return track
    end
end
