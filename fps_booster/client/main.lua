-- FPS booster, client side.
--
-- Every frame it records how long the frame took. Once per tick the governor
-- decides whether the game is struggling and moves the level up or down.
-- A lower level makes the game spawn fewer random pedestrians, traffic and
-- parked cars. Nothing here touches other players, their rendering, or what
-- anyone can see.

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
        windowMs = Config.Spikes.windowMs,
        maxAvgMs = Config.Spikes.maxAvgMs,
        minFps = Config.Stress.minFps,
        restoreFps = Config.Stress.restoreFps,
        minFrames = Config.Stress.minFrames,
        cooldownMs = Config.Stress.cooldownMs,
        calmMs = Config.Stress.calmMs,
        maxLevel = #levels,
    }
end

local governor = FpsGovernor.new(governorConfig(), GetGameTimer())
local busyUntil = 0
local appliedBudget = DEFAULT_BUDGET

--------------------------------------------------------------------------
-- natives
--------------------------------------------------------------------------
local function applyDensity(level)
    -- at full density the natives are left alone, so nothing else is overwritten
    if level.density >= 1.0 then return end
    local d = level.density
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
    if value then
        governor = FpsGovernor.new(governorConfig(), GetGameTimer())
    else
        restoreBudget()
    end
end

local function describe()
    if not enabled then
        return 'FPS booster is off. Type /fpsboost on to turn it back on.'
    end
    local st = governor:stats(GetGameTimer())
    local fps = st.frames > 0 and ('%.0f fps'):format(st.avgFps) or 'no frames yet'
    return ('FPS booster on: level %d of %d, traffic and pedestrians at %d%%. Last %d s: %s, %d spike(s).'):format(
        governor.level,
        #levels,
        math.floor(levels[governor.level].density * 100 + 0.5),
        math.floor(Config.Spikes.windowMs / 1000),
        fps,
        st.spikes
    )
end

RegisterCommand('fpsboost', function(_, args)
    local option = ((args and args[1]) or 'status'):lower()
    if option == 'on' then
        setEnabled(true)
    elseif option == 'off' then
        setEnabled(false)
    end
    local text = describe()
    print(('^2[%s]^7 %s'):format(RESOURCE, text))
    notify(text)
end, false)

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
            if now >= busyUntil then
                governor:push(now, GetFrameTime() * 1000.0)
            end

            applyDensity(levels[governor.level])

            if now >= nextTick then
                nextTick = now + Config.TickMs
                local moved = governor:evaluate(now)
                if moved then
                    print(('^3[%s]^7 level %d of %d'):format(RESOURCE, moved, #levels))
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
