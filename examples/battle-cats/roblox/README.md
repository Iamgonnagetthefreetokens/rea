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

Set `Config.DISPLAY_MODE = "Arcade"` to show the same 2D game on an in-world arcade screen.

## How the art works without uploads

Roblox normally needs every image uploaded to get an asset id, and bulk upload needs an Open Cloud API key. This build avoids both:

1. `bc_roblox_sprites.py` renders each unit's real animations into one atlas:
   - 4 walk frames, idle, 4 attack frames and knockback
   - plus castles and backgrounds
2. It then palette-indexes, zstd-compresses and base64-encodes each atlas into Lua modules: `src/server/SpriteData`, 212 modules, about 38 MB.
3. `SpriteServer.server.lua` sends a client only the atlases for its current battle, through a RemoteFunction.
4. `SpriteAtlas.lua` decodes them with `EncodingService` (Base64Decode + DecompressBuffer Zstd), paints an `EditableImage`, and animates by moving `ImageRectOffset` from cell to cell.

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
python tests/test_battle.py                 # bot plays 9 stages; all 902 stages smoke-run; every ability must fire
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
```

## Simplifications vs. the original

- Not modelled: treasures, combos, talents, metal killer, multi-range LD (only the first range), wave block, and the cat-side zombie behaviour.
- No save data. The lineup and level reset each session.

> **Copyright:** The Battle Cats art and names belong to PONOS, and PAC-MAN belongs to Bandai Namco. This is a fan project: keep the place private or for personal testing.
