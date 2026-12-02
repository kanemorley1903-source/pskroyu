-- FPS booster: the governor and the probe on their own, then the client and
-- server scripts running in the fake FiveM with the natives faked.
local H, root = ...
local T = H.T
local DIR = root .. '/fps_booster'
local KEY = 'fpsbooster:enabled'

-- every native the client writes; used to count what it touched
local RECORDED = {
    'SetPedDensityMultiplierThisFrame', 'SetVehicleDensityMultiplierThisFrame',
    'SetRandomVehicleDensityMultiplierThisFrame', 'SetParkedVehicleDensityMultiplierThisFrame',
    'SetScenarioPedDensityMultiplierThisFrame', 'SetPedPopulationBudget', 'SetVehiclePopulationBudget',
}

--------------------------------------------------------------------------
-- the modules on their own (no natives involved)
--------------------------------------------------------------------------
local function loadModule(file, field)
    local G = setmetatable({}, { __index = _G })
    assert(loadfile(DIR .. '/client/' .. file, 't', G))()
    return G[field]
end
local Gov = loadModule('governor.lua', 'FpsGovernor')
local Probe = loadModule('probe.lua', 'FpsProbe')

local function govCfg(over)
    local c = {
        spikeMs = 80, spikeLimit = 3, warnSpikes = 2, slowMs = 25, slowShare = 0.20,
        windowMs = 5000, maxAvgMs = 200,
        minFps = 40, restoreFps = 55, minFrames = 30,
        cooldownMs = 5000, calmMs = 60000, warnMs = 5000,
        hardMs = 150, probationMs = 60000, maxCalmMs = 600000,
        probeStepsDown = false, maxLevel = 4,
    }
    for k, v in pairs(over or {}) do c[k] = v end
    return c
end

local function constant(ms) return function() return ms end end

-- feeds `frames` frames; frameAt(i) is the length of frame i in ms and
-- probeAt(t) the probe state at time t. The governor is asked for a decision
-- every 250 ms, as the real tick does.
local function run(gov, frames, frameAt, probeAt)
    local changes, t, nextTick = {}, 0, 0
    for i = 1, frames do
        local ms = frameAt(i)
        gov:push(t, ms)
        t = t + ms
        if t >= nextTick then
            nextTick = t + 250
            local level = gov:evaluate(t, probeAt and probeAt(t) or nil)
            if level then changes[#changes + 1] = { at = t, level = level } end
        end
    end
    return changes
end

H.test('governor: steady 60 fps never changes level', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 7500, constant(16.7))
    T.eq(#changes, 0, 'no change at all')
    T.eq(gov.level, 1, 'still full density')
end)

H.test('governor: three spikes in five seconds step down one level', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 1800, function(i)
        return (i == 600 or i == 700 or i == 800) and 120 or 16.7
    end)
    T.eq(#changes, 1, 'exactly one change in 30 s')
    T.eq(changes[1] and changes[1].level, 2, 'stepped to level 2')
    T.ok(changes[1] and changes[1].at >= 13000 and changes[1].at <= 14000, 'right after the third spike')
end)

H.test('governor: spikes older than the window do not count', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 1200, function(i)
        return (i == 100 or i == 200 or i == 1000) and 120 or 16.7
    end)
    T.eq(#changes, 0, 'two early spikes have left the window when the third arrives')
end)


H.test('governor: a single 4 s freeze steps the game down once', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 3000, function(i) return i == 1500 and 4000 or 16.7 end)
    T.eq(#changes, 1, 'one step: the freeze is struggling, and leaves the window after the step')
    T.eq(changes[1] and changes[1].level, 2, 'to level 2')
end)

H.test('governor: sustained slow frames step down to the lowest level, one cooldown apart', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 3000, constant(40)) -- 25 fps
    T.eq(#changes, 3, 'levels 2, 3 and 4, then nothing more')
    T.eq(changes[1] and changes[1].level, 2, 'first step')
    T.eq(changes[2] and changes[2].level, 3, 'second step')
    T.eq(changes[3] and changes[3].level, 4, 'third step')
    T.eq(gov.level, 4, 'stops at the lowest level')
    for i = 2, #changes do
        T.ok(changes[i].at - changes[i - 1].at >= 5000, 'at least cooldownMs between changes')
    end
end)

H.test('governor: calm steps back up one level, and only after calmMs', function()
    -- 3.5 s of 25 fps, then 60 fps. The first step waits one cooldown (5 s) from
    -- the start, and at that point the slow frames still dominate the window.
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 4200, function(i) return i <= 88 and 40 or 16.7 end)
    T.eq(#changes, 2, 'down to level 2, then back to level 1')
    T.eq(changes[1] and changes[1].level, 2, 'stepped down first')
    T.eq(changes[1] and changes[1].at >= 5000 and changes[1].at <= 5500, true, 'at the end of the first cooldown')
    T.eq(changes[2] and changes[2].level, 1, 'stepped back up')
    T.ok(changes[2] and changes[2].at >= 65000 and changes[2].at <= 70000, 'a minute of calm after the first step')
end)

H.test('governor: a warning that lasts warnMs steps down, though no frame is struggling', function()
    -- 30% of frames at 26 ms: below 40 fps in those frames, but the average is about 51 fps
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 400, function(i) return (i % 10) < 3 and 26 or 16.7 end)
    T.eq(#changes, 1, 'one step in about 7 s')
    T.eq(changes[1] and changes[1].level, 2, 'stepped to level 2')
    T.ok(changes[1] and changes[1].at >= 5000 and changes[1].at <= 6000, 'after warnMs and the first cooldown')
end)

H.test('governor: a warning that clears before warnMs does not step down', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 1200, function(i) return i <= 40 and 26 or 16.7 end)
    T.eq(#changes, 0, 'about one second of slow frames is over before the warning lasts warnMs')
end)

H.test('governor: a network or server struggle holds the level and does not step down', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 1200, constant(16.7), constant('struggling'))
    T.eq(#changes, 0, 'probe struggling, frames fine: nothing steps down')
end)

H.test('governor: a probe warning holds the level, so calm frames do not step back up', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 4200, function(i) return i <= 88 and 40 or 16.7 end, constant('warning'))
    T.eq(#changes, 1, 'only the step down: the warning blocks the step back up')
    T.eq(gov.level, 2, 'still at level 2')
end)

H.test('governor: with probeStepsDown, a sustained probe warning steps down', function()
    local gov = Gov.new(govCfg({ probeStepsDown = true }), 0)
    local changes = run(gov, 400, constant(16.7), constant('warning'))
    T.eq(#changes, 1, 'one step')
    T.ok(changes[1] and changes[1].at >= 5000 and changes[1].at <= 6000, 'after warnMs and the first cooldown')
end)

H.test('governor: too few frames means no decision', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 10, constant(200))
    T.eq(#changes, 0, 'fewer than minFrames frames in the window')
end)

H.test('governor: zero, negative and NaN frame times are ignored', function()
    local gov = Gov.new(govCfg(), 0)
    gov:push(0, 0)
    gov:push(1, -5)
    gov:push(2, 0 / 0)
    gov:push(3, 'x')
    T.eq(gov:stats(3).frames, 0, 'none of them recorded')
    gov:push(4, 16.7)
    T.eq(gov:stats(4).frames, 1, 'a real frame still counts')
end)


-- a script of phases for the governor: { seconds, frameMs, probe }
local function play(gov, phases)
    local t, nextTick, changes = 0, 0, {}
    for _, ph in ipairs(phases) do
        local stop = t + ph.seconds * 1000
        while t < stop do
            gov:push(t, ph.frameMs)
            t = t + ph.frameMs
            if t >= nextTick then
                nextTick = t + 250
                local level = gov:evaluate(t, ph.probe)
                if level then changes[#changes + 1] = { at = t, level = level } end
            end
        end
    end
    return changes, t
end

H.test('governor: a single hard freeze steps down at once, and only once', function()
    local gov = Gov.new(govCfg({ windowMs = 2000, cooldownMs = 1000 }), 0)
    local changes = play(gov, {
        { seconds = 5, frameMs = 16.7 },
        { seconds = 0.6, frameMs = 600 }, -- one 600 ms frame
        { seconds = 10, frameMs = 16.7 },
    })
    T.eq(#changes, 1, 'one step: the freeze leaves the window right after it')
    T.eq(changes[1] and changes[1].level, 2, 'to level 2')
    T.ok(changes[1] and changes[1].at >= 5000 and changes[1].at <= 5800, 'at the first decision after the freeze')
end)

H.test('governor: sustained struggling steps down about once a second, reaching the lowest level within 5 s', function()
    local gov = Gov.new(govCfg({ windowMs = 2000, cooldownMs = 1000 }), 0)
    local changes = play(gov, { { seconds = 6, frameMs = 40 } })
    T.eq(#changes, 3, 'levels 2, 3 and 4')
    T.ok(changes[3] and changes[3].at <= 5000, 'the lowest level within 5 s')
    T.eq(gov.level, 4, 'and it stays there while the struggle lasts')
end)

H.test('governor: a relapse soon after a step up doubles the calm needed before the next one', function()
    local cfg = govCfg({
        windowMs = 2000, cooldownMs = 1000, calmMs = 10000,
        probationMs = 20000, maxCalmMs = 80000, probeStepsDown = true,
    })
    local gov = Gov.new(cfg, 0)
    local changes = play(gov, {
        { seconds = 1.5, frameMs = 40 },                          -- struggle: down to level 2
        { seconds = 20, frameMs = 16.7 },                         -- calm: back up after 10 s
        { seconds = 3, frameMs = 16.7, probe = 'struggling' },    -- relapse 8 s after the step up
        { seconds = 60, frameMs = 16.7 },                         -- calm again
    })
    T.ok(changes[2] and changes[2].level == 1 and changes[2].at >= 11000 and changes[2].at <= 14000,
        'the first step back up waits the normal 10 s of calm')
    local prev, upAfter = 1, nil
    for _, c in ipairs(changes) do
        if c.at > 21000 and c.level < prev and not upAfter then upAfter = c.at end
        prev = c.level
    end
    T.ok(upAfter ~= nil and upAfter >= 42000 and upAfter <= 46000,
        'after the relapse it waits about 20 s of calm before stepping up (at ' .. tostring(upAfter) .. ')')
end)

H.test('governor: lag events count each time the game goes from fine into trouble', function()
    local gov = Gov.new(govCfg({ windowMs = 2000, cooldownMs = 1000 }), 0)
    play(gov, {
        { seconds = 3, frameMs = 40 },
        { seconds = 6, frameMs = 16.7 },
        { seconds = 3, frameMs = 40 },
    })
    T.eq(gov.events, 2, 'two lag events, not one per tick')
end)

H.test('governor: the density ramp moves towards its target without overshooting', function()
    T.near(Gov.approach(1.0, 0.2, 0.1), 0.9, 1e-9, 'one step down')
    T.near(Gov.approach(0.95, 0.2, 0.1), 0.85, 1e-9, 'one step down from a closer start')
    T.near(Gov.approach(0.25, 0.2, 0.1), 0.2, 1e-9, 'never past the target')
    T.near(Gov.approach(0.2, 1.0, 0.05), 0.25, 1e-9, 'up is slower than down')
    T.near(Gov.approach(0.5, 0.5, 0.1), 0.5, 1e-9, 'already there')
    T.near(Gov.approach(0.9, 1.0, 0.2), 1.0, 1e-9, 'never past the target going up')
end)

--------------------------------------------------------------------------
-- the probe on its own
--------------------------------------------------------------------------
local function probeCfg(over)
    local c = {
        timeoutMs = 3000, windowMs = 15000, minSamples = 5,
        jitterWarn = 30, jitterStruggle = 80, rttWarn = 180, rttStruggle = 350,
        lossWarn = 0.10, lossStruggle = 0.30, serverWarn = 40, serverStruggle = 100,
    }
    for k, v in pairs(over or {}) do c[k] = v end
    return c
end

-- one probe a second for `count` seconds. rttAt(i) is the round trip of probe i
-- (nil = never answered), lagAt(i) the server lag it is answered with.
local function probeRun(p, count, rttAt, lagAt)
    local t = 0
    for i = 1, count do
        local nonce = p:send(t)
        local rtt = rttAt(i)
        if rtt then p:reply(t + rtt, nonce, lagAt and lagAt(i) or 0) end
        t = t + 1000
        p:expire(t)
    end
    p:expire(t + 3000) -- anything still waiting has timed out
    return t + 3000
end

H.test('probe: nothing is judged before the server has answered', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 10, constant(nil))
    local state, d = p:state(now)
    T.eq(state, nil, 'no state')
    T.eq(d.answered, false, 'the server has not answered')
    T.eq(d.samples, 0, 'silence is not counted as loss before the first answer')
end)

H.test('probe: steady round trips are calm', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 10, constant(40))
    local state, d = p:state(now)
    T.eq(state, 'calm', 'calm')
    T.near(d.rtt, 40, 0.001, 'round trip')
    T.near(d.jitter, 0, 0.001, 'no jitter')
    T.near(d.loss, 0, 0.001, 'no loss')
end)

H.test('probe: round trips over rttWarn are a network warning', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 10, constant(200))
    local state, d = p:state(now)
    T.eq(state, 'warning', 'warning')
    T.eq(d.networkState, 'warning', 'the network is the problem')
    T.eq(d.serverState, 'calm', 'the server is not')
end)

H.test('probe: jitter alone can be a struggle', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 10, function(i) return i % 2 == 0 and 40 or 160 end)
    local state, d = p:state(now)
    T.near(d.rtt, 100, 0.001, 'the average round trip is fine')
    T.eq(d.networkState, 'struggling', 'but it jumps by 120 ms each time')
    T.eq(state, 'struggling', 'so the probe struggles')
end)

H.test('probe: unanswered probes count as loss', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 10, function(i) return i <= 5 and 40 or nil end)
    local state, d = p:state(now)
    T.near(d.loss, 0.5, 0.001, 'half the probes were lost')
    T.eq(state, 'struggling', 'loss over 30% is a struggle')
end)

H.test('probe: server loop lag is reported on its own', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 10, constant(40), constant(60))
    local state, d = p:state(now)
    T.eq(state, 'warning', 'server lag over serverWarn')
    T.eq(d.serverLag, 60, 'the worst lag is reported')
    T.eq(d.serverState, 'warning', 'the server is the problem')
    T.eq(d.networkState, 'calm', 'the network is not')
end)

H.test('probe: the worst server lag in the window is the one judged', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 10, constant(40), function(i) return i == 3 and 120 or 0 end)
    local state, d = p:state(now)
    T.eq(d.serverLag, 120, 'one bad answer is still seen')
    T.eq(state, 'struggling', 'and it is a struggle')
end)

H.test('probe: a reply to an unknown or repeated nonce is ignored', function()
    local p = Probe.new(probeCfg())
    local nonce = p:send(0)
    p:reply(40, nonce, 0)
    p:reply(50, nonce, 0) -- repeat
    p:reply(60, 99, 0) -- never sent
    local _, d = p:state(100)
    T.eq(d.samples, 1, 'only the first answer counts')
end)

H.test('probe: server lag is clamped, and NaN counts as no lag', function()
    local p = Probe.new(probeCfg())
    local now = probeRun(p, 6, constant(40), function(i) return i == 1 and 1e9 or 0 / 0 end)
    local _, d = p:state(now)
    T.eq(d.serverLag, 10000, 'a huge value is clamped to the sane maximum')
    local q = Probe.new(probeCfg())
    local later = probeRun(q, 6, constant(40), constant(0 / 0))
    local _, dq = q:state(later)
    T.eq(dq.serverLag, 0, 'NaN is treated as no lag')
end)

H.test('probe: losses outside the window do not count', function()
    local p = Probe.new(probeCfg())
    local nonce = p:send(0)
    p:reply(40, nonce, 0)
    for t = 1000, 5000, 1000 do -- five losses long before the window
        p:send(t)
        p:expire(t + 3000)
    end
    local t = 30000
    for _ = 1, 20 do
        local n = p:send(t)
        p:reply(t + 40, n, 0)
        p:expire(t + 1000)
        t = t + 1000
    end
    local state, d = p:state(t + 1000)
    T.eq(d.loss, 0, 'the old losses have left the window')
    T.eq(state, 'calm', 'calm again')
end)

--------------------------------------------------------------------------
-- the client and server scripts in the fake FiveM
--------------------------------------------------------------------------
local function total(st)
    local n = 0
    for _, name in ipairs(RECORDED) do n = n + (st.count[name] or 0) end
    return n
end

local function serverNatives(st)
    return {
        -- the server's loop sleeps `serverStall` ms longer than asked
        Wait = function(ms) return coroutine.yield(ms + st.serverStall) end,
        -- a reply goes out after `latency`, and is dropped while dropReplies is set
        TriggerClientEvent = function(name, target, ...)
            local args = table.pack(...)
            st.sent[#st.sent + 1] = { name = name, target = target, args = args }
            st.world:spawn(function()
                local client = st.world.clients[target]
                if client and not (st.dropReplies and name == 'fps_booster:probeReply') then
                    client:dispatch(name, nil, table.unpack(args, 1, args.n))
                end
            end, st.latency)
        end,
    }
end

-- loads the booster: the server half (unless opts.noServer) and the client.
-- st.frame is the next frame's length in seconds (what GetFrameTime returns).
local function start(opts)
    opts = opts or {}
    local w = H.world()
    if opts.stored then w.kvp.fps_booster = { [KEY] = opts.stored } end
    local st = {
        world = w, frame = 0.016, fadedOut = false, paused = false,
        latency = opts.latency or 0, dropReplies = false, serverStall = 0,
        count = {}, last = {}, notes = {}, text = '', sent = {}, densities = {},
    }
    local clientNatives = {
        GetFrameTime = function() return st.frame end,
        -- a frame takes as long as its reported frame time, so the clock matches it
        Wait = function(ms)
            if ms == 0 then return coroutine.yield(st.frame * 1000) end
            return coroutine.yield(ms)
        end,
        IsScreenFadedOut = function() return st.fadedOut end,
        IsPauseMenuActive = function() return st.paused end,
        BeginTextCommandThefeedPost = function() st.text = '' end,
        AddTextComponentSubstringPlayerName = function(text) st.text = text end,
        EndTextCommandThefeedPostTicker = function() st.notes[#st.notes + 1] = st.text end,
        -- the probe travels to the server after `latency`
        TriggerServerEvent = function(name, ...)
            local args = table.pack(...)
            w:spawn(function()
                for _, server in ipairs(w.envs.server) do server:dispatch(name, 1, table.unpack(args, 1, args.n)) end
            end, st.latency)
        end,
    }
    for _, name in ipairs(RECORDED) do
        clientNatives[name] = function(...)
            st.count[name] = (st.count[name] or 0) + 1
            st.last[name] = table.pack(...)
            if name == 'SetPedDensityMultiplierThisFrame' then st.densities[#st.densities + 1] = (...) end
        end
    end
    local server
    if not opts.noServer then
        server = w:load(DIR, 'server', { config = opts.config, natives = serverNatives(st) })
    end
    local env = w:load(DIR, 'client', { src = 1, config = opts.config, natives = clientNatives })
    return w, env, st, server
end

-- a world with only the server half, for probes sent by hand
local function serverOnly(st)
    local w = H.world()
    st = st or { latency = 0, dropReplies = false, serverStall = 0, sent = {} }
    st.world = w
    local server = w:load(DIR, 'server', { natives = serverNatives(st) })
    return w, server, st
end

-- one short stutter: 1.6 s of 50 ms frames (one step down), then normal frames
local function stressOnce(w, st)
    st.frame = 0.05
    w:advance(1600)
    st.frame = 0.016
    w:advance(1000)
end

local function repliesTo(st, src)
    local list = {}
    for _, ev in ipairs(st.sent) do
        if ev.name == 'fps_booster:probeReply' and (src == nil or ev.target == src) then list[#list + 1] = ev end
    end
    return list
end

H.test('client: normal frames leave the game alone', function()
    local w, _, st = start()
    w:seconds(20)
    T.eq(total(st), 0, 'no density or budget native was called at full quality')
end)

H.test('client: a struggling game steps traffic and pedestrians down to the lowest level', function()
    local w, _, st = start()
    st.frame = 0.05 -- 50 ms frames, 20 fps
    w:seconds(25)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.2, 0.0001, 'pedestrian density at the lowest level')
    T.near(st.last.SetVehicleDensityMultiplierThisFrame[1], 0.2, 0.0001, 'traffic density at the lowest level')
    T.near(st.last.SetRandomVehicleDensityMultiplierThisFrame[1], 0.2, 0.0001, 'random traffic at the lowest level')
    T.near(st.last.SetParkedVehicleDensityMultiplierThisFrame[1], 0.2, 0.0001, 'parked cars at the lowest level')
    T.near(st.last.SetScenarioPedDensityMultiplierThisFrame[1], 0.2, 0.0001, 'scenario peds at the lowest level')
    T.near(st.last.SetScenarioPedDensityMultiplierThisFrame[2], 0.2, 0.0001, 'both scenario values')
    T.eq(st.last.SetPedPopulationBudget[1], 1, 'lowest pedestrian budget')
    T.eq(st.last.SetVehiclePopulationBudget[1], 1, 'lowest vehicle budget')
end)

H.test('client: fades and the pause menu are not judged as stress', function()
    local w, _, st = start()
    st.fadedOut = true
    st.frame = 0.2 -- loading-screen frames
    w:seconds(10)
    st.fadedOut = false
    st.frame = 0.016
    w:seconds(4) -- past the grace period
    T.eq(total(st), 0, 'loading-screen frames did not count')
    st.paused = true
    st.frame = 0.2
    w:seconds(10)
    st.paused = false
    st.frame = 0.016
    T.eq(total(st), 0, 'pause-menu frames did not count')
end)

H.test('client: /fpsboost off restores the population budget and stops touching the game', function()
    local w, env, st = start()
    st.frame = 0.05
    w:seconds(25)
    T.eq(st.last.SetPedPopulationBudget[1], 1, 'precondition: budget lowered')
    env:command('fpsboost', nil, { 'off' })
    T.eq(st.last.SetPedPopulationBudget[1], 3, 'pedestrian budget back to the default')
    T.eq(st.last.SetVehiclePopulationBudget[1], 3, 'vehicle budget back to the default')
    local before = total(st)
    w:seconds(5)
    T.eq(total(st), before, 'no more density or budget calls while off')
    T.eq(w.kvp.fps_booster[KEY], '0', 'the choice is remembered on this machine')
    T.contains(st.notes[#st.notes], 'off', 'the status says off')
end)


H.test('client: /fpsboost on starts again from full density', function()
    local w, env, st = start({ stored = '0' })
    st.frame = 0.05
    w:seconds(25)
    T.eq(total(st), 0, 'a stored off choice keeps it off')
    env:command('fpsboost', nil, { 'on' })
    T.eq(w.kvp.fps_booster[KEY], '1', 'the on choice is remembered')
    stressOnce(w, st)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'one step from full density: level 2, not the level it was left on')
    T.contains(st.notes[#st.notes], 'on', 'the status says on')
end)

H.test('client: a booster that is off in the config starts off', function()
    local w, env, st = start({ config = function(C) C.Enabled = false end })
    st.frame = 0.05
    w:seconds(20)
    T.eq(total(st), 0, 'nothing happens while off')
    env:command('fpsboost', nil, {})
    T.contains(st.notes[#st.notes], 'off', 'the status says off')
end)

H.test('client: an empty level list keeps the booster off without errors', function()
    local w, env, st = start({ config = function(C) C.Levels = {} end })
    st.frame = 0.05
    w:seconds(10)
    env:command('fpsboost', nil, { 'on' })
    w:seconds(10)
    T.eq(total(st), 0, 'nothing to step between, so nothing is written')
end)

H.test('client: stopping the resource gives the population budget back', function()
    local w, env, st = start()
    st.frame = 0.05
    w:seconds(25)
    T.eq(st.last.SetPedPopulationBudget[1], 1, 'precondition: budget lowered')
    env:dispatch('onResourceStop', nil, 'some_other_resource')
    T.eq(st.last.SetPedPopulationBudget[1], 1, 'another resource stopping changes nothing here')
    env:dispatch('onResourceStop', nil, 'fps_booster')
    T.eq(st.last.SetPedPopulationBudget[1], 3, 'pedestrian budget restored when this resource stops')
    T.eq(st.last.SetVehiclePopulationBudget[1], 3, 'vehicle budget restored too')
end)


H.test('client: a single hitch steps the booster down once, at once', function()
    local w, _, st = start()
    w:seconds(5)
    st.frame = 0.4 -- one 400 ms freeze
    w:advance(400)
    st.frame = 0.016
    w:seconds(6)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'one step to level 2, and no more')
end)

H.test('client: switching off during a drop and back on writes no stale density', function()
    local w, env, st = start()
    st.frame = 0.05
    w:seconds(25) -- level 4, density 0.2
    env:command('fpsboost', nil, { 'off' })
    local before = #st.densities
    env:command('fpsboost', nil, { 'on' })
    st.frame = 0.016
    w:seconds(1)
    T.eq(#st.densities - before, 0, 'back at full density nothing is written, so 0.2 is not carried over')
end)

H.test('client: density eases back up slowly after the calm', function()
    local w, _, st = start()
    stressOnce(w, st)
    w:seconds(75) -- calm for 60 s, then the step back up
    local maxUp = 0
    for i = 2, #st.densities do
        local diff = st.densities[i] - st.densities[i - 1]
        if diff > maxUp then maxUp = diff end
    end
    T.ok(maxUp > 0, 'it did step back up')
    T.ok(maxUp <= 0.001, 'and no faster than upPerSecond (largest step ' .. tostring(maxUp) .. ')')
    T.ok(st.densities[#st.densities] > 0.99, 'and it got back to full density')
end)

H.test('client: the density eases between levels instead of jumping', function()
    local w, _, st = start()
    st.frame = 0.05
    w:seconds(2)
    st.frame = 0.016
    w:seconds(3)
    local first = st.densities[1]
    T.ok(first ~= nil and first > 0.95, 'the first value after the step is close to full density, not 0.7')
    for i = 2, #st.densities do
        T.ok(st.densities[i] <= st.densities[i - 1] + 1e-9, 'it only goes down while stepping down')
    end
    T.near(st.densities[#st.densities], 0.7, 0.0001, 'and it lands on the level')
end)

H.test('client: /fpsboost reports the level, the frame rate and each signal', function()
    local w, env, st = start()
    st.frame = 0.05
    w:seconds(12)
    env:command('fpsboost', nil, {})
    local note = st.notes[#st.notes]
    T.contains(note, 'level 4 of 4', 'the lowest level within a few seconds of struggling')
    T.contains(note, '20%', 'the traffic and pedestrian share at that level')
    T.contains(note, 'fps', 'the frame rate is shown')
    T.contains(note, 'Network: calm', 'the network is judged')
    T.contains(note, 'Server: calm', 'the server is judged')
    T.contains(note, 'Lag events since on: 1', 'one lag event, counted once')
end)

H.test('client: with no server resource, the network and server stay waiting and nothing is judged', function()
    local w, env, st = start({ noServer = true })
    st.frame = 0.016
    w:seconds(20)
    env:command('fpsboost', nil, {})
    local note = st.notes[#st.notes]
    T.contains(note, 'Network: waiting', 'no answer, so no verdict')
    T.contains(note, 'Server: waiting', 'the server is not judged either')
    T.eq(total(st), 0, 'nothing was written')
end)


H.test('client: a laggy connection holds the level instead of stepping back up', function()
    -- round trip 200 ms: over rttWarn (180), under rttStruggle (350)
    local w, env, st = start({ latency = 100 })
    stressOnce(w, st)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'level 2 from the frames')
    w:seconds(70)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'still level 2: the network warning holds it')
    env:command('fpsboost', nil, {})
    T.contains(st.notes[#st.notes], 'Network: warning', 'and the status says why')
end)


H.test('client: with stepDown, the same laggy connection steps the level down', function()
    local w, env, st = start({ latency = 100, config = function(C) C.Probe.stepDown = true end })
    w:advance(7000)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'a sustained network warning steps down once')
    env:command('fpsboost', nil, {})
    T.contains(st.notes[#st.notes], 'Network: warning', 'reported too')
end)


H.test('client: a stalled server holds the level, and the status names the server', function()
    local w, env, st = start()
    stressOnce(w, st)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'level 2 from the frames')
    st.serverStall = 60 -- the server's loop now runs 60 ms late: over serverWarn (40)
    w:seconds(70)
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'still level 2')
    env:command('fpsboost', nil, {})
    T.contains(st.notes[#st.notes], 'Server: warning', 'the server is named')
end)

H.test('client: lost replies after the first answer are a network struggle, and the status says so', function()
    local w, env, st, server = start()
    st.frame = 0.016
    w:seconds(7)
    st.dropReplies = true
    w:seconds(20)
    env:command('fpsboost', nil, {})
    T.contains(st.notes[#st.notes], 'Network: struggling', 'every probe is lost now')
    T.contains(st.notes[#st.notes], 'level 1 of 4', 'the level does not change on a network struggle alone')
    T.ok(server ~= nil, 'the server half was running')
end)

H.test('server: the probe is answered with the server loop lag', function()
    local w, server, st = serverOnly()
    st.serverStall = 150
    w:seconds(2)
    server:fire('fps_booster:probe', 1, 1)
    local reply = repliesTo(st, 1)[1]
    T.ok(reply ~= nil, 'answered')
    T.eq(reply and reply.args[1], 1, 'the nonce is echoed')
    T.ok(reply and reply.args[2] >= 150, 'with the loop lag (' .. tostring(reply and reply.args[2]) .. ' ms)')
end)

H.test('server: probes are answered at most maxProbesPerSecond per player', function()
    local w, server, st = serverOnly()
    w:seconds(1)
    for n = 1, 6 do server:fire('fps_booster:probe', 1, n) end
    T.eq(#repliesTo(st, 1), 2, 'two answers out of six in the same second')
    w:seconds(1)
    server:fire('fps_booster:probe', 1, 99)
    T.eq(#repliesTo(st, 1), 3, 'answered again in the next second')
end)

H.test('server: a probe with a bad nonce gets no answer', function()
    local w, server, st = serverOnly()
    w:seconds(1)
    server:fire('fps_booster:probe', 1, 'abc')
    server:fire('fps_booster:probe', 1, -1)
    server:fire('fps_booster:probe', 1, 1.5)
    server:fire('fps_booster:probe', 1)
    T.eq(#repliesTo(st, 1), 0, 'none of them answered')
end)
