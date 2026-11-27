# Hardwood Hustle (Roblox)

A retro, side-view arcade basketball game for Roblox. It's inspired by the
*style* of mobile retro hoops games like Hoop Land: a timing-based shot meter,
two context buttons, alley-oops, blocks, steals, and CPU teammates.

> **Clean-room build.** None of Hoop Land's code, art, audio, names, or data
> was decompiled, extracted, or copied. Everything here is original: code,
> fictional teams and players, and a procedurally built arena. The only shared
> ground is general gameplay ideas, and those aren't copyrightable. Don't add
> ripped assets: that would infringe CodeSquid's copyright and get the
> experience taken down from Roblox.

## Features

- **Full-court 3v3** (set `Config.TeamSize` to 5 for 5v5). CPU players fill
  every roster slot, and a human who joins takes over a CPU slot and its
  ratings.
- **Shot meter.** Hold shoot, then release in the green window. The server
  times the release, grades it (Perfect / Good / Early / Late), and combines
  the grade with distance, rating, and how closely you're guarded.
- **Rim attacks** (layups and dunks) skip the meter. Dunks need a dunk-rated
  player who is sprinting or attacking a lob.
- **Alley-oops.** A pass to a cutter near the rim becomes a lob that gets
  finished in the air.
- **Defense.** Steals (with a slowdown penalty if you reach and miss), blocks
  timed to the shot release, a contest bonus when the defender jumps, and
  interceptions in passing lanes.
- **Rules.** 24-second shot clock (reset to 14 on an offensive rebound after
  the ball hits the rim), out of bounds, stepping out, quarters, overtime,
  final buzzer, then an automatic new game.
- **Archetypes:** Playmaker, Sharpshooter, Rim Protector, Slasher, and
  Two-Way, each with its own ratings. Ratings drive both the shot math and
  CPU decisions.
- **CPU brain.** On offense: spacing, cuts, drives, kick-out passes, and
  lobs. On defense: man-to-man. CPUs also crash the boards and chase loose
  balls.
- **Broadcast camera.** A flattened sideline view that tracks the ball, like
  2D hoops games. Press **C** to switch to the default camera.
- **Retro HUD:** arcade-font scoreboard, shot clock, announcer banners, and
  release grades.
- **No uploaded assets needed.** The court, hoops, crowd, and players are all
  built in code. NPC animations use Roblox's stock R15 animations.

## Controls

| Action | PC | Gamepad | Mobile |
| --- | --- | --- | --- |
| Move | WASD | Left stick | Thumbstick |
| Sprint | Left Shift | R2 | RUN |
| **Primary**: shoot with the ball (hold/release), block or jump without it | Left click / J | X | SHOOT / BLOCK |
| **Secondary**: pass with the ball, steal on defense, call for the ball on offense | E / K | Y | PASS / STEAL / CALL |
| Toggle camera | C | Select | CAM |

Hold **Move** while passing to aim the pass at a teammate.

## Running it

1. Install [Rojo](https://rojo.space) (7.x) and its Studio plugin.
2. From this folder, run `rojo serve` (or `rojo build -o HardwoodHustle.rbxlx`
   and open the file).
3. In Studio, connect the Rojo plugin, then press **Play**. Use
   **Test → Clients and Servers** to try multiplayer.

Rojo places the code like this:

```
ReplicatedStorage/Hoops            <- src/shared   (Config, Geometry, ShotModel, Roster)
ServerScriptService/HoopsServer    <- src/server   (init.server.luau + modules)
StarterPlayerScripts/HoopsClient   <- src/client   (init.client.luau + modules)
```

## Architecture

The server makes every gameplay decision. The client only reports button
presses; the server measures shot timing itself and rolls all outcomes.

| Module | Responsibility |
| --- | --- |
| `shared/Config` | Every tunable value: clocks, court size, meter windows, speeds, ranges, teams |
| `shared/Geometry` | Pure floor math: hoop sides, the three-point line (corners + arc), bounds, spacing spots |
| `shared/ShotModel` | Pure odds for makes, release grades, contests, steals, blocks, interceptions, CPU release timing |
| `shared/Roster` | Fictional names, archetype rating rolls, overall rating |
| `server/Court` | Builds the arena from Parts |
| `server/Athletes` | Roster slots, CPU rigs vs. human characters, speeds, name tags |
| `server/Ball` | Ball state machine: Held / Flight / Loose / Dead, pickups, out of bounds |
| `server/Actions` | Shoot, pass, steal, block, call for the ball, sprint (used by both humans and CPUs) |
| `server/Match` | Phases, clocks, scoring, possessions, violations, quarters/OT; publishes HUD state |
| `server/AI` | CPU decisions |
| `client/*` | Input bindings, shot meter, HUD, broadcast camera |

Replication surface:

- `ReplicatedStorage.HoopsRemotes.Action`: client → server, with
  `("Primary" | "Secondary" | "Sprint", pressed, aim?)`. The server validates
  the arguments and rate-limits each player.
- `ReplicatedStorage.HoopsRemotes.Feedback`: server → client results for
  shots, steals, and blocks.
- Attributes on `ReplicatedStorage.HoopsState`: score, clocks, phase,
  offense, ball holder, banner.

## Tests

The pure modules are checked offline with the real Luau compiler (via the
`luau-web` WASM build). No Studio needed:

```sh
npm install
npm test
```

This compiles every `.luau` file and runs `tests/spec.luau` (three-point
geometry, shot grading and odds, steal/block/intercept bounds, roster
generation).

## Known limitations / next steps

- No fouls or free throws yet. Reaching is penalized with a slowdown instead.
- No backcourt violation and no inbound animation: the receiver is placed at
  the spot.
- There's no season or franchise mode. `Roster` and `Match` are the natural
  places to add saved leagues (with DataStoreService).
- Players' own avatars are kept and given a team-colored outline. Swap in
  uniforms by editing `Athletes.assignPlayer`.
