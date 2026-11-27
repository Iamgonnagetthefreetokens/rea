#!/usr/bin/env python3
"""Build readable cat / enemy stat tables from extracted Battle Cats data.

Run bc_extract.py first, then:
    python bc_database.py <extracted dir> <output dir>

Writes cats.csv and enemies.csv (base, level-1 stats).

Column meanings were decoded by cross-checking known in-game values
(e.g. Basic Cat: 100 HP / 8 ATK / 140 range / 75 cost in Chapter 1;
Doge: 90 HP / 8 ATK / traitless). Fields not listed here are left out
rather than guessed.
"""

from __future__ import annotations

import csv
import pathlib
import sys

CAT_TRAITS = {10: "red", 16: "floating", 17: "black", 18: "metal", 19: "traitless",
              20: "angel", 21: "alien", 22: "zombie"}
ENEMY_TRAITS = {10: "red", 13: "floating", 14: "black", 15: "metal", 16: "traitless",
                17: "angel", 18: "alien", 19: "zombie"}
FORMS = ["normal", "evolved", "true", "ultra"]


def ints(line: str) -> list[int]:
    line = line.split("//", 1)[0]
    out = []
    for tok in line.strip().strip(",").split(","):
        tok = tok.strip()
        if tok.lstrip("-").isdigit():
            out.append(int(tok))
    return out


def read_lines(path: pathlib.Path) -> list[str]:
    return [l for l in path.read_text("utf-8", errors="replace").splitlines() if l.strip()]


def traits(row: list[int], table: dict[int, str]) -> str:
    return "|".join(name for idx, name in table.items() if idx < len(row) and row[idx] == 1)


def build_cats(root: pathlib.Path, out: pathlib.Path) -> int:
    data, res = root / "DataLocal", root / "resLocal"
    rows = []
    cat_id = 0
    while (stat_file := data / f"unit{cat_id + 1:03d}.csv").exists():
        names_file = res / f"Unit_Explanation{cat_id + 1}_en.csv"
        names = [l.split("|")[0] for l in read_lines(names_file)] if names_file.exists() else []
        for form, line in enumerate(read_lines(stat_file)[:4]):
            s = ints(line)
            if len(s) < 23:
                continue
            rows.append({
                "id": cat_id, "form": FORMS[form],
                "name": names[form] if form < len(names) else "",
                "hp": s[0], "knockbacks": s[1], "speed": s[2], "attack": s[3],
                "attack_cooldown_frames": s[4] * 2, "range": s[5],
                "cost_ch1": int(s[6] * 1.5), "recharge_frames_base": s[7] * 2,
                "width": s[9], "area_attack": bool(s[12]), "foreswing_frames": s[13],
                "targets": traits(s, CAT_TRAITS),
            })
        cat_id += 1
    write(out / "cats.csv", rows)
    return cat_id


def build_enemies(root: pathlib.Path, out: pathlib.Path) -> int:
    stats = read_lines(root / "DataLocal" / "t_unit.csv")[2:]  # first 2 rows are placeholders
    names = (root / "resLocal" / "Enemyname.tsv").read_text("utf-8", errors="replace").splitlines()
    rows = []
    for eid, line in enumerate(stats):
        s = ints(line)
        if len(s) < 20:
            continue
        rows.append({
            "id": eid, "name": names[eid].strip() if eid < len(names) else "",
            "hp": s[0], "knockbacks": s[1], "speed": s[2], "attack": s[3],
            "attack_cooldown_frames": s[4] * 2, "range": s[5], "money_drop": s[6],
            "width": s[8], "area_attack": bool(s[11]), "foreswing_frames": s[12],
            "traits": traits(s, ENEMY_TRAITS),
        })
    write(out / "enemies.csv", rows)
    return len(rows)


def write(path: pathlib.Path, rows: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    root, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    print(f"cats:    {build_cats(root, out)}")
    print(f"enemies: {build_enemies(root, out)}")


if __name__ == "__main__":
    main()
