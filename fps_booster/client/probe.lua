-- Network and server probe for the FPS booster.
--
-- The client sends a probe about once a second. The server answers with the
-- probe's nonce and how late its own loop has been running (server/monitor.lua).
-- From the answers this module works out:
--   network  round trip time, jitter (how much it changes from one probe to the
--            next) and loss (probes not answered in time)
--   server   how late the server's loop has been running
-- Each is judged calm, warning or struggling, and the probe reports the worse.
--
-- Nothing is judged until the server has answered once, so a server without
-- this resource does not look like a dead connection. No natives here, so it
-- can be tested on its own.

FpsProbe = {}

local Probe = {}
Probe.__index = Probe

local NAME = { [0] = 'calm', [2] = 'warning', [3] = 'struggling' }
local MAX_LAG_MS = 10000 -- a server lag above this is clamped, so a bad answer cannot dominate

local function rank(value, warn, struggle)
    if value >= struggle then return 3 end
    if value >= warn then return 2 end
    return 0
end

local function trim(list, cutoff)
    while list[1] and list[1].t < cutoff do table.remove(list, 1) end
end

function FpsProbe.new(cfg)
    return setmetatable({
        cfg = cfg,
        nextNonce = 1,
        pending = {},     -- [nonce] = time the probe was sent (ms)
        replies = {},     -- { t, rtt, serverLag } in order
        losses = {},      -- { t } in order
        answered = false, -- has the server answered at least once
    }, Probe)
end

-- returns the nonce to send with the probe
function Probe:send(now)
    local nonce = self.nextNonce
    self.nextNonce = nonce + 1
    self.pending[nonce] = now
    return nonce
end

-- an answer from the server. Unknown and repeated nonces are ignored.
function Probe:reply(now, nonce, serverLag)
    local sent = self.pending[nonce]
    if not sent then return end
    self.pending[nonce] = nil
    local lag = 0
    if type(serverLag) == 'number' and serverLag == serverLag then -- NaN fails this test
        lag = math.min(math.max(serverLag, 0), MAX_LAG_MS)
    end
    self.answered = true
    self.replies[#self.replies + 1] = { t = now, rtt = math.max(now - sent, 0), serverLag = lag }
end

-- call once per tick: probes with no answer in time count as lost
function Probe:expire(now)
    for nonce, sent in pairs(self.pending) do
        if now - sent >= self.cfg.timeoutMs then
            self.pending[nonce] = nil
            if self.answered then self.losses[#self.losses + 1] = { t = now } end
        end
    end
end

-- returns the state ('calm', 'warning', 'struggling', or nil while there is not
-- enough to judge) and a detail table with the numbers behind it
function Probe:state(now)
    local cfg = self.cfg
    local cutoff = now - cfg.windowMs
    trim(self.replies, cutoff)
    trim(self.losses, cutoff)

    local n, lost = #self.replies, #self.losses
    local total = n + lost
    local detail = { answered = self.answered, samples = total }
    if not self.answered or total < cfg.minSamples then return nil, detail end

    local rttSum, jitterSum, serverLag = 0, 0, 0
    for i, r in ipairs(self.replies) do
        rttSum = rttSum + r.rtt
        if r.serverLag > serverLag then serverLag = r.serverLag end
        if i > 1 then jitterSum = jitterSum + math.abs(r.rtt - self.replies[i - 1].rtt) end
    end
    detail.rtt = n > 0 and rttSum / n or 0
    detail.jitter = n > 1 and jitterSum / (n - 1) or 0
    detail.loss = lost / total
    detail.serverLag = serverLag

    local networkRank = math.max(
        rank(detail.jitter, cfg.jitterWarn, cfg.jitterStruggle),
        rank(detail.rtt, cfg.rttWarn, cfg.rttStruggle),
        rank(detail.loss, cfg.lossWarn, cfg.lossStruggle))
    local serverRank = rank(serverLag, cfg.serverWarn, cfg.serverStruggle)
    detail.networkState = NAME[networkRank]
    detail.serverState = NAME[serverRank]
    return NAME[math.max(networkRank, serverRank)], detail
end
