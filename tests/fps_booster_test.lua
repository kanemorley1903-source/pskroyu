-- FPS booster: the governor's rules on their own, then the client script
-- running in the fake FiveM with the frame and screen natives faked.
local H, root = ...
local T = H.T
local DIR = root .. '/fps_booster'
local KEY = 'fpsbooster:enabled'

-- every native the script writes; used to count what it touched
local RECORDED = {
    'SetPedDensityMultiplierThisFrame', 'SetVehicleDensityMultiplierThisFrame',
    'SetRandomVehicleDensityMultiplierThisFrame', 'SetParkedVehicleDensityMultiplierThisFrame',
    'SetScenarioPedDensityMultiplierThisFrame', 'SetPedPopulationBudget', 'SetVehiclePopulationBudget',
}

--------------------------------------------------------------------------
-- the governor, on its own (no natives involved)
--------------------------------------------------------------------------
local function loadGovernor()
    local G = setmetatable({}, { __index = _G })
    assert(loadfile(DIR .. '/client/governor.lua', 't', G))()
    return G.FpsGovernor
end
local Gov = loadGovernor()

local function govCfg(over)
    local c = {
        spikeMs = 80, spikeLimit = 3, windowMs = 5000, maxAvgMs = 200,
        minFps = 40, restoreFps = 55, minFrames = 30,
        cooldownMs = 5000, calmMs = 60000, maxLevel = 4,
    }
    for k, v in pairs(over or {}) do c[k] = v end
    return c
end

local function constant(ms) return function() return ms end end

-- feeds `frames` frames; frameAt(i) is the length of frame i in ms.
-- The governor is asked for a decision every 250 ms, as the real tick does.
local function run(gov, frames, frameAt)
    local changes, t, nextTick = {}, 0, 0
    for i = 1, frames do
        local ms = frameAt(i)
        gov:push(t, ms)
        t = t + ms
        if t >= nextTick then
            nextTick = t + 250
            local level = gov:evaluate(t)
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

H.test('governor: a single 4 s freeze does not step the game down', function()
    local gov = Gov.new(govCfg(), 0)
    local changes = run(gov, 3000, function(i) return i == 1500 and 4000 or 16.7 end)
    T.eq(#changes, 0, 'one spike, and its average is capped at maxAvgMs')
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

--------------------------------------------------------------------------
-- the client script in the fake FiveM
--------------------------------------------------------------------------
local function total(st)
    local n = 0
    for _, name in ipairs(RECORDED) do n = n + (st.count[name] or 0) end
    return n
end

-- loads the booster with its frame, screen and notification natives faked.
-- st.frame is the next frame's length in seconds (what GetFrameTime returns).
local function start(opts)
    opts = opts or {}
    local w = H.world()
    if opts.stored then w.kvp.fps_booster = { [KEY] = opts.stored } end
    local st = { frame = 0.016, fadedOut = false, paused = false, count = {}, last = {}, notes = {}, text = '' }
    local natives = {
        GetFrameTime = function() return st.frame end,
        IsScreenFadedOut = function() return st.fadedOut end,
        IsPauseMenuActive = function() return st.paused end,
        BeginTextCommandThefeedPost = function() st.text = '' end,
        AddTextComponentSubstringPlayerName = function(text) st.text = text end,
        EndTextCommandThefeedPostTicker = function() st.notes[#st.notes + 1] = st.text end,
    }
    for _, name in ipairs(RECORDED) do
        natives[name] = function(...)
            st.count[name] = (st.count[name] or 0) + 1
            st.last[name] = table.pack(...)
        end
    end
    local env = w:load(DIR, 'client', { src = 1, config = opts.config, natives = natives })
    return w, env, st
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
    w:seconds(7) -- first step comes one cooldown after switching on
    T.near(st.last.SetPedDensityMultiplierThisFrame[1], 0.7, 0.0001, 'level 2, not the level it was left on')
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

H.test('client: /fpsboost reports the level and the frame rate', function()
    local w, env, st = start()
    st.frame = 0.05
    w:seconds(12)
    env:command('fpsboost', nil, {})
    local note = st.notes[#st.notes]
    T.contains(note, 'level 3 of 4', 'two steps down by 12 s')
    T.contains(note, '45%', 'the traffic and pedestrian share at that level')
    T.contains(note, 'fps', 'the frame rate is shown')
end)
