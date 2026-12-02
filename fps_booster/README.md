# FPS booster

A resource that watches for lag and reduces how many random pedestrians and traffic the game spawns around the player, before the lag builds up. It reads three things:

* **Frames** on this machine: freezes, spikes, slow frames and the average frame rate.
* **Network**: the round trip to the server, how much it jumps from one probe to the next (jitter), and probes that never come back (loss).
* **Server**: how late the server's own loop has been running.

It cannot prevent every lag spike and it cannot fix network or server lag. See [What it cannot do](#what-it-cannot-do).

## What "head pops" means here

I took head pops to mean ambient pedestrians, and their heads and models, appearing late or snapping into view. Those come from the game streaming in a lot of new peds and vehicles at once, and from the stutter that comes with it. This resource works on that.

If the snapping is other players moving in a lag spike, that comes from the server's position updates, and no client script can prevent it. The network and server signals report it so you can see when it is happening.

## Install

1. Copy the `fps_booster` folder into your server's `resources` folder.
2. Add `ensure fps_booster` to `server.cfg`.
3. Optionally edit `config.lua`.

The resource has a small server part (`server/monitor.lua`). It times the server's loop and answers the players' probes. It has no database and no framework dependency. Without the server part, the booster still runs on frames, and reports the network and server as "waiting".

## Commands (for players)

| Command | What it does |
| --- | --- |
| `/fpsboost` | Shows the state of each signal (frames, network, server), the current level and the number of lag events since it was switched on. |
| `/fpsboost off` | Turns the booster off and gives the game its normal population back. Remembered on that machine. |
| `/fpsboost on` | Turns it back on, starting from full density. |

The console (F8) shows the numbers behind each signal, and each level change with the reason.

## How it prevents lag

**It reacts within about a second.** The frame window is 2 seconds. Stepping down happens at once when:

* a single freeze of 150 ms or more happens (a streaming hitch),
* or 3 or more frames over 80 ms happen within the window,
* or the average frame rate is below 40 fps.

A warning (2 frames over 80 ms, or 20% of frames below 40 fps) steps down if it lasts 1.5 seconds. Steps can follow each other about once a second, so a bad patch goes down to the lowest level quickly.

**It does not cause the lag it is preventing.** The game's spawns are what cause the stutter when the booster lets the population back up. So:

* The density eases back up slowly, at 0.05 per second. From 0.7 that takes about 6 seconds. The game then spawns new peds and vehicles gradually instead of all at once.
* The population budget only goes back up after the game has been calm for 60 seconds.

**It stops the boost, relapse, boost cycle.** If the game struggles within 60 seconds of a step up, the calm needed before the next step up doubles, up to 10 minutes. A calm of 60 seconds after a step up without a problem resets it.

**Network and server problems hold the level.** While the network or the server is struggling, the booster will not step back up. By default it does not step down for them, because lowering traffic does not change the round trip or the server's loop. Set `Config.Probe.stepDown = true` to make them step down too.

Other details:

* Frames during a loading screen, while the pause menu is open, and for 3 seconds after either, are not counted.
* At full density the booster does not write to the game at all, so it does not override anything another resource sets.
* The server answers at most two probes per player per second, and ignores anything that is not a whole number.

## The levels

| Level | Traffic, pedestrians and parked cars | Population budget |
| --- | --- | --- |
| 1 (normal) | 100% | 3 |
| 2 | 70% | 3 |
| 3 | 45% | 2 |
| 4 (lowest) | 20% | 1 |

## Status example

```
FPS booster on: level 2 of 4 (traffic and pedestrians at 70%). Frames: steady, 52 fps, 0 spike(s), 22% slow. Network: warning, round trip 210 ms, jitter 4 ms, 0% lost. Server: calm, loop delay 3 ms. Lag events since on: 4.
```

When the level changes, the console shows what was wrong:

```
[fps_booster] level 3 of 4: Frames struggling (20 fps, 3 spike(s), 0% slow)
```

"Lag events" counts each time the game goes from fine into a warning or a struggle. A high count with the booster on means it is still seeing lag, and the console says what it saw.

## What it cannot do

**It cannot prevent every spike.** Lag has many sources. The booster sees three of them. Everything else shows up only as frame time, and it cannot say which resource or driver caused it.

* **Other resources' code.** A resource with a busy loop costs frame time, and the booster only sees the result. Use the FiveM console command `resmon 1` to see which resources cost the most, and fix those at source.
* **The server.** The server's loop delay catches a busy server, but not which resource or event is causing it.
* **The network.** The probe sees round trips, jitter and loss to the server. It cannot see problems on other connections.
* **Hardware and drivers.** The GPU, drivers and graphics settings set the upper limit.

**It only limits new spawns.** The density and the population budget control how many new peds and vehicles the game spawns. They do not remove the ones already there. After a step down the crowd thins out as the game removes them, so a step down does not clear lag at once.

**It cannot tell a streaming hitch from a loading stall.** A freeze of 150 ms or more steps the level down whatever the cause. Most freezes are harmless to the step, but a loading stall that is not behind a loading screen will step it down too.

**It trades traffic for stability.** While the booster is down, there are fewer random pedestrians and cars. In a busy area with frequent hitches it may stay low for a long time. Raise `Config.Spikes.hardMs` or `Config.Stress.warnMs` if that is too much.

**It has not been run in game.** The natives were checked against the FiveM reference, and the logic is tested against a simulated FiveM, but the effect in game needs a test server pass.

## What it changes, and what it does not

It changes the game's random ambient spawns (pedestrians, traffic, parked cars and scenario pedestrians) and the population budget, and nothing else.

* Pedestrians and vehicles that scripts create (missions, contracts, guards, the hitman targets) are not affected.
* It does not change other players, their rendering, or anything a player can see.

## Configuration

All settings are in `config.lua`, with a comment on each one. The main ones:

| Setting | Default | What it does |
| --- | --- | --- |
| `Config.Enabled` | `true` | On for players who have not chosen otherwise. |
| `Config.TickMs` | `250` | How often the booster reads its signals and decides. |
| `Config.Spikes.windowMs` | `2000` | How far back the frames are looked at. Short, so the booster reacts in time. |
| `Config.Spikes.hardMs` | `150` | One frame this long steps the level down at once. |
| `Config.Spikes.frameMs` | `80` | A frame at least this long is a spike. |
| `Config.Spikes.limit` / `warnSpikes` | `3` / `2` | Spikes in the window that mean struggling / warning. |
| `Config.Spikes.slowShare` | `0.20` | Share of slow frames that means warning. |
| `Config.Spikes.graceMs` | `3000` | Time after a loading screen or the pause menu that is not judged. |
| `Config.Levels` | see above | Density and population budget for each level. |
| `Config.Ramp.downPerSecond` / `upPerSecond` | `0.5` / `0.05` | How fast the density eases down and up. |
| `Config.Stress.minFps` / `restoreFps` | `40` / `55` | Average fps that means struggling / calm. |
| `Config.Stress.warnMs` | `1500` | How long a warning lasts before the level steps down. |
| `Config.Stress.cooldownMs` | `1000` | Minimum time between two level changes. |
| `Config.Stress.calmMs` | `60000` | How long everything must be calm before stepping back up. |
| `Config.Stress.backoff.probationMs` / `maxCalmMs` | `60000` / `600000` | How soon after a step up a relapse doubles the calm needed, and the longest calm. |
| `Config.Probe.intervalMs` | `1000` | How often the client probes the server. |
| `Config.Probe.rttWarnMs` / `rttStruggleMs` | `180` / `350` | Round trip thresholds. |
| `Config.Probe.jitterWarnMs` / `jitterStruggleMs` | `30` / `80` | Jitter thresholds. |
| `Config.Probe.lossWarn` / `lossStruggle` | `0.10` / `0.30` | Loss thresholds. |
| `Config.Probe.serverWarnMs` / `serverStruggleMs` | `40` / `100` | Server loop delay thresholds. |
| `Config.Probe.stepDown` | `false` | Whether sustained network and server warnings also step the level down. |
| `Config.ServerMonitor.maxProbesPerSecond` | `2` | Probes answered per player per second. |

To turn the booster off for everyone, set `Config.Enabled = false`. To keep it on but never lower traffic, set every level's `density` to `1.0`.

## Checking it on a server

These were built and tested without a live FiveM server. Before relying on it:

1. Play in a busy area with `/fpsboost` open. Note the lag events count while the booster is on, and compare how often you see stutter and pop-in with `/fpsboost off` and `/fpsboost on`.
2. Make a deliberate network problem (a throttled connection) and check that the network reads warning or struggling.
3. Watch the console. Each level change is printed with the reason.
4. If the booster sits at level 4 most of the time, your thresholds are too tight for your hardware, or something in your server is causing hitches. Run `resmon 1` to find it.

## How it was checked

```sh
lua5.4 tests/run.lua fps_booster   # 49 scenarios
luacheck .                         # static analysis
```

The rules are tested on their own: the governor (freezes, spikes, slow frames, warnings and their timing, cooldowns, the calm and the backoff, holding for network and server, lag events, the density ramp, and bad frame times), and the probe (round trips, jitter, loss, server lag, clamping, the window, and bad or repeated answers).

The client and server scripts run in the same fake FiveM as the other resources, with the natives faked and a simulated clock where a frame takes as long as its reported frame time. The network has simulated delay, dropped replies and a stalled server loop. The tests check that the density and budget are untouched at full quality, that a freeze steps the level down once, that a struggle reaches the lowest level within about five seconds, that the density eases down and up, that switching off and on does not carry a stale density over, that a network or server warning holds the level, that losses and stalls are reported by name, that the server rate limit and nonce checks hold, and that nothing but the density and budget natives is written.

Each native used was checked against the FiveM native reference for its name and argument list: `GetFrameTime`, `IsScreenFadedOut`, `IsPauseMenuActive`, the five density natives and the two population budget natives. The docs for `SET_PED_POPULATION_BUDGET` say it controls how many *new* peds spawn, which is the basis for the slow step up.
