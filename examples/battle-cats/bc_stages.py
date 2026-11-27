#!/usr/bin/env python3
"""Decode Battle Cats stage definitions into JSON + CSV.

    python bc_stages.py <extracted dir> <output dir>

Stage files (DataLocal/stage*.csv) carry their own Japanese header comments,
which give the column meanings:

  [optional] castle line   城番号                      castle id, ...
  header                   幅, 城体力, 生産最低F, 生産最高F, 背景種類, 出現最大数
                           width, base HP, min/max spawn frame, background id, max enemies
  enemy rows               ID, 出現数(0で無制限), 初登場F, 再登場最低F, 再登場最高F,
                           城連動出現％, 手前ライン, 奥ライン, ボスフラグ, 強さ倍率
                           enemy id (+2 offset), count (0 = unlimited), first spawn,
                           respawn min, respawn max, spawns when base HP <= %,
                           front layer, back layer, boss flag, magnification %
                           ("//敵は１ステージ最大１０種類": at most 10 enemy kinds per stage)

Series naming: stageR<X><map>_<stage>.csv  <->  resLocal/StageName_R<X>_en.csv
(row = map, '|'-separated column = stage)  <->  DataLocal/MapStageData<X>_<map>.csv
(energy, xp per stage, from line 3 on).
Frame values are written exactly as stored in the file, with no conversion.
"""

from __future__ import annotations

import csv
import json
import pathlib
import re
import sys
from collections import defaultdict

STAGE_RE = re.compile(r"^stage(R?[A-Z]+|Space|Normal)?(\d+)?(?:_(\d+))?(?:_\w+)?\.csv$")


def nums(line: str) -> list[int]:
    line = line.split("//", 1)[0]
    out = []
    for tok in line.replace("\t", "").split(","):
        tok = tok.strip().lstrip("\ufeff")
        if re.fullmatch(r"-?\d+", tok):
            out.append(int(tok))
    return out


def load_names(res: pathlib.Path, series: str) -> list[list[str]]:
    f = res / f"StageName_{series}_en.csv"
    if not f.exists():
        return []
    return [line.split("|") for line in f.read_text("utf-8", errors="replace").splitlines()]


def load_mapdata(data: pathlib.Path, series: str, map_id: int) -> list[list[int]]:
    key = series[1:] if series.startswith("R") else series
    f = data / f"MapStageData{key}_{map_id:03d}.csv"
    if not f.exists():
        return []
    rows = [nums(l) for l in f.read_text("utf-8", errors="replace").splitlines()[2:]]
    return [r for r in rows if r]


def parse_stage(path: pathlib.Path, enemy_names: list[str]) -> dict | None:
    lines = [nums(l) for l in path.read_text("utf-8", errors="replace").splitlines()]
    lines = [l for l in lines if l]
    if len(lines) < 2:
        return None
    castle = None
    if len(lines[0]) <= 6:  # castle line present
        castle = lines[0][0]
        lines = lines[1:]
    head = lines[0]
    if len(head) < 6:
        return None
    enemies = []
    for row in lines[1:]:
        if len(row) < 9 or row[0] == 0:
            continue
        eid = row[0] - 2
        enemies.append({
            "enemy_id": eid,
            "name": enemy_names[eid].strip() if 0 <= eid < len(enemy_names) else f"#{eid}",
            "count": row[1] or "unlimited",
            "first_spawn": row[2],
            "respawn_min": row[3],
            "respawn_max": row[4],
            "base_hp_trigger_pct": row[5],
            "layer": [row[6], row[7]],
            "boss": bool(row[8]),
            "magnification_pct": row[9] if len(row) > 9 else 100,
        })
    return {
        "castle_id": castle,
        "width": head[0],
        "base_hp": head[1],
        "spawn_frame_min": head[2],
        "spawn_frame_max": head[3],
        "background_id": head[4],
        "max_enemies": head[5],
        "enemies": enemies,
    }


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    root, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    data, res = root / "DataLocal", root / "resLocal"
    enemy_names = (res / "Enemyname.tsv").read_text("utf-8", errors="replace").splitlines()

    result: dict[str, list] = defaultdict(list)
    names_cache: dict[str, list] = {}
    map_cache: dict[tuple, list] = {}
    for path in sorted(data.glob("stage*.csv")):
        m = STAGE_RE.match(path.name)
        if not m or path.name == "stage.csv":
            continue
        series, a, b = m.group(1) or "EoC", m.group(2), m.group(3)
        if series == "Normal":
            continue  # these are map-config tables, not stages
        map_id = int(a) if a is not None and b is not None else 0
        stage_id = int(b) if b is not None else int(a or 0)
        st = parse_stage(path, enemy_names)
        if st is None:
            continue
        if series not in names_cache:
            names_cache[series] = load_names(res, series)
        names = names_cache[series]
        name = ""
        if map_id < len(names) and stage_id < len(names[map_id]):
            name = names[map_id][stage_id].strip()
        key = (series, map_id)
        if key not in map_cache:
            map_cache[key] = load_mapdata(data, series, map_id)
        md = map_cache[key]
        energy = md[stage_id][0] if stage_id < len(md) and md[stage_id] else None
        xp = md[stage_id][1] if stage_id < len(md) and len(md[stage_id]) > 1 else None
        result[series].append({"file": path.name, "map": map_id, "stage": stage_id,
                               "name": name, "energy": energy, "xp": xp, **st})

    out.mkdir(parents=True, exist_ok=True)
    (out / "stages.json").write_text(json.dumps(result, ensure_ascii=False, indent=1), "utf-8")
    with (out / "stages.csv").open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["series", "map", "stage", "name", "energy", "xp", "width", "base_hp",
                    "max_enemies", "bosses", "enemies"])
        for series, stages in result.items():
            for s in stages:
                bosses = "; ".join(e["name"] for e in s["enemies"] if e["boss"])
                ens = "; ".join(f'{e["name"]} x{e["count"]} @{e["magnification_pct"]}%' for e in s["enemies"])
                w.writerow([series, s["map"], s["stage"], s["name"], s["energy"], s["xp"],
                            s["width"], s["base_hp"], s["max_enemies"], bosses, ens])
    total = sum(len(v) for v in result.values())
    print(f"{total} stages in {len(result)} series -> {out}")
    for k, v in sorted(result.items(), key=lambda kv: -len(kv[1])):
        print(f"  {k:6} {len(v)}")


if __name__ == "__main__":
    main()
