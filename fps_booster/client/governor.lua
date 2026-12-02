-- Governor for the FPS booster.
--
-- Two inputs, judged once per tick:
--   frames  from the recent frame times, here (see frameState below)
--   probe   'calm' | 'warning' | 'struggling' from client/probe.lua, or nil
--           while there is not enough to judge
--
-- Each state has a rank: calm 0, steady 1, warning 2, struggling 3.
--   * Frames step the level down when struggling, and when they have been in
--     a warning for warnMs. Steps down can follow each other every cooldownMs.
--   * The probe does the same only when probeStepsDown is set. Otherwise it
--     holds the level: the booster will not step back up while the network or
--     the server is struggling, because lowering traffic does not change them.
--   * The level only steps back up after calm on both inputs. A struggle soon
--     after a step up doubles the calm needed next time (the backoff), so the
--     booster cannot fall into a boost, relapse, boost cycle.
--
-- It calls no natives, so its rules are tested on their own
-- (tests/fps_booster_test.lua).
--
-- cfg fields (filled from config.lua by client/main.lua):
--   spikeMs, spikeLimit, warnSpikes      spikes, and how many make a struggle or a warning
--   hardMs                               one frame this long on its own is struggling at once
--   slowMs, slowShare                    a slow frame, and the share of them that makes a warning
--   windowMs, maxAvgMs                   the frame window, and the cap on one frame in the average
--   minFps, restoreFps, minFrames        what counts as struggling and calm, and frames needed first
--   cooldownMs, warnMs, calmMs           timing of changes
--   probationMs, maxCalmMs               the backoff: how soon a relapse counts, and the longest calm
--   probeStepsDown                       whether the probe steps the level down too
--   maxLevel                             the lowest density level (level 1 is full density)

FpsGovernor = {}

local Governor = {}
Governor.__index = Governor

local RANK = { calm = 0, steady = 1, warning = 2, struggling = 3 }

-- what the frames say. `st` comes from Governor:stats.
local function frameState(st, cfg)
    -- a hard freeze is struggling at once: stepping down after the hitch is what stops the next one
    if st.spikes >= cfg.spikeLimit or st.avgFps < cfg.minFps or st.hard > 0 then return 'struggling' end
    if st.spikes >= cfg.warnSpikes or st.slowShare >= cfg.slowShare then return 'warning' end
    if st.spikes == 0 and st.slowShare < cfg.slowShare and st.avgFps >= cfg.restoreFps then return 'calm' end
    return 'steady'
end

-- `now` is in ms, the same clock every call uses (GetGameTimer)
function FpsGovernor.new(cfg, now)
    return setmetatable({
        cfg = cfg,
        level = 1,
        lastChange = now,
        calmSince = nil,
        warnSince = nil,
        calmNeeded = cfg.calmMs, -- grows with the backoff, resets after a clean probation
        restoredAt = nil,        -- when the level was last stepped back up
        wasBad = false,          -- was the game in a warning or struggle on the last tick
        events = 0,              -- lag events: each time the game goes from fine into a warning or struggle
        -- sliding window, kept in two parallel arrays so pushing a frame creates no garbage
        at = {},        -- at[i]: time the frame ended (ms)
        ms = {},        -- ms[i]: how long the frame took (ms)
        head = 1,
        tail = 0,
    }, Governor)
end

-- record one frame. Zero, negative and NaN frame times are ignored.
function Governor:push(now, frameMs)
    if type(frameMs) ~= 'number' or frameMs ~= frameMs or frameMs <= 0 then return end
    self.tail = self.tail + 1
    self.at[self.tail] = now
    self.ms[self.tail] = frameMs
end

local function prune(self, now)
    local cutoff = now - self.cfg.windowMs
    while self.head <= self.tail and self.at[self.head] < cutoff do
        self.at[self.head] = nil
        self.ms[self.head] = nil
        self.head = self.head + 1
    end
end

-- what the window says right now
function Governor:stats(now)
    prune(self, now)
    local frames, spikes, slow, hard, total = 0, 0, 0, 0, 0.0
    for i = self.head, self.tail do
        local frameMs = self.ms[i]
        frames = frames + 1
        total = total + math.min(frameMs, self.cfg.maxAvgMs)
        if frameMs >= self.cfg.spikeMs then spikes = spikes + 1 end
        if frameMs >= self.cfg.slowMs then slow = slow + 1 end
        if frameMs >= self.cfg.hardMs then hard = hard + 1 end
    end
    local avgMs = frames > 0 and total / frames or 0
    return {
        frames = frames,
        spikes = spikes,
        hard = hard,
        slowShare = frames > 0 and slow / frames or 0,
        avgFps = avgMs > 0 and 1000 / avgMs or 0,
    }
end

-- the frame state right now, and the numbers behind it. The state is nil
-- until there are enough frames.
function Governor:frame(now)
    local st = self:stats(now)
    if st.frames < self.cfg.minFrames then return nil, st end
    return frameState(st, self.cfg), st
end

-- forget the window: the next level is judged on frames drawn at that level
function Governor:move(level, now)
    if level < self.level then self.restoredAt = now end
    self.level = level
    self.lastChange = now
    self.calmSince = nil
    self.warnSince = nil
    self.at, self.ms = {}, {}
    self.head, self.tail = 1, 0
    return level
end

-- called once per tick, with the probe state ('calm', 'warning', 'struggling'
-- or nil). Returns the new level when it changed, otherwise nil.
function Governor:evaluate(now, probeState)
    local fs = self:frame(now)
    if not fs then return nil end
    local cfg = self.cfg

    local frameRank = RANK[fs]
    local probeRank = RANK[probeState] or 0 -- nil: not enough probe data, which counts as calm
    local driveRank = frameRank
    if cfg.probeStepsDown then driveRank = math.max(frameRank, probeRank) end

    local struggling = driveRank == 3
    local warning = driveRank == 2
    local calm = frameRank == 0 and probeRank == 0
    local bad = math.max(frameRank, probeRank) >= 2

    -- lag events: count the moments the game goes from fine into a problem
    if bad and not self.wasBad then self.events = self.events + 1 end
    self.wasBad = bad

    -- backoff: a problem soon after a step up means the step up was too early
    if bad and self.restoredAt and now - self.restoredAt < cfg.probationMs then
        self.calmNeeded = math.min(self.calmNeeded * 2, cfg.maxCalmMs)
        self.restoredAt = nil
    end
    -- a clean probation resets the backoff
    if self.restoredAt and now - self.restoredAt >= cfg.probationMs then
        self.restoredAt = nil
        self.calmNeeded = cfg.calmMs
    end

    self.calmSince = calm and (self.calmSince or now) or nil
    self.warnSince = warning and (self.warnSince or now) or nil

    if now - self.lastChange < cfg.cooldownMs then return nil end

    local canDown = self.level < cfg.maxLevel
    if canDown and (struggling or (warning and now - self.warnSince >= cfg.warnMs)) then
        return self:move(self.level + 1, now)
    end
    if calm and self.level > 1 and now - self.calmSince >= self.calmNeeded then
        return self:move(self.level - 1, now)
    end
    return nil
end

-- moves `current` towards `target` by at most `maxStep`, without overshooting
function FpsGovernor.approach(current, target, maxStep)
    if current < target then return math.min(current + maxStep, target) end
    if current > target then return math.max(current - maxStep, target) end
    return current
end
