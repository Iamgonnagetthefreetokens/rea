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
  - **vs Computer:** 5 AI levels, from Kitten to Legend. Higher levels think faster, use better cats at higher levels and forms, upgrade the Worker Cat, fire the cannon and save up for big cats.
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
- **Battle rules** (`opts.rules` in `Battle.new`, all deterministic): `income`, `startMoney`, `walletStart`, `recharge`, `cannonCharge`, `hpMult`, `atkMult`, `timeLimit`, `roulette`, `freeMoney`, `instantRecharge`, `godBases`, `protectEnemyBase`.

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
                                            # Daily Challenge; Lua sprite decoder vs Python
python tests/test_client.py --no-editable   # same with EditableImage disabled -> placeholder fallback
python tests/test_assets.py                 # every form of every cat has its model and deploy icon in SpriteData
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
    SpriteAtlas.lua                   fetch / decode / EditableImage cache, frame selection
    Sprites.lua                       unit visuals (atlas -> uploaded image -> placeholder)
    UI.lua, Assets.lua                GUI helpers, optional uploaded-image ids
    Data/Cats, Enemies, Chapters, Backgrounds, Gacha   generated game data
  src/server/                         -> ServerScriptService
    SpriteServer.server.lua           serves atlases on demand
    VersusServer.server.lua           Cat vs Cat matchmaking + authoritative battles
    SpriteData/                       embedded atlases (generated)
  src/client/BattleCatsClient.client.lua     -> StarterPlayerScripts (all screens)
  assets/atlases/*.png                the same atlases as PNG files (generated)
  docs/battle-preview.png             what a battle looks like
  docs/evolve-preview.png             the Catfruit Evolution window
  docs/versus-preview.jpg             Cat vs Cat against the computer
  docs/gacha-preview.jpg              the roguelike Rare Cat Capsule machine
  docs/modes-preview.jpg              Cat vs Cat game modes, Gacha Battle reveal, Sandbox, Boss Rush
```

## Simplifications vs. the original

- Not modelled: treasures, combos, talents, metal killer, multi-range LD (only the first range), wave block, and the cat-side zombie behaviour.
- No save data. The lineup, level and roguelike run reset each session.
- Cat vs Cat uses one fixed battlefield; online matches pair players in the same server.

> **Copyright:** The Battle Cats art and names belong to PONOS, and PAC-MAN belongs to Bandai Namco. This is a fan project: keep the place private or for personal testing.
