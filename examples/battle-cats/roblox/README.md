# Battle Cats: 2D Roblox remake

A fan-made, fully **2D** Battle Cats game for Roblox. It is built entirely from GUI objects (no 3D gameplay) and driven by the real data and art decoded from The Battle Cats v15.7.1 and the BCU asset packs:

| What | Source | In game |
|---|---|---|
| 772 cats, every form, with abilities | `DataLocal/unit*.csv`; ability columns per BCU `DataUnit` | Lineup editor, deploy buttons, battles |
| 260 enemies used by the included stages, with abilities | `DataLocal/t_unit.csv`; ability columns per BCU `DataEnemy` | Enemy units |
| 902 stages in 5 chapters, with real spawn scripts | `stage*.csv` via `bc_stages.py` | Stage select and the battle spawner |
| **2,314 sprite atlases**: 1,899 cat forms, 260 enemies, 76 castles, 79 backgrounds | BCU packs via `bcu_assets.py`; animations rendered by `bc_anim.py` | Real animated art, **with no uploading** |

> **Not a coder?** Read **[SETUP-GUIDE.md](SETUP-GUIDE.md)**. It walks through everything step by step.

## Play it

1. Open **`BattleCats.rbxlx`** in Roblox Studio (File > Open from File).
2. Press **Play**.

**Controls:**
- on-screen buttons
- **1–0**: deploy slots
- **Q**: Worker Cat
- **E**: Cat Cannon
- **P**: pause
- x1/x2/x4: battle speed
- drag / **← →**: scroll the battlefield; mouse wheel / **+ -** / **= -**: zoom

Set `Config.DISPLAY_MODE = "Arcade"` to show the same 2D game on an in-world arcade screen.

## How the art works without uploads

Roblox normally needs every image uploaded to get an asset id, and bulk upload needs an Open Cloud API key. This build avoids both:

1. `bc_roblox_sprites.py` exports each unit's real **skeletal model** from the game files: its sprite sheet (cropped, 70 % size), the part tree (`.mamodel`) and the walk / idle / attack / knockback animations (`.maanim`). It also exports deploy icons, castles and backgrounds as plain images.
2. Every cut of a sheet is trimmed, scaled and packed into a fresh sheet with its own edge border, so no part is clipped or stretched and neighbouring parts can't bleed in as thin lines. Cuts no part ever shows are left out.
3. **Storage** (lossless; `tests/test_storage.py` checks it):
   - Pixels: palette-indexed, zstd level 22, base85 text.
   - Animation models: a compact binary format. Columns are delta-coded and stored as zigzag varints, then compressed with zstd and encoded as base85.
   - Identical pictures or models are stored once (`r=` / `rm=` references).
   - Everything goes into Lua modules in `src/server/SpriteData` (about 460 modules, 78 MB, down from 84 MB).
4. `SpriteServer.server.lua` resolves the shared references and sends a client only what its current battle needs, through a RemoteFunction.
5. `SpriteAtlas.lua` decodes it (base85, then `EncodingService:DecompressBuffer` Zstd, then the binary model reader) and paints an `EditableImage` (plus a mirrored copy for flipped parts).
6. `Anim.lua` is a port of the original animation player (as reimplemented by Battle Cats Ultimate: MaModel / MaAnim / EPart). Every body part is one `ImageLabel`; each frame it is moved, scaled, rotated, flipped and faded exactly like in the game.

**Battlefield layout** follows the original too (`BattleBox` / `StageBasis`): positions are in "p" (a stage of length L is L x 768/2400 + 400 p wide), the view is 510 p tall zoomed in, the road is 156 p above the bottom, units stand on 10 depth layers 4 p apart, the enemy castle is right-aligned at x = 800, the cat base left-aligned at x = L - 800, and units appear 100 behind their base. Drag / arrow keys scroll, the wheel / + - zoom.

**EditableImage requirements:**
- It works in Studio Play.
- In a **published** game, the owner must be ID-verified (13+) and **Game Settings > Security > "Allow Mesh / Image APIs"** must be on.
- If it is unavailable, the game falls back to the drawn placeholders and keeps working.
- Alternatively, upload `assets/atlases/<key>.png` yourself and put the ids in `Assets.Atlases["<key>"]`. Uploaded atlases are used instead of the embedded pixels.

## What's implemented

- **Battle engine** (`Battle.lua`): pure Lua at 30 logic frames per second.
  - Movement, targeting, and single-target or area attacks.
  - Knockback at HP thresholds.
  - Attack timing from the real animation length (BCU rule: `pre + max(tba - 1, animLen - pre)`).
- **Abilities**, following the original/BCU rules. Trait abilities need a matching target trait and are disabled by curse.
  - **Damage modifiers:**
    - strong (×1.5 dealt, ×0.5 taken), massive (×3), insane damage (×5)
    - resistant (×0.25), insanely tough (×1/6)
    - attacks only
    - critical (×2, pierces metal), savage
    - zombie/witch/eva killer, metal bodies, base destroyer (×4)
  - **Status effects:** knockback, freeze, slow, weaken, curse, toxic.
  - **Attack types:** wave and mini wave, surge and mini surge, long distance (including omni), multi-hit (2–3 hits, with per-hit ability flags).
  - **Other unit abilities:** survive, strengthen, dodge, immunities, bounty (×2 money).
  - **Enemy-only:** barrier (plus barrier breaker), burrow, revive (zombie killer stops it), warp.
- **Stage spawner**:
  - real first-spawn and respawn timings, counts, and base-HP triggers
  - magnification, max enemies on field
  - bosses with a shockwave
- **Economy**: 12 Worker Cat levels (wallet 500 → 6000; income gains shrink above 4000), recharge timers, Cat Cannon.
  - `Config.MAX_DEPLOY_COST` (= the top wallet) caps deploy costs, so the handful of cats above 6000 (some Ubers at 6150–6600, High Lord Babel 6750, the Killer cats 7500) can always be deployed.
- **Levels**: per-cat growth curves from `unitlevel.csv`.
- **Screens**:
  - title
  - stage select (5 chapters)
  - lineup editor (search, 10 slots, forms, level)
  - battle HUD with ability pop-ups, wave/surge effects and status tints
  - pause, victory/defeat

## Game modes

- **Story**: the real stages, in 5 chapters.
- **Roguelike** (`Roguelike.lua`): endless waves of real stages.
  - Waves get harder: later stages and +3 % enemy strength per wave. Every 5th wave is a boss stage.
  - You start with the normal lineup at Lv 5.
  - Waves give XP (level up), Catfood, Catfruit (evolve) and, after a boss, Gacha Balls. A ball also costs 150 Catfood.
  - Balls roll the game's real Rare Cat Capsules: `Data/Gacha.lua` holds 40 real capsule sets with their real rates. It is generated by `bc_gacha.py` from `GatyaDataSetR1.csv` and `GatyaData_Option_SetR.tsv`.
  - Each roll plays the original capsule-machine animations (`gatya_000_*`).
- **Cat vs Cat** (`Versus.lua`, `VersusAI.lua`, `VersusModes.lua`, `src/server/VersusServer.server.lua`): two cat lineups and two cat bases.
  - **vs Computer:** 6 AI levels, from Kitten to Mythic, and 6 playing styles (`CatAI.lua`, v11). Higher levels think faster, make fewer mistakes, use better cats at higher levels and forms, fire the cannon and save up for big cats.
  - **Online:** the server matches two players and runs the authoritative battle. It stamps every press with its frame and sends the presses to both players ("lockstep"). Both games replay exactly the same battle from the same seed. The enemy-side player sees the field mirrored.
  - Leaving counts as giving up. After 5 minutes, the base with more health left wins.
  - **Game modes** (`VersusModes.lua`): `VersusModes.build(key, seed, lineupA, lineupB, Data, Gacha, Config)` turns the seed and both lineups into the real match (lineups, `Battle` rules, base HP, the capsule pulls to reveal). Everything comes from the seed, so the server and both clients build the same match; the server only matches players who queued for the same mode.
    - Classic; **Gacha Battle** (10 rolls each on one random real banner at its real rates, Lv 30); Uber Fest (Uber/Legend, Lv 50, last form); Mirror Match (both get the same 10); Roulette (`rules.roulette`: a used slot rerolls into a random cat from a shared 24-cat pool and emits `"slot"`); Fever Rush (`income` 3, `recharge` 0.5, `cannonCharge` 0.4, 30k bases, 2 min); Glass Cannon (`hpMult` 1/3, `atkMult` 2); Penny Pinchers (cats costing at most 600, Lv 40, `income` 0.5).
- **Sandbox**: a Cat vs Cat battle with `timeLimit = false` plus a spawn panel.
  - `Battle:spawnUnit({kind = "cat", id, form, level} | {kind = "enemy", id, mag, boss}, side)` spawns any cat or enemy for either side.
  - Live switches `rules.freeMoney`, `instantRecharge`, `godBases`; `Battle:clearField(side)`, `Battle:healBases()`; optional `VersusAI` opponent.
  - Unit art is loaded on demand before spawning.
- **Boss Rush**: story bosses (deduplicated) ranked by HP x attack at their story magnification, split into 4 tiers (metal bosses only on Hard and Nightmare).
  - Bosses are spawned one at a time by the client's `mode.onStep` hook, +8 % strength each, 150 s per boss.
  - `rules.protectEnemyBase` makes the bosses the only way to win.
- **Endless Survival** (`Extras.storyEnemies` / `Extras.endlessWave`): every story enemy ranked by strength; each wave draws from a window that climbs 4.5 % of the list per wave, then +12 % magnification per wave past 18. 3 + wave/2 enemies (max 12), a story boss every 5th wave, no metal before wave 6. Next wave after a clear (3 s) or after 75 s. XP = 400 × wave for every cleared wave.
- **Daily Challenge** (`Extras.daily`): a seeded pick (UTC day number) of an Empire of Cats / Stories of Legend stage plus one of 7 rule twists (`Extras.DAILY_TWISTS`), same for every player. Reward 3–5× the stage XP, once a day.
- **Cat Guide**: every cat by rarity / search, looping walk + attack preview, level-scaled stats, abilities in words (`Extras.describe`), "put in lineup".
- **Raids** (`Raid.lua`, v8): one weekly boss (`Progression.raidOf(week)`, 6 bosses), 5 tiers gated by Team Rank, a protected enemy base and a sturdy cat base (`BASE_HP`), the boss spawned after 3 s with a fixed HP pool and `attackMag = tier.atk × 2250 / enemy atk`, enrage at 50 % (×1.5). `Raid.new(Battle, Config, Data, Progression, lineup, raidIdx, tierIdx, rng)` → per frame `battle:step()` then `Raid.step(rb)`; medals at 25 / 50 / 100 % of the boss HP. Every player's raid damage feeds a shared weekly pool (`COMMUNITY_HP`, DataStore `BattleCatsRaids_v1`).
- **Battle rules** (`opts.rules` in `Battle.new`, all deterministic): `income`, `startMoney`, `walletStart`, `recharge`, `cannonCharge`, `hpMult`, `atkMult`, `timeLimit`, `roulette`, `freeMoney`, `instantRecharge`, `godBases`, `protectEnemyBase`.

## Team-based progression (v8)

Free-pick modes are unchanged: **Story, Sandbox, Roguelike, Endless, Daily** and the LINEUP button let you use any cat. The **team modes** use the account's own cats: Cat vs Cat **Classic / Fever Rush / Glass Cannon** (`team = true` in `VersusModes`), **Boss Rush** and **Raids**.

- **`Progression.lua`** (pure Lua, shared by server and client): the account profile and every rule.
  - Profile: `food`, `tickets`, `xp`, `cats["id"] = {lv, f, st, cp, asc}`, `fruit`, `pity`, 3 `teams` of 10, `team`, `claims`, `daily`, `raid`, `stats`. `Progression.migrate` cleans any loaded save.
  - **Gacha**: today's 3 real capsule sets from `Data/Gacha.lua` (seeded by UTC day); 150 Cat Food per roll, 11 for 1,500 with a guaranteed Super Rare+, Rare Tickets roll the normal capsule, Uber pity at 90. Duplicates become copies (capped; overflow → Cat Food).
  - **Tiers past the original**: level / form (the original rules, via `UpgradeRules.lua`), **stars** 1–5 from copies (+8 % HP / ATK each), **Ascension** I–III for a maxed 5-star final form (+10 / 12 / 15 %), team **bonds** (+5–15 %). The total multiplier (capped at ×4) is carried into battle as lineup entry `[4]` (`Battle.buildSlots`).
  - **Team Power / Rank**: Bronze 0, Silver 5k, Gold 12k, Platinum 30k, Diamond 60k, Mythic 100k.
  - **Rewards** (`Progression.claim(kind, ...)`): story, bossrush, endless, daily (once per UTC day), rogue, vsai, raid; each validated and capped. Online versus rewards are granted by `VersusServer` only.
  - `Progression.act(p, action, now, rng, ...)` is the single entry point: `get`, `pull`, `setTeam`, `useTeam`, `starUp`, `ascend`, `claim`, `community`, plus the upgrade kinds.
- **`src/server/BattleCatsProfiles.lua`** + **`ProfileServer.server.lua`**: the authoritative profile service. RemoteFunction `BattleCatsProfile` → `{ok, result, profile, community}`; DataStore `BattleCatsProfiles_v1` (key `p_<UserId>`), autosave every 180 s, save on leave and `BindToClose`, rate limit 12 calls/s. A save that failed to load is never overwritten. Without DataStore access (Studio without API access) it runs in memory.
- **Client**: GACHA, MY CATS & TEAMS (team tabs, team editor offering only owned cats, Star Up / Ascend / Upgrade) and RAIDS screens; an *Account:* reward line on every result window. With no server script (client-only tests) the same rules run locally.
- **Extending raids**: a raid is a `Progression.RAIDS` entry (enemy id + name) plus the shared `Progression.RAID_TIERS`; `Raid.lua` takes any lineup, so co-op (several lineups / players on one boss), extra phases (hook `Raid.step`) and new bosses plug in without touching the battle engine.

## Rebuilding from scratch

```bash
cd examples/battle-cats
python bc_extract.py  <apk assets dir> extracted
python bc_database.py extracted db
python bc_stages.py   extracted db
python bcu_assets.py  fetch packs && for f in packs/*.bcuzip; do python bcu_assets.py unpack $f bcu; done
python bc_roblox.py data extracted db bcu/org         # -> src/shared/BattleCats/Data/*
python bc_roblox_sprites.py bcu/org extracted         # -> src/server/SpriteData/*, assets/atlases/*.png
python bc_gacha.py extracted                          # -> src/shared/BattleCats/Data/Gacha.lua (capsule sets)
python bc_roblox.py place                             # -> BattleCats.rbxlx
```

Python needs `pycryptodome pillow numpy lupa zstandard imagequant`.
- `tools/setup_reference.sh` rebuilds the whole `_reference/` input folder (game files, BCU packs, Python venv); it is safe to run again.
- To add chapters, edit `CHAPTERS` in `bc_roblox.py`.
- Cat forms: `unitNNN.csv` always has a third stat line, but a true form only exists if the game ships its model. `bc_roblox.py data` keeps only forms with art. `python bc_roblox.py prune-forms bcu/org extracted` applies the same rule to already generated `Data/Cats`.
- Ancient Egg cats: their 1st and 2nd forms are eggs. The sprite exporter takes their models / icons from `org/img/m/NNN/` (2nd form = egg `unitbuy.csv` column 62, 1st form = egg 000); the hatched form uses the unit folder.
- Rojo users: `rojo serve` with `default.project.json` maps the same `src/` tree.
- The sprite modules, PNGs and the place file are generated and git-ignored, because they are large.

## Polish and quality of life (v9)

- **`UI.lua`** gained a shared look and widgets: button shine + hover / press feedback (`UI.feedback`), `UI.tween`, `UI.toast`, `UI.tooltip`, `UI.confirm` (frame `Confirm`, yes button `ConfirmYes`), `UI.badge`, `UI.ticker` (counting numbers), `UI.setEnabled`, `formatShort` / `formatTime`, `maxText` on labels and buttons (scale to fit, capped size). `UI.prefs` turns animations / tooltips off.
- **Client shell**: a top FX layer for toasts / confirms, a fade between screens, `currentBack` / `currentEnter` per screen (Esc / Backspace and Enter on every menu; Esc / Enter / Space / R in battle), and settings stored in the profile (`Progression.act(p, "settings", ...)`).
- **New screens**: Settings, My Profile (rank progress, collection by rarity, records), Help, and a daily login popup.
- **Progression**: stage-scaled story rewards, first-clear bonus (×3 food, a Rare Ticket per finished map), a 7-day login streak, `clears` / `login` / `settings` in the profile, `canImprove` / `readyCount` for "ready" badges, and a raid rotation shifted to start at the easiest boss (`RAID_OFFSET`).
- **`tests/audit_layout.py`**: drives the real client through ~40 screens in the mock and reports overlapping, clipped, off-screen and too-small items (`--size 854x480` for phones, `--strict`, `--only`, `--dump`).

## Power Ups, ranked, team advice and more multiplayer (v10)

- **Power Ups** (`Progression.POWER`, `powerUp`, `power(p)`): 8 XP upgrades in the original's style: Cat Base, Cat Cannon Attack and Charge, Worker Cat Rate and Wallet, Research, Accounting, Study. Lv 1-10 are always open, and plus levels unlock at 1 per 3 story clears (up to Lv 30). **Treasures** (`Progression.TREASURES`, `treasures(p)`) scale with each chapter's cleared share. `Progression.power(p)` returns `catBaseHp`, `rules.power` and the Study XP multiplier.
- **`Battle.new` `rules.power`**: `income`, `wallet`, `cannon`, `charge`, `recharge` and `kill` multipliers for the `"cat"` side only. Applied to Story, Roguelike, Endless, Boss Rush, Daily and Raids (`Raid.new(..., power)`), never to Cat vs Cat.
- **`Advisor.lua`** (new, pure Lua): `threats(stage)` gives enemy traits weighted by strength, plus bosses. `suggest(owned, threats)` builds 2 meat shields, then counters and DPS, with a reason for each cat. `meta(owned)` builds an all-round team, `wishlist(...)` lists unowned cats that fit, and `summary(...)` returns text. In the client it backs the Team Tips screen (any cat or owned cats only), Meta Team, and the defeat-screen hint.
- **Ranked** (`Progression.rankState`, `eloDelta`, `rankedApply`, `rankedAILevel`, `RANKED_TIERS`, `AI_ELO`): ELO starts at 1000 with K = 32 online and K = 20 against the AI. The `ranked` claim kind is ranked vs AI. The server updates both ratings in online ranked matches (`Profiles.rankedResult`) and keeps an OrderedDataStore `BattleCatsRanked_v1` for the global board. The `leaderboard` remote action returns `{ server, global }`.
- **VersusServer**: `queue` takes `{ ranked, room }`. Ranked matches are Classic, matched on the nearest rating, and leaving counts as a loss. Private rooms take a 4-digit code and use the creator's mode; they pay no rewards. `status` replies with the waiting counts per mode. `end` now carries `{ eloDelta, elo }`.
- **Art loading fixes**: `Sprites.create` requests missing art, and `Sprites.update` swaps a placeholder for its rig once the art arrives. `SpriteAtlas` adds `request` (background load), `hold` / `release` (units on the field are never evicted), `pin` / `newScene` (the battle's own art is never evicted), `trim` (the newest 24 entries are protected), and a retry after a failed decode instead of a permanent miss. Endless preloads 3 waves (it used to preload 20). A late art load still builds the background, castles, icons and HUD.
- **UI**: the title screen has 14 modes in 5 columns (POWER UP and RANKED are new). New screens are Power Up, Team Tips, Ranked (tiers plus leaderboard) and Private Room. There is a Power Up button on Stage Select, per-stage **Tips** buttons, defeat tips, a Ranked button and queue info in Cat vs Cat, and Meta Team in My Cats & Teams.

## The big audit and update (v11)

- **Real randomness** (`Rng.lua`): gacha rolls, Gacha Battle / Roulette draws, AI decks and match seeds come from `Rng.seed()` / `Rng.fresh()` (Roblox `Random.new()`), so no two rolls or matches repeat. Shared matches still replay exactly from their seed (`Rng.new(seed)`, `Rng.derive`).
- **One AI brain** (`CatAI.lua`) for the Cat vs Cat opponent, the Cat CPU item and every AI in the AI Arena.
  - 6 levels (Kitten → Mythic) and 6 styles (Balanced, Rusher, Turtle, Economist, Artillery, Swarm).
  - It reads the field, keeps meat shields coming, saves for its best cats, times the cannon and panics properly.
  - The levels were tuned with round-robin AI-vs-AI matches, so they form a real ladder: Mythic beats Legend and Champion about 10–0 in mirror matches.
  - Low levels make beginner moves: sending whatever is ready, wasting the cannon.
- **AI Arena** (`AIArena.lua`):
  - **Exhibition:** pick both decks (any cat, free levels, rarity filter) or let the AIs build them.
  - **AI League:** a knockout of 32–256 generated AIs, each with its own name, level, style and deck. Matches are simulated, and any one can be watched; it replays exactly.
  - **Stage Trials:** 16–200 AIs try the same story stage. The screen shows clear rates by level and style and the fastest clear.
- **Stage Maker** (`StageMaker.lua`): build a stage with a name, background, castle, base HP, length, enemy limit and up to 10 enemy rows (enemy, strength %, first spawn, interval, boss). Save up to 10 stages to the profile and test them. Share codes (`BCS1:...`) copy a stage between players. Custom stages pay no rewards.
- **Late-game progression**, modelled on how the original's later chapters are actually beaten:
  - **Cat Attack Up / Cat Health Up** Power Ups, plus attack / health treasures from Empire of Cats, Stories of Legend and Uncanny Legends. Fully upgraded with every treasure, they reach ×2.55, close to the original's ×2.5. Every battle against the computer uses them, and Team Power counts them.
  - **XP Stages** (Sweet XP: Easy 30k, Hard 150k, Merciless 500k XP): 6 rewarded clears a UTC day. Study and Cat Jobs boost them. They open from the Stage Select tab.
  - Story XP is ×2.5 and stage rows show their real XP / food (with "1st clear").
  - The level-up cost multiplier stops growing at Lv 31+.
  - Counter-picking matters most: a Team Tips team (stage counters) clears far more late stages than a raw-power team. Tips, Meta Team and the defeat hint all point there.
- **Advisor**:
  - **Team Tips** for one stage stacks counters for what the stage mostly throws at you.
  - **Meta Team** builds against every story stage at once (`Advisor.globalThreats`, later chapters weigh more) and covers different traits.
  - Both use 2 meat shields, at most 7 big-cost cats, a bonus for the first long-range and area cats, and a swap that completes a Cat Combo when it costs little power.
- **Cat Combos** (`Combos.lua`, the game's own combo table): active combos apply in battle (attack, health, money, cannon, Worker Cat, recharge, ability boosts…). "XP from battles" combos add to battle XP. The lineup screen shows active and almost-complete combos; the Teams screen lists active ones.
- **Battle items** (Rich Cat, Sniper the Cat, Cat CPU, Cat Jobs) and **Trait Training**. Battles that time out are won by the side that defeated clearly more (`tieBreak`).
- **Roguelike**: lives, 15 relics (offered after each boss), a saved run that survives leaving, and saved best waves.
- **Honest rewards**: every result screen shows what was really granted, with FIRST CLEAR marked. Best scores (Endless, Roguelike, Boss Rush tiers) are saved on the profile (`bests`).
- **Everything is saved**: the profile also keeps custom stages (`custom`), the roguelike run (`rogue`), items, bests, Cat Jobs, XP Stage plays and power levels. Story uses the saved active team.
- **Sandbox** lists every released cat (unreleased placeholders are hidden). The title screen has PLAY plus 15 modes in a grid.

## CPU Farm, Bot Cups and Sandbox Story (v12)

- **Sandbox Story** (title screen): the old pre-v8 story mode is back next to the account Story. Any cat in any form, levelled with session "sandbox XP" (wins pay `stage.xp × XP_REWARD_SCALE`), every chapter and stage open, no Power Ups or items, no account rewards. It reuses Stage Select (`stageSelectScreen(true)`) and the sandbox lineup (`showLineup` with `st = nil`).
- **CPU Farm** (`Bots.lua`, pure Lua, server-authoritative through `Progression.act` actions `botNew / botEdit / botDelete / botTrain / botStage / botJob / botCollect / botSpar / cupEnter / cupPlay / cupQuit`). Saved in `p.bots`:
  - A CPU is a CatAI brain with a **level 1–50** (skill: think time, mistakes and sloppiness slide from Kitten to Mythic; cannon at Lv 3, saving at Lv 4, panic defence at Lv 6) and **7 traits 0–100** (Aggression, Defense, Greed, Patience, Range, Trigger, Caution) that map onto CatAI's knobs (`Bots.tweak`: push / hold, shields, Worker Cat target, save and wait, range bias, cannon crowd size, danger distance). `Bots.describe` turns the real numbers into the Brain popup.
  - **Customisable:** name, 12 colours, catchphrase, titles won in cups, 6 starting presets (the AI styles), every trait (+/-), per-trait locks, learning speed (Off / Slow / Normal / Fast), how far it experiments, Spar imitation on/off, and a team of up to 10 of your own cats (your levels, forms, stars; empty = your active team). Up to 6 CPUs (slots 2–6 cost Cat Food).
  - **Learning:** a (1+1) evolution strategy. Every match it plays a seeded variant of its traits (`Bots.variant`); a win moves its traits toward the variant, a loss away from it (`Bots.learn`). **Spar** (you vs it in Cat vs Cat) records your habits through a controller wrapper (`Bots.recorder`: shield share, pushing, range, attacker cost, Worker Cat level, cannon crowd) and moves its traits toward them (`Bots.imitate`).
  - **Training** vs generated rival CPUs (Easy / Even / Hard), **stage runs** (your Power Ups apply), and idle **jobs**: Farm a cleared stage (food + XP per hour from the stage's reward × 20–60% by level, capped at 12 h) or Explore a chapter (a real simulated battle every 2 h, up to 6 banked; each first CPU clear of a stage pays its repeat reward once, `p.bots.bcl`).
  - Every match is seeded from the CPU's own counter, so the match you **watch** (`watchSim`) is exactly the one the server then simulates. The server yields between 900-frame chunks (`Bots.setYield(task.wait)`); training rests 3 s per match.
- **Bot Cups:** 12 knockout cups (8 or 16 CPUs) from the Kitten Cup (Lv 1) to the Grand Cat Cup (Lv 50), with Cat vs Cat rules (Classic, Fever Rush, Glass Cannon, Penny Pinchers, Mirror Match, Uber Fest). Rivals are generated CPUs with their own names, levels, traits and decks. A round is played on the server (`cupPlay`); you can watch your own match first. Prizes by place, a first-win bonus (tickets / Catfruit), a title per cup, a quarter prize for same-day replays.

## Tests

```bash
python tests/test_battle.py                 # bot plays 9 stages; all 902 stages smoke-run; every ability must fire;
                                            # no unit may stand still without a target or miss its next attack
python tests/test_models.py                 # every exported model animates without errors (~90 s)
python tests/test_anim.py                   # Anim.lua poses vs. the Python reference renderer (/tmp/anim_check.png)
python tests/render_battle.py               # screenshot of a running battle, laid out like Roblox (/tmp/battle.png)
                                            # --path "CAT VS CAT,Lv 3" or "ROGUELIKE,Start Run,Gacha (,Roll" for the new modes
python tests/render_upgrade.py              # the Upgrade screen, Catfruit Evolution window and evolve animation (/tmp/upgrade.png)
python tests/test_modes.py                  # roguelike run, capsule rates, every AI level, online lockstep = server,
                                            # all 8 Cat vs Cat modes (same seed = same match, AIs finish each, rules,
                                            # lockstep with Roulette), sandbox spawning of every cat form / enemy, Boss Rush,
                                            # 12-level Worker Cat up to 6000, cost cap, real forms, Endless / Daily logic
python tests/test_storage.py                # binary models decode losslessly (Python + Lua); shared entries resolve
python tests/test_client.py                 # real client vs. a mocked Roblox API: every screen, a win, a loss,
                                            # a roguelike wave + capsule roll, vs computer, an online match against
                                            # the real VersusServer, Gacha Battle reveal, Roulette, an online Gacha
                                            # Battle, the sandbox panel, a Boss Rush, the Cat Guide, an Endless run and the
                                            # Daily Challenge; v8: account rewards, an 11-roll, team edit / star / upgrade,
                                            # a Normal raid, the Mythic lock; v10: a Power Up (and the bigger base in battle),
                                            # Team Tips, defeat tips, ranked vs AI, the leaderboard, online ranked and a
                                            # private room vs a second player, queue info, Meta Team; Lua sprite decoder vs Python
                                            # (TC_WATCHDOG=<seconds> prints a traceback if it ever hangs)
python tests/test_progression.py            # v8 rules: gacha rates / pity / copies, stars, ascension, bonds, ranks,
                                            # rewards and caps, raid battles, a save surviving a JSON (DataStore-style) round trip
python tests/test_client.py --no-editable   # same with EditableImage disabled -> placeholder fallback
python tests/test_assets.py                 # every form of every cat has its model and deploy icon in SpriteData
python tests/audit_layout.py                # v9 layout audit of every screen (also --size 854x480)
python tests/test_mode_sweep.py             # v10: every mode with the real art + a bot: no placeholder units (also with a
                                            # 30-entry art cache and late-arriving art), no warnings, a result window
                                            # v11 adds: the AI level ladder, AI League / Stage Trials replays, roguelike relics and
                                            # lives, Stage Maker codes, Cat Attack Up, XP Stages, XP combos, the meta team, and in
                                            # test_client the AI Arena, Stage Maker and XP Stages screens
python tests/test_bots.py                   # v12 CPU Farm / Bot Cups: slots, customising (server-checked), training XP and
                                            # learning (locks, Off), watched match = server match (training, stages, cups),
                                            # level = skill, stage runs, Farm cap, Explore, Spar habits, a whole cup, prizes,
                                            # titles, repairs and a JSON round trip; test_client clicks Sandbox Story,
                                            # CPU Farm and Bot Cups
```

## Layout

```
roblox/
  BattleCats.rbxlx                    ready-to-open place (generated)
  SETUP-GUIDE.md                      step-by-step guide for non-coders
  default.project.json                Rojo project
  src/shared/BattleCats/              -> ReplicatedStorage.BattleCats
    Config.lua                        tuning: wallet, cannon, knockback, sprite scale, display mode
    Battle.lua                        simulation + abilities (no Roblox APIs; unit-tested); two-sided for Cat vs Cat
    Roguelike.lua                     roguelike waves, rewards, capsule rolls
    Versus.lua, VersusAI.lua          Cat vs Cat rules / lockstep helpers, computer opponents
    VersusModes.lua                   the 8 Cat vs Cat game modes (Gacha Battle, Roulette, ...)
    Anim.lua, Effects.lua, Sheet.lua  skeletal animation player, battle effects, UI sheet pictures
    UpgradeScreen.lua                 the Upgrade / Catfruit Evolution screen
    UpgradeRules.lua                  level / evolve rules (shared with the server)
    Progression.lua                   v8 account: gacha, stars, ascension, teams, bonds, ranks, rewards, raids
    Raid.lua                          v8 raid battles (weekly boss, tiers, enrage, medals)
    Advisor.lua                       v10 team advice (stage threats, suggested / meta teams, wishlist)
    Rng.lua, CatAI.lua                v11 seeded / fresh random numbers; the one AI brain for every mode
    AIArena.lua, StageMaker.lua       v11 AI vs AI (exhibition, league, stage trials); custom stages + share codes
    Bots.lua                          v12 CPU Farm (trainable CPUs, learning, jobs) and Bot Cups
    Combos.lua                        v11 Cat Combos (data in Data/Combos.lua)
    SpriteAtlas.lua                   fetch / decode / EditableImage cache, frame selection
    Sprites.lua                       unit visuals (atlas -> uploaded image -> placeholder)
    UI.lua, Assets.lua                GUI helpers, optional uploaded-image ids
    Data/Cats, Enemies, Chapters, Backgrounds, Gacha   generated game data
  src/server/                         -> ServerScriptService
    SpriteServer.server.lua           serves atlases on demand
    VersusServer.server.lua           Cat vs Cat matchmaking + authoritative battles (team modes use saved teams)
    BattleCatsProfiles.lua            v8 profile service (DataStore saves, rewards, gacha on the server; v10 ranked + leaderboard)
    ProfileServer.server.lua          starts the profile service
    SpriteData/                       embedded atlases (generated)
  src/client/BattleCatsClient.client.lua     -> StarterPlayerScripts (all screens)
  assets/atlases/*.png                the same atlases as PNG files (generated)
  docs/battle-preview.png             what a battle looks like
  docs/evolve-preview.png             the Catfruit Evolution window
  docs/versus-preview.jpg             Cat vs Cat against the computer
  docs/gacha-preview.jpg              the roguelike Rare Cat Capsule machine
  docs/modes-preview.jpg              Cat vs Cat game modes, Gacha Battle reveal, Sandbox, Boss Rush
  docs/v7-preview.jpg                 Endless, Daily Challenge, Cat Guide
  docs/v8-preview.jpg                 Gacha, My Cats & Teams, Raids
  docs/v9-preview.jpg                 v9 title screen, My Profile, Settings, My Cats & Teams
  docs/v10-preview.jpg                v10 Power Up, Team Tips, Ranked, the new title screen
  docs/v11-preview.jpg                v11 title screen, AI Arena, Stage Maker, XP Stages
  docs/v12-preview.jpg                v12 title screen, CPU Farm, Bot Cups bracket, Sandbox Story
```

## Simplifications vs. the original

- Not modelled: talents, metal killer, multi-range LD (only the first range), wave block, and the cat-side zombie behaviour.
- The account (cats, teams, Cat Food, power, items, bests, custom stages, the roguelike run, settings) is saved. The Sandbox's free-pick lineup resets each session.
- Cat vs Cat uses one fixed battlefield; online matches pair players in the same server.

> **Copyright:** The Battle Cats art and names belong to PONOS, and PAC-MAN belongs to Bandai Namco. This is a fan project: keep the place private or for personal testing.
