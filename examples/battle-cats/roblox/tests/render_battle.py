#!/usr/bin/env python3
"""Screenshot the battle screen without Roblox: run the real client against the
mocked Roblox API (like test_client.py), play a stage for a while, then rasterize
the GUI tree with Roblox's layout rules (Scale/Offset, AnchorPoint, ZIndex,
Rotation, ImageRectOffset/Size, ImageColor3, transparency).

    python tests/render_battle.py [--chapter "PAC-MAN Collab"] [--stage "1. Pac-Dots"]
                                  [--frames 600] [--shots 4] [--out /tmp/battle.png]

Used to check positions (castles, unit feet on the road, spawn points) and that
the skeletal animations really change pose from frame to frame.
"""
from __future__ import annotations

import argparse
import math
import pathlib
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import test_client  # noqa: E402  (reuses its environment builder)

W, H = 1000, 600   # the mock reports AbsoluteSize 1000 x 600; the battlefield now fills the whole screen


def lua_env():
    import base64
    import zstandard
    from lupa import lua51
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    M = L.execute((HERE / "mock_roblox.lua").read_text("utf-8"))
    L.execute("math.randomseed(7)")
    return L, M, base64, zstandard


class Raster:
    def __init__(self, L):
        self.L = L
        self.pix = {}

    def props(self, inst):
        return self.L.eval("function(i) return rawget(i, '__props') end")(inst)

    def children(self, inst):
        kids = self.L.eval("function(i) return rawget(i, '__children') end")(inst)
        return [kids[i] for i in range(1, len(kids) + 1)]

    def editable(self, img):
        key = self.L.eval("function(i) return tostring(i) end")(img)   # Lua identity (Python wrappers get reused)
        if key in self.pix:
            return self.pix[key]
        p = self.props(img)
        size = p.Size
        w, h = int(size.X), int(size.Y)
        buf = self.L.eval("function(i) return rawget(i, '__pixels') end")(img)
        tohex = self.L.eval("function(b) return buffer.tohex(b) end")
        arr = np.frombuffer(bytes.fromhex(tohex(buf)), np.uint8).reshape(h, w, 4)
        im = Image.fromarray(arr.copy(), "RGBA")
        self.pix[key] = im
        return im

    def draw(self, canvas, inst, rect, depth=0):
        p = self.props(inst)
        if p.Visible is False:
            return
        x, y, w, h = rect
        cls = p.ClassName
        rot = float(p.Rotation or 0)
        if cls in ("Frame", "TextLabel", "TextButton", "ImageButton") and (p.BackgroundTransparency or 0) < 1:
            col = p.BackgroundColor3
            grad = [c for c in self.children(inst) if self.props(c).ClassName == "UIGradient"]
            a = int(255 * (1 - (p.BackgroundTransparency or 0)))
            if w >= 1 and h >= 1:
                tile = Image.new("RGBA", (max(1, int(w)), max(1, int(h))))
                if grad:
                    cs = self.props(grad[0]).Color
                    c0, c1 = cs[1], cs[2]
                    t = np.linspace(0, 1, tile.height)[:, None]
                    rgb = np.stack([(c0.R + (c1.R - c0.R) * t) * col.R, (c0.G + (c1.G - c0.G) * t) * col.G,
                                    (c0.B + (c1.B - c0.B) * t) * col.B], -1)
                    arr = np.zeros((tile.height, tile.width, 4), np.uint8)
                    arr[..., :3] = (rgb * 255).astype(np.uint8)
                    arr[..., 3] = a
                    tile = Image.fromarray(arr, "RGBA")
                else:
                    tile.paste((int(col.R * 255), int(col.G * 255), int(col.B * 255), a), (0, 0, tile.width, tile.height))
                self.paste(canvas, tile, x, y, w, h, rot)
        if cls in ("ImageLabel", "ImageButton") and p.ImageContent is not None and (p.ImageTransparency or 0) < 1:
            obj = p.ImageContent.Object
            sheet = self.editable(obj)
            ro, rs = p.ImageRectOffset, p.ImageRectSize
            if ro is not None and rs is not None and (rs.X != 0 and rs.Y != 0):
                sx, sy, sw, sh = ro.X, ro.Y, rs.X, rs.Y
                flip = sw < 0
                if flip:
                    sx, sw = sx + sw, -sw
                part = sheet.crop((int(round(sx)), int(round(sy)), int(round(sx + sw)), int(round(sy + sh))))
                if flip:
                    part = part.transpose(Image.FLIP_LEFT_RIGHT)
            else:
                part = sheet
            if w >= 1 and h >= 1 and part.width > 0 and part.height > 0:
                part = part.resize((max(1, int(round(w))), max(1, int(round(h)))), Image.BILINEAR)
                arr = np.array(part).astype(np.float32)
                c = p.ImageColor3
                if c is not None:
                    arr[..., 0] *= c.R; arr[..., 1] *= c.G; arr[..., 2] *= c.B
                arr[..., 3] *= 1 - float(p.ImageTransparency or 0)
                self.paste(canvas, Image.fromarray(arr.clip(0, 255).astype(np.uint8), "RGBA"), x, y, w, h, rot)
        if cls in ("TextLabel", "TextButton") and p.Text and depth > 0 and w > 4 and (p.TextTransparency or 0) < 0.99:
            d = ImageDraw.Draw(canvas)
            col = p.TextColor3
            d.text((x + 2, y + max(0, h / 2 - 6)), str(p.Text)[:40], fill=(int(col.R * 255), int(col.G * 255), int(col.B * 255)) if col else (0, 0, 0))
        kids = [c for c in self.children(inst) if self.props(c).ClassName in
                ("Frame", "TextLabel", "TextButton", "ImageLabel", "ImageButton", "ScrollingFrame")]
        grid = [c for c in self.children(inst) if self.props(c).ClassName == "UIGridLayout"]
        if grid:
            gp = self.props(grid[0])
            cs, pad = gp.CellSize, gp.CellPadding
            gw, gh = cs.X.Scale * w + cs.X.Offset, cs.Y.Scale * h + cs.Y.Offset
            px, py = pad.X.Scale * w + pad.X.Offset, pad.Y.Scale * h + pad.Y.Offset
            per_row = max(1, int((w + px) // (gw + px)))
            order = sorted([c for c in kids if self.props(c).Visible is not False], key=lambda c: self.props(c).LayoutOrder or 0)
            for n, c in enumerate(order):
                self.draw(canvas, c, (x + (n % per_row) * (gw + px), y + (n // per_row) * (gh + py), gw, gh), depth + 1)
            return
        # horizontal UIListLayout (used by the picture-font rows)
        lay = [c for c in self.children(inst) if self.props(c).ClassName == "UIListLayout"]
        row = None
        if lay and "Horizontal" in str(self.props(lay[0]).FillDirection):
            lp = self.props(lay[0])
            items = []
            for c in kids:
                cp = self.props(c)
                if cp.Visible is False:
                    continue
                S = cp.Size
                yy = "RelativeYY" in str(cp.SizeConstraint)
                cw = S.X.Scale * (h if yy else w) + S.X.Offset
                ch = S.Y.Scale * h + S.Y.Offset
                items.append((cp.LayoutOrder or 0, c, cw, ch))
            items.sort(key=lambda t: t[0])
            total = sum(t[2] for t in items)
            al = str(lp.HorizontalAlignment)
            cx = x + (w - total if "Right" in al else (w - total) / 2 if "Center" in al else 0)
            row = {}
            for _, c, cw, ch in items:
                row[self.L.eval("function(i) return tostring(i) end")(c)] = (cx, y + h - ch, cw, ch)
                cx += cw
        kids = sorted(enumerate(kids), key=lambda t: (self.props(t[1]).ZIndex or 1, t[0]))
        for _, c in kids:
            cp = self.props(c)
            if row is not None:
                r = row.get(self.L.eval("function(i) return tostring(i) end")(c))
                if r:
                    self.draw(canvas, c, r, depth + 1)
                continue
            P, S, A = cp.Position, cp.Size, cp.AnchorPoint
            yy = "RelativeYY" in str(cp.SizeConstraint)
            cw = S.X.Scale * (h if yy else w) + S.X.Offset
            ch = S.Y.Scale * h + S.Y.Offset
            cx = x + P.X.Scale * w + P.X.Offset - (A.X * cw if A else 0)
            cy = y + P.Y.Scale * h + P.Y.Offset - (A.Y * ch if A else 0)
            self.draw(canvas, c, (cx, cy, cw, ch), depth + 1)

    @staticmethod
    def paste(canvas, tile, x, y, w, h, rot):
        if rot:
            tile = tile.rotate(-rot, expand=True, resample=Image.BILINEAR)   # Roblox rotates clockwise
        cx, cy = x + w / 2, y + h / 2
        px, py = int(round(cx - tile.width / 2)), int(round(cy - tile.height / 2))
        layer = Image.new("RGBA", canvas.size)
        layer.paste(tile, (px, py), tile)
        canvas.alpha_composite(layer)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--chapter", default="PAC-MAN Collab")
    ap.add_argument("--stage", default="1. Pac-Dots in the Maze | Base")
    ap.add_argument("--frames", type=int, default=900)
    ap.add_argument("--shots", type=int, default=4)
    ap.add_argument("--keys", default="", help="keys to press before the first shot, e.g. 'Left*20,Minus*2'")
    ap.add_argument("--out", default="/tmp/battle.png")
    ap.add_argument("--at", default="", help="comma-separated render numbers to screenshot (instead of --shots)")
    ap.add_argument("--cannon", action="store_true", help="fire the Cat Cannon whenever it is ready")
    ap.add_argument("--path", default="", help="buttons to click instead of PLAY/chapter/stage, e.g. 'CAT VS CAT,Lv 3' or 'ROGUELIKE,Start Run,Gacha (,Roll'")
    ap.add_argument("--no-deploy", action="store_true", help="do not press the deploy keys (menus)")
    a = ap.parse_args()
    L, M, base64, zstandard = lua_env()
    test_client.setup(L, M, check=False)
    R = Raster(L)
    run = L.execute("""
    return function(...)
      local M, chapter, stage, n = ...
      local gui = M.PlayerGui.BattleCats
      local function one(text)
        local b = M.buttons(gui, text)
        assert(#b > 0, "no button with text: " .. text)
        M.click(b[1]); M.runTasks(0)
      end
      M.runTasks(0)
      one("PLAY"); one(chapter)
      local b = M.buttons(gui, stage); assert(#b > 0, "no stage button: " .. stage); M.click(b[1]); M.runTasks(0)
      return gui
    end""")
    step = L.execute("""
    return function(...)
      local M, gui, n, deploy, cannon = ...
      for i = 1, n do
        if cannon then M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode.E }, false) end
        M.RunService.RenderStepped:Fire(1/30); M.runTasks(1/30)
        if deploy and i % 20 == 0 then
          for k = 1, 10 do M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode[({ "One", "Two", "Three", "Four", "Five" })[k] or "One"] }, false) end
          M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode.Q }, false)
        end
      end
    end""")
    if a.path:
        gui = L.execute("""
        return function(M, path)
          local gui = M.PlayerGui.BattleCats
          M.runTasks(0)
          local R = require(M.service("ReplicatedStorage").BattleCats.Roguelike)
          local newRun = R.new
          R.new = function(...) local r = newRun(...); r.balls = 3; return r end
          for text in string.gmatch(path, "[^,]+") do
            local b = M.buttons(gui, text); assert(#b > 0, "no button with text: " .. text); M.click(b[1]); M.runTasks(0)
          end
          return gui
        end""")(M, a.path)
    else:
        gui = run(M, a.chapter, a.stage, a.frames)
    press = L.eval("function(M, k) M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode[k] }, false) end")
    for spec in filter(None, a.keys.split(",")):
        k, _, n = spec.partition("*")
        for _ in range(int(n or 1)):
            press(M, k)
    shots = []
    per = max(1, a.frames // a.shots)
    marks = [int(v) for v in a.at.split(",") if v] or [per * (i + 1) for i in range(a.shots)]
    done = 0
    for i, mark in enumerate(marks):
        step(M, gui, mark - done, not a.no_deploy, a.cannon)
        done = mark
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 255))
        R.pix.clear()
        R.draw(canvas, gui, (0, 0, W, H))
        shots.append(canvas.convert("RGB"))
        print("shot", i + 1, "at render", mark)
    out = Image.new("RGB", (W, H * len(shots)))
    for i, s in enumerate(shots):
        out.paste(s, (0, i * H))
    out.save(a.out)
    print("->", a.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
