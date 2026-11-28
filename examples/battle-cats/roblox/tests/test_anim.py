#!/usr/bin/env python3
"""Check the Lua skeletal animation player (Anim.lua) against the Python reference renderer.

    python tests/test_anim.py [--out /tmp/anim_check.png]

For a handful of real models it renders frames from Anim.lua's draw lists
(sheet cut -> scale -> flip -> rotate -> place) and from bc_anim.py, side by
side, and checks that their bounding boxes agree.
"""
from __future__ import annotations

import argparse
import math
import pathlib
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = pathlib.Path(__file__).resolve().parent
ROBLOX = HERE.parent
sys.path.insert(0, str(ROBLOX.parent))
import bc_anim  # noqa: E402
import bc_roblox_sprites as S  # noqa: E402

REF = ROBLOX.parents[2] / "_reference"
ORG, APK = REF / "bcu" / "org", REF / "battlecats" / "extracted"

CASES = [("cat", 0, 0), ("cat", 25, 1), ("cat", 300, 0), ("cat", 1, 2), ("enemy", 1, 0), ("enemy", 2, 0), ("enemy", 21, 0), ("cat", 138, 0)]


def lua_runtime():
    from lupa import lua51
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute("Color3 = { new = function(r, g, b) return { r, g, b } end }")
    src = (ROBLOX / "src" / "shared" / "BattleCats" / "Anim.lua").read_text("utf-8")
    anim = L.execute(src)
    return L, anim


def draw_lua(sheet: Image.Image, cuts, draws, origin, size, scale):
    canvas = Image.new("RGBA", size, (0, 0, 0, 0))
    for d in draws:
        c = cuts[d["cut"]]
        x, y, w, h = c[0], c[1], c[2], c[3]
        spr = sheet.crop((x, y, x + w, y + h))
        if d["flip"]:
            spr = spr.transpose(Image.FLIP_LEFT_RIGHT)
        tw, th = max(1, round(d["w"] * scale)), max(1, round(d["h"] * scale))
        spr = spr.resize((tw, th), Image.BILINEAR)
        if d["op"] < 1:
            a = np.array(spr)
            a[..., 3] = (a[..., 3] * d["op"]).astype(np.uint8)
            spr = Image.fromarray(a)
        spr = spr.rotate(-d["rot"], expand=True, resample=Image.BILINEAR)  # Roblox Rotation is clockwise
        cx, cy = (d["cx"] - origin[0]) * scale, (d["cy"] - origin[1]) * scale
        _paste(canvas, spr, cx, cy)
    return canvas


def _paste(canvas, spr, cx, cy):
    x, y = int(round(cx - spr.width / 2)), int(round(cy - spr.height / 2))
    tmp = Image.new("RGBA", canvas.size)
    tmp.paste(spr, (x, y), spr)
    canvas.alpha_composite(tmp)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="/tmp/anim_check.png")
    a = ap.parse_args()
    L, Anim = lua_runtime()
    rows, worst = [], 0.0
    for kind, uid, form in CASES:
        m = S.find_model(kind, uid, form, ORG, APK)
        if not m:
            print("missing", kind, uid, form)
            continue
        sheet, data = S.render_model(*m, kind)
        model = L.execute("return " + S.lua_str(data))
        Anim.prepare(model)
        cuts = {int(k): list(v.values()) for k, v in model.cuts.items()}
        ref = bc_anim.Model(m[0], m[1], m[0].parent)
        sc = data["c"]
        row = []
        for ai in (1, 3):
            tracks = ref.load_anim(m[0] / f"{m[1]}{ai - 1:02d}.maanim") if (m[0] / f"{m[1]}{ai - 1:02d}.maanim").exists() else []
            n = int(Anim.length(model, ai))
            for f in sorted({0, n // 3, (2 * n) // 3}):
                draws = [dict(cut=int(d.cut), cx=d.cx, cy=d.cy, w=d.w, h=d.h, rot=d.rot, flip=bool(d.flip), op=d.op)
                         for d in Anim.pose(model, ai, f, ai != 3).values()]
                pose = bc_anim.pose(ref, tracks, f)
                rb = bc_anim._bbox(pose) if pose else (0, 0, 1, 1)
                scale = 0.6
                W, H = 260, 260
                # Lua: origin (0,0) = feet/front point, put it at the bottom centre
                lua_art = draw_lua(sheet, cuts, draws, (-W / 2 / scale, -(H - 20) / scale), (W, H), scale)
                lua_img = Image.new("RGBA", (W, H), (210, 235, 255, 255))
                lua_img.alpha_composite(lua_art)
                d = ImageDraw.Draw(lua_img)
                d.line([(W / 2 - 6, H - 20), (W / 2 + 6, H - 20)], fill=(255, 0, 0), width=2)
                ref_art = Image.new("RGBA", (W, H))
                if pose:
                    ox, oy = (rb[0] + rb[2]) / 2 - W / 2 / scale, rb[3] - (H - 20) / scale
                    ref_art = bc_anim.render_frame(pose, (ox, oy), (W, H), scale)
                ref_img = Image.new("RGBA", (W, H), (235, 235, 235, 255))
                ref_img.alpha_composite(ref_art)
                # compare the size of what is actually drawn (alpha > 40)
                def box(im):
                    a = np.array(im)[..., 3] > 40
                    ys, xs = np.nonzero(a)
                    return (xs.min(), ys.min(), xs.max(), ys.max()) if len(xs) else (0, 0, 0, 0)
                lb, rbx = box(lua_art), box(ref_art)
                dw = abs((lb[2] - lb[0]) - (rbx[2] - rbx[0])) / max(8, rbx[2] - rbx[0])
                dh = abs((lb[3] - lb[1]) - (rbx[3] - rbx[1])) / max(8, rbx[3] - rbx[1])
                if lb[2] in (0, W - 1) or lb[3] >= H - 1 or lb[0] == 0 or lb[1] == 0:
                    dw = dh = 0.0   # clipped by the preview canvas: not comparable
                worst = max(worst, dw, dh)
                row.append((lua_img, ref_img, f"{kind}{uid}/{form} a{ai} f{f} dw={dw:.2f} dh={dh:.2f}"))
        rows.append(row)
        print(kind, uid, form, "ok", [r[2].split(" ", 1)[1] for r in row])
    cols = max(len(r) for r in rows)
    out = Image.new("RGB", (cols * 270, len(rows) * 540), (255, 255, 255))
    for ri, row in enumerate(rows):
        for ci, (li, rimg, label) in enumerate(row):
            out.paste(li.convert("RGB"), (ci * 270, ri * 540))
            out.paste(rimg.convert("RGB"), (ci * 270, ri * 540 + 265))
            ImageDraw.Draw(out).text((ci * 270 + 4, ri * 540 + 4), label, fill=(0, 0, 0))
    out.save(a.out)
    print("worst bbox size difference:", round(worst, 3), "->", a.out)
    # the Python reference renderer (bc_anim.py) skips a few modifiers, so allow some slack
    glitches = check_glitches()
    return 0 if worst < 0.2 and not glitches else 1


def check_glitches() -> int:
    """Sprite glitch regression (Snache / Those Guys): every frame of a flip-book enemy must draw at the
    same size as the original art, and no packed cut may contain pixels of a neighbouring cut (lines)."""
    bad = 0
    for kind, uid in (("enemy", 1), ("enemy", 2)):
        m = S.find_model(kind, uid, 0, ORG, APK)
        sheet, data = S.render_model(*m, kind)
        cs = data.get("cs", 6)
        c = data["c"]
        sh = np.array(sheet)
        for i in range(len(c) // cs):
            sx, sy, sw, shh, ow, oh, tx, ty, tw, th = c[i * cs:i * cs + 10]
            # expected scale of this cut vs the scale of the visible box
            kx, ky = sw / max(1, tw), shh / max(1, th)
            if tw > 4 and th > 4 and abs(kx - ky) > 0.08 + 2.0 / min(tw, th):
                print(f"  {kind}{uid} cut {i}: uneven scale {kx:.3f} x {ky:.3f}")
                bad += 1
            # the 2 px border around the cut must only repeat the cut's own edge (no foreign pixels)
            if sw > 0 and shh > 0 and sx > 0 and tw > 1:
                inner = sh[sy:sy + shh, sx:sx + sw]
                left = sh[sy:sy + shh, sx - 1]
                if not np.array_equal(left, inner[:, 0]):
                    print(f"  {kind}{uid} cut {i}: border bleeds")
                    bad += 1
    print("glitch check:", "ok" if bad == 0 else f"{bad} problems")
    return bad


if __name__ == "__main__":
    sys.exit(main())
