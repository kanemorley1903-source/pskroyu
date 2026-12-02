# FPS booster

A resource that detects lag from three places and reacts to it before it gets worse:

* **Frames** on this machine: spikes, slow frames and the average frame rate.
* **Network**: the round trip to the server, how much it jumps from one probe to the next (jitter), and probes that never come back (loss).
* **Server**: how late the server's own loop has been running.

When frames show the game struggling, it lowers how many random pedestrians, cars and parked vehicles the game spawns around the player, one step at a time. When everything is calm again, it puts them back.

It cannot detect every cause of lag, and it cannot fix network or server lag. See [What it cannot detect or fix](#what-it-cannot-detect-or-fix).

## Install

1. Copy the `fps_booster` folder into your server's `resources` folder.
2. Add `ensure fps_booster` to `server.cfg`.
3. Optionally edit `config.lua`.

The resource has a small server part (`server/monitor.lua`). It times the server's loop and answers the players' probes. It has no database and no framework dependency. Without the server part, the booster still runs on frames, and reports the network and server as "waiting".

## Commands (for players)

| Command | What it does |
| --- | --- |
| `/fpsboost` | Shows the state of each signal (frames, network, server) and the current level. |
| `/fpsboost off` | Turns the booster off and gives the game its normal population back. Remembered on that machine. |
| `/fpsboost on` | Turns it back on, starting from full density. |

The status also prints each signal's numbers to the console (F8).

## How it decides

Every 250 ms the booster reads the three signals. Each one is judged **calm**, **steady**, **warning** or **struggling**.

**Frames**, over the last 5 seconds:

* **Struggling**: 3 or more spikes (a frame over 80 ms), or an average below 40 fps.
* **Warning**: 2 spikes, or 20% or more of the frames slow (over 25 ms, below 40 fps). This is the early sign, before the game is actually struggling.
* **Calm**: no spikes, under 20% slow frames, and an average of at least 55 fps.

**Network**, over the last 15 seconds, from one probe a second:

* **Round trip** (client to server and back): warning at 180 ms, struggling at 350 ms.
* **Jitter** (the average change between one round trip and the next): warning at 30 ms, struggling at 80 ms.
* **Loss** (probes not answered within 3 seconds): warning at 10%, struggling at 30%.

**Server**: the worst delay of the server's loop in the last 5 seconds, sampled every 250 ms. Warning at 40 ms, struggling at 100 ms.

Nothing is judged until the server has answered once. A server without this resource therefore shows as "waiting", and does not look like a dead connection.

### What each state does

| State | Frames | Network and server |
| --- | --- | --- |
| Struggling | Steps the level down (at most once every 5 seconds). | Holds the level, unless `Probe.stepDown` is on. |
| Warning | Steps the level down if it lasts 5 seconds. | Holds the level, unless `Probe.stepDown` is on. |
| Calm | Counts toward stepping back up. | Must also be calm. |

**Holding** means the booster does not step back up while the signal is bad. That keeps it from relaxing into lag.

The level steps back up only after everything has been calm for 60 seconds.

The booster does not step down for network or server lag by default. Lowering traffic and pedestrians does not change how long the round trip is or how late the server runs, because the ambient population is not sent over the network. If you find that it helps on your server, set `Config.Probe.stepDown = true`. Then sustained network and server warnings step the level down as well.

The first step can come 5 seconds after the booster starts, because it waits one cooldown.

### Levels

| Level | Traffic, pedestrians and parked cars | Population budget |
| --- | --- | --- |
| 1 (normal) | 100% | 3 |
| 2 | 70% | 3 |
| 3 | 45% | 2 |
| 4 (lowest) | 20% | 1 |

### Protecting the detection

* Frames during a loading screen, while the pause menu is open, and for 3 seconds after either, are not counted.
* One long freeze counts as one spike, but in the average it counts as at most 200 ms. A single hitch cannot move the booster by itself.
* At full density the booster does not write to the game at all, so it does not override anything another resource sets.
* The server answers at most two probes per player per second, and ignores anything that is not a whole number. Probes are cheap, so the booster does not add meaningful traffic to the server.

## Status example

```
FPS booster on: level 2 of 4 (traffic and pedestrians at 70%). Frames: steady, 52 fps, 0 spike(s), 22% slow. Network: warning, round trip 210 ms, jitter 4 ms, 0% lost. Server: calm, loop delay 3 ms.
```

When the level changes, the console shows what was wrong:

```
[fps_booster] level 3 of 4: Network warning (round trip 210 ms, jitter 4 ms, 0% lost)
```

## What it cannot detect or fix

Lag has many sources. The booster sees three of them. Everything else shows up only as frame time, and it cannot say which resource or driver caused it.

* **Other resources' code.** A resource with a busy loop costs frame time, and the booster sees only the result. Use the FiveM console command `resmon 1` to see which resources cost the most, and fix those at source.
* **Server work it cannot see.** The server's loop delay catches a busy server, but not which resource or event is causing it. Use the server's own tools for that.
* **Network problems below the probe.** The probe sees round trips, jitter and loss to the server. It cannot see packet loss on other connections, or bandwidth limits that only show up as large sync bursts.
* **Hardware and drivers.** The GPU, drivers and graphics settings set the upper limit. The booster can see their effect as frame time, but cannot change them.
* **The cause of a network or server problem.** It reports that the round trip is high. It does not know whether that is the player's connection, a route, or the server.

So the detection covers frames, the network path to the server, and the server's loop. That is the lag a client script can observe. It does not cover everything.

## What it changes, and what it does not

It changes the game's random ambient spawns (pedestrians, traffic, parked cars and scenario pedestrians) and the population budget, and nothing else.

* Pedestrians and vehicles that scripts create (missions, contracts, guards, the hitman targets) are not affected.
* It does not change other players, their rendering, or anything a player can see.
* Less traffic and fewer pedestrians is a real gameplay change while the booster is stepping down. That is the trade-off.

## Configuration

All settings are in `config.lua`, with a comment on each one. The main ones:

| Setting | Default | What it does |
| --- | --- | --- |
| `Config.Enabled` | `true` | On for players who have not chosen otherwise. |
| `Config.TickMs` | `250` | How often the booster reads its signals and decides. |
| `Config.Spikes.frameMs` | `80` | A frame at least this long is a spike. |
| `Config.Spikes.limit` / `warnSpikes` | `3` / `2` | Spikes in the window that mean struggling / warning. |
| `Config.Spikes.slowShare` | `0.20` | Share of slow frames that means warning. |
| `Config.Spikes.graceMs` | `3000` | Time after a loading screen or the pause menu that is not judged. |
| `Config.Levels` | see above | Density and population budget for each level. |
| `Config.DefaultBudget` | `3` | The population budget the game starts with. |
| `Config.Stress.minFps` / `restoreFps` | `40` / `55` | Average fps that means struggling / calm. |
| `Config.Stress.warnMs` | `5000` | How long a warning lasts before the level steps down. |
| `Config.Stress.cooldownMs` | `5000` | Minimum time between two level changes. |
| `Config.Stress.calmMs` | `60000` | How long everything must be calm before stepping back up. |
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

1. On a test server, play in a busy area and watch `/fpsboost`. Check that each signal reads what you expect in your conditions.
2. Make a deliberate network problem (a throttled connection) and check that the network reads warning or struggling.
3. Watch the console. Each level change is printed with the signals that caused it.
4. If the booster reports network or server warnings all the time, your thresholds are too tight for your connection or hardware. Raise the warning thresholds in `Config.Probe`.

## How it was checked

```sh
lua5.4 tests/run.lua fps_booster   # 40 scenarios
luacheck .                         # static analysis
```

The rules are tested on their own: the governor (spikes, slow frames, warnings and their timing, cooldowns, calm, holding for network and server, and bad frame times), and the probe (round trips, jitter, loss, server lag, clamping, the window, and bad or repeated answers).

The client and server scripts run in the same fake FiveM as the other resources, with the natives faked and a simulated network delay, dropped replies, and a stalled server loop. The tests check that the density and budget are untouched at full quality, that a struggling game steps down to the lowest level, that loading screens and the pause menu are ignored, that a network or server warning holds the level, that losses and stalls are reported by name, that the server rate limit and nonce checks hold, that `/fpsboost` works, and that nothing but the density and budget natives is written.

Each native used was checked against the FiveM native reference for its name and argument list: `GetFrameTime`, `IsScreenFadedOut`, `IsPauseMenuActive`, the five density natives and the two population budget natives. The probe uses only the event functions the other resources use.
