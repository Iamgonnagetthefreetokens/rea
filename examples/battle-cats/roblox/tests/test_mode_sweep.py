#!/usr/bin/env python3
"""Play every game mode with the real art (mocked Roblox, like test_client.py) and check that:

  - the battle starts and runs (a simple bot sends out cats and upgrades the Worker Cat)
  - every cat / enemy on the field gets its real animated art (no placeholder boxes), also
    with a tiny art cache (units' art is thrown out and fetched again) and when art arrives late
  - no Lua errors or warnings
  - the battle ends and its result window offers a way on

    python tests/test_mode_sweep.py [--only "Endless,Gacha"] [-v]
"""
from __future__ import annotations

import argparse
import pathlib
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import audit_layout  # noqa: E402
import test_client  # noqa: E402

SWEEP_LUA = r"""
local M, env, frames_n, opts = ...
local RS = M.service("ReplicatedStorage").BattleCats
local Sprites = require(RS.Sprites)
local SpriteAtlas = require(RS.SpriteAtlas)
local gui = M.PlayerGui.BattleCats
M.vis = M.vis or {}
if not M.hooked then
  M.hooked = true
  local orig = Sprites.create
  Sprites.create = function(u, ...)
    local v = orig(u, ...)
    M.vis[u] = { v = v, born = M.tick or 0 }
    return v
  end
end
local out = { units = 0, rigged = 0, placeholders = {}, frames = 0, result = nil, buttons = "" }
local seen = {}
local function check()
  local bt = M.lastBattle
  if not bt then return end
  local live = {}
  for _, u in ipairs(bt.units) do live[u] = true end
  for u, rec in pairs(M.vis) do
    if live[u] and u.state ~= "dead" and (M.tick - rec.born) > 60 then
      if not seen[u] then seen[u] = true; out.units = out.units + 1 end
      if rec.v.rig then
        out.rigged = out.rigged + 1
      elseif not SpriteAtlas.isMissing(rec.v.key) then
        out.placeholders[rec.v.key] = (out.placeholders[rec.v.key] or 0) + 1
      end
    end
  end
end
M.tick = M.tick or 0
local warn0 = M.warnings or 0
for i = 1, frames_n do
  M.tick = M.tick + 1
  env.frames(1)
  local bt = M.lastBattle
  if not bt then break end
  if opts.god then bt.rules.godBases = true end
  if opts.rich then bt.rules.freeMoney = true; bt.rules.instantRecharge = true end
  if not bt.result and i % 15 == 0 then
    pcall(bt.deploy, bt, (math.floor(i / 15) % math.max(1, #bt.slots)) + 1, "cat")
    if i % 90 == 0 then pcall(bt.upgradeWallet, bt, "cat") end
  end
  if i % 60 == 0 then check() end
  out.frames = i
  if bt.result then out.result = bt.result; break end
end
if opts.keep then return out end
-- end it (if it is still going) and look at the result window
if M.lastBattle and not M.lastBattle.result then env.finish(opts.finish or "lose") else env.frames(40) end
local labels = {}
for _, b in ipairs(M.findAll(gui, function(c) return c.ClassName == "TextButton" and c.Visible ~= false end)) do
  local t = M.textOf(b)
  if t ~= "" then labels[#labels + 1] = t end
end
out.buttons = table.concat(labels, " | ")
out.warnings = (M.warnings or 0) - warn0
out.lastWarning = M.lastWarning
local ph = {}
for k, n in pairs(out.placeholders) do ph[#ph + 1] = k .. " x" .. n end
table.sort(ph)
out.ph = table.concat(ph, ", ")
out.status = SpriteAtlas.status
return out
"""

# name, steps from the title, frames to play, options
SCENARIOS = [
    ("Story: Empire of Cats 1", 'one("PLAY"); one("Empire of Cats"); row("Stage 1")', 900, {}),
    ("Story: Stories of Legend 1", 'one("PLAY"); one("Stories of Legend"); row("Earthshaker")', 900, {}),
    ("Story: Uncanny Legends 1", 'one("PLAY"); one("Uncanny Legends"); row("An Ancient Curse")', 900, {}),
    ("Story: Zero Legends 1", 'one("PLAY"); one("Zero Legends"); row("A Whole New World")', 900, {}),
    ("Story: PAC-MAN 1", 'one("PLAY"); one("PAC-MAN Collab"); row("1. Pac-Dots")', 900, {}),
    ("Roguelike", 'one("ROGUELIKE"); one("Start Run"); try("FIGHT!"); try("Next Wave")', 900, {}),
    ("CvC: Classic", 'one("CAT VS CAT"); one("Classic"); one("Lv 1")', 900, {}),
    ("CvC: Gacha Battle", 'one("CAT VS CAT"); one("Gacha Battle"); one("Lv 1"); for i = 1, 600 do frames(1); if try("FIGHT!") then break end end', 900, {"rich": True}),
    ("CvC: Uber Fest", 'one("CAT VS CAT"); one("Uber Fest"); one("Lv 1"); for i = 1, 600 do frames(1); if try("FIGHT!") then break end end', 900, {"rich": True}),
    ("CvC: Mirror Match", 'one("CAT VS CAT"); one("Mirror Match"); one("Lv 1"); for i = 1, 600 do frames(1); if try("FIGHT!") then break end end', 900, {"rich": True}),
    ("CvC: Roulette", 'one("CAT VS CAT"); one("Roulette"); one("Lv 1")', 900, {"rich": True}),
    ("CvC: Fever Rush", 'one("CAT VS CAT"); one("Fever Rush"); one("Lv 1")', 900, {}),
    ("CvC: Glass Cannon", 'one("CAT VS CAT"); one("Glass Cannon"); one("Lv 1")', 900, {}),
    ("CvC: Penny Pinchers", 'one("CAT VS CAT"); one("Penny Pinchers"); one("Lv 1"); for i = 1, 600 do frames(1); if try("FIGHT!") then break end end', 900, {"rich": True}),
    ("Sandbox", 'one("SANDBOX"); try("Start"); one("SPAWN")', 300, {}),
    ("Boss Rush", 'one("BOSS RUSH"); one("Easy")', 900, {}),
    ("Endless", 'one("ENDLESS"); one("Start Endless")', 2400, {"god": True}),
    ("Endless: tiny art cache", 'require(M.service("ReplicatedStorage").BattleCats.SpriteAtlas).MAX_CACHED = 30; one("ENDLESS"); one("Start Endless")', 2400, {"god": True}),
    ("Daily", 'one("DAILY"); one("Start Challenge")', 900, {}),
    ("Raids", 'one("RAIDS"); one("Normal")', 900, {}),
]

LATE_ART = r"""
local M, env = ...
local RS = M.service("ReplicatedStorage").BattleCats
local SpriteAtlas = require(RS.SpriteAtlas)
local bt = M.lastBattle
-- an enemy whose art is not in memory when it walks in: it must switch to its art once it arrives
local id = 2
SpriteAtlas.forget("e" .. id)
local u = bt:spawnUnit({ kind = "enemy", id = id }, "enemy")
for i = 1, 60 do M.tick = (M.tick or 0) + 1; env.frames(1) end
local rec = M.vis and M.vis[u]
return rec ~= nil and rec.v.rig ~= nil
"""


def run_one(name, steps, n, opts, verbose=False):
    from lupa import lua51
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    M = L.execute((HERE / "mock_roblox.lua").read_text("utf-8"))
    L.execute("math.randomseed(11)")
    test_client.setup(L, M, False, check=False)
    L.eval("function(M) require(M.service('ServerScriptService').BattleCatsProfiles).MAX_CALLS_PER_SECOND = 1e9 end")(M)
    nav = L.execute(audit_layout.NAV_LUA, M)
    # the nav env is captured inside NAV_LUA; expose it through a tiny shim
    shim = L.execute(r"""
    local nav = ...
    local env = {}
    for _, k in ipairs({ "frames", "one", "row", "press", "try", "finish", "key", "typeIn" }) do
      env[k] = function(...) local a = { ... }; local s = k .. "("
        for i, v in ipairs(a) do s = s .. (i > 1 and "," or "") .. string.format("%q", tostring(v)) end
        nav(s .. ")") end
    end
    env.frames = function(n) nav("frames(" .. tostring(n or 1) .. ")") end
    env.finish = function(r) nav("finish(" .. string.format("%q", r or "lose") .. ")") end
    return env
    """, nav)
    t0 = time.time()
    try:
        nav(steps)
    except Exception as e:  # noqa: BLE001
        return {"name": name, "ok": False, "why": "could not start: " + str(e).splitlines()[0][:200]}
    extra, late = "", True
    if name.startswith("Story: Empire"):
        L.execute(SWEEP_LUA, M, shim, 30, L.table_from({"keep": True}))   # (hooks Sprites.create)
        late = L.execute(LATE_ART, M, shim)
        extra = f", late art swaps in: {late}"
    sweep = L.execute(SWEEP_LUA, M, shim, n, L.table_from(opts))
    out = dict(sweep.items()) if sweep else {}
    if not late:
        out["ph"] = (out.get("ph") or "") + " LATE-ART-NOT-SWAPPED"
    problems = []
    if out.get("ph"):
        problems.append("placeholders: " + out["ph"])
    if out.get("warnings"):
        problems.append(f"{out['warnings']} warnings (last: {out.get('lastWarning')})")
    if not any(w in (out.get("buttons") or "") for w in ("Retry", "Try Again", "Play Again", "Back", "OK", "Next", "Done", "Stages", "Continue", "Menu", "New Run", "Title")):
        problems.append("result window has no way on: " + (out.get("buttons") or "")[:200])
    if (out.get("units") or 0) == 0 and name != "Sandbox":
        problems.append("no units ever appeared")
    line = (f"{name}: {int(out.get('frames') or 0)} frames, {int(out.get('units') or 0)} units, "
            f"result {out.get('result') or '(ended by the test)'}, art {out.get('status')}{extra}, {time.time() - t0:.0f} s")
    return {"name": name, "ok": not problems, "why": "; ".join(problems), "line": line}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("-v", action="store_true")
    ap.add_argument("--single", default="")
    a = ap.parse_args()
    if not (test_client.SRC / "server" / "SpriteData" / "Index.lua").exists():
        print("needs the exported art (src/server/SpriteData); run bc_roblox_sprites.py first")
        return 1
    if a.single:
        for name, steps, n, opts in SCENARIOS:
            if name == a.single:
                r = run_one(name, steps, n, opts, a.v)
                print(("  ok   " if r["ok"] else "  FAIL ") + (r.get("line") or r["name"]) + ("" if r["ok"] else "\n         " + r["why"]), flush=True)
                return 0 if r["ok"] else 1
        return 2
    only = [s.strip().lower() for s in a.only.split(",") if s.strip()]
    fails = []
    import subprocess
    for name, steps, n, opts in SCENARIOS:
        if only and not any(o in name.lower() for o in only):
            continue
        # one process per mode: every mocked client holds the whole game in memory
        p = subprocess.run([sys.executable, "-u", __file__, "--single", name], capture_output=True, text=True)
        text = (p.stdout.strip() or ("  FAIL " + name + "\n         " + (p.stderr.strip().splitlines() or ["crashed"])[-1][:300]))
        print(text, flush=True)
        if p.returncode != 0:
            fails.append(name)
    print()
    print(f"{len(fails)} mode(s) with problems: {', '.join(fails)}" if fails else "every mode works")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
