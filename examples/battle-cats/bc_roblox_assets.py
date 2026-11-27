#!/usr/bin/env python3
"""Sprite pipeline for the Roblox remake.

Roblox cannot read local image files: every image has to be uploaded to get an
rbxassetid. This script does the three steps:

  1. export   render every unit that has real art in the APK to a PNG
              (idle pose, transparent background), plus deploy icons and
              stage backgrounds -> roblox/assets/upload/ + manifest.json
  2. upload   (optional) upload them with Roblox Open Cloud. Needs an API key
              with the "Assets" write permission. Alternatively, upload by
              hand in Studio (Asset Manager > Bulk Import) and paste the ids
              into manifest.json.
  3. apply    write roblox/src/shared/BattleCats/Assets.lua from manifest.json.
              Entries without an id are skipped, so those units keep the
              built-in placeholder art.

    python bc_roblox_assets.py export <extracted dir>
    ROBLOX_API_KEY=... python bc_roblox_assets.py upload --user-id 123   (or --group-id)
    python bc_roblox_assets.py apply

Unit sprites from the game are (c) PONOS. Only use them in private or test
places; uploading them to a public game can get assets moderated.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import sys
import time
import urllib.request
import uuid

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "roblox" / "assets"
UPLOAD = OUT / "upload"
MANIFEST = OUT / "manifest.json"
ASSETS_LUA = HERE / "roblox" / "src" / "shared" / "BattleCats" / "Assets.lua"
FORMS = {"f": 1, "c": 2, "s": 3, "u": 4}


def export(extracted: pathlib.Path, max_px: int = 256) -> None:
    sys.path.insert(0, str(HERE))
    import bc_anim  # noqa: E402
    from PIL import Image

    UPLOAD.mkdir(parents=True, exist_ok=True)
    manifest = json.loads(MANIFEST.read_text("utf-8")) if MANIFEST.exists() else {}
    idl = extracted / "ImageDataLocal"
    entries = {}

    # battle sprites: idle animation (_01) frame 0, falling back to the bare model
    for mm in sorted(idl.glob("*.mamodel")):
        m = re.fullmatch(r"(\d{3})_([fcsue])", mm.stem)
        if not m or not (idl / f"{mm.stem}.imgcut").exists():
            continue
        uid, kind = int(m.group(1)), m.group(2)
        try:
            model = bc_anim.Model(idl, mm.stem, extracted)
        except (FileNotFoundError, ValueError):
            continue
        anim = idl / f"{mm.stem}01.maanim"
        tracks = model.load_anim(anim) if anim.exists() else []
        draws = bc_anim.pose(model, tracks, 0)
        if not draws:
            continue
        x0, y0, x1, y1 = bc_anim._bbox(draws)
        s = min(1.0, max_px / max(x1 - x0, y1 - y0, 1))
        size = (max(1, int((x1 - x0) * s) + 2), max(1, int((y1 - y0) * s) + 2))
        img = bc_anim.render_frame(draws, (x0 - 1 / s, y0 - 1 / s), size, s)
        bb = img.getbbox()
        if not bb:
            continue
        img = img.crop(bb)
        if kind == "e":
            key, section = str(uid), "Enemies"
        else:
            key, section = f"{uid}_{FORMS[kind]}", "Cats"
        name = f"{section.lower()}_{key}.png"
        img.save(UPLOAD / name)
        entries[f"{section}:{key}"] = {"section": section, "key": key, "file": name, "w": img.width, "h": img.height}

    # deploy icons: UnitLocal/uni<id>_<form>00.png (128x128)
    for p in sorted((extracted / "UnitLocal").glob("uni*_?00.png")):
        m = re.fullmatch(r"uni(\d{3})_([fcsu])00", p.stem)
        if not m:
            continue
        img = Image.open(p).convert("RGBA")
        if img.size == (1, 1) or not img.getbbox():
            continue
        key = f"{int(m.group(1))}_{FORMS[m.group(2)]}"
        name = f"caticons_{key}.png"
        img.save(UPLOAD / name)
        entries[f"CatIcons:{key}"] = {"section": "CatIcons", "key": key, "file": name, "w": img.width, "h": img.height}

    # stage backgrounds that ship as flat PNGs
    for p in sorted((extracted / "ImageLocal").glob("bg[0-9]*.png")):
        img = Image.open(p).convert("RGBA")
        if img.size == (1, 1):
            continue
        key = str(int(p.stem[2:]))
        name = f"backgrounds_{key}.png"
        img.save(UPLOAD / name)
        entries[f"Backgrounds:{key}"] = {"section": "Backgrounds", "key": key, "file": name, "w": img.width, "h": img.height}

    for k, e in entries.items():  # keep ids already filled in
        e["asset_id"] = manifest.get(k, {}).get("asset_id", "")
    MANIFEST.write_text(json.dumps(entries, indent=1, ensure_ascii=False), "utf-8")
    counts = {}
    for e in entries.values():
        counts[e["section"]] = counts.get(e["section"], 0) + 1
    print(f"exported {len(entries)} images to {UPLOAD}: {counts}")


def _multipart(fields: dict[str, tuple[str, bytes, str]]) -> tuple[bytes, str]:
    boundary = uuid.uuid4().hex
    body = b""
    for name, (filename, data, ctype) in fields.items():
        disp = f'form-data; name="{name}"' + (f'; filename="{filename}"' if filename else "")
        body += f"--{boundary}\r\nContent-Disposition: {disp}\r\nContent-Type: {ctype}\r\n\r\n".encode() + data + b"\r\n"
    body += f"--{boundary}--\r\n".encode()
    return body, f"multipart/form-data; boundary={boundary}"


def upload(user_id: str | None, group_id: str | None) -> None:
    key = os.environ.get("ROBLOX_API_KEY")
    if not key:
        sys.exit("set ROBLOX_API_KEY (create.roblox.com > Open Cloud > API Keys, Assets: read+write)")
    creator = {"groupId": str(group_id)} if group_id else {"userId": str(user_id)}
    manifest = json.loads(MANIFEST.read_text("utf-8"))
    for k, e in manifest.items():
        if e.get("asset_id"):
            continue
        req = {"assetType": "Decal", "displayName": f"BC {e['section']} {e['key']}"[:50],
               "description": "Battle Cats remake sprite", "creationContext": {"creator": creator}}
        body, ctype = _multipart({
            "request": ("", json.dumps(req).encode(), "application/json"),
            "fileContent": (e["file"], (UPLOAD / e["file"]).read_bytes(), "image/png"),
        })
        r = urllib.request.Request("https://apis.roblox.com/assets/v1/assets", data=body, method="POST",
                                   headers={"x-api-key": key, "Content-Type": ctype})
        op = json.loads(urllib.request.urlopen(r).read())
        asset_id = op.get("response", {}).get("assetId")
        while not asset_id:
            time.sleep(1.5)
            r = urllib.request.Request(f"https://apis.roblox.com/assets/v1/{op['path']}", headers={"x-api-key": key})
            op = json.loads(urllib.request.urlopen(r).read())
            if op.get("done"):
                asset_id = op.get("response", {}).get("assetId")
                if not asset_id:
                    print("  failed:", k, op)
                    break
        if asset_id:
            e["asset_id"] = str(asset_id)
            print(f"  {k} -> {asset_id}")
            MANIFEST.write_text(json.dumps(manifest, indent=1, ensure_ascii=False), "utf-8")
    print("done; now run: python bc_roblox_assets.py apply")


def apply() -> None:
    manifest = json.loads(MANIFEST.read_text("utf-8")) if MANIFEST.exists() else {}
    sections = {"Cats": [], "CatIcons": [], "Enemies": [], "Backgrounds": []}
    for e in manifest.values():
        aid = str(e.get("asset_id", "")).strip()
        if not aid:
            continue
        image = aid if aid.startswith("rbx") else f"rbxassetid://{aid}"
        k = f'["{e["key"]}"]' if "_" in e["key"] else f'[{e["key"]}]'
        sections[e["section"]].append(f'\t\t{k} = {{ image = "{image}", w = {e["w"]}, h = {e["h"]} }},')
    lines = ["-- Generated by bc_roblox_assets.py apply. Missing entries use placeholder art.", "return {"]
    for name, rows in sections.items():
        lines.append(f"\t{name} = {{")
        lines.extend(sorted(rows))
        lines.append("\t},")
    lines.append("}")
    ASSETS_LUA.write_text("\n".join(lines) + "\n", "utf-8")
    print(f"wrote {ASSETS_LUA} ({sum(len(v) for v in sections.values())} images)")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    e = sub.add_parser("export"); e.add_argument("extracted", type=pathlib.Path)
    u = sub.add_parser("upload"); u.add_argument("--user-id"); u.add_argument("--group-id")
    sub.add_parser("apply")
    a = ap.parse_args()
    if a.cmd == "export":
        export(a.extracted)
    elif a.cmd == "upload":
        if not (a.user_id or a.group_id):
            sys.exit("pass --user-id or --group-id")
        upload(a.user_id, a.group_id)
    else:
        apply()


if __name__ == "__main__":
    main()
