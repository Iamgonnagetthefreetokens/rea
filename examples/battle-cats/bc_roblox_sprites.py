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



# ---------------------------------------------------------------- skeletal models (real animations)
# Each unit ships as its real sprite sheet + model + animations; the game animates the parts
# at runtime exactly like the original (and BCU) do, so every frame of every animation plays.
SHEET_SCALE = 0.7      # sheet resolution vs original (keeps the place file around 80 MB)
SHEET_COLORS = 128     # palette size for unit sheets (libimagequant, no dithering: smooth edges, no banding;
                       # 192 looks the same but makes the place ~15 MB bigger)
FX_SCALE = 1.0         # effects / UI sheets are small: keep them at full resolution
ICON_SCALE = 0.8
ANIMS = 4              # 00 walk, 01 idle, 02 attack, 03 knockback


def _parse_mamodel(path: pathlib.Path):
    L = bc_anim._lines(path)
    n = int(L[2])
    parts = []
    for line in L[3:3 + n]:
        v = bc_anim._ints(line)[:13]
        parts.append(v + [0] * (13 - len(v)))
    ints = (bc_anim._ints(L[3 + n]) + [1000, 3600, 1000])[:3] if len(L) > 3 + n else [1000, 3600, 1000]
    confs = []
    if len(L) > 4 + n and L[4 + n].strip():
        m = int(L[4 + n])
        for line in L[5 + n:5 + n + m]:
            c = bc_anim._ints(line)[:6]
            confs.append(c + [0] * (6 - len(c)))
    return parts, [x or 1 for x in ints], confs


def _parse_maanim(path: pathlib.Path, nparts: int, ncuts: int):
    """BCU MaAnim/Part semantics: keys are shifted so the first key is frame 0 (off = -first)."""
    if not path.exists():
        return {"max": 1, "t": []}
    lines = [l for l in bc_anim._lines(path) if l]
    i, tracks = 3, []
    count = int(lines[2])
    amax = 1
    for _ in range(count):
        head = bc_anim._ints(lines[i]); i += 1
        k = int(lines[i]); i += 1
        moves = []
        for j in range(k):
            mv = bc_anim._ints(lines[i + j])[:4]
            moves.append(mv + [0] * (4 - len(mv)))
        i += k
        part, mod, loop = head[0], head[1], head[2]
        if part >= nparts or part < 0:
            part = 0
        if mod == 2:
            for mv in moves:
                if mv[1] < 0 or mv[1] >= ncuts:
                    mv[1] = 0
        off = 0
        if moves and (moves[0][0] - off < 0 or loop != 1):
            doff = -moves[0][0]
            for mv in moves:
                mv[0] += doff
            off += doff
        fir = moves[0][0] if moves else 0
        smax = moves[-1][0] if moves else 0
        if loop != -1:
            gmax = fir + (smax - fir) * loop - off if loop > 1 else smax - off
        else:
            gmax = smax - min(off, 0)
        amax = max(amax, gmax)
        flat = [part, mod, loop, off, fir, smax, len(moves)]
        for mv in moves:
            flat.extend(mv)
        tracks.append(flat)
    return {"max": amax, "t": tracks}


def render_model(folder: pathlib.Path, base: str, kind: str):
    """-> (sheet image, data dict) for the Lua runtime (see Anim.lua)."""
    cut = bc_anim._lines(folder / f"{base}.imgcut")
    own = folder / f"{base}.png"
    png = own if own.exists() else bc_anim.find_png(folder, cut[2], folder.parent)
    anims = [folder / f"{base}{k:02d}.maanim" for k in range(ANIMS)]
    return render_parts(png, folder / f"{base}.imgcut", folder / f"{base}.mamodel", anims, SHEET_SCALE)


def render_parts(png: pathlib.Path, imgcut: pathlib.Path, mamodel: pathlib.Path, anim_paths: list, scale: float):
    """Any model (unit, effect, UI animation): sheet + imgcut + mamodel + a list of maanims."""
    cut = bc_anim._lines(imgcut)
    sheet = Image.open(png).convert("RGBA")
    if sheet.size == (1, 1):
        return None
    n = int(cut[3])
    cuts = []
    for line in cut[4:4 + n]:
        x, y, w, h = (bc_anim._ints(line) + [0, 0, 0, 0])[:4]
        cuts.append((x, y, max(w, 1), max(h, 1)))
    parts, ints, confs = _parse_mamodel(mamodel)
    anims = [_parse_maanim(pathlib.Path(a), len(parts), len(cuts)) for a in anim_paths]

    # cuts drawn by glow (additive) parts: the original adds them onto the scene; Roblox can only
    # alpha-blend, so turn black-backed glow sprites into straight alpha (looks the same on the field)
    glow_cuts, normal_cuts = set(), set()
    for pi, pt in enumerate(parts):
        used = {pt[2]}
        for a in anims:
            for t in a["t"]:
                if t[0] == pi and t[1] == 2:
                    used.update(t[7 + 4 * j + 1] for j in range(t[6]))
        (glow_cuts if pt[12] == 1 else normal_cuts).update(used)
    arr = np.array(sheet)
    mask = np.zeros(arr.shape[:2], bool)
    for (x, y, w, h) in cuts:
        mask[max(0, y):max(0, y + h), max(0, x):max(0, x + w)] = True
    arr[~mask] = 0
    for ci in glow_cuts - normal_cuts:
        if 0 <= ci < len(cuts):
            x, y, w, h = cuts[ci]
            reg = arr[max(0, y):y + h, max(0, x):x + w].astype(np.float32)
            pre = reg[..., :3] * (reg[..., 3:4] / 255.0)
            a = pre.max(axis=2)
            safe = np.maximum(a, 1e-3)[..., None]
            reg[..., :3] = np.clip(pre / safe * 255.0, 0, 255)
            reg[..., 3] = a
            arr[max(0, y):y + h, max(0, x):x + w] = reg.astype(np.uint8)
    sheet = Image.fromarray(arr, "RGBA")
    # crop to the used area, then downscale (EditableImage max 1024)
    bbox = sheet.getbbox() or (0, 0, 1, 1)
    ox, oy = bbox[0], bbox[1]
    sheet = sheet.crop(bbox)
    s = scale * min(1.0, 1024 / (max(sheet.size) * scale))
    sw, sh = max(1, round(sheet.width * s)), max(1, round(sheet.height * s))
    sheet = sheet.resize((sw, sh), Image.LANCZOS)
    c_out = []
    for (x, y, w, h) in cuts:
        x0, y0 = round((x - ox) * s), round((y - oy) * s)
        x1, y1 = round((x - ox + w) * s), round((y - oy + h) * s)
        x0, y0 = min(max(0, x0), sw - 1), min(max(0, y0), sh - 1)
        c_out.extend([x0, y0, max(1, min(sw, x1) - x0), max(1, min(sh, y1) - y0), w, h])
    p_out = [v for pt in parts for v in pt]
    c0 = confs[0] if confs else None
    data = {
        "c": c_out, "p": p_out, "i": ints, "sw": sw, "sh": sh,
        "cf": [c0[0], c0[2], c0[3]] if c0 else False,
        "a": [[a["max"]] + [v for t in a["t"] for v in [len(t)] + t] for a in anims],
    }
    return sheet, data


def render_icon(png: pathlib.Path):
    im = Image.open(png).convert("RGBA")
    bb = im.getbbox()
    if not bb:
        return None
    im = im.crop(bb)
    im = im.resize((max(1, round(im.width * ICON_SCALE)), max(1, round(im.height * ICON_SCALE))), Image.LANCZOS)
    meta = {"cw": im.width, "ch": im.height, "cols": 1, "w": im.width, "h": im.height}
    return im, meta


# Base85 text encoding for the embedded data (6% overhead instead of base64's 33%). The alphabet
# avoids  "  \\  ]  so the text is safe inside a Lua "string" and an XML CDATA section. Encoded
# strings start with "~" (SpriteAtlas.unpack tells them from older base64 strings).
B85 = "".join(chr(c) for c in range(33, 127) if c not in (34, 92, 93))[:85]


def b85(data: bytes) -> str:
    out = ["~"]
    n = len(data)
    full = n // 4
    if full:
        v = np.frombuffer(data[:full * 4], dtype="<u4").astype(np.int64)
        digits = np.empty((full, 5), np.uint8)
        for k in range(5):
            digits[:, k] = v % 85
            v //= 85
        alpha = np.frombuffer(B85.encode("ascii"), np.uint8)
        out.append(alpha[digits].tobytes().decode("ascii"))
    rem = n - full * 4
    if rem:
        v = int.from_bytes(data[full * 4:] + b"\0" * (4 - rem), "little")
        for _ in range(rem + 1):
            out.append(B85[v % 85])
            v //= 85
    return "".join(out)


def unb85(text: str) -> bytes:
    """Reference decoder (the game's is SpriteAtlas.unpack)."""
    vals = [B85.index(ch) for ch in text[1:]]
    out = bytearray()
    for i in range(0, len(vals) - len(vals) % 5, 5):
        v = sum(d * 85 ** k for k, d in enumerate(vals[i:i + 5]))
        out += v.to_bytes(4, "little")
    tail = vals[len(vals) - len(vals) % 5:]
    if tail:
        v = sum(d * 85 ** k for k, d in enumerate(tail))
        out += v.to_bytes(4, "little")[:len(tail) - 1]
    return bytes(out)


def pack_bytes(raw: bytes) -> str:
    return b85(zstandard.ZstdCompressor(level=19).compress(raw))


def encode(atlas: Image.Image, colors: int | None = None) -> tuple[str, int]:
    """Palette-index the atlas (index 0 = transparent) and zstd + base85 it.

    Payload layout (before compression): u16 width, u16 height (little
    endian), u8 N, then (N + 1) x RGBA palette (entry 0 = transparent), then
    width*height u8 palette indices."""
    rgba = np.array(atlas)
    alpha = rgba[..., 3]
    rgba[alpha < 8] = 0
    img = Image.fromarray(rgba, "RGBA")
    # quantize colours+alpha (libimagequant, no dithering: smooth gradients and soft edges stay
    # clean instead of the banded / jagged look of a plain octree), reserve 0 for transparency
    colors = colors or PALETTE
    try:
        import imagequant
        q = imagequant.quantize_pil_image(img, dithering_level=0.0, max_colors=colors, min_quality=0, max_quality=100)
    except ImportError:  # pragma: no cover - fallback without the imagequant package
        q = img.quantize(colors=colors, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
    pal = np.array(q.getpalette(rawmode="RGBA")[: colors * 4], dtype=np.uint8).reshape(-1, 4)
    idx = np.array(q, dtype=np.uint8).astype(np.int32) + 1
    idx[alpha < 8] = 0
    n = min(colors, len(pal))
    header = np.array([atlas.width & 0xFF, atlas.width >> 8, atlas.height & 0xFF, atlas.height >> 8, n], np.uint8)
    palette = np.vstack([np.zeros((1, 4), np.uint8), pal[:n]])
    payload = header.tobytes() + palette.tobytes() + idx.astype(np.uint8).tobytes()
    return pack_bytes(payload), len(payload)


def render_static(paths: list[pathlib.Path], cell_max: int = 0, offsets: list[tuple[int, int]] | None = None,
                  size: tuple[int, int] | None = None):
    """A castle image at native resolution (BC draws castles at 1 px per screen p).
    With offsets/size, several images are composed onto one canvas (the cat base)."""
    ims = [Image.open(p).convert("RGBA") for p in paths]
    if offsets:
        canvas = Image.new("RGBA", size)
        for im, off in zip(ims, offsets):
            canvas.alpha_composite(im, off)
    else:
        canvas = ims[0]
    w, h = canvas.size
    meta = {"cw": w, "ch": h, "cols": 1, "w": w, "h": h, "mw": w, "mh": h}
    return canvas, meta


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


# ---------------------------------------------------------------- real battle effects
# key -> (folder under org, sheet base, model, [animations]) - the same files the original uses
# (BCU EffAnim / NyCastle). Effects are played by Anim.lua exactly like the units.
def effect_defs(org: pathlib.Path, ui: pathlib.Path | None = None) -> dict:
    b = org / "battle"
    d = {}

    def add(key, folder, sheet, model, anims, cut=None):
        folder = pathlib.Path(folder)
        png, ic = folder / f"{sheet}.png", folder / f"{cut or sheet}.imgcut"
        mm = folder / f"{model}.mamodel"
        aa = [folder / f"{a}.maanim" for a in anims]
        if png.exists() and ic.exists() and mm.exists() and all(a.exists() for a in aa):
            d[key] = (png, ic, mm, aa)

    a = b / "a"
    add("fsmoke", a, "000_a", "attack_smoke", ["attack_smoke"])
    add("fwsmoke", a, "000_a", "white_smoke", ["white_smoke"])
    add("fcrit", a, "000_a", "critical", ["critical"])
    add("fshock", a, "000_a", "boss_welcome", ["boss_welcome"])
    s0 = b / "s0"
    for name in ("down", "up", "slow", "stop", "shield", "farattack", "wave_invalid", "wave_stop", "waveguard"):
        for e in ("", "_e"):
            sub_ = s0 / name
            if (sub_ / f"skill_{name}{e}.mamodel").exists():
                d[f"f{name}{e}"] = (s0 / "skill000.png", s0 / "skill000.imgcut", sub_ / f"skill_{name}{e}.mamodel",
                                    [sub_ / f"skill_{name}{e}.maanim"])
    add("finv", s0, "skill000", "skill_effect_invalid", ["skill_effect_invalid"])
    add("fzkill", b / "s1", "skill001", "skill_zombie_strong", ["skill_zombie_strong"])
    add("fbarrier", b / "s2", "skill002", "skill_barrier_e", ["skill_barrier_e", "skill_barrier_e_breaker", "skill_barrier_e_destruction"])
    add("fwarp", b / "s2", "skill002", "skill_warp", ["skill_warp_entrance", "skill_warp_exit"])
    add("fcurse", b / "s3", "skill003", "skill_curse", ["skill_curse"])
    add("fwave", b / "s4", "skill004", "skill_wave_attack", ["skill_wave_attack"])
    add("fwave_e", b / "s5", "skill005", "skill_wave_attack_e", ["skill_wave_attack_e"])
    add("fsatk", b / "s6", "skill006", "strong_attack", ["strong_attack"])
    add("fimu", b / "s7", "skill007", "skill_attack_invalid", ["skill_attack_invalid"])
    add("fpoison", b / "s8", "skill008", "skill_percentage_attack", ["skill_percentage_attack"])
    add("fvolc", b / "s9", "skill009", "skill_volcano", ["skill_volcano00", "skill_volcano01", "skill_volcano02"])
    add("fvolc_e", b / "s10", "skill010", "skill_volcano", ["skill_volcano00", "skill_volcano01", "skill_volcano02"])
    add("fmwave", b / "s12", "skill012", "skill_smallwave_attack", ["skill_smallwave_attack"])
    add("fmwave_e", b / "s13", "skill013", "skill_smallwave_attack_e", ["skill_smallwave_attack_e"])
    add("fmvolc", b / "s15", "skill015", "skill_smallvolcano", ["skill_smallvolcano00", "skill_smallvolcano01", "skill_smallvolcano02"])
    add("fmvolc_e", b / "s16", "skill016", "skill_smallvolcano_e", ["skill_smallvolcano_e00", "skill_smallvolcano_e01", "skill_smallvolcano_e02"])
    add("fmetal", b / "s20", "skill020", "skill_metal_strong", ["skill_metal_strong"])
    add("fzombie", b / "e1", "set_enemy001_zombie", "set_enemy001_zombie",
        ["set_enemy001_zombie_down", "set_enemy001_zombie_revive", "set_enemy001_zombie_back"])
    for i in range(23):
        sd = b / "soul" / f"{i:03d}"
        add(f"fsoul{i}", sd, f"battle_soul_{i:03d}", f"battle_soul_{i:03d}", [f"battle_soul_{i:03d}"])
    # the Cat Cannon: the beam fired from the base (BASE) and the blasts along the ground (ATK)
    c1 = org / "castle" / "001"
    add("fcannon", c1, "nyankoCastle_001_00_00", "nyankoCastle_001_00_01", ["nyankoCastle_001_00_01"])
    add("fcannonhit", c1, "nyankoCastle_001_00_00", "nyankoCastle_001_00_00", ["nyankoCastle_001_00_00"])
    if ui is not None:
        # the evolve animation from the Upgrade screen
        add("fevolve", ui, "evolveAnimation", "evolveAnimation_ThirdForm", ["evolveAnimation_ThirdForm"])
        add("fevolve4", ui, "evolveAnimation", "evolveAnimation_FourthForm", ["evolveAnimation_FourthForm"])
    return d


# ---------------------------------------------------------------- real UI sheets
# key -> (png, imgcut). Each ships as one image plus its cut table (meta.cuts = x,y,w,h,...).
def ui_defs(org: pathlib.Path, apk: pathlib.Path, ui: pathlib.Path | None) -> dict:
    d = {}
    il, idl = apk / "ImageLocal", apk / "ImageDataLocal"
    page = org / "page"
    cands = {
        "upower": [(ui, "img022_en", "img022_en")] if ui else [],     # Upgrade / evolve screen
        "utop": [(ui, "img008_en", "img008_en")] if ui else [],       # menu title bars
        "uxp": [(il, "img024_en", None)],                              # XP digits, Req., Owned
        "ubtn": [(il, "img006_en", None)],                             # Yes / No / Ok / back / XP
        "ubattle": [(page, "img002_en", "img002_en"), (ui, "img002_en", "img002_en")] if ui else [(page, "img002_en", "img002_en")],
        # money / level digit fonts: English sheet (cent sign, "Level", "Max") when available
        "unum": ([(ui, "img001_en", "img001_en")] if ui else []) + [(page, "img001", "img001")],
        "uinfo": [(il, "img029_en", None)],                            # Unit Info / Close / Upgrade
        "uresult": [(ui, "img004_en", None)] if ui else [],            # Victory! / Defeat... / Gained XP!!
    }
    for key, opts in cands.items():
        for folder, name, cutname in opts:
            if folder is None:
                continue
            png = folder / f"{name}.png"
            ic = (folder / f"{cutname}.imgcut") if cutname else (idl / f"{name}.imgcut")
            if png.exists() and ic.exists():
                d[key] = (png, ic)
                break
    return d


def render_ui(png: pathlib.Path, imgcut: pathlib.Path):
    im = Image.open(png).convert("RGBA")
    lines = bc_anim._lines(imgcut)
    n = int(lines[3])
    cuts = []
    for line in lines[4:4 + n]:
        v = (bc_anim._ints(line) + [0, 0, 0, 0])[:4]
        cuts.extend(v)
    s = 1.0
    if max(im.size) > 1024:
        s = 1024 / max(im.size)
        im = im.resize((round(im.width * s), round(im.height * s)), Image.LANCZOS)
        cuts = [round(c * s) for c in cuts]
    # s = sheet scale (cut sizes / s = the original's pixel sizes, used for layout)
    meta = {"cw": im.width, "ch": im.height, "cols": 1, "w": im.width, "h": im.height, "cuts": cuts, "s": round(s, 5)}
    return im, meta


def render_fruit(page: pathlib.Path):
    """All catfruit / evolution material icons on one sheet: meta.ids[i] = item id, meta.cuts."""
    # BCU's page/catfruit has only some of them; the game's APK assets have all (30-44, 160+ ...)
    found = {}
    for folder in (HERE.parents[1] / "_reference" / "battlecats" / "apk_install" / "assets", page / "catfruit"):
        for f in folder.glob("gatyaitemD_*_f.png"):
            try:
                found.setdefault(int(f.stem.split("_")[1]), f)
            except ValueError:
                pass
    files = [found[k] for k in sorted(found)]
    ims = [(int(f.stem.split("_")[1]), Image.open(f).convert("RGBA")) for f in files]
    if not ims:
        return None
    cell = 64
    cols = 1024 // cell
    rows = math.ceil(len(ims) / cols)
    sheet = Image.new("RGBA", (cols * cell, rows * cell))
    ids, cuts = [], []
    for i, (iid, im) in enumerate(ims):
        im.thumbnail((cell, cell), Image.LANCZOS)
        x, y = (i % cols) * cell, (i // cols) * cell
        sheet.alpha_composite(im, (x + (cell - im.width) // 2, y + (cell - im.height) // 2))
        ids.append(iid)
        cuts.extend([x, y, cell, cell])
    return sheet, {"cw": sheet.width, "ch": sheet.height, "cols": 1, "w": sheet.width, "h": sheet.height, "cuts": cuts, "ids": ids}


def _job(job):
    key, kind, args, png_dir = job
    try:
        if kind == "static":
            r = render_static(*args)
        elif kind == "bg":
            r = render_bg(*args)
        elif kind == "icon":
            r = render_icon(*args)
        elif kind in ("model", "fx"):
            r = render_model(*args) if kind == "model" else render_parts(*args, FX_SCALE)
            if not r:
                return key, None
            sheet, data = r
            sheet.save(png_dir / f"{key}.png", optimize=True)
            b64, _ = encode(sheet, SHEET_COLORS if kind == "model" else PALETTE)
            return key, ("model", data, b64)
        elif kind == "ui":
            r = render_ui(*args)
        elif kind == "fruit":
            r = render_fruit(*args)
        else:
            r = render_atlas(*args)
        if not r:
            return key, None
        atlas, meta = r
        atlas.save(png_dir / f"{key}.png", optimize=True)
        b64, _ = encode(atlas, {"icon": 112, "bg": 128}.get(kind))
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


def _num(v) -> str:
    if isinstance(v, (bool, np.bool_)):
        return "1" if v else "0"
    if isinstance(v, (int, np.integer)) or float(v).is_integer():
        return str(int(v))
    return repr(round(float(v), 4))


def model_text(data: dict) -> str:
    """Compact text form of a model: ';'-separated sections of ','-separated numbers:
    cuts ; parts ; units ; conf ; sheetW,sheetH ; anim1 ; anim2 ; anim3 ; anim4 (see Anim.lua)."""
    secs = [data["c"], data["p"], data["i"], data["cf"] or [], [data["sw"], data["sh"]]] + list(data["a"])
    return ";".join(",".join(_num(x) for x in sec) for sec in secs)


def pack_model(data: dict) -> str:
    """zstd + base85 of model_text (the numbers compress ~10x)."""
    return pack_bytes(model_text(data).encode("ascii"))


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
                jobs.append((f"c{cid}_{form + 1}", "model", (*m, "cat"), PNG_DIR))
            icon = a.org / "unit" / f"{cid:03d}" / FORM_LETTERS[form] / f"uni{cid:03d}_{FORM_LETTERS[form]}00.png"
            if icon.exists():
                jobs.append((f"i{cid}_{form + 1}", "icon", (icon,), PNG_DIR))
    for eid in sorted(enemies):
        m = find_model("enemy", eid, 0, a.org, a.apk)
        if m:
            jobs.append((f"e{eid}", "model", (*m, "enemy"), PNG_DIR))
    img = a.org / "img"
    for c in sorted(castles):
        folder = img / c[:2]
        for name in (f"{c}_en.png", f"{c}.png"):
            if (folder / name).exists():
                jobs.append((f"k{c}", "static", ([folder / name],), PNG_DIR))
                break
    # BCU drawNyCast: base image 130 p above the road, cannon cat 258 p above it, left edge at the base x
    cat_base = [a.org / "castle" / "003" / "nyankoCastle_003_00.png", a.org / "castle" / "000" / "nyankoCastle_000_00.png"]
    if all(p.exists() for p in cat_base):
        jobs.append(("kcat", "static", (cat_base, 0, [(0, 128), (0, 0)], (128, 258)), PNG_DIR))

    ui = a.ui if a.ui and a.ui.exists() else None
    for key, args in effect_defs(a.org, ui).items():
        jobs.append((key, "fx", args, PNG_DIR))
    for key, args in ui_defs(a.org, a.apk, ui).items():
        jobs.append((key, "ui", args, PNG_DIR))
    if (a.org / "page" / "catfruit").exists():
        jobs.append(("ufruit", "fruit", (a.org / "page",), PNG_DIR))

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
        return ({"c": 0, "e": 1, "k": 2, "b": 3, "i": 4, "f": 5, "u": 6}[k[0]],
                [str(int(x)).zfill(6) if x.isdigit() else x for x in k[1:].replace("_", " ").split()])

    index, part, buf, size, total = {}, {"c": 0, "e": 0, "k": 0, "b": 0, "i": 0, "f": 0, "u": 0}, [], 0, 0
    current = None

    def flush():
        nonlocal buf, size
        if buf:
            (SPRITE_DIR / f"{current}.lua").write_text(
                "-- Embedded sprite atlases (generated by bc_roblox_sprites.py). Each entry: m = layout, d = zstd+base64 pixels.\n"
                "return {\n" + ",\n".join(buf) + "\n}\n", "utf-8")
        buf, size = [], 0

    for key in sorted(results, key=order):
        r = results[key]
        group = {"c": "Cats", "e": "Enemies", "k": "Castles", "b": "Backgrounds", "i": "Icons", "f": "Effects", "u": "Interface"}[key[0]]
        if r[0] == "model":
            _, data, b64 = r
            entry = f'["{key}"]={{md="{pack_model(data)}",d="{b64}"}}'
        else:
            meta, b64 = r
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
    ap.add_argument("--ui", type=pathlib.Path, default=HERE.parents[1] / "_reference" / "battlecats" / "ui",
                    help="folder with the extra UI sheets (img022_en, img008_en, evolveAnimation)")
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
