Config = {}

--------------------------------------------------------------------------
-- GENERAL
--------------------------------------------------------------------------
Config.Enabled = true     -- on for players who have not chosen otherwise (/fpsboost off is remembered on their machine)
Config.TickMs  = 250      -- how often the booster reads its signals and decides (ms)

--------------------------------------------------------------------------
-- FRAMES (this machine)
-- Judged from the last windowMs of frames. "Struggling" steps the level down
-- at once; "warning" steps it down only if it lasts Stress.warnMs.
--------------------------------------------------------------------------
Config.Spikes = {
    frameMs    = 80,      -- a frame at least this long (ms) is a spike. 60 fps is about 17 ms per frame
    limit      = 3,       -- this many spikes inside windowMs = struggling
    warnSpikes = 2,       -- this many spikes inside windowMs = warning (an early sign)
    slowMs     = 25,      -- a frame at least this long (ms) is slow, which is below 40 fps
    slowShare  = 0.20,    -- this share of the window's frames being slow = warning
    windowMs   = 5000,    -- how far back the frames are looked at
    maxAvgMs   = 200,     -- in the average, one frame counts as at most this long, so a single freeze cannot decide anything
    graceMs    = 3000,    -- frames during a loading screen, the pause menu, and this long after, are not judged
}

--------------------------------------------------------------------------
-- LEVELS
-- Level 1 is normal. Each step down makes the game spawn fewer random
-- pedestrians and traffic. Each step up does the reverse.
--   density  scales the game's random pedestrians, traffic, parked cars and
--            scenario pedestrians (0.0 to 1.0). Script spawned peds and
--            vehicles, and other players, are not affected.
--   budget   the population budget, 0 to 3 (3 is the full population).
--------------------------------------------------------------------------
Config.Levels = {
    { density = 1.00, budget = 3 },
    { density = 0.70, budget = 3 },
    { density = 0.45, budget = 2 },
    { density = 0.20, budget = 1 },
}

Config.DefaultBudget = 3  -- the population budget the game starts with. Restored when the booster is turned off or stops

--------------------------------------------------------------------------
-- WHEN THE LEVEL MOVES
--------------------------------------------------------------------------
Config.Stress = {
    minFps     = 40,      -- an average below this (over windowMs) means struggling
    restoreFps = 55,      -- an average at or above this, with no spikes, means calm
    minFrames  = 30,      -- frames needed in the window before deciding anything
    cooldownMs = 5000,    -- minimum time between two level changes
    calmMs     = 60000,   -- calm must last this long before the booster steps back up
    warnMs     = 5000,    -- a warning that lasts this long also steps the booster down
}

--------------------------------------------------------------------------
-- NETWORK AND SERVER
-- The client sends a probe about every intervalMs. The server answers with
-- how late its own loop has been running. From those answers:
--   network  round trip time, jitter (how much it changes from one probe to the
--            next) and loss (probes not answered within timeoutMs)
--   server   how late the server's loop has been running
-- Network and server problems are reported and hold the level (the booster
-- will not step back up while they last). Lowering traffic does not change
-- lag from the network or the server, so they only step the level down when
-- stepDown is true.
--------------------------------------------------------------------------
Config.Probe = {
    intervalMs        = 1000, -- one probe per this many ms while the booster is on
    timeoutMs         = 3000, -- no answer within this long = the probe is lost
    windowMs          = 15000,-- how far back network and server are judged
    minSamples        = 5,    -- answers plus losses needed before judging
    jitterWarnMs      = 30,
    jitterStruggleMs  = 80,
    rttWarnMs         = 180,  -- round trip (ms)
    rttStruggleMs     = 350,
    lossWarn          = 0.10, -- share of probes lost
    lossStruggle      = 0.30,
    serverWarnMs      = 40,   -- how late the server's loop has been running (ms)
    serverStruggleMs  = 100,
    stepDown          = false,-- true: sustained network or server warnings also step the level down
}

-- server side: how often the server's loop is timed, and how probes are limited
Config.ServerMonitor = {
    sampleMs           = 250, -- how often the server times its own loop (ms)
    windowMs           = 5000,-- the server reports the worst delay in this window
    maxProbesPerSecond = 2,   -- probes answered per player per second; more are ignored
}
