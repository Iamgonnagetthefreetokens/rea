#!/usr/bin/env python3
"""Build the Roblox Battle Cats remake.

    python bc_roblox.py data  <apk extracted dir> <db dir> <bcu org dir>
    python bc_roblox.py place [out.rbxlx]

`data` writes Lua modules (cats with every ability, enemies, stages, unlock and
level-up tables) into roblox/src/shared/BattleCats/Data. `place` packs the
whole src/ tree into a place file that opens in Roblox Studio. Sprites are
built separately by bc_roblox_sprites.py.

Run bc_extract.py, bc_database.py, bc_stages.py and bcu_assets.py first.
Ability columns follow BCU_java_util_common battle/data/DataUnit.java and
DataEnemy.java (verified against known units: Axe Cat strong vs red, Metal
Cat metal, Ice Cat freeze, Moneko crit, Crazed Gross Cat wave, Nerd Cat LD).
"""

from __future__ import annotations

import csv
import html
import json
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from bc_database import ints, read_lines  # noqa: E402

ROBLOX = HERE / "roblox"
SRC = ROBLOX / "src"
DATA = SRC / "shared" / "BattleCats" / "Data"

CHAPTERS = [  # (module key, display name, order, [(series in stages.json, map ids or None = all)])
    ("EoC", "Empire of Cats", 1, [("EoC", None)]),
    ("RN", "Stories of Legend", 2, [("RN", None)]),
    ("RNA", "Uncanny Legends", 3, [("RNA", None)]),
    ("RND", "Zero Legends", 4, [("RND", None)]),
    ("PAC", "PAC-MAN Collab", 5, [("RC", {271, 272}), ("RCA", {27})]),
]
FORM_LETTERS = "fcsu"
CAT_TRAITS = {10: "red", 16: "floating", 17: "black", 18: "metal", 19: "traitless",
              20: "angel", 21: "alien", 22: "zombie", 78: "relic"}
ENEMY_TRAITS = {10: "red", 13: "floating", 14: "black", 15: "metal", 16: "traitless",
                17: "angel", 18: "alien", 19: "zombie", 48: "witch", 71: "eva", 72: "relic"}
VOLC_ITV = 20


# ---------------------------------------------------------------- cat forms that really exist
def unit_has_model(cid: int, form: int, org: pathlib.Path, extracted: pathlib.Path) -> bool:
    base = f"{cid:03d}_{FORM_LETTERS[form]}"
    return any((d / f"{base}.imgcut").exists() for d in (org / "unit" / f"{cid:03d}" / FORM_LETTERS[form], extracted / "ImageDataLocal"))


def egg_form(cid: int, form: int, org: pathlib.Path) -> bool:
    """Egg cats: forms 1-2 are eggs (art in img/m/), only the hatched 3rd form has a unit model."""
    return form < 2 and (org / "unit" / f"{cid:03d}" / "s").is_dir() and not (org / "unit" / f"{cid:03d}" / "f").is_dir()


def _split_top(body: str) -> list[str]:
    """Split the inside of a Lua table constructor at depth-0 commas (strings respected)."""
    out, depth, cur, i, q = [], 0, [], 0, None
    while i < len(body):
        ch = body[i]
        if q:
            cur.append(ch)
            if ch == "\\":
                cur.append(body[i + 1]); i += 1
            elif ch == q:
                q = None
        elif ch in "\"'":
            q = ch; cur.append(ch)
        elif ch == "{":
            depth += 1; cur.append(ch)
        elif ch == "}":
            depth -= 1; cur.append(ch)
        elif ch == "," and depth == 0:
            out.append("".join(cur)); cur = []
        else:
            cur.append(ch)
        i += 1
    if cur:
        out.append("".join(cur))
    return out


def prune_forms(org: pathlib.Path, extracted: pathlib.Path) -> None:
    """Drop cat forms that have no art in the game (phantom true forms) from the generated Data/Cats."""
    folder = DATA / "Cats"
    dropped = 0
    for part in sorted(folder.glob("Part*.lua")):
        lines = part.read_text("utf-8").split("\n")
        for li, line in enumerate(lines):
            m = re.match(r"^\[(\d+)\]=\{(.*)\}(,?)$", line)
            if not m:
                continue
            cid, fields, comma = int(m.group(1)), _split_top(m.group(2)), m.group(3)
            kv = {f.split("=", 1)[0]: i for i, f in enumerate(fields)}
            names = _split_top(fields[kv["n"]][3:-1])
            forms = _split_top(fields[kv["f"]][3:-1])
            keep = len(forms)
            for form in range(1, len(forms)):
                if not unit_has_model(cid, form, org, extracted) and not egg_form(cid, form, org):
                    keep = form
                    break
            if keep < len(forms):
                dropped += len(forms) - keep
                fields[kv["n"]] = "n={" + ",".join(names[:keep]) + "}"
                fields[kv["f"]] = "f={" + ",".join(forms[:keep]) + "}"
                if keep < 3 and "tf" in kv:
                    fields[kv["tf"]] = "tf=false"
                if keep < 4 and "uf" in kv:
                    fields[kv["uf"]] = "uf=false"
                lines[li] = f"[{cid}]={{" + ",".join(fields) + "}" + comma
        part.write_text("\n".join(lines), "utf-8")
    print(f"dropped {dropped} cat forms that have no art")


# ---------------------------------------------------------------- Lua output
def lua(v) -> str:
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return repr(round(v, 4))
    if isinstance(v, str):
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        parts = []
        for k, x in v.items():
            key = f"[{k}]" if isinstance(k, int) else (k if re.fullmatch(r"[A-Za-z_]\w*", k) else f"[{lua(k)}]")
            parts.append(f"{key}={lua(x)}")
        return "{" + ",".join(parts) + "}"
    raise TypeError(type(v))


def write_chunked(folder: pathlib.Path, header: str, items: dict, chunk_chars: int = 90_000) -> None:
    """Write a big table as init.lua (merging) + Part<N>.lua children."""
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("Part*.lua"):
        old.unlink()
    (folder / "init.lua").write_text(
        f"-- {header}\n-- Generated by bc_roblox.py; merges the Part modules below.\n"
        "local t = {}\nfor _, child in ipairs(script:GetChildren()) do\n"
        "\tif child:IsA(\"ModuleScript\") then\n\t\tfor k, v in pairs(require(child)) do t[k] = v end\n\tend\nend\nreturn t\n",
        "utf-8")
    part, buf, size = 1, [], 0

    def flush():
        nonlocal part, buf, size
        if buf:
            (folder / f"Part{part}.lua").write_text("return {\n" + ",\n".join(buf) + "\n}\n", "utf-8")
            part, buf, size = part + 1, [], 0

    for k, v in items.items():
        line = f"[{k}]={lua(v)}" if isinstance(k, int) else f"{lua(k)}={lua(v)}"
        buf.append(line)
        size += len(line)
        if size > chunk_chars:
            flush()
    flush()


# ---------------------------------------------------------------- abilities
def _g(s: list[int], i: int) -> int:
    return s[i] if i < len(s) else 0


def cat_abilities(s: list[int]) -> dict:
    g = lambda i: _g(s, i)  # noqa: E731
    ab: dict = {}
    if g(23): ab["strong"] = 1
    if g(24): ab["kb"] = g(24)
    if g(25): ab["freeze"] = [g(25), g(26)]
    if g(27): ab["slow"] = [g(27), g(28)]
    if g(29): ab["resist"] = 1
    if g(30): ab["massive"] = 1
    if g(31): ab["crit"] = g(31)
    if g(32): ab["only"] = 1
    if g(33): ab["bounty"] = 1
    if g(34): ab["base"] = 1
    if g(35): ab["wave"] = [g(35), max(1, g(36)), 1 if g(94) == 1 else 0]
    if g(37): ab["weaken"] = [g(37), g(38), g(39)]
    if g(40): ab["strengthen"] = [g(40), g(41)]
    if g(42): ab["survive"] = g(42)
    if g(43): ab["metal"] = 1
    if g(45): ab["ld"] = [g(44), g(45)]
    imm = [n for i, n in ((46, "wave"), (48, "kb"), (49, "freeze"), (50, "slow"), (51, "weaken"),
                          (75, "warp"), (79, "curse"), (90, "toxic"), (91, "surge")) if g(i) == 1]
    if imm: ab["imm"] = imm
    if g(52): ab["zkill"] = 1
    if g(53): ab["wkill"] = 1
    if g(77): ab["ekill"] = 1
    if g(80): ab["tough"] = 1
    if g(81): ab["insane"] = 1
    if g(70): ab["barrierbreak"] = g(70)
    if g(82): ab["savage"] = [g(82), g(83)]
    if g(84): ab["dodge"] = [g(84), g(85)]
    if g(86): ab["surge"] = [g(86), g(87) // 4, g(87) // 4 + g(88) // 4, g(89) * VOLC_ITV, 1 if g(108) == 1 else 0]
    if g(92): ab["curse"] = [g(92), g(93)]
    if g(59):
        hits = [[g(3), g(13), 1 if g(63) else 0], [g(59), g(61), g(64)]]
        if g(60): hits.append([g(60), g(62), g(65)])
        ab["multi"] = hits
    return ab


def enemy_abilities(s: list[int]) -> dict:
    g = lambda i: _g(s, i)  # noqa: E731
    ab: dict = {}
    if g(20): ab["kb"] = g(20)
    if g(21): ab["freeze"] = [g(21), g(22)]
    if g(23): ab["slow"] = [g(23), g(24)]
    if g(25): ab["crit"] = g(25)
    if g(26): ab["base"] = 1
    if g(27): ab["wave"] = [g(27), max(1, g(28)), 1 if g(86) == 1 else 0]
    if g(29): ab["weaken"] = [g(29), g(30), g(31)]
    if g(32): ab["strengthen"] = [g(32), g(33)]
    if g(34): ab["survive"] = g(34)
    if g(36): ab["ld"] = [g(35), g(36)]
    imm = [n for i, n in ((37, "wave"), (39, "kb"), (40, "freeze"), (41, "slow"), (42, "weaken"), (70, "warp")) if g(i) == 1]
    if imm: ab["imm"] = imm
    if g(43): ab["burrow"] = [g(43), g(44) // 4]
    if g(45): ab["revive"] = [g(45), g(46), g(47)]
    if g(64): ab["barrier"] = g(64)
    if g(65): ab["warp"] = [g(65), g(66), g(67) // 4]
    if g(73): ab["curse"] = [g(73), g(74)]
    if g(75): ab["savage"] = [g(75), g(76)]
    if g(77): ab["dodge"] = [g(77), g(78)]
    if g(79): ab["toxic"] = [g(79), g(80)]
    if g(81): ab["surge"] = [g(81), g(82) // 4, g(82) // 4 + g(83) // 4, g(84) * VOLC_ITV, 1 if g(102) == 1 else 0]
    if g(55):
        hits = [[g(3), g(12), 1 if g(59) else 0], [g(55), g(57), g(60)]]
        if g(56): hits.append([g(56), g(58), g(61)])
        ab["multi"] = hits
    return ab


def traits(s: list[int], table: dict[int, str]) -> list[str]:
    return [name for idx, name in table.items() if _g(s, idx) == 1]


def clean_name(name: str) -> str | None:
    name = (name or "").strip()
    if not name or re.fullmatch(r"\d+_\d+", name) or "ダミー" in name or name.startswith("＠"):
        return None
    return name


def anim_len(path: pathlib.Path) -> int:
    """Length in frames of a .maanim (max keyframe over looping-agnostic tracks)."""
    if not path.exists():
        return 0
    lines = [l.strip().lstrip("\ufeff") for l in path.read_text("utf-8", errors="replace").splitlines()]
    try:
        n, i, best = int(lines[2]), 3, 0
        for _ in range(n):
            head = ints(lines[i])
            k = int(lines[i + 1])
            frames = [ints(lines[i + 2 + j])[0] for j in range(k)]
            if frames and (len(head) < 3 or head[2] != -1):
                best = max(best, max(frames) - min(0, min(frames)))
            i += 2 + k
        return best
    except (IndexError, ValueError):
        return 0


# ---------------------------------------------------------------- data
def bg_table(org: pathlib.Path) -> dict[int, list]:
    out = {}
    p = org / "battle" / "bg" / "bg.csv"
    if p.exists():
        for line in read_lines(p)[1:]:
            v = ints(line)
            if len(v) >= 13:
                out[v[0]] = [v[1:4], v[4:7], v[7:10], v[10:13]]  # sky top/bottom, ground top/bottom
    return out


def build_data(extracted: pathlib.Path, db: pathlib.Path, org: pathlib.Path) -> None:
    stages = json.loads((db / "stages.json").read_text("utf-8"))
    bgs = bg_table(org)

    # --- chapters / stages
    used_enemies: set[int] = set()
    used_bgs: set[int] = set()
    chapter_meta = []
    for key, title, order, sources in CHAPTERS:
        rows = []
        for si, (series, wanted) in enumerate(sources):
            for s in stages.get(series, []):
                if wanted is not None and s["map"] not in wanted:
                    continue
                if series == "EoC" and s["stage"] >= 48:
                    continue
                rows.append(dict(s, map=si * 100000 + s["map"], series=series))
        if not rows:
            continue
        maps: dict[int, list] = {}
        for s in sorted(rows, key=lambda s: (s["map"], s["stage"])):
            if not s["enemies"]:
                continue
            e = []
            for en in s["enemies"]:
                used_enemies.add(en["enemy_id"])
                cnt = 0 if en["count"] == "unlimited" else int(en["count"])
                e.append([en["enemy_id"], cnt, en["first_spawn"], en["respawn_min"], en["respawn_max"],
                          en["base_hp_trigger_pct"], 1 if en["boss"] else 0, en["magnification_pct"],
                          en["layer"][0], en["layer"][1]])
            name = s["name"] if clean_name(s["name"]) else f"Stage {s['stage'] + 1}"
            idx = len(maps.get(s["map"], []))
            xp = s.get("xp") or 0
            if s["series"] == "EoC":
                castle = f"ec{s['stage']:03d}"
                xp = xp or (800 + 250 * s["stage"])
            else:
                castle = f"rc{s['castle_id']:03d}" if s.get("castle_id") is not None else "rc000"
                xp = xp or 1500 + 50 * (s.get("energy") or 0)
            bg = s["background_id"] or 0
            used_bgs.add(bg)
            maps.setdefault(s["map"], []).append({
                "name": name, "energy": s["energy"] or 0, "width": s["width"], "baseHp": s["base_hp"],
                "maxEnemies": s["max_enemies"], "bg": bg, "castle": castle, "xp": xp, "e": e})
        map_list = []
        for mid, sts in sorted(maps.items()):
            mname = title if key == "EoC" else f"{len(map_list) + 1}. {sts[0]['name']}"
            map_list.append({"name": mname, "stages": sts})
        chapter_meta.append((key, title, order, map_list))

    chap_dir = DATA / "Chapters"
    chap_dir.mkdir(parents=True, exist_ok=True)
    for old in chap_dir.glob("*.lua"):
        old.unlink()
    (chap_dir / "init.lua").write_text(
        "-- Stage chapters (generated by bc_roblox.py). Returns an ordered list.\n"
        "local list = {}\nfor _, child in ipairs(script:GetChildren()) do\n"
        "\tif child:IsA(\"ModuleScript\") then list[#list + 1] = require(child) end\nend\n"
        "table.sort(list, function(a, b) return a.order < b.order end)\nreturn list\n", "utf-8")
    for key, title, order, map_list in chapter_meta:
        body = lua({"key": key, "name": title, "order": order, "maps": map_list})
        (chap_dir / f"{key}.lua").write_text(f"-- {title} (generated)\nreturn {body}\n", "utf-8")

    # --- backgrounds: sky/ground colours for every bg the stages use
    (DATA / "Backgrounds.lua").write_text(
        "-- Stage background colours from bg.csv: {skyTop, skyBottom, groundTop, groundBottom} (generated)\nreturn "
        + lua({b: bgs[b] for b in sorted(used_bgs) if b in bgs}) + "\n", "utf-8")

    # --- enemies (only the ones stages use)
    stats = read_lines(extracted / "DataLocal" / "t_unit.csv")[2:]
    enemies = {}
    with (db / "enemies.csv").open(encoding="utf-8") as f:
        names = {int(r["id"]): r["name"] for r in csv.DictReader(f)}
    for eid in sorted(used_enemies):
        if eid >= len(stats):
            continue
        s = ints(stats[eid])
        al = anim_len(org / "enemy" / f"{eid:03d}" / f"{eid:03d}_e02.maanim") or \
            anim_len(extracted / "ImageDataLocal" / f"{eid:03d}_e02.maanim")
        enemies[eid] = {
            "n": clean_name(names.get(eid, "")) or f"Enemy {eid}",
            "s": [s[0], s[1], s[2], s[3], s[4] * 2, s[5], s[6], s[11], s[12]],
            "t": traits(s, ENEMY_TRAITS) or ["traitless"],
            "ab": enemy_abilities(s) or False,
            "al": al,
            # death animation (battle/soul/NNN), -1 = none
            "d": s[54] if len(s) > 54 else -1,
        }
    write_chunked(DATA / "Enemies", "Enemy stats keyed by enemy id (s = hp,kb,speed,atk,tba,range,money,area,pre)", enemies)

    # --- cats: every form with a real name, plus unlock / level-up tables
    buy = read_lines(extracted / "DataLocal" / "unitbuy.csv")
    growth = read_lines(extracted / "DataLocal" / "unitlevel.csv")
    cats: dict[int, dict] = {}
    with (db / "cats.csv").open(encoding="utf-8") as f:
        cat_names: dict[int, list] = {}
        for r in csv.DictReader(f):
            cat_names.setdefault(int(r["id"]), []).append(r["name"])
    cid = 0
    while (stat_file := extracted / "DataLocal" / f"unit{cid + 1:03d}.csv").exists():
        lines = read_lines(stat_file)[:4]
        names_ = cat_names.get(cid, [])
        forms, fnames = [], []
        for form, line in enumerate(lines):
            nm = clean_name(names_[form]) if form < len(names_) else None
            s = ints(line)
            if not nm or len(s) < 23:
                break
            letter = FORM_LETTERS[form]
            # unitNNN.csv always has a 3rd line; it is only a real true form if the game has its model
            # (otherwise it repeats the evolved form under the same name and has no art)
            if form >= 1 and not unit_has_model(cid, form, org, extracted) and not egg_form(cid, form, org):
                break
            al = anim_len(org / "unit" / f"{cid:03d}" / letter / f"{cid:03d}_{letter}02.maanim") or \
                anim_len(extracted / "ImageDataLocal" / f"{cid:03d}_{letter}02.maanim")
            forms.append([s[0], s[1], s[2], s[3], s[4] * 2, s[5], int(s[6] * 1.5), s[7] * 2,
                          s[12], s[13], traits(s, CAT_TRAITS), cat_abilities(s) or False, al,
                          s[67] if len(s) > 67 else 0])
            fnames.append(nm)
        if forms:
            b = ints(buy[cid]) if cid < len(buy) else []
            gr = ints(growth[cid]) if cid < len(growth) else []
            cats[cid] = {
                "n": fnames, "f": forms,
                "r": _g(b, 13), "u": _g(b, 0) if _g(b, 13) == 0 else -1, "ux": _g(b, 1),
                "xp": b[2:12] if len(b) >= 12 else [500] * 10,
                "ml": _g(b, 50) or 20, "mp": _g(b, 51),
                "g": (gr or [20] * 20)[:20],
            }
            # evolution costs (unitbuy.csv, as read by BCU Unit.UnitInfo): true form at level b[25]
            # for b[27] XP + catfruit (id, count) x5; ultra form at b[26] for b[38] XP + b[39..48]
            def evo(lv_i, xp_i, fr_i):
                if len(b) <= fr_i + 9 or b[lv_i] == -1:
                    return False
                fruit = [[b[fr_i + 2 * k], b[fr_i + 2 * k + 1]] for k in range(5) if b[fr_i + 2 * k + 1] > 0]
                return [b[lv_i], b[xp_i], fruit]
            cats[cid]["tf"] = evo(25, 27, 28)
            cats[cid]["uf"] = evo(26, 38, 39)
        cid += 1
    write_chunked(DATA / "Cats", "Cat stats keyed by cat id (.n names, .f forms, .r rarity, .xp level costs, .g growth)", cats)

    total = sum(len(m["stages"]) for *_, ml in chapter_meta for m in ml)
    nab = sum(1 for c in cats.values() for f in c["f"] if f[11])
    print(f"cats: {len(cats)} ({nab} forms with abilities)  enemies: {len(enemies)}  chapters: {len(chapter_meta)}  stages: {total}")


# ---------------------------------------------------------------- place file
class Ref:
    n = 0

    @classmethod
    def next(cls) -> str:
        cls.n += 1
        return f"RBX{cls.n:08X}"


def cdata(src: str) -> str:
    return "<![CDATA[" + src.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def item(cls: str, name: str, children: list[str] = (), source: str | None = None,
         props: str = "") -> str:
    p = f'<string name="Name">{html.escape(name)}</string>{props}'
    if source is not None:
        p += f'<ProtectedString name="Source">{cdata(source)}</ProtectedString>'
    return f'<Item class="{cls}" referent="{Ref.next()}"><Properties>{p}</Properties>{"".join(children)}</Item>'


def tree(path: pathlib.Path) -> list[str]:
    """Rojo-style conversion of a directory into Roblox items."""
    out = []
    for p in sorted(path.iterdir()):
        if p.is_dir():
            kids = tree(p)
            for init, cls in (("init.lua", "ModuleScript"), ("init.client.lua", "LocalScript"),
                              ("init.server.lua", "Script")):
                if (p / init).exists():
                    out.append(item(cls, p.name, kids, (p / init).read_text("utf-8")))
                    break
            else:
                out.append(item("Folder", p.name, kids))
        elif p.suffix == ".lua" and not p.name.startswith("init."):
            stem = p.name[:-4]
            if stem.endswith(".client"):
                out.append(item("LocalScript", stem[:-7], source=p.read_text("utf-8")))
            elif stem.endswith(".server"):
                out.append(item("Script", stem[:-7], source=p.read_text("utf-8")))
            else:
                out.append(item("ModuleScript", stem, source=p.read_text("utf-8")))
    return out


def build_place(out: pathlib.Path) -> None:
    shared = tree(SRC / "shared")
    client = tree(SRC / "client")
    server = tree(SRC / "server")
    body = "".join([
        item("ReplicatedStorage", "ReplicatedStorage", shared),
        item("ServerScriptService", "ServerScriptService", server),
        item("StarterPlayer", "StarterPlayer", [item("StarterPlayerScripts", "StarterPlayerScripts", client)]),
        item("Players", "Players", props='<bool name="CharacterAutoLoads">false</bool>'),
    ])
    xml = ('<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
           'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
           'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">'
           f"{body}</roblox>")
    out.write_text(xml, "utf-8")
    print(f"wrote {out} ({out.stat().st_size // 1024} KB)")


def main() -> None:
    if len(sys.argv) >= 5 and sys.argv[1] == "data":
        build_data(pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3]), pathlib.Path(sys.argv[4]))
    elif len(sys.argv) >= 4 and sys.argv[1] == "prune-forms":
        prune_forms(pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3]))
    elif len(sys.argv) >= 2 and sys.argv[1] == "place":
        build_place(pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else ROBLOX / "BattleCats.rbxlx")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
