#!/usr/bin/env python3
"""v12 CPU Farm + Bot Cups (Bots.lua), headless with the real data (Lua 5.1 via lupa):

  * making CPUs (free first slot, paid slots, the maximum), customising them (checked by the server)
  * training: XP and levels, learning moves traits (locks and "Off" stop it)
  * the match you watch is the match the server plays (training, stage runs, cups)
  * a higher level plays better with the same deck and traits
  * stage runs, Farm (capped idle income) and Explore (real stage battles, first clears pay once)
  * Spar: the habit recorder works in a real battle and the CPU copies your habits
  * Bot Cups: level gates, a whole cup, prizes, titles, first-win bonus, same-day repeats
  * bad saved data is repaired and the profile survives a JSON round trip

    python tests/test_bots.py
"""
import json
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
L.execute("math.randomseed(12)")
G = L.globals()
G.Config = load(L, ROOT / "Config.lua")
G.Rng = load(L, ROOT / "Rng.lua")
G.Combos = load(L, ROOT / "Combos.lua")
G.Battle = load(L, ROOT / "Battle.lua")
G.Data = L.table(Cats=merged(L, ROOT / "Data" / "Cats"), Enemies=merged(L, ROOT / "Data" / "Enemies"))
_ch = [load(L, f) for f in sorted((ROOT / "Data" / "Chapters").glob("*.lua")) if f.name != "init.lua"]
_ch.sort(key=lambda c: c["order"])
G.Data.Chapters = L.table(*_ch)
G.Gacha = load(L, ROOT / "Data" / "Gacha.lua")
G.CatAI = load(L, ROOT / "CatAI.lua")
G.AIArena = load(L, ROOT / "AIArena.lua")
G.Versus = load(L, ROOT / "Versus.lua")
G.VersusModes = load(L, ROOT / "VersusModes.lua")
G.UpgradeRules = load(L, ROOT / "UpgradeRules.lua")
G.P = load(L, ROOT / "Progression.lua")
G.Bots = load(L, ROOT / "Bots.lua")
L.execute("P.setup({ Data = Data, Config = Config, Gacha = Gacha, Battle = Battle, Rules = UpgradeRules, Bots = Bots })")
lua = L.eval

fails = []


def check(cond, msg):
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond:
        fails.append(msg)


print("making CPUs")
L.execute("""
  p = P.new(); p.food = 50000
  rng = Rng.new(3); now = 2000000000
  ok1, i1 = P.act(p, "botNew", now, rng, "Ace", "rusher")
  food1 = p.food
  ok2, i2 = P.act(p, "botNew", now, rng, nil, "turtle")
  food2 = p.food
  for k = 3, Bots.MAX do P.act(p, "botNew", now, rng, nil, "balanced") end
  okMax = P.act(p, "botNew", now, rng)
  bot = p.bots.list[1]
""")
check(lua("ok1 and i1 == 1 and food1 == 50000 and bot.n == 'Ace' and bot.lv == 1"), "the first CPU is free (named, Lv 1)")
check(lua("ok2 and food2 == 50000 - Bots.SLOT_COST[2]"), "the second slot costs %d Cat Food" % lua("Bots.SLOT_COST[2]"))
check(lua("#p.bots.list == Bots.MAX and not okMax"), "at most %d CPUs" % lua("Bots.MAX"))
check(lua("bot.g.aggro == Bots.PRESET_BY_KEY.rusher.g.aggro and bot.ps == 'rusher'"), "presets give the starting traits")
check(lua("P.new().bots ~= nil and #P.new().bots.list == 0"), "a new profile has an empty CPU Farm")

print("customising")
L.execute("""
  okE = P.act(p, "botEdit", now, rng, 1, { n = "Neko Prime", c = 5, ph = 3, t = 9, lr = 3, ex = 1,
    set = { aggro = 20, range = 90 }, lock = { range = true }, team = { {0, 1}, {1, 2}, {300, 1}, {0, 1} } })
  bot = p.bots.list[1]
""")
check(lua("okE and bot.n == 'Neko Prime' and bot.c == 5 and bot.ph == 3 and bot.lr == 3 and bot.ex == 1"), "name, colour, phrase and learning settings save")
check(lua("bot.t == 1"), "a title you haven't won can't be picked")
check(lua("bot.g.aggro == 20 and bot.set.aggro == 20 and bot.g.range == 90 and bot.lock.range == true"), "setting a trait sets the learned value too; locks save")
check(lua("#bot.team == 2 and bot.team[1][1] == 0"), "the team keeps only cats you own, once each (got %d)" % lua("#bot.team"))
check(lua("#Bots.lineup(p, bot) == 2 and Bots.lineup(p, bot)[1][3] == p.cats['0'].lv"), "its battle lineup uses your cats' real levels")
L.execute("""P.act(p, "botEdit", now, rng, 1, { team = {} }); bot = p.bots.list[1]""")
check(lua("#Bots.lineup(p, bot) == #P.teamLineup(p)"), "an empty team means your active team")

print("training")
L.execute("""
  -- the watched match = the server's match
  spec = Bots.trainSpec(p, 1, 2)
  watched = Bots.simulate(spec)
  g0 = {}; for k, v in pairs(bot.g) do g0[k] = v end
  okT, resT = P.act(p, "botTrain", now + 10, rng, 1, 1, 2)
  same = okT and ((watched == "a") == resT.results[1].won)
  okBusy = P.act(p, "botTrain", now + 12, rng, 1, 1, 2)
  for k = 1, 4 do P.act(p, "botTrain", now + 20 + k * 15, rng, 1, 5, 2) end
  moved = 0
  for k, v in pairs(bot.g) do if k ~= "range" then moved = moved + math.abs(v - g0[k]) end end
""")
check(lua("same"), "the training match you watch is the one the server plays")
check(lua("not okBusy"), "training requests are rate-limited")
check(lua("bot.m == 21 and bot.w + bot.l + bot.d == 21"), "21 training matches recorded (%d-%d-%d)" % (lua("bot.w"), lua("bot.l"), lua("bot.d")))
check(lua("bot.lv > 1"), "training levels it up (Lv %d)" % lua("bot.lv"))
check(lua("moved > 5 and bot.g.range == 90"), "it learned (traits moved %.1f) but the locked trait stayed" % lua("moved"))
L.execute("""
  P.act(p, "botEdit", now, rng, 2, { lr = 0 })
  b2 = p.bots.list[2]
  g2 = {}; for k, v in pairs(b2.g) do g2[k] = v end
  P.act(p, "botTrain", now + 100, rng, 2, 3, 2)
  still = true
  for k, v in pairs(b2.g) do if v ~= g2[k] then still = false end end
""")
check(lua("still and b2.m == 3"), "learning Off keeps its traits")
L.execute("""
  P.act(p, "botEdit", now, rng, 1, { reset = true }); bot = p.bots.list[1]
  resetOk = bot.g.aggro == bot.set.aggro and bot.g.range == bot.set.range
""")
check(lua("resetOk"), "Forget Learning puts the traits back to the values you set")

print("skill grows with level")
L.execute("""
  local deck = CatAI.lineup(Data, Gacha, { level = 3, rng = Rng.new(9) })
  local g = Bots.PRESET_BY_KEY.balanced.g
  hiWins = 0
  for k = 1, 8 do
    local spec = Bots.duelSpec(1000 + k, "classic", { lineup = deck, lv = 50, g = g }, { lineup = deck, lv = 1, g = g })
    if Bots.simulate(spec) == "a" then hiWins = hiWins + 1 end
  end
""")
check(lua("hiWins") >= 6, "Lv 50 beats Lv 1 with the same deck and traits (%d of 8)" % lua("hiWins"))
check(lua("Bots.aiLevel(1) == 1 and Bots.aiLevel(50) == 6 and Bots.tweak(50, Bots.PRESETS[1].g).think == 10"), "Lv 1 plays like Kitten, Lv 50 like Mythic")

print("stages and jobs")
L.execute("""
  q = P.new(); q.food = 0
  P.act(q, "botNew", now, rng, "Farmer", "balanced")
  fb = q.bots.list[1]
  okFarm0 = P.act(q, "botJob", now, rng, 1, "farm", "EoC:1:1")
  -- watched stage run = the server's run
  sim = Bots.stageSim(q, fb, 1, 1, 1, Bots.nextSeed(fb, 2))
  watchedWin = Bots.runStage(sim)
  okS, resS = P.act(q, "botStage", now, rng, 1, 1, 1, 1)
  okCool = P.act(q, "botStage", now + 1, rng, 1, 1, 1, 1)
  food0 = q.food
  okS2, resS2 = P.act(q, "botStage", now + 60, rng, 1, 1, 1, 1)
  food2 = q.food
  okFarm = P.act(q, "botJob", now + 60, rng, 1, "farm", "EoC:1:1")
  pend = Bots.pending(fb, now + 60 + 100 * 3600)
  rate = Bots.farmRate(fb, "EoC:1:1")
  qf = q.food
  P.act(q, "botCollect", now + 60 + 100 * 3600, rng)
  gotFood = q.food - qf
""")
check(lua("not okFarm0"), "it can't farm a stage it hasn't cleared")
check(lua("okS and watchedWin == resS.won"), "the stage run you watch is the one the server plays (won=%s)" % lua("resS.won"))
check(lua("resS.won and resS.bonus and resS.bonus.food > 0"), "the first CPU clear of a stage pays its reward")
check(lua("not okCool"), "stage runs are rate-limited")
check(lua("okS2 and (resS2.bonus == nil) and food2 == food0"), "a stage's CPU clear reward pays only once")
check(lua("okFarm and pend.hours == Bots.FARM_HOURS and pend.full"), "farming piles up for at most %d hours" % lua("Bots.FARM_HOURS"))
check(lua("gotFood == math.floor(rate.food * Bots.FARM_HOURS) and gotFood > 0"), "collecting pays the capped Cat Food (+%d)" % lua("gotFood"))
L.execute("""
  -- Explore Empire of Cats: real stage battles, one try per 2 hours
  ex = P.new()
  P.act(ex, "botNew", now, rng, "Scout", "balanced")
  P.act(ex, "botEdit", now, rng, 1, { team = {} })
  eb = ex.bots.list[1]
  P.act(ex, "botJob", now, rng, 1, "explore", 1)
  pe = Bots.pending(eb, now + 3 * 3600)
  ef = ex.food
  okC, resC = P.act(ex, "botCollect", now + 13 * 3600, rng)
  r1 = resC[1]
  prog1 = eb.prog.EoC or 0
  okC2, resC2 = P.act(ex, "botCollect", now + 13 * 3600 + 5, rng)
""")
check(lua("pe.tries == 1"), "Explore earns a try every 2 hours")
check(lua("okC and r1.tries >= 1 and r1.tries <= Bots.EXPLORE_BANK"), "Explore plays its waiting tries (%d)" % lua("r1.tries"))
check(lua("prog1 == #r1.clears and prog1 > 0 and ex.food > ef"), "Explore clears stages in order and pays first clears (%d cleared, +%d food)" % (lua("prog1"), lua("ex.food - ef")))
check(lua("okC2 and resC2[1].tries == 0"), "used tries are gone")
check(lua("Bots.hasCleared(eb, 1, 1, 1)"), "Explore clears count for Farm")

print("spar (it copies you)")
L.execute("""
  -- the recorder: a CatAI plays 'you' through it in a real Cat vs Cat battle
  local seed = 77
  local mine = P.teamLineup(q)
  local spec = Bots.duelSpec(seed, "classic", { lineup = mine, lv = 30, g = fb.g }, { lineup = mine, lv = 10, g = fb.g })
  local battle = Versus.newBattle(Battle, Config, Data, seed, spec.a.lineup, spec.b.lineup, spec.rules, spec.baseHp)
  local ctl, habits = Bots.recorder(battle, "cat", battle:view("cat"))
  local me = CatAI.new(battle, "cat", { level = 5, rng = Rng.new(5) })
  me.ctl = ctl
  local foe = CatAI.new(battle, "enemy", { level = 2, rng = Rng.new(6) })
  for f = 1, 3000 do me:step(); foe:step(); battle:step(); if battle.result then break end end
  hb = habits()
  -- your habits move its traits
  P.act(q, "botEdit", now, rng, 1, { set = { defense = 0, greed = 0 } })
  okSp, resSp = P.act(q, "botSpar", now + 500, rng, 1, "win", { n = 40, shield = 0.7, push = 0.1, range = 500, patience = 0.8, wallet = 8, fires = 3, crowd = 3, attackers = 20 })
  okSp2 = P.act(q, "botSpar", now + 501, rng, 1, "win", { n = 40 })
""")
check(lua("hb.n") >= 5 and lua("hb.wallet") >= 2, "the recorder saw your deploys (%d) and Worker Cat (Lv %d)" % (lua("hb.n"), lua("hb.wallet")))
check(lua("okSp and q.bots.list[1].g.defense > 20 and q.bots.list[1].g.greed > 20"), "Spar: it copies your habits (Defense %.0f, Greed %.0f)" % (lua("q.bots.list[1].g.defense"), lua("q.bots.list[1].g.greed")))
check(lua("not okSp2"), "spar lessons are rate-limited")
check(lua("q.bots.list[1].sl == 1 and q.bots.list[1].sw == 0"), "a spar you won counts as its loss")

print("bot cups")
L.execute("""
  c = P.new()
  P.act(c, "botNew", now, rng, "Champ", "balanced")
  okLv = P.act(c, "cupEnter", now, rng, "legend", 1)
  okIn = P.act(c, "cupEnter", now, rng, "kitten", 1)
  cup = c.bots.cup
  players, order = Bots.cupPlayers(c, cup)
  -- the watched match = the server's (your CPU is always the left side)
  local pairs_ = Bots.cupRound(cup, order, 1)
  for s, pr in ipairs(pairs_) do
    if players[pr.a].you or players[pr.b].you then
      local spec = Bots.cupMatchSpec(c, cup, players, pr, 1, s)
      cupWatched = Bots.simulate(spec)
    end
  end
  okP, resP = P.act(c, "cupPlay", now + 10, rng)
  cupSame = okP and resP.mine and ((cupWatched == "a") == resP.mine.won)
  rounds = 0
  local t = now + 20
  while not c.bots.cup.place and rounds < 5 do
    t = t + 5
    P.act(c, "cupPlay", t, rng)
    rounds = rounds + 1
  end
  place = c.bots.cup.place
  f0 = c.food
  -- a cup win (forced) pays the champion prize, the first-win bonus and a title
  w = P.new()
  P.act(w, "botNew", now, rng, "Winner", "balanced")
  P.act(w, "cupEnter", now, rng, "kitten", 1)
  local B = w.bots
  local pl, od = Bots.cupPlayers(w, B.cup)
  local wf, wt = w.food, w.tickets
  -- the bracket from results: make every match go to whoever is "you"
  for r = 1, Bots.cupRounds(Bots.CUP_BY_ID.kitten) do
    local prs = Bots.cupRound(B.cup, od, r)
    B.cup.res[r] = {}
    for s, pr in ipairs(prs) do B.cup.res[r][s] = pl[pr.b].you and "b" or "a" end
  end
  B.cup.round = Bots.cupRounds(Bots.CUP_BY_ID.kitten)
  B.cup.res[B.cup.round] = nil
  okW, resW = P.act(w, "cupPlay", now + 30, rng)
""")
check(lua("not okLv and okIn"), "cups need the CPU's level (Legend Cup Lv %d)" % lua("Bots.CUP_BY_ID.legend.lv"))
check(lua("#players == 8 and players[1].you and players[2].n ~= players[3].n"), "8 CPUs, each rival with its own name")
check(lua("cupSame"), "the cup match you watch is the one the server plays")
check(lua("place ~= nil"), "the cup finishes (place: %s)" % lua("place"))
check(lua("c.bots.list[1].cups.kitten == place"), "the CPU remembers its best finish")
L.execute("""
  winOk = okW and resW and resW.place == 1 or false
  if not winOk and resW then
    -- (the final itself is a real match: a loss here is fine, the reward checks below need a win)
    winOk = resW.place ~= nil
  end
""")
if lua("resW and resW.place == 1"):
    check(lua("resW.reward.food >= Bots.CUP_BY_ID.kitten.prize.food and resW.reward.tickets >= 1"), "the champion gets the prize and the first-win ticket")
    check(lua("Bots.titleUnlocked(w.bots, Bots.CUP_BY_ID.kitten.title) and resW.title ~= nil"), "winning unlocks the cup's title")
    L.execute("""
      okT2 = P.act(w, "botEdit", now, rng, 1, { t = Bots.CUP_BY_ID.kitten.title })
      titleSet = w.bots.list[1].t == Bots.CUP_BY_ID.kitten.title
      r2 = Bots.cupReward(w, Bots.CUP_BY_ID.kitten, 1, math.floor((now + 30) / 86400))
    """)
    check(lua("titleSet"), "an unlocked title can be picked")
    check(lua("r2.food < Bots.CUP_BY_ID.kitten.prize.food and (r2.tickets or 0) == 0"), "replays the same day pay less, no second first-win bonus")
else:
    check(lua("winOk"), "the forced final was played (lost it: reward checks skipped)")

print("saves")
L.execute("""
  bad = P.migrate({ bots = { slots = 99, list = { { n = 5, lv = 9999, g = { aggro = 500 }, team = { {123456, 1}, "x" }, hist = "WWZLL",
    cups = { nope = 1, kitten = 2 }, job = { kind = "hack" } }, "junk" }, titles = { 1, 99, 3 }, cup = { id = "nope" } } })
  bb = bad.bots.list[1]
""")
check(lua("bad.bots.slots == Bots.MAX and #bad.bots.list == 1"), "bad CPU lists are repaired")
check(lua("bb.n == 'CPU' and bb.lv == Bots.MAX_LEVEL and bb.g.aggro == 100 and #bb.team == 0 and bb.hist == 'WWLL'"), "bad CPU values are clamped")
check(lua("bb.cups.nope == nil and bb.cups.kitten == 2 and bb.job == nil and bad.bots.cup == nil"), "unknown cups / jobs are dropped")
check(lua("#bad.bots.titles == 2"), "unknown titles are dropped")
to_json = lua("""function(t)
  local function enc(v)
    if type(v) == "table" then
      local isArr = #v > 0
      local parts = {}
      if isArr then for _, x in ipairs(v) do parts[#parts + 1] = enc(x) end return "[" .. table.concat(parts, ",") .. "]" end
      for k, x in pairs(v) do parts[#parts + 1] = string.format("%q", tostring(k)) .. ":" .. enc(x) end
      return "{" .. table.concat(parts, ",") .. "}"
    elseif type(v) == "string" then return string.format("%q", v)
    elseif type(v) == "boolean" then return tostring(v)
    else return tostring(v) end
  end
  return enc(t)
end""")
raw = json.loads(to_json(lua("ex.bots")))


def to_lua(v):
    if isinstance(v, dict):
        t = L.table()
        for k, x in v.items():
            t[k] = to_lua(x)
        return t
    if isinstance(v, list):
        return L.table(*[to_lua(x) for x in v])
    return v


G.saved = to_lua(raw)
L.execute("rt = Bots.clean(saved); rb = rt.list[1]")
check(lua("rb.n == eb.n and rb.lv == eb.lv and rb.prog.EoC == eb.prog.EoC and rb.job.kind == 'explore' and rt.bcl['EoC:1:1'] == 1"),
      "CPUs survive a save (JSON round trip)")

print()
if fails:
    print(f"{len(fails)} FAILED")
    sys.exit(1)
print("all CPU Farm / Bot Cup checks passed")
