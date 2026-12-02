-- FPS booster, client side.
--
-- Every frame it records how long the frame took. Every tick it reads three
-- things (frames here, network and server from the probe) and the governor
-- decides whether to move the level. A lower level makes the game spawn fewer
-- random pedestrians, traffic and parked cars. Nothing here touches other
-- players, their rendering, or what anyone can see.

local RESOURCE = GetCurrentResourceName()
local KVP_KEY = 'fpsbooster:enabled'
local DEFAULT_BUDGET = Config.DefaultBudget

local function clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

-- the levels from config, forced into the range the natives accept
local levels = {}
for i, level in ipairs(Config.Levels or {}) do
    levels[i] = {
        density = clamp(tonumber(level.density) or 1.0, 0.0, 1.0),
        budget = clamp(math.floor(tonumber(level.budget) or DEFAULT_BUDGET), 0, 3),
    }
end

local enabled = Config.Enabled ~= false
do
    local stored = GetResourceKvpString(KVP_KEY)
    if stored == '1' then
        enabled = true
    elseif stored == '0' then
        enabled = false
    end
end
if #levels == 0 then
    enabled = false
    print(('^1[%s]^7 Config.Levels is empty, the booster stays off'):format(RESOURCE))
end

local function governorConfig()
    return {
        spikeMs = Config.Spikes.frameMs,
        spikeLimit = Config.Spikes.limit,
        warnSpikes = Config.Spikes.warnSpikes,
        slowMs = Config.Spikes.slowMs,
        slowShare = Config.Spikes.slowShare,
        windowMs = Config.Spikes.windowMs,
        maxAvgMs = Config.Spikes.maxAvgMs,
        minFps = Config.Stress.minFps,
        restoreFps = Config.Stress.restoreFps,
        minFrames = Config.Stress.minFrames,
        hardMs = Config.Spikes.hardMs,
        cooldownMs = Config.Stress.cooldownMs,
        calmMs = Config.Stress.calmMs,
        warnMs = Config.Stress.warnMs,
        probationMs = Config.Stress.backoff.probationMs,
        maxCalmMs = Config.Stress.backoff.maxCalmMs,
        probeStepsDown = Config.Probe.stepDown,
        maxLevel = #levels,
    }
end

local function probeConfig()
    local p = Config.Probe
    return {
        timeoutMs = p.timeoutMs,
        windowMs = p.windowMs,
        minSamples = p.minSamples,
        jitterWarn = p.jitterWarnMs,
        jitterStruggle = p.jitterStruggleMs,
        rttWarn = p.rttWarnMs,
        rttStruggle = p.rttStruggleMs,
        lossWarn = p.lossWarn,
        lossStruggle = p.lossStruggle,
        serverWarn = p.serverWarnMs,
        serverStruggle = p.serverStruggleMs,
    }
end

local governor = FpsGovernor.new(governorConfig(), GetGameTimer())
local probe = FpsProbe.new(probeConfig())
local busyUntil = 0
local shownDensity = 1.0 -- the density applied this frame; eases towards the level's density
local appliedBudget = DEFAULT_BUDGET
local nextProbeAt = 0

--------------------------------------------------------------------------
-- natives
--------------------------------------------------------------------------
local function applyDensity(d)
    -- at full density the natives are left alone, so nothing else is overwritten
    if d >= 1.0 then return end
    SetPedDensityMultiplierThisFrame(d)
    SetVehicleDensityMultiplierThisFrame(d)
    SetRandomVehicleDensityMultiplierThisFrame(d)
    SetParkedVehicleDensityMultiplierThisFrame(d)
    SetScenarioPedDensityMultiplierThisFrame(d, d)
end

local function applyBudget(budget)
    if budget == appliedBudget then return end
    SetPedPopulationBudget(budget)
    SetVehiclePopulationBudget(budget)
    appliedBudget = budget
end

local function restoreBudget()
    if appliedBudget == DEFAULT_BUDGET then return end
    SetPedPopulationBudget(DEFAULT_BUDGET)
    SetVehiclePopulationBudget(DEFAULT_BUDGET)
    appliedBudget = DEFAULT_BUDGET
end

--------------------------------------------------------------------------
-- what the three inputs say (status and level log)
--------------------------------------------------------------------------
local function signalLines(now)
    local lines = {}
    local fstate, st = governor:frame(now)
    if fstate then
        lines[#lines + 1] = { label = 'Frames', state = fstate,
            text = ('%.0f fps, %d spike(s), %d%% slow'):format(st.avgFps, st.spikes, math.floor(st.slowShare * 100 + 0.5)) }
    else
        lines[#lines + 1] = { label = 'Frames', state = 'waiting', text = 'not enough frames yet' }
    end

    local pstate, d = probe:state(now)
    if not d.answered then
        lines[#lines + 1] = { label = 'Network', state = 'waiting', text = 'the server has not answered yet' }
        lines[#lines + 1] = { label = 'Server', state = 'waiting', text = 'the server has not answered yet' }
    elseif not pstate then
        lines[#lines + 1] = { label = 'Network', state = 'waiting', text = ('%d probe(s) so far'):format(d.samples) }
        lines[#lines + 1] = { label = 'Server', state = 'waiting', text = ('%d probe(s) so far'):format(d.samples) }
    else
        lines[#lines + 1] = { label = 'Network', state = d.networkState,
            text = ('round trip %.0f ms, jitter %.0f ms, %d%% lost'):format(d.rtt, d.jitter, math.floor(d.loss * 100 + 0.5)) }
        lines[#lines + 1] = { label = 'Server', state = d.serverState,
            text = ('loop delay %.0f ms'):format(d.serverLag) }
    end
    return lines
end

-- the lines that are not fine, for the level log: "Network warning (round trip 240 ms)"
local function problems(lines)
    local parts = {}
    for _, line in ipairs(lines) do
        if line.state == 'warning' or line.state == 'struggling' then
            parts[#parts + 1] = ('%s %s (%s)'):format(line.label, line.state, line.text)
        end
    end
    return table.concat(parts, '; ')
end

--------------------------------------------------------------------------
-- on / off, status
--------------------------------------------------------------------------
local function notify(text)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandThefeedPostTicker(false, false)
end

local function setEnabled(value)
    if value and #levels == 0 then return end -- nothing to step between, see the start-up message
    SetResourceKvp(KVP_KEY, value and '1' or '0')
    if value == enabled then return end
    enabled = value
    shownDensity = 1.0
    if value then
        governor = FpsGovernor.new(governorConfig(), GetGameTimer())
        probe = FpsProbe.new(probeConfig())
    else
        restoreBudget()
    end
end

local function describe(now)
    if not enabled then
        return 'FPS booster is off. Type /fpsboost on to turn it back on.'
    end
    local parts = {}
    for _, line in ipairs(signalLines(now)) do
        parts[#parts + 1] = ('%s: %s, %s'):format(line.label, line.state, line.text)
    end
    return ('FPS booster on: level %d of %d (traffic and pedestrians at %d%%). %s. Lag events since on: %d.'):format(
        governor.level,
        #levels,
        math.floor(levels[governor.level].density * 100 + 0.5),
        table.concat(parts, '. '),
        governor.events
    )
end

RegisterCommand('fpsboost', function(_, args)
    local option = ((args and args[1]) or 'status'):lower()
    if option == 'on' then
        setEnabled(true)
    elseif option == 'off' then
        setEnabled(false)
    end
    local now = GetGameTimer()
    local text = describe(now)
    print(('^2[%s]^7 %s'):format(RESOURCE, text))
    if enabled then
        for _, line in ipairs(signalLines(now)) do
            print(('^2[%s]^7   %s: %s, %s'):format(RESOURCE, line.label, line.state, line.text))
        end
    end
    notify(text)
end, false)

--------------------------------------------------------------------------
-- the probe's answers from the server
--------------------------------------------------------------------------
RegisterNetEvent('fps_booster:probeReply', function(nonce, serverLag)
    probe:reply(GetGameTimer(), nonce, serverLag)
end)

--------------------------------------------------------------------------
-- the loop
--------------------------------------------------------------------------
CreateThread(function()
    local nextTick = 0
    while true do
        -- wait first, then look at `enabled`: a frame that was already waiting when
        -- /fpsboost off ran must not write anything after the budget was restored
        Wait(enabled and 0 or 500)
        if enabled then
            local now = GetGameTimer()

            -- loading screens and the pause menu produce long frames that are not the game struggling
            if IsScreenFadedOut() or IsPauseMenuActive() then
                busyUntil = now + Config.Spikes.graceMs
            end
            local frameSeconds = GetFrameTime()
            if now >= busyUntil then
                governor:push(now, frameSeconds * 1000.0)
            end

            -- ease the density towards the level's target: quick down, slow up.
            -- Capping the step at 0.25 s keeps one long hitch from jumping it.
            local target = levels[governor.level].density
            local rate = target < shownDensity and Config.Ramp.downPerSecond or Config.Ramp.upPerSecond
            shownDensity = FpsGovernor.approach(shownDensity, target, rate * math.min(frameSeconds, 0.25))
            applyDensity(shownDensity)

            if now >= nextTick then
                nextTick = now + Config.TickMs
                probe:expire(now)
                if now >= nextProbeAt then
                    nextProbeAt = now + Config.Probe.intervalMs
                    TriggerServerEvent('fps_booster:probe', probe:send(now))
                end

                local probeState = probe:state(now)
                local moved = governor:evaluate(now, probeState)
                if moved then
                    local why = problems(signalLines(now))
                    print(('^3[%s]^7 level %d of %d%s'):format(RESOURCE, moved, #levels,
                        why ~= '' and (': ' .. why) or ''))
                end
                applyBudget(levels[governor.level].budget)
            end
        else
            nextTick = 0
        end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name == RESOURCE then restoreBudget() end
end)

print(('^2[%s]^7 started, %s'):format(RESOURCE, enabled and 'on' or 'off'))
