# FPS booster

A client-side resource. It times every frame, and when the game starts to stutter it lowers how many random pedestrians, cars and parked vehicles the game spawns around the player. When the frames settle down, it puts them back, one step at a time.

It does not and cannot make the game free of lag spikes. See [What it cannot fix](#what-it-cannot-fix).

## Install

1. Copy the `fps_booster` folder into your server's `resources` folder.
2. Add `ensure fps_booster` to `server.cfg`.
3. Optionally edit `config.lua`.

It is a client script. The server sends it to each player, and it has no server side code, no database and no framework dependency.

## Commands (for players)

| Command | What it does |
| --- | --- |
| `/fpsboost` | Shows the current level, the traffic and pedestrian share, and the average frame rate and spikes over the last 5 seconds. |
| `/fpsboost off` | Turns the booster off and gives the game its normal population back. Remembered on that machine. |
| `/fpsboost on` | Turns it back on, starting from full density. |

## What it does

Every 250 ms it looks at the last 5 seconds of frames.

* A **spike** is a frame longer than 80 ms.
* The game is **struggling** when there are 3 or more spikes, or when the average frame rate is below 40 fps.
* The game is **calm** when there are no spikes and the average is at least 55 fps.

When the game is struggling, the booster moves **one level down**, at most once every 5 seconds. The first step comes 5 seconds after the booster starts. When the game has been calm for 60 seconds, it moves **one level back up**.

| Level | Traffic, pedestrians and parked cars | Population budget |
| --- | --- | --- |
| 1 (normal) | 100% | 3 |
| 2 | 70% | 3 |
| 3 | 45% | 2 |
| 4 (lowest) | 20% | 1 |

Some details that keep it from reacting to the wrong things:

* Frames during a loading screen, while the pause menu is open, and for 3 seconds after either, are not counted.
* One long freeze counts as one spike, but in the average it counts as at most 200 ms. A single hitch cannot move the booster by itself.
* At full density the booster does not write to the game at all, so it does not override anything another resource sets.

## What it cannot fix

Lag spikes have many causes, and this resource only addresses one of them: the game's own work on the player's machine to stream and update the ambient world.

* **Server side lag.** Slow resources on the server, a busy OneSync server or a low tick rate cause stutter that no client script can remove. Use the server's own tools to find those.
* **Network.** Packet loss and a poor connection show up as freezes. The booster cannot tell these from a struggling game, so it may lower traffic in response to them. This is harmless but does nothing for them.
* **Other client scripts.** A resource with a busy loop costs frame time no matter what the booster does. To see which resources cost the most, use the FiveM console command `resmon 1` and fix or remove the worst ones.
* **Hardware and drivers.** Graphics settings and the GPU set the upper limit.

## What it changes, and what it does not

It changes the game's random ambient spawns (pedestrians, traffic, parked cars and scenario pedestrians) and the population budget, and nothing else.

* Pedestrians and vehicles that scripts create (missions, contracts, guards, the hitman targets) are not affected.
* It does not change other players, their rendering, or anything a player can see.
* Less traffic and fewer pedestrians is a real gameplay change while the booster is stepping down. That is the trade-off.

## Configuration

All settings are in `config.lua`, with a comment on each one.

| Setting | Default | What it does |
| --- | --- | --- |
| `Config.Enabled` | `true` | On for players who have not chosen otherwise. |
| `Config.TickMs` | `250` | How often the booster looks at the recent frames. |
| `Config.Spikes.frameMs` | `80` | A frame at least this long is a spike. |
| `Config.Spikes.limit` | `3` | Spikes inside the window that mean the game is struggling. |
| `Config.Spikes.windowMs` | `5000` | How far back it looks. |
| `Config.Spikes.maxAvgMs` | `200` | The longest a frame can count in the average. |
| `Config.Spikes.graceMs` | `3000` | Time after a loading screen or the pause menu that is not judged. |
| `Config.Levels` | see above | Density and population budget for each level. Level 1 should be full density. |
| `Config.DefaultBudget` | `3` | The population budget the game starts with. Restored when the booster turns off or stops. |
| `Config.Stress.minFps` | `40` | Average below this means struggling. |
| `Config.Stress.restoreFps` | `55` | Average at or above this, with no spikes, means calm. |
| `Config.Stress.minFrames` | `30` | Frames needed before the booster decides anything. |
| `Config.Stress.cooldownMs` | `5000` | Minimum time between two level changes. |
| `Config.Stress.calmMs` | `60000` | How long the game must be calm before stepping back up. |

To turn the booster off for everyone, set `Config.Enabled = false`. To keep it on but never lower traffic, set every level's `density` to `1.0`.

## Checking it on a server

These were built and tested without a live FiveM server. Before relying on it:

1. On a test server, play in a busy area with and without the booster (`/fpsboost off` and `/fpsboost on`). Compare `resmon 1` and what the frame rate feels like.
2. Watch the console. Each level change is printed as `level N of 4`.
3. If it steps down constantly in a calm game, your frame rate target is set too high for your hardware. Lower `Config.Stress.minFps` or raise `Config.Spikes.frameMs`.

## How it was checked

```sh
lua5.4 tests/run.lua fps_booster   # 17 scenarios: governor rules, and the client script in the fake FiveM
luacheck .                         # static analysis
```

The governor's rules (spikes, the window, cooldowns, calm and freeze handling, bad frame times) are tested on their own. The client script runs in the same fake FiveM as the other resources, with the frame and screen natives faked. The tests cover full density writing nothing, stepping down to the lowest level, loading screens and the pause menu being ignored, `/fpsboost` on and off, the choice being remembered, the budget being restored when the booster turns off or the resource stops, and that nothing but the density and budget natives is written.

Every native used was checked against the FiveM native reference for its name and argument list: `GetFrameTime`, `IsScreenFadedOut`, `IsPauseMenuActive`, the five density natives and the two population budget natives.
