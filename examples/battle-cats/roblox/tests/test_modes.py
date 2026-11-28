#!/usr/bin/env python3
"""The extra game modes, headless with the real data (Lua 5.1 via lupa):

  * Roguelike: waves get harder, rewards / Gacha Balls / real capsule rolls, a full run with a bot
  * Cat vs Cat vs computer: every AI level plays a whole match; stronger levels beat weaker ones
  * Cat vs Cat online: the server's battle and a client replaying only the server's "tick"
    messages (lockstep) end in exactly the same state

    python tests/test_modes.py
"""
import pathlib
import sys

from lupa import lua51

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent / "src" / "shared" / "BattleCats"


def load(L, path):
    return L.execute(path.read_text("utf-8"))


def merged(L, folder):
    t = L.table()
    for p in sorted(folder.glob("Part*.lua")):
        for k, v in load(L, p).items():
            t[k] = v
    return t


L = lua51.LuaRuntime(unpack_returned_tuples=True)
L.execute("math.randomseed(7)")
G = L.globals()
G.Config = load(L, ROOT / "Config.lua")
G.Battle = load(L, ROOT / "Battle.lua")
G.Data = L.table(Cats=merged(L, ROOT / "Data" / "Cats"), Enemies=merged(L, ROOT / "Data" / "Enemies"))
chapters = [load(L, p) for p in sorted((ROOT / "Data" / "Chapters").glob("*.lua")) if p.name != "init.lua"]
chapters.sort(key=lambda c: c["order"])
G.Chapters = L.table_from(chapters)
G.Gacha = load(L, ROOT / "Data" / "Gacha.lua")
G.Roguelike = load(L, ROOT / "Roguelike.lua")
G.Versus = load(L, ROOT / "Versus.lua")
G.VersusAI = load(L, ROOT / "VersusAI.lua")
# UpgradeScreen's game rules (levelUp / evolve) without its UI
G.UpgradeScreen = L.eval("""function(src)
  local fn = assert(loadstring(src))
  setfenv(fn, setmetatable({ require = function() return {} end, script = { Parent = {} } }, { __index = _G }))
  return fn()
end""")((ROOT / "UpgradeScreen.lua").read_text("utf-8"))

fails = []


def check(cond, msg):
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond:
        fails.append(msg)


# ------------------------------------------------------------------ roguelike
print("Roguelike")
rl = L.execute("""return function()
local R = Roguelike
local run = R.new(Config, Data)
local out = { start = #R.battleLineup(run, Config), lv = R.battleLineup(run, Config)[1][3] }
-- difficulty grows
local p1, m1 = R.difficulty(1, 900)
local p30, m30 = R.difficulty(30, 900)
out.harder = p30 > p1 and m30 > m1
local s5 = (function() run.wave = 4; local s = R.waveStage(run, Chapters); run.wave = 0; return s end)()
out.boss5 = s5.boss
local hasBoss = false
for _, e in ipairs(s5.e) do if e[7] == 1 then hasBoss = true end end
out.bossEnemy = hasBoss
-- a boss clear gives gacha balls; roll the real capsules
local r = R.clearWave(run, s5, Data, Config, nil, {})
out.balls = r.balls
out.banners = #R.offerBanners(run, Gacha)
local before = 0
for _ in pairs(run.owned) do before = before + 1 end
local rar = {}
run.balls = run.balls + 400
for i = 1, 400 do
  local got = R.roll(run, Gacha, Gacha.banners[1], Data, Config)
  rar[got.rarity] = (rar[got.rarity] or 0) + 1
end
local after = 0
for _ in pairs(run.owned) do after = after + 1 end
out.newCats = after - before
out.r, out.s, out.u = rar.r or 0, rar.s or 0, rar.u or 0
-- buying balls with cat food
run.catfood = 300
out.buy = R.buyBall(run) and R.buyBall(run) and not R.buyBall(run)
return out
end""")()
check(rl["start"] == 10, f"run starts with the normal lineup ({rl['start']} cats at Lv {rl['lv']})")
check(rl["harder"], "later waves use harder stages and a higher strength multiplier")
check(rl["boss5"] and rl["bossEnemy"], "every 5th wave is a real boss stage")
check(rl["balls"] > 0, f"beating a boss gives Gacha Balls ({rl['balls']})")
check(rl["banners"] == 3, "3 capsule banners are offered")
tot = rl["r"] + rl["s"] + rl["u"]
check(tot == 400 and 0.6 < rl["r"] / tot < 0.8 and rl["u"] > 3, f"400 rolls at the game's rates: rare {rl['r']}, super {rl['s']}, uber {rl['u']}; {rl['newCats']} new cats")
check(rl["buy"], "Gacha Balls can be bought for 150 Cat Food")

# a whole run with a simple player: waves, levelling and evolving between them
run_bot = L.execute("""
return function(maxWaves)
  local R = Roguelike
  local run = R.new(Config, Data)
  local log = {}
  for w = 1, maxWaves do
    local st = R.waveStage(run, Chapters)
    local b = Battle.new({ config = Config, data = Data, stage = st, lineup = R.battleLineup(run, Config) })
    local f = 0
    while not b.result and f < 30 * 60 * 5 do
      for i = 1, #b.slots do b:deploy(i) end
      b:upgradeWallet()
      if b:cannonReady() then b:fireCannon() end
      b:step(); f = f + 1
    end
    log[#log + 1] = { w, b.result or "timeout", st.mult, st.boss and 1 or 0 }
    if b.result ~= "win" then break end
    R.clearWave(run, st, Data, Config, nil, {})
    -- spend XP and evolve like a player would
    for _, e in ipairs(run.lineup) do
      for _ = 1, 5 do if not UpgradeScreen.levelUp(run, Config, Data, e[1]) then break end end
      UpgradeScreen.evolve(run, Config, Data, e[1])
    end
    while run.balls > 0 do R.roll(run, Gacha, R.offerBanners(run, Gacha)[1], Data, Config) end
  end
  local lv = R.battleLineup(run, Config)[1][3]
  local owned, evolved = 0, 0
  for _ in pairs(run.owned) do owned = owned + 1 end
  for _, e in ipairs(R.battleLineup(run, Config)) do if e[2] >= 2 then evolved = evolved + 1 end end
  return log, run.wave, lv, owned, evolved
end
""")
log, waves, lv, owned, evolved = run_bot(12)
for row in log.values():
    w, res, mult, boss = list(row.values())
    print(f"     wave {w:2d} {'BOSS ' if boss else '     '}{res:7s} strength {mult}%")
check(waves >= 3, f"a bot clears {waves} waves; cats reached Lv {lv}, {evolved} evolved, {owned} cats owned")

# ------------------------------------------------------------------ versus vs AI
print("Cat vs Cat (computer)")
match = L.execute("""
return function(lvA, lvB, seed)
  local rng = Versus.rng(seed)
  local a = VersusAI.lineup(lvA, Data, Gacha, rng)
  local b = VersusAI.lineup(lvB, Data, Gacha, rng)
  local battle = Versus.newBattle(Battle, Config, Data, seed, a, b)
  local A = VersusAI.new(battle, "cat", lvA, Versus.rng(seed + 1))
  local B = VersusAI.new(battle, "enemy", lvB, Versus.rng(seed + 2))
  local f, deployed = 0, 0
  while not battle.result and f < 30 * 60 * 8 do
    A:step(); B:step(); battle:step(); f = f + 1
  end
  local v = battle:view("enemy")
  return battle.result or "timeout", f, battle.catBase.hp, battle.enemyBase.hp, v.result
end
""")
wins = {}
for lv_ in range(1, 6):
    res, f, chp, ehp, vres = match(lv_, lv_, 100 + lv_)
    check(res in ("win", "lose", "draw") and (vres != res or res == "draw"), f"Lv {lv_} vs Lv {lv_}: {res} after {f // 30}s (the other side sees '{vres}')")
strong = 0
for seed in range(6):
    res, f, *_ = match(5, 1, 300 + seed)
    strong += res == "win"
check(strong >= 5, f"Legend (Lv 5) beats Kitten (Lv 1) in {strong}/6 matches")

# ------------------------------------------------------------------ versus lockstep
print("Cat vs Cat (online lockstep)")
G.server_src = (HERE.parent / "src" / "server" / "VersusServer.server.lua").read_text("utf-8")
lock = L.execute("""
return function(seed)
  -- the server: the authoritative battle; presses arrive at random moments and are stamped
  -- with the frame they happen on (like VersusServer does)
  local la = VersusAI.lineup(3, Data, Gacha, Versus.rng(seed))
  local lb = VersusAI.lineup(4, Data, Gacha, Versus.rng(seed + 9))
  local server = Versus.newBattle(Battle, Config, Data, seed, la, lb)
  local A = VersusAI.new(server, "cat", 3, Versus.rng(seed + 1))
  local B = VersusAI.new(server, "enemy", 4, Versus.rng(seed + 2))
  local ticks = {}
  local pending = {}
  -- record what the AIs press as network inputs instead of applying them directly
  local function capture(ai, side)
    local real = { deploy = server.deploy, upgradeWallet = server.upgradeWallet, fireCannon = server.fireCannon }
    return function()
      local was = {}
      server.deploy = function(self, i, s) pending[#pending + 1] = { s = s or "cat", a = "deploy", i = i }; return true end
      server.upgradeWallet = function(self, s) pending[#pending + 1] = { s = s or "cat", a = "wallet" }; return true end
      server.fireCannon = function(self, s) pending[#pending + 1] = { s = s or "cat", a = "cannon" }; return true end
      ai:step()
      server.deploy, server.upgradeWallet, server.fireCannon = nil, nil, nil
    end
  end
  local stepA, stepB = capture(A, "cat"), capture(B, "enemy")
  local tickInputs = {}
  while not server.result and server.frame < 30 * 60 * 8 do
    stepA(); stepB()
    local f = server.frame
    for _, inp in ipairs(pending) do
      inp.f = f
      Versus.apply(server, inp)
      tickInputs[#tickInputs + 1] = inp
    end
    pending = {}
    server:step()
    if server.frame % Versus.TICK_EVERY == 0 or server.result then
      ticks[#ticks + 1] = { server.frame, tickInputs }
      tickInputs = {}
    end
  end
  -- a client: same seed and lineups, only the tick messages, stepping in uneven chunks
  local client = Versus.newBattle(Battle, Config, Data, seed, Versus.sanitizeLineup(la, Data, Config), Versus.sanitizeLineup(lb, Data, Config))
  local inputs, confirmed = {}, 0
  for _, t in ipairs(ticks) do
    confirmed = t[1]
    for _, inp in ipairs(t[2]) do inputs[inp.f] = inputs[inp.f] or {}; table.insert(inputs[inp.f], inp) end
    while client.frame < confirmed and not client.result do
      for _, inp in ipairs(inputs[client.frame] or {}) do Versus.apply(client, inp) end
      client:step()
    end
  end
  local function sig(b)
    local s = { b.result or "-", b.frame, b.catBase.hp, b.enemyBase.hp, math.floor(b.money), math.floor(b.foe.money), #b.units }
    for _, u in ipairs(b.units) do s[#s + 1] = math.floor(u.x * 10) .. ":" .. math.floor(u.hp) end
    return table.concat(s, ",")
  end
  return sig(server), sig(client), #ticks
end
""")
for seed in (11, 12345):
    s1, s2, nt = lock(seed)
    check(s1 == s2, f"seed {seed}: client replay matches the server exactly ({nt} ticks; {s1[:60]}...)")

# the server script and client compile
for path in [HERE.parent / "src" / "server" / "VersusServer.server.lua"]:
    ok = L.eval("function(src) return loadstring(src) ~= nil end")(path.read_text("utf-8"))
    check(ok, f"{path.name} compiles")

print("modes:", "ok" if not fails else f"{len(fails)} failures")
sys.exit(1 if fails else 0)
