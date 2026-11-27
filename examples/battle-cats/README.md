# The Battle Cats 15.7.1 (EN): reverse-engineering notes

Source: `The+Battle+Cats_15.7.1_APKPure.zip.001` + `.002` from Google Drive
(a split zip of an APKPure `.xapk`). The binaries are **not** committed. They
live in the git-ignored `_reference/battlecats/` folder.

## Package layout

| Split APK | Contents |
|---|---|
| `jp.co.ponos.battlecatsen.apk` (base) | 4× `classes*.dex` (Java glue, ads/IAP SDKs), resources |
| `InstallPack.apk` | **All game data**: 43 `.pack`/`.list` pairs, sounds (`.ogg`/`.caf`), HTML/TSV |
| `config.arm64_v8a.apk` | `libnative-lib.so` (11.9 MB, the C++ game engine), `libsigner.so`, ads/crash SDKs |
| `config.en.apk`, `config.mdpi.apk` | Locale strings, density resources |

`manifest.json`: package `jp.co.ponos.battlecatsen`, versionCode 1507010, minSdk 32, targetSdk 36.

## Engine (`libnative-lib.so`)

- ELF64 AArch64. The game's own symbols are stripped, but 6,416 dynamic symbols are exported.
  These are mostly **Botan** (the crypto library), flatbuffers, and Firebase.
- 59 JNI entry points. The core loop is `jp.co.ponos.battlecats.MyActivity`:
  `sysInit`, `fsInit`, `gfxInit`, `appInit`, `appUpdateDraw`, `appTouch`,
  `appKey`, plus `request`/`onResponse*` for HTTP and `onIap*` for billing. The
  other bridges are IronSource, Tapjoy, and Google Sign-In.
- Crypto comes from Botan (`CBC_Decryption`, `ECB_Decryption`, the `AES-128/CBC` mode string).
- The pack keys are **not** stored in the binary as plain hex or raw bytes, so they are built at runtime.
- Strings name extra **server-downloaded packs** (`AMapServer.pack`, `CImageServer.pack`, …).
  These are not in the APK. The game downloads them on first launch.

## Archive format (`.list` / `.pack`)

```
.list  AES-128-ECB   key = ascii(md5("pack").hex()[:16]) = "b484857901742afc"
       plaintext:  "<count>\n" + "<name>,<offset>,<size>\n" * count

.pack  blob[offset:offset+size] for each .list entry
       ImageDataLocal*.pack  -> plaintext
       all other packs       -> AES-128-CBC, PKCS#7, CBC restarts per entry
                                EN key 0ad39e4aeaf55aa717feb1825edef521
                                EN iv  d1d7e708091941d90cdf8aa5f30bb0c2
```

Verified on 15.7.1: **41,585 files** were extracted (162 MB). Every
PNG/OGG/CSV/TSV/imgcut/mamodel/maanim passed a magic-byte or UTF-8 check.

| Pack | Files | What's inside |
|---|---|---|
| `DataLocal` | 8,962 | Game logic CSVs: `unitNNN.csv` (cat stats), `t_unit.csv` (enemy stats), `stage*.csv`, `MapStageData*.csv`, `unitbuy.csv`, `unitlevel.csv`, gacha, treasures |
| `ImageDataLocal*` | 5,161 (EN) | Sprite sheets (`.png`), cut maps (`.imgcut`), skeletal models (`.mamodel`), animations (`.maanim`) |
| `resLocal*` | ~1,130 | Localized text: `Unit_Explanation{N}_en.csv` (cat names/descriptions), `Enemyname.tsv`, `StageName*` |
| `ImageLocal`, `NumberLocal`, `UnitLocal`, `MapLocal` | small | UI art, fonts/numbers, unit icons, map art |

## Data schemas (decoded)

**`DataLocal/unitNNN.csv`**: one row per form (normal/evolved/true/ultra). Cat
id = NNN − 1. Names are in `resLocal/Unit_Explanation{NNN}_en.csv` (`|`-separated).
`0 hp, 1 knockbacks, 2 speed, 3 attack, 4 cooldown (×2 frames), 5 range, 6 price (×1.5 = Ch.1 cost),
7 recharge (×2 frames, before research), 9 width, 10 red, 12 area, 13 foreswing,
16 floating, 17 black, 18 metal, 19 traitless, 20 angel, 21 alien, 22 zombie`.

**`DataLocal/t_unit.csv`**: enemy id = row − 2. Names are in `resLocal/Enemyname.tsv` (one per line).
`0 hp, 1 kb, 2 speed, 3 attack, 4 cooldown, 5 range, 6 money, 8 width, 10 red, 11 area,
12 foreswing, 13 floating, 14 black, 15 metal, 16 traitless, 17 angel, 18 alien, 19 zombie`.

Spot checks: Basic Cat 100 HP / 8 ATK / 140 range / 75¢. Bahamut 5,000 ATK / 4,500¢.
Doge 90 HP traitless. Bore 400,000 HP red. Cat Machine targets red+alien.

## Tools

```bash
pip install pycryptodome
python bc_extract.py  <InstallPack>/assets  extracted/   # decrypt + unpack every pack
python bc_database.py extracted/  db/                    # -> db/cats.csv, db/enemies.csv
```

Output on 15.7.1: 882 cats (all forms → `cats.csv`), 792 enemies (`enemies.csv`).

## Roblox remake

`bc_roblox.py` and `bc_roblox_assets.py` turn the decoded data into a playable 2D Roblox game. The game has 773 cats, 902 stages and a battle engine with the real spawn scripts. See [`roblox/README.md`](roblox/README.md); open `roblox/BattleCats.rbxlx` in Studio to play.
