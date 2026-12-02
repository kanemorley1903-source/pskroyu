-- Frame governor for the FPS booster.
--
-- Keeps a short window of recent frame times. Once per tick it decides whether
-- to move one level down (the game is struggling) or one level up (calm for a
-- while). It calls no natives, so its rules are tested on their own
-- (tests/fps_booster_test.lua).
--
-- cfg fields (filled from config.lua by client/main.lua):
--   spikeMs     a frame at least this long (ms) is a spike
--   spikeLimit  this many spikes inside windowMs means struggling
--   windowMs    how far back the governor looks
--   maxAvgMs    in the average, a frame counts as at most this long
--   minFps      an average below this means struggling
--   restoreFps  an average at or above this, with no spikes, means calm
--   minFrames   frames needed in the window before deciding anything
--   cooldownMs  minimum time between two level changes
--   calmMs      calm must last this long before stepping back up
--   maxLevel    the lowest density level (level 1 is full density)

FpsGovernor = {}

local Governor = {}
Governor.__index = Governor

-- `now` is in ms, the same clock every call uses (GetGameTimer)
function FpsGovernor.new(cfg, now)
    return setmetatable({
        cfg = cfg,
        level = 1,
        lastChange = now,
        calmSince = nil,
        -- sliding window, kept in two parallel arrays so pushing a frame creates no garbage
        at = {},        -- at[i]: time the frame ended (ms)
        ms = {},        -- ms[i]: how long the frame took (ms)
        head = 1,
        tail = 0,
    }, Governor)
end

-- record one frame. Zero, negative and NaN frame times are ignored.
function Governor:push(now, frameMs)
    if type(frameMs) ~= 'number' or frameMs ~= frameMs or frameMs <= 0 then return end -- frameMs ~= frameMs is NaN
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
    local frames, spikes, total = 0, 0, 0.0
    for i = self.head, self.tail do
        local frameMs = self.ms[i]
        frames = frames + 1
        total = total + math.min(frameMs, self.cfg.maxAvgMs)
        if frameMs >= self.cfg.spikeMs then spikes = spikes + 1 end
    end
    local avgMs = frames > 0 and total / frames or 0
    return {
        frames = frames,
        spikes = spikes,
        avgFps = avgMs > 0 and 1000 / avgMs or 0,
    }
end

-- forget the window: the next level is judged on frames drawn at that level
function Governor:move(level, now)
    self.level = level
    self.lastChange = now
    self.calmSince = nil
    self.at, self.ms = {}, {}
    self.head, self.tail = 1, 0
    return level
end

-- called once per tick. Returns the new level when it changed, otherwise nil.
function Governor:evaluate(now)
    local st = self:stats(now)
    if st.frames < self.cfg.minFrames then return nil end

    local stressed = st.spikes >= self.cfg.spikeLimit or st.avgFps < self.cfg.minFps
    local calm = st.spikes == 0 and st.avgFps >= self.cfg.restoreFps

    if calm then
        self.calmSince = self.calmSince or now
    else
        self.calmSince = nil
    end

    if now - self.lastChange < self.cfg.cooldownMs then return nil end

    if stressed and self.level < self.cfg.maxLevel then
        return self:move(self.level + 1, now)
    end
    if calm and self.level > 1 and now - self.calmSince >= self.cfg.calmMs then
        return self:move(self.level - 1, now)
    end
    return nil
end
