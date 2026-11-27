#!/usr/bin/env python3
"""Screenshot the Upgrade screen and the Catfruit Evolution window without Roblox.

    python tests/render_upgrade.py [--cat Moneko] [--out /tmp/upgrade.png]

Shots: the Upgrade screen, after pressing Upgrade!!, the Catfruit Evolution window, and
the evolve animation playing (when the cat can evolve).
"""
from __future__ import annotations

import argparse
import pathlib
import sys

from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import render_battle  # noqa: E402
import test_client  # noqa: E402

W, H = render_battle.W, render_battle.H


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cat", default="Moneko")
    ap.add_argument("--out", default="/tmp/upgrade.png")
    a = ap.parse_args()
    L, M, *_ = render_battle.lua_env()
    test_client.setup(L, M, check=False)
    R = render_battle.Raster(L)
    lua = L.execute("""
    return function(...)
      local M, name = ...
      local gui = M.PlayerGui.BattleCats
      local function frames(n) for i = 1, n do M.RunService.RenderStepped:Fire(1/30); M.runTasks(1/30) end end
      local function one(text)
        local b = M.buttons(gui, text)
        assert(#b > 0, "no button with text: " .. text)
        M.click(b[1]); M.runTasks(0)
      end
      M.runTasks(0)
      one("LINEUP")
      local search = M.findAll(gui, function(c) return c.ClassName == "TextBox" end)[1]
      search.Text = name
      local hits = M.findAll(gui, function(c) return c.ClassName == "TextButton" and M.textOf(c):sub(1, #name) == name end)
      M.click(hits[#hits]); M.runTasks(0)
      -- select the slot now holding the cat
      local slot = M.findAll(gui, function(c) return c.ClassName == "TextButton" and M.textOf(c) == name end)[1]
      M.click(slot); M.runTasks(0)
      one("Upgrade / Evolve"); frames(10)
      return { gui = gui, frames = frames, one = one, has = function(t) return #M.buttons(gui, t) > 0 end }
    end""")
    env = lua(M, a.cat)
    shots = []

    def shot(label):
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 255))
        R.pix.clear()
        R.draw(canvas, env.gui, (0, 0, W, H))
        shots.append(canvas.convert("RGB"))
        print("shot:", label)

    shot("upgrade screen")
    for _ in range(10):      # up to level 30, where true forms can evolve
        env.one("Upgrade")
    env.frames(2)
    shot("after Upgrade!! x10")
    if env.has("Evolve"):
        env.one("Evolve")
        env.frames(3)
        shot("evolve window")
        if env.has("Evolve now"):
            env.one("Evolve now")
            env.frames(40)
            shot("evolve animation")
            env.frames(160)
            shot("evolved")
    out = Image.new("RGB", (W, H * len(shots)))
    for i, s in enumerate(shots):
        out.paste(s, (0, i * H))
    out.save(a.out)
    print("->", a.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
