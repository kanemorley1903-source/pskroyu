-- Server side of the FPS booster. Two jobs:
--   1. Time the server's own loop. A busy server wakes its timers late, and
--      players see that as stutter. The delay is the worst recent value.
--   2. Answer the probes clients send, with that delay, so each client can tell
--      server lag from its own network lag. Probes are rate limited per player.
-- The server trusts nothing a client sends except the nonce, which it echoes.

local SAMPLE_MS = Config.ServerMonitor.sampleMs
local WINDOW_MS = Config.ServerMonitor.windowMs
local MAX_PER_SECOND = Config.ServerMonitor.maxProbesPerSecond

local late = {}          -- { t, ms }: how late each sample woke up
local probeCounts = {}   -- [source] = { start, count } for the current second

local function trimLate(now)
    while late[1] and late[1].t < now - WINDOW_MS do table.remove(late, 1) end
end

local function currentLag()
    local worst = 0
    for _, sample in ipairs(late) do
        if sample.ms > worst then worst = sample.ms end
    end
    return worst
end

-- true when this player may have another answer this second
local function admit(src, now)
    local count = probeCounts[src]
    if not count or now - count.start >= 1000 then
        probeCounts[src] = { start = now, count = 1 }
        return true
    end
    if count.count >= MAX_PER_SECOND then return false end
    count.count = count.count + 1
    return true
end

CreateThread(function()
    local last = GetGameTimer()
    while true do
        Wait(SAMPLE_MS)
        local now = GetGameTimer()
        late[#late + 1] = { t = now, ms = math.max(0, now - last - SAMPLE_MS) }
        last = now
        trimLate(now)
    end
end)

RegisterNetEvent('fps_booster:probe', function(nonce)
    local src = source
    if type(nonce) ~= 'number' or nonce ~= math.floor(nonce) or nonce < 0 then return end
    if not admit(src, GetGameTimer()) then return end
    TriggerClientEvent('fps_booster:probeReply', src, nonce, currentLag())
end)

AddEventHandler('playerDropped', function()
    probeCounts[source] = nil
end)

print(('^2[%s]^7 server monitor started (every %d ms, %d probes a second per player)'):format(
    GetCurrentResourceName(), SAMPLE_MS, MAX_PER_SECOND))
