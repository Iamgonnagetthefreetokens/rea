#!/usr/bin/env python3
"""Render animated sprite atlases for the Roblox remake and embed them.

For every unit/enemy model it renders a few frames of the real animations
(walk, idle, attack, knockback) onto one atlas image. Two outputs:

  * Lua modules under src/shared/BattleCats/SpriteData/ holding each atlas as
    zstd-compressed, palette-indexed pixels in base64. The game decodes them at
    runtime with EncodingService and paints an EditableImage, so the art shows
    up with NO uploading at all.
  * PNG files (roblox/assets/atlases/*.png) of the same atlases, for creators
    who prefer to upload the art (see SETUP-GUIDE.md, "Option B").

    python bc_roblox_sprites.py <bcu org dir> <apk extracted dir> [--only cats|enemies] [--limit N]

Sources: BCU asset packs (bcu_assets.py) contain every unit and enemy model;
the APK's ImageDataLocal is used as a fallback for the newest models.
"""

from __future__ import annotations

import argparse
import base64
import json
import math
import pathlib
import sys

import numpy as np
import zstandard
from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import bc_anim  # noqa: E402

ROBLOX = HERE / "roblox"
SPRITE_DIR = ROBLOX / "src" / "server" / "SpriteData"
PNG_DIR = ROBLOX / "assets" / "atlases"
FORM_LETTERS = "fcsu"

# frames per animation and the largest cell edge in pixels
WALK_FRAMES, ATTACK_FRAMES = 4, 4
CELL_MAX = {"cat": 96, "enemy": 112}
MAX_MODULE_CHARS = 190_000
MAX_ATLAS = 1024  # EditableImage size limit
# big models get cells of CELL_MAX * (size / CELL_MAX) ** CELL_EXP: giant bosses stay sharp,
# while cats (always shown fairly small) keep a fixed cell to bound the embedded size
CELL_EXP = {"cat": 0.0, "enemy": 0.25}
PALETTE = 255      # colours per atlas (index 0 is transparent)


def find_model(kind: str, uid: int, form: int, org: pathlib.Path, apk: pathlib.Path):
    """Return (folder, base name, search dir) for a unit model or None."""
    if kind == "cat":
        base = f"{uid:03d}_{FORM_LETTERS[form]}"
        cands = [org / "unit" / f"{uid:03d}" / FORM_LETTERS[form]]
    else:
        base = f"{uid:03d}_e"
        cands = [org / "enemy" / f"{uid:03d}"]
    cands.append(apk / "ImageDataLocal")
    for folder in cands:
        if (folder / f"{base}.imgcut").exists() and (folder / f"{base}.mamodel").exists():
            return folder, base
    return None


def _robust_box(boxes: list[tuple]) -> tuple[float, float, float, float]:
    b = np.array(boxes)
    if len(b) <= 2:
        return b[:, 0].min(), b[:, 1].min(), b[:, 2].max(), b[:, 3].max()
    return (np.percentile(b[:, 0], 15), np.percentile(b[:, 1], 15),
            np.percentile(b[:, 2], 85), np.percentile(b[:, 3], 85))


def render_atlas(folder: pathlib.Path, base: str, kind: str):
    model = bc_anim.Model(folder, base, folder.parent)

    def anim(i):
        p = folder / f"{base}{i:02d}.maanim"
        return model.load_anim(p) if p.exists() else []

    walk, idle, atk, kb = anim(0), anim(1), anim(2), anim(3)
    walk_len = max(1, bc_anim.anim_length(walk)) if walk else 1
    atk_len = max(1, bc_anim.anim_length(atk)) if atk else 1
    # always include the walk cycle start and the idle pose so the box fits the body
    poses = []
    frames = {"walk": [], "attack": []}
    for k in range(WALK_FRAMES):
        poses.append(("walk", bc_anim.pose(model, walk, int(k * walk_len / WALK_FRAMES))))
    poses.append(("idle", bc_anim.pose(model, idle, 0)))
    for k in range(ATTACK_FRAMES):
        poses.append(("attack", bc_anim.pose(model, atk, int(k * atk_len / ATTACK_FRAMES))))
    poses.append(("kb", bc_anim.pose(model, kb, 0) if kb else bc_anim.pose(model, idle, 0)))
    body = [bc_anim._bbox(p) for name, p in poses if p and name in ("walk", "idle")]
    allb = [bc_anim._bbox(p) for _, p in poses if p]
    if not allb:
        return None
    bx0, by0, bx1, by1 = _robust_box(body or allb)
    ax0, ay0, ax1, ay1 = _robust_box(allb)
    # body box always fully inside; attack effects may widen it up to 1.6x
    w, h = bx1 - bx0, by1 - by0
    x0 = max(min(bx0, ax0), bx0 - 0.3 * w) - 4
    x1 = min(max(bx1, ax1), bx1 + 0.3 * w) + 4
    y0 = max(min(by0, ay0), by0 - 0.3 * h) - 4
    y1 = by1 + 4
    mw, mh = x1 - x0, y1 - y0
    # big models (bosses, ubers) get bigger cells so they are not blurry when shown large
    big = max(mw, mh)
    cell = CELL_MAX[kind] * max(1.0, big / CELL_MAX[kind]) ** CELL_EXP[kind]
    s = min(1.0, cell / big)
    cw, ch = max(1, int(math.ceil(mw * s))), max(1, int(math.ceil(mh * s)))

    cols = min(len(poses), MAX_ATLAS // cw)
    rows = math.ceil(len(poses) / cols)
    atlas = Image.new("RGBA", (cols * cw, rows * ch), (0, 0, 0, 0))
    meta_frames = {"walk": [], "idle": 0, "attack": [], "kb": 0}
    for i, (name, p) in enumerate(poses):
        img = bc_anim.render_frame(p, (x0, y0), (cw, ch), s) if p else Image.new("RGBA", (cw, ch))
        atlas.paste(img, ((i % cols) * cw, (i // cols) * ch))
        if name in ("walk", "attack"):
            meta_frames[name].append(i)
        else:
            meta_frames[name] = i
    meta = {
        "cw": cw, "ch": ch, "cols": cols, "w": atlas.width, "h": atlas.height,
        # where the unit's feet sit inside a cell, as fractions: bottom-centre of the body box
        "ax": round(((bx0 + bx1) / 2 - x0) / mw, 4), "ay": round(min(1.0, (by1 - y0) / mh), 4),
        # cell size in original game pixels: lets the game keep relative sizes
        "mw": round(mw, 1), "mh": round(mh, 1),
        "walk": meta_frames["walk"], "idle": meta_frames["idle"],
        "attack": meta_frames["attack"], "kb": meta_frames["kb"],
        "walkLen": walk_len, "atkLen": atk_len,
    }
    return atlas, meta


def encode(atlas: Image.Image, colors: int | None = None) -> tuple[str, int]:
    """Palette-index the atlas (index 0 = transparent) and zstd + base64 it.

    Payload layout (before compression): u16 width, u16 height (little
    endian), u8 N, then (N + 1) x RGBA palette (entry 0 = transparent), then
    width*height u8 palette indices."""
    rgba = np.array(atlas)
    alpha = rgba[..., 3]
    rgba[alpha < 8] = 0
    img = Image.fromarray(rgba, "RGBA")
    # quantize colours+alpha to 255 entries, reserve 0 for full transparency
    colors = colors or PALETTE
    q = img.quantize(colors=colors, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
    pal = np.array(q.getpalette(rawmode="RGBA")[: colors * 4], dtype=np.uint8).reshape(-1, 4)
    idx = np.array(q, dtype=np.uint8).astype(np.int32) + 1
    idx[alpha < 8] = 0
    n = min(colors, len(pal))
    header = np.array([atlas.width & 0xFF, atlas.width >> 8, atlas.height & 0xFF, atlas.height >> 8, n], np.uint8)
    palette = np.vstack([np.zeros((1, 4), np.uint8), pal[:n]])
    payload = header.tobytes() + palette.tobytes() + idx.astype(np.uint8).tobytes()
    comp = zstandard.ZstdCompressor(level=19).compress(payload)
    return base64.b64encode(comp).decode("ascii"), len(payload)


def render_static(paths: list[pathlib.Path], cell_max: int):
    """A castle: one or more PNGs stacked vertically (top first), as a 1-frame atlas."""
    ims = [Image.open(p).convert("RGBA") for p in paths]
    ims = [im.crop(im.getbbox()) if im.getbbox() else im for im in ims]
    w = max(im.width for im in ims)
    h = sum(im.height for im in ims)
    canvas = Image.new("RGBA", (w, h))
    y = 0
    for im in ims:
        canvas.paste(im, ((w - im.width) // 2, y), im)
        y += im.height
    s = min(1.0, cell_max / max(w, h))
    cw, ch = max(1, round(w * s)), max(1, round(h * s))
    atlas = canvas.resize((cw, ch), Image.LANCZOS)
    meta = {"cw": cw, "ch": ch, "cols": 1, "w": cw, "h": ch, "ax": 0.5, "ay": 1.0, "mw": w, "mh": h,
            "walk": [0], "idle": 0, "attack": [0], "kb": 0, "walkLen": 1, "atkLen": 1}
    return atlas, meta


def bg_sources(org: pathlib.Path) -> dict[int, tuple[pathlib.Path, tuple[int, int, int, int]]]:
    """bg id -> (png, crop rect) from battle/bg/bg.csv (col 13 = imgcut, col 15 = image id)."""
    out = {}
    csv_path = org / "battle" / "bg" / "bg.csv"
    if not csv_path.exists():
        return out
    for line in csv_path.read_text("utf-8", errors="replace").splitlines()[1:]:
        v = [x.strip() for x in line.split(",")]
        try:
            bid = int(v[0])
            cut = int(v[13]) if len(v) > 13 and v[13] else 0
            img = int(v[15]) if len(v) > 15 and v[15] else bid
        except ValueError:
            continue
        png = org / "img" / "bg" / f"bg{img:03d}.png"
        cutf = org / "battle" / "bg" / f"bg{cut:02d}.imgcut"
        if not png.exists() or not cutf.exists():
            continue
        lines = [l.strip().lstrip("\ufeff") for l in cutf.read_text("utf-8", errors="replace").splitlines()]
        try:
            x, y, w, h = [int(t) for t in lines[4].split(",")[:4]]
        except (IndexError, ValueError):
            continue
        if h > 510:  # tall skies: keep the bottom part, where the ground is
            y, h = y + h - 510, 510
        out[bid] = (png, (x, y, x + w, y + h))
    return out


def render_bg(png: pathlib.Path, rect: tuple[int, int, int, int], width: int = 512):
    im = Image.open(png).convert("RGBA").crop(rect)
    h = round(im.height * width / im.width)
    atlas = im.resize((width, h), Image.LANCZOS)
    atlas.putalpha(255)
    meta = {"cw": width, "ch": h, "cols": 1, "w": width, "h": h, "ax": 0.5, "ay": 1.0, "mw": im.width, "mh": im.height,
            "walk": [0], "idle": 0, "attack": [0], "kb": 0, "walkLen": 1, "atkLen": 1}
    return atlas, meta


def _job(job):
    key, kind, args, png_dir = job
    try:
        if kind == "static":
            r = render_static(*args)
        elif kind == "bg":
            r = render_bg(*args)
        else:
            r = render_atlas(*args)
        if not r:
            return key, None
        atlas, meta = r
        atlas.save(png_dir / f"{key}.png", optimize=True)
        b64, _ = encode(atlas)
        return key, (meta, b64)
    except Exception as e:  # noqa: BLE001 - one broken model must not stop the build
        return key, f"{type(e).__name__}: {e}"


def _load_generated():
    """Read the generated Data modules (cats, enemies, chapters) with lupa."""
    from lupa import lua51
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    data = ROBLOX / "src" / "shared" / "BattleCats" / "Data"
    cats, enemies, castles, bgs = {}, set(), set(), set()
    for p in sorted((data / "Cats").glob("Part*.lua")):
        for k, v in L.execute(p.read_text("utf-8")).items():
            cats[int(k)] = len(v.f)
    for p in sorted((data / "Enemies").glob("Part*.lua")):
        enemies.update(int(k) for k in L.execute(p.read_text("utf-8")).keys())
    for p in (data / "Chapters").glob("*.lua"):
        if p.name == "init.lua":
            continue
        for m in L.execute(p.read_text("utf-8")).maps.values():
            for st in m.stages.values():
                castles.add(st.castle)
                bgs.add(int(st.bg))
    return cats, enemies, castles, bgs


def lua_str(v) -> str:
    if isinstance(v, dict):
        return "{" + ",".join(f"{k}={lua_str(x)}" for k, x in v.items()) + "}"
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua_str(x) for x in v) + "}"
    if isinstance(v, str):
        return '"' + v + '"'
    if isinstance(v, (bool, np.bool_)):
        return "true" if v else "false"
    if isinstance(v, (int, np.integer)):
        return str(int(v))
    return repr(round(float(v), 4))


def build(a) -> None:
    import os
    from multiprocessing import Pool

    cats, enemies, castles, bgs = _load_generated()
    if a.cats != "all":
        keep = {int(x) for x in a.cats.split(",")}
        cats = {k: v for k, v in cats.items() if k in keep}
    if a.enemies != "stages":
        enemies = {int(x) for x in a.enemies.split(",")}
    PNG_DIR.mkdir(parents=True, exist_ok=True)
    jobs = []
    for cid, nforms in sorted(cats.items()):
        for form in range(nforms):
            m = find_model("cat", cid, form, a.org, a.apk)
            if m:
                jobs.append((f"c{cid}_{form + 1}", "anim", (*m, "cat"), PNG_DIR))
    for eid in sorted(enemies):
        m = find_model("enemy", eid, 0, a.org, a.apk)
        if m:
            jobs.append((f"e{eid}", "anim", (*m, "enemy"), PNG_DIR))
    img = a.org / "img"
    for c in sorted(castles):
        folder = img / c[:2]
        for name in (f"{c}_en.png", f"{c}.png"):
            if (folder / name).exists():
                jobs.append((f"k{c}", "static", ([folder / name], 160), PNG_DIR))
                break
    cat_base = [a.org / "castle" / "000" / "nyankoCastle_000_00.png", a.org / "castle" / "003" / "nyankoCastle_003_00.png"]
    if all(p.exists() for p in cat_base):
        jobs.append(("kcat", "static", (cat_base, 200), PNG_DIR))

    srcs = bg_sources(a.org)
    for b in sorted(bgs):
        if b in srcs:
            jobs.append((f"b{b}", "bg", srcs[b], PNG_DIR))

    print(f"rendering {len(jobs)} atlases on {os.cpu_count()} cores ...", flush=True)
    results, errors = {}, []
    with Pool(os.cpu_count()) as pool:
        for i, (key, r) in enumerate(pool.imap_unordered(_job, jobs, chunksize=4)):
            if isinstance(r, tuple):
                results[key] = r
            elif r:
                errors.append((key, r))
            if (i + 1) % 200 == 0:
                print(f"  {i + 1}/{len(jobs)}", flush=True)

    # Lua modules, grouped by kind and chunked by size; Index maps key -> module
    SPRITE_DIR.mkdir(parents=True, exist_ok=True)
    for old in SPRITE_DIR.glob("*.lua"):
        old.unlink()

    def order(k):
        return ({"c": 0, "e": 1, "k": 2, "b": 3}[k[0]], [int(x) if x.isdigit() else x for x in k[1:].replace("_", " ").split()])

    index, part, buf, size, total = {}, {"c": 0, "e": 0, "k": 0, "b": 0}, [], 0, 0
    current = None

    def flush():
        nonlocal buf, size
        if buf:
            (SPRITE_DIR / f"{current}.lua").write_text(
                "-- Embedded sprite atlases (generated by bc_roblox_sprites.py). Each entry: m = layout, d = zstd+base64 pixels.\n"
                "return {\n" + ",\n".join(buf) + "\n}\n", "utf-8")
        buf, size = [], 0

    for key in sorted(results, key=order):
        meta, b64 = results[key]
        group = {"c": "Cats", "e": "Enemies", "k": "Castles", "b": "Backgrounds"}[key[0]]
        entry = f'["{key}"]={{m={lua_str(meta)},d="{b64}"}}'
        if current is None or not current.startswith(group) or size + len(entry) > MAX_MODULE_CHARS:
            flush()
            part[key[0]] += 1
            current = f"{group}{part[key[0]]}"
        buf.append(entry)
        size += len(entry)
        total += len(entry)
        index[key] = current
    flush()
    (SPRITE_DIR / "Index.lua").write_text(
        "-- Sprite key -> SpriteData module name (generated by bc_roblox_sprites.py)\n"
        "-- keys: c<catId>_<form>, e<enemyId>, k<castle> (kcat = the cat base)\nreturn "
        + lua_str({f'["{k}"]': v for k, v in index.items()}) + "\n", "utf-8")
    print(f"wrote {len(results)} sprites, {total / 1e6:.1f} MB of Lua in {sum(part.values())} modules; "
          f"PNGs in {PNG_DIR}")
    if errors:
        print(f"{len(errors)} models failed, e.g.:", errors[:5])


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("org", type=pathlib.Path)
    ap.add_argument("apk", type=pathlib.Path)
    ap.add_argument("--cats", default="all", help="'all' or comma list of cat ids")
    ap.add_argument("--enemies", default="stages", help="'stages' (enemies used by included stages) or comma list")
    ap.add_argument("--test", action="store_true", help="render a few units and print sizes only")
    a = ap.parse_args()

    if a.test:
        for kind, uid, form in [("cat", 0, 0), ("cat", 25, 1), ("cat", 1, 2), ("enemy", 0, 0), ("enemy", 21, 0), ("enemy", 6, 0)]:
            m = find_model(kind, uid, form, a.org, a.apk)
            r = render_atlas(*m, kind)
            b64, raw = encode(r[0])
            r[0].save(f"/tmp/atlas_{kind}_{uid}_{form}.png")
            print(kind, uid, form, r[0].size, r[1]["cw"], r[1]["ch"], "raw", raw, "b64", len(b64))
        return
    build(a)


if __name__ == "__main__":
    main()
