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
2. Sheets are palette-indexed, zstd-compressed and base64-encoded; the model numbers are packed the same way. Everything goes into Lua modules in `src/server/SpriteData` (about 450 modules).
3. `SpriteServer.server.lua` sends a client only what its current battle needs, through a RemoteFunction.
4. `SpriteAtlas.lua` decodes it with `EncodingService` (Base64Decode + DecompressBuffer Zstd) and paints an `EditableImage` (plus a mirrored copy for flipped parts).
5. `Anim.lua` is a port of the original animation player (as reimplemented by Battle Cats Ultimate: MaModel / MaAnim / EPart). Every body part is one `ImageLabel`; each frame it is moved, scaled, rotated, flipped and faded exactly like in the game.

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
- **Economy**: 8 Worker Cat levels, recharge timers, Cat Cannon.
- **Levels**: per-cat growth curves from `unitlevel.csv`.
- **Screens**:
  - title
  - stage select (5 chapters)
  - lineup editor (search, 10 slots, forms, level)
  - battle HUD with ability pop-ups, wave/surge effects and status tints
  - pause, victory/defeat

## Rebuilding from scratch

```bash
cd examples/battle-cats
python bc_extract.py  <apk assets dir> extracted
python bc_database.py extracted db
python bc_stages.py   extracted db
python bcu_assets.py  fetch packs && for f in packs/*.bcuzip; do python bcu_assets.py unpack $f bcu; done
python bc_roblox.py data extracted db bcu/org         # -> src/shared/BattleCats/Data/*
python bc_roblox_sprites.py bcu/org extracted         # -> src/server/SpriteData/*, assets/atlases/*.png
python bc_roblox.py place                             # -> BattleCats.rbxlx
```

Python needs `pycryptodome pillow numpy lupa zstandard`.
- To add chapters, edit `CHAPTERS` in `bc_roblox.py`.
- Rojo users: `rojo serve` with `default.project.json` maps the same `src/` tree.
- The sprite modules, PNGs and the place file are generated and git-ignored, because they are large.

## Tests

```bash
python tests/test_battle.py                 # bot plays 9 stages; all 902 stages smoke-run; every ability must fire;
                                            # no unit may stand still without a target or miss its next attack
python tests/test_models.py                 # every exported model animates without errors (~90 s)
python tests/test_anim.py                   # Anim.lua poses vs. the Python reference renderer (/tmp/anim_check.png)
python tests/render_battle.py               # screenshot of a running battle, laid out like Roblox (/tmp/battle.png)
python tests/render_upgrade.py              # the Upgrade screen, Catfruit Evolution window and evolve animation (/tmp/upgrade.png)
python tests/test_client.py                 # real client vs. a mocked Roblox API: every screen, a win, a loss;
                                            # Lua sprite decoder checked byte-for-byte against Python
python tests/test_client.py --no-editable   # same with EditableImage disabled -> placeholder fallback
```

## Layout

```
roblox/
  BattleCats.rbxlx                    ready-to-open place (generated)
  SETUP-GUIDE.md                      step-by-step guide for non-coders
  default.project.json                Rojo project
  src/shared/BattleCats/              -> ReplicatedStorage.BattleCats
    Config.lua                        tuning: wallet, cannon, knockback, sprite scale, display mode
    Battle.lua                        simulation + abilities (no Roblox APIs; unit-tested)
    SpriteAtlas.lua                   fetch / decode / EditableImage cache, frame selection
    Sprites.lua                       unit visuals (atlas -> uploaded image -> placeholder)
    UI.lua, Assets.lua                GUI helpers, optional uploaded-image ids
    Data/Cats, Enemies, Chapters, Backgrounds   generated game data
  src/server/                         -> ServerScriptService
    SpriteServer.server.lua           serves atlases on demand
    SpriteData/                       embedded atlases (generated)
  src/client/BattleCatsClient.client.lua     -> StarterPlayerScripts (all screens)
  assets/atlases/*.png                the same atlases as PNG files (generated)
  docs/battle-preview.png             what a battle looks like
  docs/evolve-preview.png             the Catfruit Evolution window
```

## Simplifications vs. the original

- Not modelled: treasures, combos, talents, metal killer, multi-range LD (only the first range), wave block, and the cat-side zombie behaviour.
- No save data. The lineup and level reset each session.

> **Copyright:** The Battle Cats art and names belong to PONOS, and PAC-MAN belongs to Bandai Namco. This is a fan project: keep the place private or for personal testing.
