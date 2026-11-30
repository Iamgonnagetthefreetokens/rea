#!/usr/bin/env python3
"""The extra game modes, headless with the real data (Lua 5.1 via lupa):

  * Roguelike: waves get harder, rewards / Gacha Balls / real capsule rolls, a full run with a bot
  * Cat vs Cat vs computer: every AI level plays a whole match; stronger levels beat weaker ones
  * Cat vs Cat online: the server's battle and a client replaying only the server's "tick"
    messages (lockstep) end in exactly the same state
  * Cat vs Cat game modes (Gacha Battle, Uber Fest, Mirror, Roulette, Fever Rush, Glass Cannon,
    Penny Pinchers): same seed = same match, each mode's rules work, AIs finish every mode, lockstep too
  * Sandbox (spawn anything on either side, switches, clear / heal) and Boss Rush (protected enemy base)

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
G.Rng = load(L, ROOT / "Rng.lua")
G.CatAI = load(L, ROOT / "CatAI.lua")
G.Combos = load(L, ROOT / "Combos.lua")
G.AIArena = load(L, ROOT / "AIArena.lua")
G.Versus = load(L, ROOT / "Versus.lua")
G.VersusAI = load(L, ROOT / "VersusAI.lua")
G.VersusModes = load(L, ROOT / "VersusModes.lua")
# UpgradeScreen's game rules (levelUp / evolve, from UpgradeRules.lua) without its UI
G.UpgradeRules = load(L, ROOT / "UpgradeRules.lua")
G.UpgradeScreen = L.eval("""function(src)
  local fn = assert(loadstring(src))
  setfenv(fn, setmetatable({ require = function(m) if m == "UpgradeRules" then return UpgradeRules end return {} end,
    script = { Parent = { UpgradeRules = "UpgradeRules" } } }, { __index = _G }))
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

# v11: relics, lives and saving a run
rr = L.execute("""return function()
local R = Roguelike
local run = R.new(Config, Data)
local out = {}
run.wave = 4
local s5 = R.waveStage(run, Chapters)
local r = R.clearWave(run, s5, Data, Config, nil, {})
out.offer = run.relicChoice and #run.relicChoice or 0
out.flag = r.relic
local key = run.relicChoice[1]
run.relicChoice = { "claws", "life", "lucky" }
local balls = run.balls
out.take = R.takeRelic(run, "claws")
out.noRetake = not R.takeRelic(run, "fur")
out.atk = R.relicFx(run).atk
run.relicChoice = { "life" }
R.takeRelic(run, "life")
out.lives = run.lives
out.lose1 = R.loseWave(run); out.lose2 = R.loseWave(run); out.lose3 = R.loseWave(run)
run.lineup[3] = nil
run.fruit[30] = 2
local saved = R.save(run)
local back = R.load(Config, Data, saved)
out.same = back.wave == run.wave and back.xp == run.xp and #back.relics == #run.relics and back.fruit[30] == 2
  and back.lineup[3] == nil and back.lineup[1][1] == run.lineup[1][1] and back.lives == run.lives
-- relics really work in battle: Sharp Claws as combo effects
local st = Chapters[1].maps[1].stages[1]
local b1 = Battle.new({ config = Config, data = Data, stage = st, lineup = { { 0, 1, 10 } }, combos = { cat = R.relicFx(run) } })
local b0 = Battle.new({ config = Config, data = Data, stage = st, lineup = { { 0, 1, 10 } } })
local u1, u0 = b1:spawnCat(b1.slots[1], "cat"), b0:spawnCat(b0.slots[1], "cat")
out.dmg1, out.dmg0 = u1.hits[1][1], u0.hits[1][1]
return out
end""")()
check(rr["offer"] == 3 and rr["flag"], "a boss wave offers 3 relics")
check(rr["take"] and rr["noRetake"] and rr["atk"] == 15, "a relic is taken once from the offer and adds its effect")
check(rr["lives"] == 2 and rr["lose1"] and rr["lose2"] and not rr["lose3"], "lives let you retry lost waves, then the run ends")
check(rr["same"], "a saved run loads back the same")
check(rr["dmg1"] > rr["dmg0"], "Sharp Claws really adds damage in battle (%s vs %s)" % (rr["dmg1"], rr["dmg0"]))

# ------------------------------------------------------------------ AI Arena (v11)
print("AI Arena")
ar = L.execute("""return function()
local deps = { Battle = Battle, Config = Config, Data = Data, Versus = Versus }
local lg = AIArena.newLeague(4, 4242, Data, Gacha)
local out = { players = #lg.players, rounds = lg.roundCount, log = {} }
local styles = {}
for _, p in ipairs(lg.players) do styles[p.style] = true; if #p.lineup < 5 then out.short = true end end
local guard = 0
while true do
  local m = AIArena.nextMatch(lg)
  if not m then break end
  guard = guard + 1; if guard > 10 then break end
  local sim = AIArena.start(lg, m, deps)
  local w
  repeat w = AIArena.run(sim, 600) until w
  out.log[#out.log + 1] = m.a.name .. " vs " .. m.b.name .. " -> " .. (w == "a" and m.a.name or m.b.name) .. " (" .. math.floor(sim.frames / 30) .. "s)"
  if guard == 1 then
    local again = AIArena.start(lg, m, deps)
    local w2
    repeat w2 = AIArena.run(again, 1000) until w2
    out.replay = (w2 == w) and (again.frames == sim.frames)
  end
  AIArena.finish(lg, m, w)
end
out.done, out.champ, out.played = lg.done, lg.champion and lg.champion.name, lg.played
local st = AIArena.styleTable(lg)
out.styleRows = #st
return out
end""")()
for line in ar["log"].values():
    print("     " + line)
check(ar["players"] == 4 and ar["rounds"] == 2 and not ar["short"], "a league of 4 AIs with their own decks, 2 rounds")
check(ar["done"] and ar["played"] == 3 and ar["champ"], "the league plays every match and crowns a champion: " + str(ar["champ"]))
check(ar["replay"], "a watched match plays out exactly like the simulated one (seeded)")
check(ar["styleRows"] >= 1, "win rates by playing style")

tr = L.execute("""return function()
local deps = { Battle = Battle, Config = Config, Data = Data, Versus = Versus }
local stage = Chapters[1].maps[1].stages[3]
local tr = AIArena.newTrials(6, 99, stage, Data, Gacha)
local frames = {}
for i = 1, 6 do
  local sim = AIArena.startTrial(tr, i, deps)
  repeat until AIArena.run(sim, 900)
  AIArena.finishTrial(tr, i, sim)
  frames[i] = sim.frames
end
local again = AIArena.startTrial(tr, 2, deps)
repeat until AIArena.run(again, 900)
local st = AIArena.trialStats(tr)
return { cleared = st.cleared, tried = st.tried, same = again.frames == frames[2], fast = st.fastestFrames or -1, rows = #st.levels }
end""")()
check(tr["tried"] == 6 and tr["cleared"] >= 3 and tr["rows"] >= 1,
      f"Stage Trials: {tr['cleared']} of {tr['tried']} AIs clear an early story stage (fastest {tr['fast'] // 30}s)")
check(tr["same"], "a watched trial replays exactly")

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

# ------------------------------------------------------------------ game modes
print("Cat vs Cat game modes")
modes = L.execute("""
return function()
  local out = {}
  local mine = VersusAI.lineup(3, Data, Gacha, Versus.rng(5))
  local theirs = VersusAI.lineup(3, Data, Gacha, Versus.rng(6))
  for _, m in ipairs(VersusModes.LIST) do
    local a = VersusModes.build(m.key, 777, mine, theirs, Data, Gacha, Config)
    local b = VersusModes.build(m.key, 777, mine, theirs, Data, Gacha, Config)
    local same = #a.cat == #b.cat and #a.enemy == #b.enemy
    for i, e in ipairs(a.cat) do if b.cat[i][1] ~= e[1] or b.cat[i][2] ~= e[2] then same = false end end
    for i, e in ipairs(a.enemy) do if b.enemy[i][1] ~= e[1] then same = false end end
    local valid = true
    for _, l in ipairs({ a.cat, a.enemy }) do
      for _, e in ipairs(l) do
        local cat = Data.Cats[e[1]]
        if not cat or e[2] < 1 or e[2] > #cat.f then valid = false end
      end
    end
    -- play it out: two AIs
    local battle = Versus.newBattle(Battle, Config, Data, 777, a.cat, a.enemy, a.rules, a.baseHp)
    local A = VersusAI.new(battle, "cat", 4, Versus.rng(1))
    local B = VersusAI.new(battle, "enemy", 4, Versus.rng(2))
    local slotEvents = 0
    while not battle.result and battle.frame < 30 * 60 * 6 do
      A:step(); B:step(); battle:step()
      for _, ev in ipairs(battle.events) do if ev.kind == "slot" then slotEvents = slotEvents + 1 end end
      battle.events = {}
    end
    local pulls = a.pulls and #a.pulls.cat or 0
    local rar = {}
    for _, pl in ipairs(a.pulls and a.pulls.cat or {}) do rar[pl[2]] = (rar[pl[2]] or 0) + 1 end
    local mirror = true
    for i, e in ipairs(a.cat) do if a.enemy[i][1] ~= e[1] then mirror = false end end
    local maxCost = 0
    for _, s in ipairs(battle.slots) do maxCost = math.max(maxCost, s.cost) end
    out[#out + 1] = { m.key, same, valid, #a.cat, #a.enemy, battle.result or "timeout", math.floor(battle.frame / 30),
      pulls, rar.u or 0, rar.l or 0, mirror, slotEvents, maxCost, a.banner or "" }
  end
  return out
end
""")()
res = {}
for row in modes.values():
    vals = list(row.values())
    res[vals[0]] = vals
    k, same, valid, nc, ne, result, secs, pulls, ubers, legends, mirror, slots, maxcost, banner = vals
    print(f"     {k:9s} {nc:2d} v {ne:2d} cats  {result:5s} after {secs:3d}s  pulls={pulls} uber={ubers} legend={legends} "
          f"roulette spins={slots} {banner[:40]}")
    check(same and valid, f"{k}: the same seed builds the same match, all cats valid")
    check(result in ("win", "lose", "draw"), f"{k}: two AIs finish the match ({result})")
check(res["gacha"][7] == 10 and res["gacha"][13] != "", f"Gacha Battle: 10 real capsule rolls each from '{res['gacha'][13]}'")
check(res["uberfest"][8] + res["uberfest"][9] == 10, "Uber Fest: all 10 cats are Uber / Legend Rare")
check(res["mirror"][10], "Mirror Match: both players get the same cats")
check(res["roulette"][11] > 5, f"Roulette: slots spin into new cats when used ({res['roulette'][11]} spins)")
check(res["budget"][12] <= 600, f"Penny Pinchers: every cat costs 600 or less (max {res['budget'][12]})")
check(res["rush"][6] <= 121, f"Fever Rush: the match is over within 2 minutes ({res['rush'][6]}s)")
check(res["classic"][3] == 10, "Classic: players keep their own lineups")

rules = L.execute("""
return function()
  local l = { { 0, 1, 30 }, { 1, 1, 30 } }
  local function mk(r) return Versus.newBattle(Battle, Config, Data, 9, l, l, r) end
  local base, glass, rush = mk(nil), mk({ hpMult = 1 / 3, atkMult = 2 }), mk({ income = 3, recharge = 0.5, cannonCharge = 0.4 })
  local plain = mk(nil)
  base:deploy(1); glass:deploy(1)
  base.money = 1000; glass.money = 1000
  base:deploy(2); glass:deploy(2)
  local ub, ug = base.units[1], glass.units[1]
  local hpRatio = ug.maxHp / ub.maxHp
  local atkRatio = ug.hits[1][1] / ub.hits[1][1]
  for _ = 1, 10 do plain:step(); rush:step() end
  return hpRatio, atkRatio, rush.money, plain.money, rush.slots[1].recharge / base.slots[1].recharge, rush.cannonFrames / base.cannonFrames
end
""")
hr, ar, rm, bm, rr, cr = rules()
check(0.3 < hr < 0.36 and abs(ar - 2) < 0.15, f"Glass Cannon: units have {hr:.2f}x health and {ar:.2f}x damage")
check(abs(rm / max(bm, 1) - 3) < 0.2 and abs(rr - 0.5) < 0.1 and abs(cr - 0.4) < 0.01, f"Fever Rush: money {rm:.0f} vs {bm:.0f} after 10 frames, recharge x{rr:.2f}, cannon x{cr:.2f}")

# lockstep with a mode's rules (Roulette changes slots, so both sides must spin the same way)
lock2 = L.execute("""
return function(seed, key)
  local mm = VersusModes.build(key, seed, VersusAI.lineup(3, Data, Gacha, Versus.rng(1)), VersusAI.lineup(3, Data, Gacha, Versus.rng(2)), Data, Gacha, Config)
  local server = Versus.newBattle(Battle, Config, Data, seed, mm.cat, mm.enemy, mm.rules, mm.baseHp)
  local client = Versus.newBattle(Battle, Config, Data, seed, mm.cat, mm.enemy, mm.rules, mm.baseHp)
  local rng = Versus.rng(seed + 5)
  while not server.result and server.frame < 30 * 60 * 3 do
    local inp
    if rng(1, 20) == 1 then inp = { s = (rng(1, 2) == 1) and "cat" or "enemy", a = "deploy", i = rng(1, 10) } end
    if inp then Versus.apply(server, inp); Versus.apply(client, inp) end
    server:step(); client:step()
  end
  local function sig(b)
    local s = { b.result or "-", b.frame, b.catBase.hp, b.enemyBase.hp, #b.units }
    for _, sl in ipairs(b.slots) do s[#s + 1] = sl.catId end
    for _, sl in ipairs(b.foe.slots) do s[#s + 1] = sl.catId end
    return table.concat(s, ",")
  end
  return sig(server) == sig(client), sig(server)
end
""")
for key in ("roulette", "gacha", "rush"):
    ok, sig = lock2(4242, key)
    check(ok, f"{key}: online replay stays in sync ({sig[:50]}...)")

# ------------------------------------------------------------------ sandbox
print("Sandbox")
sbx = L.execute("""
return function()
  local l = { { 0, 1, 30 } }
  local rules = { timeLimit = false, godBases = true }
  local b = Versus.newBattle(Battle, Config, Data, 3, l, l, rules)
  local out = {}
  -- any cat on either side, any enemy on either side
  local c1 = b:spawnUnit({ kind = "cat", id = 25, form = 3, level = 50 }, "cat")
  local c2 = b:spawnUnit({ kind = "cat", id = 25, form = 1, level = 1 }, "enemy")
  local e1 = b:spawnUnit({ kind = "enemy", id = 2, mag = 1000 }, "cat")
  local e2 = b:spawnUnit({ kind = "enemy", id = 2, mag = 100, boss = true }, "enemy")
  out.sides = c1.side == "cat" and c2.side == "enemy" and e1.side == "cat" and e2.side == "enemy"
  out.levels = c1.maxHp > c2.maxHp * 3
  out.mag = math.floor(e1.maxHp / e2.maxHp + 0.5)
  out.x = c1.x ~= c2.x and e1.x == c1.x
  for _ = 1, 30 * 20 do b:step() end
  out.fought = c2.hp < c2.maxHp or c2.state == "dead" or e2.hp < e2.maxHp
  -- switches
  rules.freeMoney = true; b:step()
  out.free = b.money == b:walletMax() and b.foe.money == b:walletMax("enemy")
  rules.instantRecharge = true
  b:deploy(1); b:step()
  out.instant = b.slots[1].cooldown == 0
  out.ongoing = b.result == nil
  local hp = b.enemyBase.hp
  b:damageBase(b.enemyBase, 1e9, "enemy")
  out.god = b.enemyBase.hp == hp and not b.result
  rules.godBases = false
  b.enemyBase.hp = 10
  b:healBases()
  out.heal = b.enemyBase.hp == b.enemyBase.maxHp
  -- clear the field
  for _ = 1, 5 do b:spawnUnit({ kind = "enemy", id = 3, mag = 100 }, "enemy") end
  b:clearField("enemy")
  for _ = 1, 60 do b:step() end
  local enemies = 0
  for _, u in ipairs(b.units) do if u.side == "enemy" and u.state ~= "dead" then enemies = enemies + 1 end end
  out.cleared = enemies
  rules.godBases = true
  for _ = 1, 30 * 60 * 6 do b:step() end
  out.noLimit = b.result == nil
  -- every cat form and every enemy can be spawned
  local bad = 0
  local n = 0
  for id, cat in pairs(Data.Cats) do
    for f = 1, #cat.f do
      n = n + 1
      if not b:spawnUnit({ kind = "cat", id = id, form = f, level = 30 }, "cat") then bad = bad + 1 end
    end
    b.units = {}
  end
  for id in pairs(Data.Enemies) do
    n = n + 1
    if not b:spawnUnit({ kind = "enemy", id = id, mag = 100 }, "cat") then bad = bad + 1 end
    b.units = {}
  end
  out.all, out.bad = n, bad
  return out
end
""")()
check(sbx["sides"], "cats and enemies spawn on either side")
check(sbx["levels"] and sbx["mag"] == 10, f"level and strength apply (1000% enemy = {sbx['mag']}x health)")
check(sbx["fought"], "spawned units fight each other")
check(sbx["free"] and sbx["instant"], "Free Money and Instant Recharge work")
check(sbx["ongoing"] and sbx["god"] and sbx["heal"], "Unbreakable Bases keep the battle going; Heal Bases works")
check(sbx["cleared"] == 0, "Clear Enemies removes every enemy")
check(sbx["noLimit"], "the sandbox has no time limit")
check(sbx["bad"] == 0, f"all {sbx['all']} cat forms and enemies can be spawned ({sbx['bad']} failed)")

# ------------------------------------------------------------------ boss rush
print("Boss Rush")
br = L.execute("""
return function()
  local stage = { name = "Boss Rush", width = 4200, baseHp = 1000000, maxEnemies = 0, bg = 0, castle = "ec000", xp = 0, energy = 0, e = {} }
  local b = Battle.new({ config = Config, data = Data, stage = stage, lineup = { { 0, 1, 30 } }, rules = { protectEnemyBase = true } })
  b:damageBase(b.enemyBase, 1e9, "enemy")
  local safe = b.enemyBase.hp == b.enemyBase.maxHp and not b.result
  b:damageBase(b.catBase, 1, "cat")
  local hurt = b.catBase.hp < b.catBase.maxHp
  local u = b:spawnUnit({ kind = "enemy", id = 2, mag = 100, boss = true }, "enemy")
  local bosses = 0
  for _, ch in ipairs(Chapters) do for _, m in ipairs(ch.maps) do for _, st in ipairs(m.stages) do
    for _, e in ipairs(st.e) do if e[7] == 1 then bosses = bosses + 1 end end
  end end end
  return safe, hurt, u ~= nil and u.boss, bosses
end
""")
safe, hurt, boss, nb = br()
check(safe and hurt, "the enemy base can't be hurt, your base can")
check(boss and nb > 20, f"bosses spawn as bosses; the story has {nb} boss spawns to pick from")

# ------------------------------------------------------------------ v7: wallet, costs, forms, extras
print("Worker Cat / costs / forms (v7)")
G.Extras = load(L, ROOT / "Extras.lua")
wl = L.execute("""
return function()
  local W = Config.WALLET
  local out = { levels = #W.maxMoney, top = W.maxMoney[#W.maxMoney], costs = #W.upgradeCost, rates = #W.perFrame }
  -- money speeds up every level, by less and less after 4000
  out.faster, out.shrinking = true, true
  for i = 2, #W.perFrame do
    if W.perFrame[i] <= W.perFrame[i - 1] then out.faster = false end
    if i > 9 and (W.perFrame[i] - W.perFrame[i - 1]) >= (W.perFrame[i - 1] - W.perFrame[i - 2]) then out.shrinking = false end
  end
  -- a battle can really upgrade all the way to 6000
  local stage = { name = "t", width = 3000, baseHp = 1000, maxEnemies = 0, bg = 0, castle = "ec000", xp = 0, energy = 0, e = {} }
  local b = Battle.new({ config = Config, data = Data, stage = stage, lineup = { { 0, 1, 30 } } })
  for _ = 1, 20 do b.money = 1e6; b:upgradeWallet("cat") end
  out.reached = b:walletMax("cat")
  -- every cat form can be deployed with a full wallet, and has a matching name
  local over, forms, badNames, cats = 0, 0, 0, 0
  for id, cat in pairs(Data.Cats) do
    cats = cats + 1
    if #cat.n ~= #cat.f then badNames = badNames + 1 end
    for f = 1, #cat.f do
      forms = forms + 1
      local slot = Battle.buildSlots(b, { { id, f, 30 } })[1]
      if slot.cost > out.top then over = over + 1 end
    end
  end
  out.over, out.forms, out.badNames, out.cats = over, forms, badNames, cats
  return out
end
""")()
check(wl["levels"] == 12 and wl["costs"] == 11 and wl["rates"] == 12 and wl["top"] == 6000, f"Worker Cat has {wl['levels']} levels up to {wl['top']}")
check(wl["faster"] and wl["shrinking"], "money comes in faster every level, by a smaller step after 4000")
check(wl["reached"] == 6000, f"a battle's wallet upgrades all the way to {wl['reached']}")
check(wl["over"] == 0, f"every one of the {wl['forms']} cat forms costs at most 6000 ({wl['over']} over)")
check(wl["badNames"] == 0 and wl["forms"] < wl["cats"] * 3, f"{wl['cats']} cats, {wl['forms']} real forms (no copied 'true forms'), names match forms")

ex = L.execute("""
return function()
  local out = {}
  local pool = Extras.storyEnemies(Chapters, Data)
  out.pool = #pool
  local w1, w30 = Extras.endlessWave(pool, 1, math.random, 30), Extras.endlessWave(pool, 30, math.random, 30)
  local function power(w) local s = 0 for _, e in ipairs(w) do s = s + e.mag end return s end
  out.w1, out.w30, out.harder = #w1, #w30, power(w30) > power(w1)
  local boss = false
  for _, e in ipairs(Extras.endlessWave(pool, 5, math.random, 30)) do if e.boss then boss = true end end
  out.boss = boss
  out.metalEarly = false
  for w = 1, 5 do for _, e in ipairs(Extras.endlessWave(pool, w, math.random, 30)) do
    for _, t in ipairs(Data.Enemies[e.id].t or {}) do if t == "metal" then out.metalEarly = true end end
  end end
  local a, b2, c = Extras.daily(Chapters, 20000), Extras.daily(Chapters, 20000), Extras.daily(Chapters, 20001)
  out.same = a.stage == b2.stage and a.twist == b2.twist
  local differ = 0
  for d = 20000, 20013 do local x = Extras.daily(Chapters, d) if x.stage ~= a.stage or x.twist ~= a.twist then differ = differ + 1 end end
  out.differ = differ
  out.ok = a.stage ~= nil and a.twist ~= nil and a.ci <= 2 and #a.stage.e > 0
  -- daily rules really run
  local bt = Battle.new({ config = Config, data = Data, stage = a.stage, lineup = { { 0, 1, 30 } }, rules = a.twist.rules })
  for _ = 1, 300 do bt:step() end
  out.runs = bt.frame == 300
  local d = Extras.describe(Data.Cats[35].f[1]); out.descText = table.concat(d, " | ")
  out.desc = #d
  return out
end
""")()
check(ex["pool"] > 100 and ex["harder"] and ex["w30"] > ex["w1"], f"Endless: {ex['pool']} story enemies, wave 1 has {ex['w1']} enemies, wave 30 has {ex['w30']} (and stronger)")
check(ex["boss"] and not ex["metalEarly"], "Endless: a boss every 5th wave, no metal enemies in the first waves")
check(ex["same"] and ex["differ"] >= 10 and ex["ok"] and ex["runs"], f"Daily Challenge: same for everyone on a day, changes on {ex['differ']}/13 other days, its rules run")
check(ex["desc"] > 0, "Cat Guide describes abilities in plain words: " + str(ex["descText"]))

# v11: AI levels are a real ladder - the top level beats the lower ones in mirror matches
lad = L.execute("""
  local function duel(seed, la, A, B)
    local b = Versus.newBattle(Battle, Config, Data, seed, la, la, {}, Versus.BASE_HP)
    local a1 = CatAI.new(b, "cat", { level = A, rng = Rng.new(seed + 5) })
    local a2 = CatAI.new(b, "enemy", { level = B, rng = Rng.new(seed + 9) })
    local n = 0
    while not b.result and n < 30 * 60 * 6 do a1:step(); a2:step(); b:step(); n = n + 1 end
    return b.result
  end
  local out = { hiW = 0, n = 0 }
  for k = 1, 4 do
    local seed = 5000 + k * 17
    local la = VersusAI.lineup(3, Data, Gacha, Rng.new(seed))
    for _, lo in ipairs({ 1, 3 }) do
      if duel(seed, la, 6, lo) == "win" then out.hiW = out.hiW + 1 end
      if duel(seed, la, lo, 6) == "lose" then out.hiW = out.hiW + 1 end
      out.n = out.n + 2
    end
  end
  return out
""")
check(lad["hiW"] >= lad["n"] * 0.7, "Mythic AI beats Kitten and Fighter in mirror matches (%d / %d)" % (lad["hiW"], lad["n"]))

# the server script and client compile
for path in [HERE.parent / "src" / "server" / "VersusServer.server.lua", HERE.parent / "src" / "client" / "BattleCatsClient.client.lua"]:
    ok = L.eval("function(src) return loadstring(src) ~= nil end")(path.read_text("utf-8"))
    check(ok, f"{path.name} compiles")

print("modes:", "ok" if not fails else f"{len(fails)} failures")
sys.exit(1 if fails else 0)
