Config = {}

--------------------------------------------------------------------------
-- GENERAL
--------------------------------------------------------------------------
Config.Enabled = true     -- on for players who have not chosen otherwise (/fpsboost off is remembered on their machine)
Config.TickMs  = 250      -- how often the booster looks at the recent frames (ms)

--------------------------------------------------------------------------
-- WHAT COUNTS AS A LAG SPIKE
--------------------------------------------------------------------------
Config.Spikes = {
    frameMs  = 80,        -- a frame at least this long (ms) is a spike. 60 fps is about 17 ms per frame
    limit    = 3,         -- this many spikes inside windowMs means the game is struggling
    windowMs = 5000,      -- how far back the booster looks
    maxAvgMs = 200,       -- in the average, one frame counts as at most this long, so a single freeze cannot decide anything
    graceMs  = 3000,      -- frames during a loading screen, the pause menu, and this long after, are not judged
}

--------------------------------------------------------------------------
-- LEVELS
-- Level 1 is normal. When the game struggles the booster moves one level down,
-- at most once per Stress.cooldownMs, and back up after the game has been calm
-- for Stress.calmMs.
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
-- WHEN THE GAME IS STRUGGLING / CALM
--------------------------------------------------------------------------
Config.Stress = {
    minFps     = 40,      -- an average below this (over windowMs) means struggling
    restoreFps = 55,      -- an average at or above this, with no spikes, means calm
    minFrames  = 30,      -- frames needed in the window before deciding anything
    cooldownMs = 5000,    -- minimum time between two level changes
    calmMs     = 60000,   -- calm must last this long before the booster steps back up
}
