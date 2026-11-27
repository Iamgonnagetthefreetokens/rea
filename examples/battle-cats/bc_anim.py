#!/usr/bin/env python3
"""Render Battle Cats skeletal animations (.imgcut + .mamodel + .maanim) to GIF.

    python bc_anim.py <ImageDataLocal dir> <base name> <out dir> [--scale 1.0]
    e.g. python bc_anim.py extracted/ImageDataLocal 856_f gifs/
    python bc_anim.py extracted/ImageDataLocal all gifs/   # everything renderable

Formats (all UTF-8 text with a BOM):

  .imgcut   "[imgcut]", version, sheet png, N, then N x "x,y,w,h,name"
  .mamodel  "[modelanim:model]", version, N parts, then N x
            "parent,model_id,cut,z,pos_x,pos_y,piv_x,piv_y,scale_x,scale_y,angle,opacity,glow,name"
            followed by "scale_unit,angle_unit,opacity_unit" (normally 1000,3600,1000)
  .maanim   "[modelanim:animation2]", version, M tracks; each track:
            "part,modifier,loop,_,_,name", K, then K x "frame,value,easing,param"

Modifier ids: 0 parent, 1 model id, 2 cut (sprite), 3 z-order, 4 pos x, 5 pos y,
6 pivot x, 7 pivot y, 8 uniform scale, 9 scale x, 10 scale y, 11 angle,
12 opacity, 13 h-flip, 14 v-flip.
Easing: 0 linear, 1 step (hold), 2 power curve (param), 3 smooth (Lagrange
over consecutive easing-3 keys, approximated here with smoothstep), 4 sine (param).
Suffixes: _f/_c/_s = cat forms, _e = enemy. Animation 00 walk, 01 idle,
02 attack, 03 knockback.
"""

from __future__ import annotations

import argparse
import math
import pathlib

import numpy as np
from PIL import Image


def _lines(path: pathlib.Path) -> list[str]:
    return [l.strip().lstrip("\ufeff") for l in path.read_text("utf-8", errors="replace").splitlines()]


def _ints(line: str, n: int | None = None) -> list[int]:
    out = []
    for tok in line.split(","):
        tok = tok.strip()
        try:
            out.append(int(tok))
        except ValueError:
            if n is not None and len(out) >= n:
                break
    return out


def find_png(folder: pathlib.Path, name: str, search: pathlib.Path | None) -> pathlib.Path:
    """Sprite sheets are not always in the same pack as the model: in 15.7.1
    the newest units' sheets ship inside NumberLocal*.pack. Packs that the game
    downloads from its servers are not in the APK at all."""
    if (folder / name).exists():
        return folder / name
    for p in sorted((search or folder.parent).glob(f"*/{name}")):
        return p
    raise FileNotFoundError(f"{name} (probably in a server-downloaded pack)")


class Model:
    def __init__(self, folder: pathlib.Path, base: str, search: pathlib.Path | None = None):
        cut = _lines(folder / f"{base}.imgcut")
        # repacked data (e.g. BCU) can name a sibling form's sheet in the imgcut
        # header while shipping the model's own sheet next to it: prefer that one
        own = folder / f"{base}.png"
        sheet = Image.open(own if own.exists() else find_png(folder, cut[2], search)).convert("RGBA")
        if sheet.size == (1, 1):
            raise ValueError(f"{cut[2]} is a 1x1 placeholder (art ships in a server pack)")
        n = int(cut[3])
        self.sprites = []
        for line in cut[4 : 4 + n]:
            x, y, w, h = _ints(line)[:4]
            self.sprites.append(sheet.crop((x, y, x + max(w, 1), y + max(h, 1))))
        mm = _lines(folder / f"{base}.mamodel")
        np_ = int(mm[2])
        self.parts = [_ints(l)[:13] for l in mm[3 : 3 + np_]]
        units = _ints(mm[3 + np_]) if len(mm) > 3 + np_ else [1000, 3600, 1000]
        self.su, self.au, self.ou = (units + [1000, 3600, 1000])[:3]

    def load_anim(self, path: pathlib.Path) -> list[dict]:
        lines = [l for l in _lines(path) if l]
        i, tracks = 3, []
        count = int(lines[2])
        for _ in range(count):
            head = _ints(lines[i]); i += 1
            k = int(lines[i]); i += 1
            keys = [_ints(lines[i + j])[:4] for j in range(k)]
            i += k
            keys = [kk + [0] * (4 - len(kk)) for kk in keys]
            tracks.append({"part": head[0], "mod": head[1], "loop": head[2], "keys": keys})
        return tracks


def _ease(keys: list[list[int]], idx: int, t: float) -> float:
    f0, v0, ease, p = keys[idx]
    f1, v1 = keys[idx + 1][:2]
    x = 0.0 if f1 == f0 else (t - f0) / (f1 - f0)
    if ease == 1:
        return v0
    if ease == 2 and p != 0:
        x = 1 - math.sqrt(max(0.0, 1 - x ** p)) if p > 0 else math.sqrt(max(0.0, 1 - (1 - x) ** -p))
    elif ease == 3:
        x = x * x * (3 - 2 * x)
    elif ease == 4:
        x = (1 - math.cos(x * math.pi / 2)) if p > 0 else math.sin(x * math.pi / 2) if p < 0 else (1 - math.cos(x * math.pi)) / 2
    return v0 + (v1 - v0) * x


def track_value(tr: dict, frame: int) -> float | None:
    keys = tr["keys"]
    if not keys:
        return None
    first, last = keys[0][0], keys[-1][0]
    if frame < first:
        return None
    period = last - first
    if period > 0 and frame > last:
        loops = (frame - first) // period
        if tr["loop"] == -1 or loops < tr["loop"]:
            frame = first + (frame - first) % period
        else:
            frame = last
    if frame >= last:
        return keys[-1][1]
    for j in range(len(keys) - 1):
        if keys[j][0] <= frame < keys[j + 1][0]:
            return _ease(keys, j, frame)
    return keys[-1][1]


def anim_length(tracks: list[dict]) -> int:
    return max((t["keys"][-1][0] for t in tracks if t["keys"]), default=1) or 1


def pose(model: Model, tracks: list[dict], frame: int):
    """Return draw list: (z, sprite, 2x3 affine matrix sprite->world, opacity, glow)."""
    st = [dict(parent=p[0], cut=p[2], z=p[3], px=p[4], py=p[5], vx=p[6], vy=p[7],
               sx=p[8] / model.su, sy=p[9] / model.su, g=1.0, a=p[10], o=p[11] / model.ou,
               hf=1, vf=1, glow=p[12] if len(p) > 12 else 0) for p in model.parts]
    for tr in tracks:
        if tr["part"] >= len(st):
            continue
        v = track_value(tr, frame)
        if v is None:
            continue
        s, base, m = st[tr["part"]], model.parts[tr["part"]], tr["mod"]
        if m == 0: s["parent"] = int(v)
        elif m == 2: s["cut"] = int(v)
        elif m == 3: s["z"] = int(v)
        elif m == 4: s["px"] = base[4] + v
        elif m == 5: s["py"] = base[5] + v
        elif m == 6: s["vx"] = base[6] + v
        elif m == 7: s["vy"] = base[7] + v
        elif m == 8: s["g"] = v / model.su
        elif m == 9: s["sx"] = base[8] * v / model.su / model.su
        elif m == 10: s["sy"] = base[9] * v / model.su / model.su
        elif m == 11: s["a"] = base[10] + v
        elif m == 12: s["o"] = base[11] * v / model.ou / model.ou
        elif m == 13: s["hf"] = -1 if v else 1
        elif m == 14: s["vf"] = -1 if v else 1

    cache: dict[int, tuple] = {}

    def world(i: int, depth: int = 0):
        if i in cache:
            return cache[i]
        s = st[i]
        if s["parent"] < 0 or s["parent"] >= len(st) or depth > 64:
            M, sx, sy, op = np.eye(3), 1.0, 1.0, 1.0
        else:
            M, sx, sy, op = world(s["parent"], depth + 1)
        # position is in the parent's scaled space; scale is carried as a vector
        T = np.array([[1, 0, s["px"] * sx], [0, 1, s["py"] * sy], [0, 0, 1]], float)
        F = np.diag([s["hf"], s["vf"], 1.0])
        th = math.radians(s["a"] * 360.0 / model.au)
        R = np.array([[math.cos(th), -math.sin(th), 0], [math.sin(th), math.cos(th), 0], [0, 0, 1]])
        Mi = M @ T @ F @ R
        res = (Mi, sx * s["sx"] * s["g"], sy * s["sy"] * s["g"], op * s["o"])
        cache[i] = res
        return res

    draws = []
    for i, s in enumerate(st):
        if i == 0 or not (0 <= s["cut"] < len(model.sprites)):
            continue
        M, sx, sy, op = world(i)
        if op <= 0.003:
            continue
        spr = model.sprites[s["cut"]]
        if spr.size == (1, 1):
            continue
        D = M @ np.array([[sx, 0, -s["vx"] * sx], [0, sy, -s["vy"] * sy], [0, 0, 1]])
        draws.append((s["z"], i, spr, D, op, s["glow"]))
    draws.sort(key=lambda d: (d[0], d[1]))
    return draws


def _bbox(draws) -> tuple[float, float, float, float]:
    xs, ys = [], []
    for _, _, spr, D, _, _ in draws:
        w, h = spr.size
        for cx, cy in ((0, 0), (w, 0), (0, h), (w, h)):
            p = D @ np.array([cx, cy, 1.0])
            xs.append(p[0]); ys.append(p[1])
    return (min(xs), min(ys), max(xs), max(ys)) if xs else (0, 0, 1, 1)


def render_frame(draws, origin, size, scale) -> Image.Image:
    canvas = Image.new("RGBA", size, (0, 0, 0, 0))
    for _, _, spr, D, op, glow in draws:
        W = np.array([[scale, 0, -origin[0] * scale], [0, scale, -origin[1] * scale], [0, 0, 1]]) @ D
        w, h = spr.size
        pts = [W @ np.array([cx, cy, 1.0]) for cx, cy in ((0, 0), (w, 0), (0, h), (w, h))]
        x0 = max(int(math.floor(min(p[0] for p in pts))), 0)
        y0 = max(int(math.floor(min(p[1] for p in pts))), 0)
        x1 = min(int(math.ceil(max(p[0] for p in pts))), size[0])
        y1 = min(int(math.ceil(max(p[1] for p in pts))), size[1])
        if x1 <= x0 or y1 <= y0:
            continue
        if abs(np.linalg.det(W[:2, :2])) < 1e-9:
            continue  # zero-scaled part
        inv = np.linalg.inv(W)
        inv = inv @ np.array([[1, 0, x0], [0, 1, y0], [0, 0, 1.0]])
        img = spr.transform((x1 - x0, y1 - y0), Image.AFFINE, tuple(inv[:2].flatten()), Image.BILINEAR)
        if op < 1:
            a = img.getchannel("A").point(lambda v: int(v * op))
            img.putalpha(a)
        if glow:  # additive glow, applied to the covered region only
            box = (x0, y0, x1, y1)
            base = np.asarray(canvas.crop(box), dtype=np.float32)
            add = np.asarray(img, dtype=np.float32)
            a = add[..., 3:4] / 255.0
            base[..., :3] = np.clip(base[..., :3] + add[..., :3] * a, 0, 255)
            base[..., 3] = np.maximum(base[..., 3], add[..., 3])
            canvas.paste(Image.fromarray(base.astype(np.uint8), "RGBA"), box)
        else:
            canvas.alpha_composite(img, dest=(x0, y0))
    return canvas


def render(folder: pathlib.Path, base: str, out: pathlib.Path, scale: float = 1.0,
           max_frames: int = 240, max_px: int = 480) -> list[pathlib.Path]:
    model = Model(folder, base)
    out.mkdir(parents=True, exist_ok=True)
    stem = base.rsplit("_", 1)
    written = []
    others = [p.stem for p in folder.glob(f"{base}?*.mamodel")]
    anims = [a for a in sorted(folder.glob(f"{base}*.maanim"))
             if not any(a.stem.startswith(o) for o in others)]
    for anim in anims:
        tracks = model.load_anim(anim)
        n = min(anim_length(tracks), max_frames)
        poses = [pose(model, tracks, f) for f in range(n)]
        boxes = [_bbox(p) for p in poses if p]
        if not boxes:
            continue
        # Robust canvas: effect parts can fly thousands of px off-screen for a
        # frame or two, so use percentiles of the per-frame boxes, not min/max.
        bx = np.array(boxes)
        x0, y0 = np.percentile(bx[:, 0], 10) - 8, np.percentile(bx[:, 1], 10) - 8
        x1, y1 = np.percentile(bx[:, 2], 90) + 8, np.percentile(bx[:, 3], 90) + 8
        s = scale * min(1.0, max_px / max(x1 - x0, y1 - y0, 1))
        size = (max(1, int((x1 - x0) * s)), max(1, int((y1 - y0) * s)))
        flat = []
        for p in poses:  # flatten each frame immediately to keep memory low
            b = Image.new("RGBA", size, (255, 255, 255, 255))
            b.alpha_composite(render_frame(p, (x0, y0), size, s))
            flat.append(b.convert("RGB").quantize(colors=255, method=Image.Quantize.MEDIANCUT))
        dst = out / f"{anim.stem}.gif"
        # game logic runs at 30 fps
        flat[0].save(dst, save_all=True, append_images=flat[1:], duration=33, loop=0, disposal=2)
        written.append(dst)
    return written


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("folder", type=pathlib.Path)
    ap.add_argument("base", help="model base name, e.g. 517_f, or 'all'")
    ap.add_argument("out", type=pathlib.Path)
    ap.add_argument("--scale", type=float, default=1.0)
    args = ap.parse_args()
    bases = ([p.stem for p in sorted(args.folder.glob("*.mamodel"))
              if (args.folder / f"{p.stem}.imgcut").exists()] if args.base == "all" else [args.base])
    for b in bases:
        try:
            for p in render(args.folder, b, args.out, args.scale):
                print(p)
        except Exception as e:  # keep going on odd models
            print(f"! {b}: {type(e).__name__}: {e}")


if __name__ == "__main__":
    main()
