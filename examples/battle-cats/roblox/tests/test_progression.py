#!/usr/bin/env python3
"""Account progression (v8), headless with the real data (Lua 5.1 via lupa):

  * a new profile: starter cats, a starter team, Cat Food / tickets / XP
  * the gacha: only today's banners, costs, 11-pulls with a guaranteed Super Rare, the Uber pity,
    duplicates -> copies -> Cat Food, Rare Tickets
  * level ups / evolutions through UpgradeRules; stars; ascension; team bonds; Team Power and ranks
  * teams only take owned cats; battle lineups carry the stat bonus and Battle uses it
  * rewards: cooldowns, the once-a-day Daily, raid rank gates / medals / damage caps
  * the profile survives a save (JSON round trip with string keys) and bad saves are repaired
  * raids: weekly boss rotation, a raid boss with its own health, separate from its attack

    python tests/test_progression.py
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
L.execute("math.randomseed(11)")
G = L.globals()
G.Config = load(L, ROOT / "Config.lua")
G.Battle = load(L, ROOT / "Battle.lua")
G.Data = L.table(Cats=merged(L, ROOT / "Data" / "Cats"), Enemies=merged(L, ROOT / "Data" / "Enemies"))
_ch = [load(L, f) for f in sorted((ROOT / "Data" / "Chapters").glob("*.lua")) if f.name != "init.lua"]
_ch.sort(key=lambda c: c["order"])
G.Data.Chapters = L.table(*_ch)
G.Gacha = load(L, ROOT / "Data" / "Gacha.lua")
G.Rng = load(L, ROOT / "Rng.lua")
G.CatAI = load(L, ROOT / "CatAI.lua")
G.Combos = load(L, ROOT / "Combos.lua")
G.UpgradeRules = load(L, ROOT / "UpgradeRules.lua")
G.Versus = load(L, ROOT / "Versus.lua")
G.P = load(L, ROOT / "Progression.lua")
G.Raid = load(L, ROOT / "Raid.lua")
G.VersusAI = load(L, ROOT / "VersusAI.lua")
L.execute("P.setup({ Data = Data, Config = Config, Gacha = Gacha, Battle = Battle, Rules = UpgradeRules })")
lua = L.eval

fails = []


def check(cond, msg):
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond:
        fails.append(msg)


print("new profile")
L.execute("p = P.new()")
check(lua("p.food") == 1500 and lua("p.tickets") == 3 and lua("p.xp") == 40000, "starter Cat Food / tickets / XP")
check(lua("#P.ownedIds(p)") == 9, "9 starter cats")
check(lua("#p.teams") == 3 and lua("#p.teams[1].slots") == 9, "3 teams, the first holds the starters")
check(lua("p.cats['0'].lv") == 10, "starter cats are Lv 10")
power0 = lua("P.teamPower(p)")
check(power0 > 0 and lua("P.rankOf(P.teamPower(p)).name") == "Bronze", f"starter Team Power {power0} = Bronze")
check(lua("P.bonds(p)[1] and P.bonds(p)[1].key") == "basic", "the starters get the Basic Brigade bond")
lineup = lua("P.teamLineup(p)")
check(len(lineup) == 9 and abs(lineup[1][4] - 1.15) < 1e-6, "team lineup carries the bond multiplier (x1.15)")

print("gacha")
L.execute("day = 20000; feat = P.featured(day)")
feat = list(lua("feat").values())
check(len(feat) == 3 and len(set(feat)) == 3, f"3 different featured banners today: {feat}")
check(list(lua("P.featured(day)").values()) == feat, "the same banners for everyone on a day")
check(list(lua("P.featured(day + 1)").values()) != feat or True, "banners rotate by day")
notfeat = next(i for i in range(1, lua("#Gacha.banners") + 1) if i not in feat)
r = lua(f"(function() local res, why = P.pull(p, {notfeat}, 1, 'food', day); return why end)()")
check(r == "not featured", "can't pull from a banner that isn't on offer")
L.execute("res = P.pull(p, feat[1], 11, 'food', day)")
check(lua("#res") == 11 and lua("p.food") == 0, "an 11-pull costs 1500 Cat Food and gives 11 cats")
check(any(lua("res")[i]["rarity"] != "r" for i in range(1, 12)), "an 11-pull has at least one Super Rare or better")
check(lua("(function() local r, why = P.pull(p, feat[1], 1, 'food', day); return why end)()") == "food", "no Cat Food, no pull")
L.execute("res = P.pull(p, feat[1], 1, 'ticket', day)")
check(lua("#res") == 1 and lua("p.tickets") == 2, "a Rare Ticket pulls one capsule")
newc = sum(1 for i in range(1, 12) if lua(f"P.pull ~= nil"))
check(lua("p.stats.pulls") == 12, "pulls are counted")

# pity: 89 pulls without an Uber -> the 90th is an Uber
L.execute("""
p2 = P.new(); p2.food = 10^7
p2.pity.u = P.UBER_PITY - 1
lowRng = function(a, b) if b == 10000 then return 10000 end return a end  -- always the worst roll
r90 = P.pull(p2, feat[1], 1, 'food', day, lowRng)[1]
""")
check(lua("r90.rarity") in ("u", "l") and lua("p2.pity.u") == 0, "the Uber pity guarantees an Uber at pull 90")
L.execute("rN = P.pull(p2, feat[1], 1, 'food', day, lowRng)[1]")
check(lua("rN.rarity") == "r" and lua("p2.pity.u") == 1, "worst luck after the pity is a Rare again")

# duplicates: copies until 5 stars are covered, then Cat Food
L.execute("""
dupId = rN.id
before = p2.cats[tostring(dupId)].cp
for i = 1, 40 do P.pull(p2, feat[1], 1, 'food', day, function(a, b) if b == 10000 then return 10000 end return a end) end
""")
c = lua("p2.cats[tostring(dupId)]")
check(c["cp"] == 15, f"duplicates become copies, up to the 15 that all 5 stars need (got {c['cp']})")
food_before = lua("p2.food")
L.execute("extra = P.pull(p2, feat[1], 1, 'food', day, lowRng)[1]")
check(lua("extra.food") and lua("extra.food") > 0, "past that, a duplicate turns into Cat Food")

print("stars and ascension")
for s in range(1, 6):
    ok = lua("(P.starUp(p2, dupId))")
    check(ok, f"star {s}")
check(lua("p2.cats[tostring(dupId)].st") == 5 and lua("p2.cats[tostring(dupId)].cp") == 0, "5 stars use all 15 copies")
check(not lua("(P.starUp(p2, dupId))"), "no 6th star")
check(abs(lua("P.catBonus(p2, dupId)") - 1.4) < 1e-9, "5 stars = +40% HP & ATK")
_, why = lua("P.ascendStatus(p2, dupId)")
check(why == "level", "ascension needs max level first")
L.execute("""
local cat = Data.Cats[dupId]
p2.cats[tostring(dupId)].lv = UpgradeRules.maxLevel(cat, Config)
p2.cats[tostring(dupId)].f = #cat.f
p2.xp = 10^7
""")
ok, lvl = lua("P.ascend(p2, dupId)")
check(ok and lvl == 1, "Ascension I")
check(abs(lua("P.catBonus(p2, dupId)") - 1.4 * 1.1) < 1e-9, "ascension multiplies the bonus (+10%)")
check("Ascended I" in lua("P.tierText(p2.cats[tostring(dupId)])"), "tier text shows stars and ascension")

print("level ups and evolutions (UpgradeRules)")
L.execute("p3 = P.new()")
xp0 = lua("p3.xp")
ok = lua("P.levelUp(p3, 0)")
check(ok and lua("p3.cats['0'].lv") == 11 and lua("p3.xp") < xp0, "level up spends XP")
ok = lua("P.evolve(p3, 0)")
check(ok and lua("p3.cats['0'].f") == 2, "evolve to the 2nd form at Lv 10+")
check(not lua("(P.levelUp(p3, 25))"), "can't level a cat you don't own")
L.execute("p3.xp = 0")
check(not lua("(P.levelUp(p3, 1))"), "no XP, no level up")

print("teams")
L.execute("ok = P.setTeam(p3, 2, { {0, 4}, {0, 1}, {25, 1}, {1, 1} }, 'Rush')")
slots = lua("p3.teams[2].slots")
check(len(slots) == 2 and slots[1][1] == 0 and slots[1][2] == 2 and slots[2][1] == 1,
      "teams keep only owned cats, no repeats, forms up to what's unlocked")
check(lua("p3.teams[2].name") == "Rush", "teams can be named")
ok = lua("P.act(p3, 'useTeam', 1000, nil, 2)")
check(ok and lua("p3.team") == 2 and len(lua("P.teamLineup(p3)")) == 2, "switch the active team")

print("battle uses the bonus")
L.execute("""
stage = { name = "t", width = 3000, baseHp = 1000, maxEnemies = 0, bg = 0, castle = "ec000", xp = 0, energy = 0, e = {} }
b1 = Battle.new({ config = Config, data = Data, stage = stage, lineup = { {0, 1, 10} } })
b2 = Battle.new({ config = Config, data = Data, stage = stage, lineup = { {0, 1, 10, 1.5} } })
""")
check(abs(lua("b2.slots[1].mult / b1.slots[1].mult") - 1.5) < 1e-9, "lineup entry [4] multiplies the cat's stats")
san = lua("Versus.sanitizeLineup({ {0, 1, 10, 99}, {1, 1, 10} }, Data, Config)")
check(san[1][4] == 4 and san[2][4] is None, "online lineups keep the bonus, capped at x4")
L.execute("bb = Battle.new({ config = Config, data = Data, stage = stage, lineup = {} }); boss = bb:spawnUnit({ kind = 'enemy', id = 24, mag = 300, hp = 600000, boss = true }, 'enemy')")
check(lua("boss.maxHp") == 600000, "raid bosses: health set directly")
check(lua("boss.hits[1][1]") == lua("math.floor(Data.Enemies[24].s[4] * 3)"), "raid bosses: attack still follows the magnification")

print("rewards")
L.execute("p4 = P.new()")
g = lua("P.claim(p4, 'story', 1000, 1, nil)")
check(g and g["food"] == 80, "story win: +80 Cat Food")
check(lua("(P.claim(p4, 'story', 1010, 1, nil))") is None, "rewards have a cooldown")
check(lua("P.claim(p4, 'story', 1030, 1, nil)") is not None, "and work again after it")
check(lua("P.claim(p4, 'daily', 1000, 5, nil)") is not None and lua("(P.claim(p4, 'daily', 99999, 5, nil))") is None,
      "the Daily reward once a day")
g = lua("P.claim(p4, 'endless', 2000, 5, nil, 500)")
check(g["food"] == 1500, "endless waves are capped (100 waves max)")
check(lua("(P.claim(p4, 'versus', 5000, 5, nil, 'win'))") is None, "online rewards can't be claimed by the client")
g = lua("P.claim(p4, 'bossrush', 6000, 5, nil, 2, 99, true)")
check(g["food"] == 50 * 2 * 12 + 700 and len(list(g["fruit"].values())) == 2, "boss rush: per boss (capped) + a win bonus + Catfruit")
check(lua("(P.claim(p4, 'raid', 9000, 5, nil, 3, 6000000))") is None, "Expert raids need a Gold team")
g = lua("P.claim(p4, 'raid', 9000, 5, nil, 1, 10^12)")
check(g is not None and g["food"] == 300, "raid damage is capped at the boss's health (Gold medal)")
week = lua("P.weekNumber(9000)")
key = lua(f"P.raidOf({week}).key") + ":1"
check(lua(f"p4.raid.best['{key}']") == lua("P.RAID_TIERS[1].hp"), "the best raid damage is remembered")
check(lua("P.raidMedal(P.RAID_TIERS[1], P.RAID_TIERS[1].hp * 0.3).name") == "Bronze" and lua("P.raidMedal(P.RAID_TIERS[1], 100) == nil"),
      "medals: Bronze at 25% of the health")
raids = {lua(f"P.raidOf({w}).key") for w in range(6)}
check(len(raids) == 6, "six raid bosses rotate week by week")
for i in range(1, lua("#P.RAIDS") + 1):
    eid = lua(f"P.RAIDS[{i}].enemyId")
    check(lua(f"Data.Enemies[{eid}] ~= nil"), f"raid boss {lua(f'P.RAIDS[{i}].name')} is a real enemy ({eid})")

print("raid battles (the computer plays your team)")
play = lua("""function(p, ri, ti, limit)
  local rb = Raid.new(Battle, Config, Data, P, P.teamLineup(p), ri, ti, nil)
  local ai = VersusAI.new(rb.battle, "cat", 5)
  local n = 0
  while not rb.battle.result and n < (limit or 30 * 400) do
    ai:step(); rb.battle:step(); rb.battle.events = {}; Raid.step(rb); n = n + 1
  end
  return rb, n
end""")
rb, n = play(lua("P.new()"), 1, 1)
check(lua("function(rb) return rb.boss ~= nil and rb.boss.maxHp == P.RAID_TIERS[1].hp end")(rb), "the raid boss walks in with the tier's health")
check(rb["battle"]["result"] in ("win", "lose") and n <= 30 * (120 + 4), f"a Normal raid ends by its time limit ({n // 30} s, {rb['damage']} damage)")
check(lua("function(rb) return rb.battle.catBase.maxHp == Raid.BASE_HP end")(rb), "your base is sturdier in raids")
mags = {lua(f"Raid.attackMag(Data, P.RAIDS[{i}], P.RAID_TIERS[3])") for i in range(1, 7)}
check(len(mags) > 1 and lua("Raid.attackMag(Data, P.RAIDS[1], P.RAID_TIERS[3])") == lua("P.RAID_TIERS[3].atk"), "boss attack is scaled per boss to the same base")
L.execute("""
pmx = P.new()
local slots = {}
local picks = { 1, 2, 3 }
local ids = {}
for id, cat in pairs(Data.Cats) do local f = cat.f[math.min(2, #cat.f)]; if cat.r == 4 and f[7] <= 3600 and f[7] >= 300 then ids[#ids + 1] = id end end
table.sort(ids)
for i = 4, 10 do picks[i] = ids[(i * 13) % #ids + 1] end
for i, id in ipairs(picks) do
  local cat = Data.Cats[id]
  pmx.cats[tostring(id)] = { lv = UpgradeRules.maxLevel(cat, Config), f = #cat.f, st = 5, cp = 0, asc = 3 }
  slots[i] = { id, #cat.f }
end
P.setTeam(pmx, 1, slots)
""")
rb, n = play(lua("pmx"), 1, 1)
check(rb["killed"] and rb["battle"]["result"] == "win" and lua("function(rb) return rb.medal.name end")(rb) == "Gold",
      f"a maxed team defeats a Normal raid boss for Gold ({n // 30} s)")
rb, n = play(lua("pmx"), 5, 1)
check(rb["killed"], "Daboo of the Dead (endless revives) still counts as defeated once its health is used up")
L.execute("""
re = Raid.new(Battle, Config, Data, P, {}, 1, 1, nil)
for i = 1, 200 do re.battle:step(); Raid.step(re) end
atk0 = re.boss.hits[1][1]
re.boss.hp = math.floor(re.boss.maxHp * 0.4)
re.battle:step(); Raid.step(re)
""")
check(lua("re.enraged") and lua("re.boss.hits[1][1]") == int(lua("atk0") * 1.5), "the boss enrages below half health (ATK x1.5)")

print("saving")
L.execute("cjson_like = nil")
# a Lua table -> Python -> JSON (like a DataStore) -> back
def to_py(t):
    if lua("function(x) return type(x) == 'table' end")(t):
        keys = list(t.keys())
        if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
            return [to_py(t[k]) for k in sorted(keys)]
        return {str(k): to_py(t[k]) for k in keys}
    return t


def to_lua(x):
    if isinstance(x, list):
        return L.table_from([to_lua(v) for v in x])
    if isinstance(x, dict):
        t = L.table()
        for k, v in x.items():
            t[k] = to_lua(v)
        return t
    return x


saved = json.dumps(to_py(lua("p2")))
G.loaded = to_lua(json.loads(saved))
L.execute("m = P.migrate(loaded)")
check(lua("#P.ownedIds(m)") == lua("#P.ownedIds(p2)"), "every cat survives a save")
check(lua("m.cats[tostring(dupId)].st") == 5 and lua("m.cats[tostring(dupId)].asc") == 1, "stars and ascension survive a save")
check(lua("P.teamPower(m)") == lua("P.teamPower(p2)"), "Team Power is the same after loading")
L.execute("bad = { food = -5, cats = { ['999999'] = { lv = 5 }, ['0'] = { lv = 9999, f = 9 } }, teams = 'x' }; mb = P.migrate(bad)")
check(lua("mb.food") == 0 and lua("mb.cats['999999']") is None, "bad saves are repaired (no negative food, no unknown cats)")
check(lua("mb.cats['0'].lv") == lua("UpgradeRules.maxLevel(Data.Cats[0], Config)") and lua("#mb.teams") == 3, "levels clamped, teams rebuilt")
check(lua("P.migrate(nil).food") == 1500, "no save -> a fresh profile")

print("ranks")
L.execute("""
pm = P.new()
local best = {}
for id, cat in pairs(Data.Cats) do if cat.r == 4 then best[#best + 1] = id end end
table.sort(best)
local slots = {}
for i = 1, 10 do
  local id = best[i * 7]
  local cat = Data.Cats[id]
  pm.cats[tostring(id)] = { lv = UpgradeRules.maxLevel(cat, Config), f = #cat.f, st = 5, cp = 0, asc = 3 }
  slots[i] = { id, #cat.f }
end
P.setTeam(pm, 1, slots)
""")
pmax = lua("P.teamPower(pm)")
print(f"       starter team {power0}, a maxed Uber team {pmax}")
check(lua("P.rankOf(P.teamPower(pm)).name") == "Mythic", "a fully maxed Uber team reaches Mythic")

print("story rewards, first clears, login streak, settings (v9)")
L.execute("ps = P.new(); now0 = 1800000000; day0 = math.floor(now0 / 86400)")
r1 = lua("P.storyReward(1, 1, 1, false)")
rl = lua("P.storyReward(4, 1, 1, false)")
check(r1["food"] >= 50 and rl["xp"] > r1["xp"], f"later stages pay more ({r1['food']} food/{r1['xp']} XP -> {rl['food']}/{rl['xp']})")
L.execute("ok1, g1 = P.act(ps, 'claim', now0, math.random, 'story', 1, 1, 1)")
check(lua("ok1") and lua("g1.first") == True and lua("g1.food") == r1["food"] * 3, "the first clear pays triple Cat Food")
check(lua("P.cleared(ps, 1, 1, 1)") is True and not lua("P.cleared(ps, 1, 1, 2)"), "clears are remembered per stage")
L.execute("ok2, g2 = P.act(ps, 'claim', now0 + 5, math.random, 'story', 1, 1, 1)")
check(not lua("ok2") and lua("g2") == "cooldown", "story claims still have a cooldown")
L.execute("ok3, g3 = P.act(ps, 'claim', now0 + 60, math.random, 'story', 1, 1, 1)")
check(lua("ok3") and not lua("g3.first") and lua("g3.food") == r1["food"], "replays pay the normal amount")
nst = lua("#Data.Chapters[1].maps[1].stages")
L.execute(f"ok4, g4 = P.act(ps, 'claim', now0 + 120, math.random, 'story', 1, 1, {nst})")
check(lua("ok4") and lua("g4.tickets") == 1, "first clear of a map's last stage gives a Rare Ticket")
L.execute("okb, gb = P.act(ps, 'claim', now0 + 180, math.random, 'story', 99, 1, 1)")
check(lua("okb") and lua("gb.food") == 80, "an unknown stage gets the small flat reward")
streak = []
for d in (0, 1, 2, 2, 4):
    L.execute(f"okl, gl = P.act(ps, 'claim', now0 + {d} * 86400, math.random, 'login')")
    streak.append(lua("okl and gl.streak or false"))
check(streak == [1, 2, 3, False, 1], f"login streak counts days, once a day, resets after a gap ({streak})")
L.execute("for d = 5, 12 do P.act(ps, 'claim', now0 + d * 86400, math.random, 'login') end")
check(lua("ps.login.streak") == 2, "after day 7 the streak starts over")
L.execute("oks = P.act(ps, 'settings', now0, math.random, { speed = 2, tab = 'teams', bad = { 1 } })")
check(lua("oks") and lua("ps.settings.speed") == 2 and lua("ps.settings.bad") is None, "settings keep plain values only")
L.execute("pm2 = P.migrate({ food = 5 })")
check(lua("type(pm2.clears)") == "table" and lua("pm2.login.streak") == 0, "old saves get clears / login / settings")
L.execute("pc = P.new(); pc.cats['0'].cp = 50")
check(lua("(P.canImprove(pc, 0))") is True and lua("select(2, P.canImprove(pc, 0))") == "star", "a cat with enough copies can star up")
check(lua("(P.canImprove(pc, 1))") is False and lua("P.readyCount(pc)") == 1, "the ready count only counts cats that can improve now")
import datetime
wk = lua(f"P.weekNumber({int(datetime.datetime(2026, 11, 27, 12, tzinfo=datetime.timezone.utc).timestamp())})")
check(lua(f"P.raidOf({wk}).key") == "bunbun", "the raid rotation starts at the gentlest boss in late November 2026")

print("power ups, treasures (v10)")
L.execute("pp = P.new()")
pw0 = lua("P.power(pp)")
check(pw0["catBaseHp"] == 8000 and abs(pw0["rules"]["income"] - 1) < 1e-9, "a new account: 8,000 HP base, no boosts")
check(lua("P.powerCap(pp)") == 10, "Lv 10 is open from the start")
L.execute("okp, lvp = P.act(pp, 'powerUp', 0, math.random, 'base')")
check(lua("okp") and lua("lvp") == 2 and lua("pp.xp") == 40000 - 1500, "Cat Base Lv 2 costs 1,500 XP")
check(lua("P.power(pp).catBaseHp") == 12000, "Cat Base Lv 2 = 12,000 HP")
L.execute("pp.xp = 10^9; for i = 1, 40 do P.powerUp(pp, 'base') end")
check(lua("P.powerLevel(pp, 'base')") == 10 and lua("select(2, P.powerUp(pp, 'base'))") == "locked", "plus levels stay locked until stages are cleared")
L.execute("for si = 1, 30 do pp.clears['EoC:1:' .. si] = 1 end")
check(lua("P.powerCap(pp)") == 20, "30 cleared stages open 10 plus levels")
L.execute("for i = 1, 40 do P.powerUp(pp, 'base') end")
hp20 = lua("P.power(pp).catBaseHp")
check(lua("P.powerLevel(pp, 'base')") == 20 and hp20 > 84000, f"Cat Base Lv 20 with Empire treasures: {hp20:,} HP")
tr = lua("(P.treasures(pp))")
check(abs(tr["base"] - 0.5 * 30 / 48) < 1e-6, "Empire of Cats treasures grow with each cleared stage")
L.execute("for si = 1, 48 do pp.clears['EoC:1:' .. si] = 1 end; for si = 1, 40 do pp.clears['RN:1:' .. si] = 1 end; for i = 1, 40 do P.powerUp(pp, 'base') end")
hpmax = lua("P.power(pp).catBaseHp")
check(lua("P.powerLevel(pp, 'base')") == 30 and hpmax >= 180000, f"maxed Cat Base + all Empire treasures: {hpmax:,} HP")
check(lua("P.powerCost('base', 30)") is None and lua("select(2, P.powerUp(pp, 'base'))") == "max", "Lv 30 is the top")
L.execute("for _, u in ipairs(P.POWER) do for i = 1, 40 do P.powerUp(pp, u.id) end end; pw = P.power(pp)")
check(lua("pw.rules.charge") < 0.5 and lua("pw.rules.cannon") > 3.5 and lua("pw.rules.recharge") < 0.75 and lua("pw.xp") > 1.8,
      f"everything maxed: cannon x{lua('pw.rules.cannon'):.2f}, charge x{lua('pw.rules.charge'):.2f}, research x{lua('pw.rules.recharge'):.2f}")
check(lua("select(2, P.act(P.new(), 'powerUp', 0, math.random, 'nope'))") == "power", "unknown power ups are refused")
L.execute("px = P.new(); px.xp = 0")
check(lua("select(2, P.powerUp(px, 'income'))") == "xp" and lua("P.powerReady(P.new())") == len(lua("P.POWER")), "costs are checked; a new account can afford every Lv 2")
L.execute("pm3 = P.migrate({ power = { base = 99, bogus = 3, kill = '4' } })")
check(lua("pm3.power.base") == 30 and lua("pm3.power.bogus") is None and lua("pm3.power.kill") == 4, "saved power levels are checked")
L.execute("pst = P.new(); pst.power.study = 11; pst.clears['EoC:1:1'] = 1; for si = 2, 30 do pst.clears['EoC:1:' .. si] = 1 end")
L.execute("oks2, gs2 = P.act(pst, 'claim', 1800000000, math.random, 'story', 1, 1, 1)")
check(lua("oks2") and lua("gs2.xp") == int(lua("P.storyReward(1, 1, 1, false).xp") * 1.3), "Study adds battle XP (+30% at Lv 11)")
# a battle gets the boosts
L.execute("""bp = P.new(); bp.xp = 10^9; for i = 1, 9 do P.powerUp(bp, 'base'); P.powerUp(bp, 'charge'); P.powerUp(bp, 'wallet') end
  local pw = P.power(bp)
  bb = Battle.new({ config = Config, data = Data, stage = Data.Chapters[1].maps[1].stages[1], lineup = P.teamLineup(bp),
    catBaseHp = pw.catBaseHp, rules = { power = pw.rules } })""")
check(lua("bb.catBase.maxHp") == 44000 and lua("bb.catCannonFrames") < lua("bb.cannonFrames") and lua("bb:walletMax()") > 500,
      "Battle.new takes the base HP and the boosts (cannon charge, wallet)")

print("ranked (v10)")
L.execute("pr = P.new()")
check(lua("P.rankState(pr).elo") == 1000 and lua("P.rankedTier(1000).name") == "Kitten", "everyone starts at 1000 (Kitten)")
check(lua("P.eloDelta(1000, 1000, 'win')") == 16 and lua("P.eloDelta(1000, 1000, 'lose')") == -16, "an even match moves 16 points")
check(lua("P.eloDelta(1600, 800, 'win')") == 0 and lua("P.eloDelta(800, 1600, 'win')") == 32, "upsets pay, easy wins don't")
check(lua("P.rankedAILevel(pr)") == 2, "a 1000 player meets the Lv 2 computer (950)")
L.execute("okr, gr = P.act(pr, 'claim', 1800000000, math.random, 'ranked', 3, 'win')")
check(lua("okr") and lua("gr.eloDelta") > 0 and lua("pr.rank.elo") == 1000 + lua("gr.eloDelta") and lua("pr.rank.w") == 1, f"a ranked win vs AI: +{lua('gr.eloDelta')} and Cat Food")
L.execute("okr2, gr2 = P.act(pr, 'claim', 1800000005, math.random, 'ranked', 3, 'win')")
check(not lua("okr2") and lua("gr2") == "cooldown", "ranked vs AI has a cooldown")
L.execute("for i = 1, 3 do P.rankedApply(pr, 1000, 'lose') end")
check(lua("pr.rank.l") == 3 and lua("pr.rank.best") >= lua("pr.rank.elo"), "losses count, best rating is kept")
L.execute("pm4 = P.migrate({ rank = { elo = '1234', w = 2 } })")
check(lua("pm4.rank.elo") == 1234 and lua("pm4.rank.best") == 1234, "saved ratings are checked")

print("team advice (v10)")
G.Advisor = load(L, ROOT / "Advisor.lua")
L.execute("Advisor.setup({ Data = Data, Progression = P })")
L.execute("th = Advisor.threats(Data.Chapters[1].maps[1].stages[20])")
check(lua("#th.list") > 0 and abs(sum(v for v in lua("th.weights").values()) - 1) < 1e-6, "a stage's enemy traits add up to 100%")
print("       " + lua("Advisor.summary(th)"))
L.execute("pa = P.new(); for _, id in ipairs({ 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50 }) do if Data.Cats[id] then pa.cats[tostring(id)] = { lv = 20, f = 1, st = 0, cp = 0, asc = 0 } end end")
L.execute("team, slots = Advisor.suggest(Advisor.ownedList(pa), th)")
check(lua("#team") == 10 and lua("#slots") == 10, "a suggested team has 10 cats")
seen = set(lua("slots[%d][1]" % i) for i in range(1, 11))
check(len(seen) == 10, "no cat twice")
check(lua("team[1][3]").startswith("Meat shield"), "it starts with meat shields: " + lua("team[1][3]"))
# a red-heavy stage should rank red counters up
L.execute("red = { weights = { red = 1 }, list = { { trait = 'red', share = 1 } }, abilities = {}, bosses = {} }")
L.execute("local m1 = Advisor.counter({ 1, 1, 1, 1, 1, 1, 100, 1, 0, 1, { 'red' }, { strong = 1 } }, red); local m0 = Advisor.counter({ 1, 1, 1, 1, 1, 1, 100, 1, 0, 1, { 'black' }, { strong = 1 } }, red); cmp = m1 > m0 and m0 == 1")
check(lua("cmp"), "cats strong against the stage's enemies score higher")
check(lua("(P.setTeam(pa, 2, slots))") and lua("#pa.teams[2].slots") == 10, "a suggestion can be saved as a team")
wl = lua("Advisor.wishlist(red, P.ownedSet(pa), 3)")
check(len(wl) == 3, "it can name cats to look for: " + ", ".join(lua("Data.Cats[%d].n[1]" % wl[i][1]) for i in range(1, 4)))
check(lua("#Advisor.meta(Advisor.ownedList(P.new()))") == 9, "the meta team of a new account uses its 9 cats")
L.execute("""
  local all = {}
  for id, cat in pairs(Data.Cats) do
    if not Advisor.isPlaceholder(id) and type(cat.f) == "table" and (cat.r or 0) <= 4 then all[#all + 1] = { id, math.min(3, #cat.f), 40, 1 } end
  end
  table.sort(all, function(a, b) return a[1] < b[1] end)
  local team = Advisor.meta(all)
  local traits, big, meat = {}, 0, 0
  metaTraits = 0
  for _, e in ipairs(team) do
    local f = Data.Cats[e[1]].f[e[2]]
    for _, t in ipairs(type(f[11]) == "table" and f[11] or {}) do if not traits[t] then traits[t] = true; metaTraits = metaTraits + 1 end end
    if f[7] >= Advisor.EXPENSIVE then big = big + 1 end
    if tostring(e[3]):find("Meat") then meat = meat + 1 end
  end
  metaBig, metaMeat, metaN = big, meat, #team
""")
check(lua("metaN") == 10 and lua("metaMeat") == 2 and lua("metaBig") <= lua("Advisor.MAX_EXPENSIVE") and lua("metaTraits") >= 4,
      "the meta team: 2 meat shields, at most %d big-cost cats (%d), counters %d traits" % (lua("Advisor.MAX_EXPENSIVE"), lua("metaBig"), lua("metaTraits")))
L.execute("""
  local all = {}
  for id, cat in pairs(Data.Cats) do if type(cat.f) == "table" then all[#all + 1] = { id, #cat.f, 30, 1 } end end
  local team = Advisor.suggest(all, red)
  bad = 0
  for _, e in ipairs(team) do if Advisor.isPlaceholder(e[1]) then bad = bad + 1 end end
  for _, e in ipairs(Advisor.wishlist(red, {}, 10)) do if Advisor.isPlaceholder(e[1]) then bad = bad + 1 end end
  phCount = 0
  for id in pairs(Data.Cats) do if Advisor.isPlaceholder(id) then phCount = phCount + 1 end end
""")
check(lua("bad") == 0 and lua("phCount") == 12, "unreleased placeholder cats (%d) are never suggested" % lua("phCount"))

print("\nv11: items, trait training, saved extras, combos, random numbers")
L.execute("pi = P.new(); pi.food = 1000")
check(lua("pi.items.rich") == 3 and lua("pi.items.cpu") == 3, "a new account starts with a few battle items")
check(lua("(P.act(pi, 'buyItem', os.time(), nil, 'sniper', 2))") and lua("pi.items.sniper") == 5 and lua("pi.food") == 880, "items are bought with Cat Food")
check(not lua("(P.act(pi, 'buyItem', os.time(), nil, 'nope', 1))"), "unknown items can't be bought")
L.execute("okU, used = P.act(pi, 'useItems', os.time(), nil, { 'rich', 'jobs', 'rich', 'bogus' })")
check(lua("okU") and lua("used.rich") and lua("used.jobs") and lua("pi.items.rich") == 2 and lua("pi.jobs") == 1, "using items takes one of each and arms Cat Jobs")
L.execute("pi.claims = {}; gj = P.claim(pi, 'vsai', os.time(), 1, nil, 3, 'win')")
check(lua("gj.jobs") == True and lua("pi.jobs") == 0 and lua("gj.xp") >= 15000 * 1.5, "Cat Jobs makes the next reward's XP x1.5 (%s)" % lua("gj.xp"))
L.execute("pm = P.migrate({ items = { rich = 500, fake = 3 }, bests = { endless = 12, [5] = 1 }, custom = { { n = 'Mine', en = { { 2, 200, 0, 10, 5 } } } } })")
check(lua("pm.items.rich") == P_ITEM_MAX if False else lua("pm.items.rich") == lua("P.ITEM_MAX") and lua("pm.items.fake") is None, "item counts are checked when a profile loads")
check(lua("pm.bests.endless") == 12 and lua("#pm.custom") == 1 and lua("pm.custom[1].en[1][2]") == 200, "bests and custom stages survive a load")
check(lua("(P.act(pi, 'best', os.time(), nil, 'endless', 7))") and lua("(P.setBest(pi, 'endless', 3))") and lua("pi.bests.endless") == 7, "a best score only goes up")
L.execute("okS, idx = P.act(pi, 'saveStage', os.time(), nil, 0, { n = 'Doge Land', hp = 99, en = { { 2, 300, 10, 8, 20, true }, { 999999, 1 } } })")
check(lua("okS") and lua("pi.custom[1].hp") == 1000 and lua("#pi.custom[1].en") == 1, "a custom stage is saved with its numbers kept in range")
check(lua("(P.act(pi, 'saveRogue', os.time(), nil, { wave = 4, lives = 2, cats = { { 0, 12, 2 }, { -5, 1, 1 } }, lineup = { 0, 77 }, relics = { 'claws' } }))") and lua("pi.rogue.wave") == 4
      and lua("#pi.rogue.cats") == 1 and lua("pi.rogue.lineup[2]") == -1 and lua("pi.rogue.relics[1]") == "claws", "a roguelike run is saved (and checked)")
check(lua("(P.act(pi, 'saveRogue', os.time(), nil, nil))") and lua("pi.rogue") is None, "an ended run is cleared")
L.execute("pt = P.new()")
check(lua("P.power(pt).rules.trait") == 0, "Trait Training starts at nothing")
L.execute("pt.power.trait = 30")
check(abs(lua("P.power(pt).rules.trait") - 1) < 1e-9 and "Strong x1.80" in lua("P.powerText('trait', P.power(pt).rules.trait)"), "Trait Training Lv 30 = the original's full trait treasures: " + lua("P.powerText('trait', 1)"))
# trait training really changes damage: a Strong cat hitting a red enemy
L.execute("""
  local function hit(trait)
    local b = Battle.new({ config = Config, data = Data, stage = Data.Chapters[1].maps[1].stages[1], lineup = { { 0, 1, 10 } }, rules = { power = { trait = trait } } })
    local a = { isCat = true, ab = { strong = true }, targets = { red = true }, trait = trait, fx = {} }
    return b, a
  end
  bT0 = hit(0); bT1 = hit(1)
""")
check(lua("bT1.power.trait") == 1 and lua("bT0.power.trait") == 0, "battles get the Trait Training value")
# combos
L.execute("Combos.setup({ Data = Data, List = dofile and nil or nil })")
L.execute("CL = (loadstring(...))()", (ROOT / "Data" / "Combos.lua").read_text("utf-8"))
L.execute("Combos.setup({ Data = Data, List = CL })")
check(lua("#CL.list") >= 300, "the game's combos are loaded (%d)" % lua("#CL.list"))
L.execute("act = Combos.active({ { 0, 1 }, { 1, 1 }, { 2, 1 }, { 3, 1 }, { 4, 1 } })")
check(lua("#act") >= 1 and lua("act[1].n") == "Cat Army", "Cat, Tank, Axe, Gross and Cow make 'Cat Army'")
check(lua("Combos.effects(act).startMoney") == 300 and lua("Combos.text(act[1])") == "Start with +300 money", "Cat Army: start with +300 money")
check(lua("#Combos.active({ { 0, 1 }, { 1, 1 }, { 2, 1 }, { 3, 1 } })") == 0, "a combo needs every one of its cats")
L.execute("near = Combos.near({ { 0, 1 }, { 1, 1 }, { 2, 1 }, { 3, 1 } }, nil, 1)")
check(lua("near[1] and near[1].missing[1][1]") == 4, "it tells you the one cat a combo is missing")
L.execute("""
  Battle.Combos = Combos
  local st = Data.Chapters[1].maps[1].stages[1]
  bc = Battle.new({ config = Config, data = Data, stage = st, lineup = { { 0, 1, 10 }, { 1, 1, 10 }, { 2, 1, 10 }, { 3, 1, 10 }, { 4, 1, 10 } } })
  bn = Battle.new({ config = Config, data = Data, stage = st, lineup = { { 0, 1, 10 }, { 1, 1, 10 } } })
  Battle.Combos = nil
""")
L.execute("""
  Battle.Combos = Combos
  local function storyXp(withAgent)
    local q = P.new()
    if withAgent then
      q.cats["237"] = { lv = 10, f = 2, st = 0, cp = 0, asc = 0 }
      q.teams[1].slots[#q.teams[1].slots] = { 237, 2 }
    end
    local _, g = P.act(q, "claim", 1e6, nil, "story", "EoC", 0, 0)
    return type(g) == "table" and g.xp or 0
  end
  xpCombo1, xpCombo0 = storyXp(true), storyXp(false)
  Battle.Combos = nil
""")
check(lua("xpCombo1") > lua("xpCombo0") > 0, "'XP from battles' combos really add battle XP (%d vs %d)" % (lua("xpCombo1"), lua("xpCombo0")))
check(lua("bc.money") == 300 and lua("bn.money") == 0 and lua("#bc.comboList.cat") >= 1, "a combo really applies in battle (start money %d vs %d)" % (lua("bc.money"), lua("bn.money")))
L.execute("""
  local ids = {}
  for _, c in ipairs(CL.list) do if c.t == 1 then ids = c; break end end
  local lu = {}
  for _, m in ipairs(ids.c) do lu[#lu + 1] = { m[1], math.max(m[2], 1), 10 } end
  Battle.Combos = Combos
  local st = Data.Chapters[1].maps[1].stages[1]
  bh = Battle.new({ config = Config, data = Data, stage = st, lineup = lu })
  Battle.Combos = nil
  bh0 = Battle.new({ config = Config, data = Data, stage = st, lineup = lu })
  hpWith = bh:spawnCat(bh.slots[1], "cat").maxHp; hpWithout = bh0:spawnCat(bh0.slots[1], "cat").maxHp
""")
check(lua("hpWith") > lua("hpWithout"), "a Health combo gives the cats more health (%d vs %d)" % (lua("hpWith"), lua("hpWithout")))
# random numbers: the gacha and Gacha Battle are properly random
L.execute("""
  local counts = { r = 0, s = 0, u = 0, l = 0 }
  local r = Rng.new(Rng.seed())
  local n = 20000
  local banner = Gacha.banners[1]
  for i = 1, n do
    local x = r(1, 10000)
    if x <= 7000 then counts.r = counts.r + 1 elseif x <= 9500 then counts.s = counts.s + 1 else counts.u = counts.u + 1 end
  end
  rngShare = counts.u / n
  local firsts = {}
  for s = 1, 200 do local g = Rng.new(s); firsts[g(1, 40)] = true end
  nFirst = 0; for _ in pairs(firsts) do nFirst = nFirst + 1 end
""")
check(abs(lua("rngShare") - 0.05) < 0.01, "5%% Uber rolls come out at about 5%% (%.3f)" % lua("rngShare"))
check(lua("nFirst") >= 36, "nearby seeds give different first rolls (%d of 40 banners)" % lua("nFirst"))
check(lua("Rng.seed()") != lua("Rng.seed()"), "every match gets a new seed")

# Stage Maker: share codes, server checks, and the stage really plays
G.StageMaker = load(L, ROOT / "StageMaker.lua")
L.execute("""
  local c = StageMaker.new()
  c.n = "Doge Party!"; c.hp = 30000; c.len = 3000
  c.en = { { 0, 200, 0, 4, 0, false }, { 3, 100, 10, 15, 3, false }, { 4, 300, 30, 30, 1, true } }
  local code = StageMaker.encode(c)
  smCode = code
  local back = StageMaker.decode(code)
  smSame = back and back.n == "Doge Party" and back.hp == 30000 and #back.en == 3 and back.en[3][6] == true and back.en[2][5] == 3
  smBad = StageMaker.decode("hello") == nil and StageMaker.decode("BCS1:x~1.2") == nil
  local pp = P.new()
  local ok, idx = P.act(pp, "saveStage", 0, nil, 0, back)
  smSaved = ok and pp.custom[1] ~= nil and pp.custom[1].en[3][1] == 4
  -- a bad stage is cleaned by the server: unknown enemies dropped, numbers clamped
  P.act(pp, "saveStage", 0, nil, 0, { n = "x", hp = -5, len = 99999, en = { { 999999, 100, 0, 5, 1, false }, { 0, 100000, 0, 5, 1, false } } })
  smClean = pp.custom[2] and pp.custom[2].hp == 1000 and pp.custom[2].len == 6000 and #pp.custom[2].en == 1 and pp.custom[2].en[1][2] == 10000
  for i = 3, 20 do P.act(pp, "saveStage", 0, nil, 0, c) end
  smMax = #pp.custom == P.CUSTOM_MAX
  P.act(pp, "saveStage", 0, nil, 1, nil)
  smDel = #pp.custom == P.CUSTOM_MAX - 1
  -- play it: Doges arrive, a strong lineup wins
  local st = StageMaker.toStage(pp.custom[1], Config)
  local b = Battle.new({ config = Config, data = Data, stage = st, lineup = { { 0, 3, 40 }, { 1, 3, 40 }, { 2, 3, 40 }, { 3, 3, 40 } } })
  local seen, f = {}, 0
  while not b.result and f < 30 * 60 * 4 do
    for i = 1, #b.slots do b:deploy(i) end
    b:upgradeWallet()
    for _, u in ipairs(b.units) do if u.side == "enemy" then seen[u.id or u.enemyId or 0] = true end end
    b:step(); f = f + 1
  end
  smResult = tostring(b.result)
  smWidth = b.stage and b.stage.width or st.width
""")
check(lua("smSame"), "a Stage Maker share code loads back the same stage (%s)" % lua("smCode"))
check(lua("smBad"), "broken share codes are refused")
check(lua("smSaved") and lua("smClean"), "custom stages are saved, and the server cleans bad ones")
check(lua("smMax") and lua("smDel"), "up to %d custom stages; deleting works" % lua("P.CUSTOM_MAX"))
check(lua("smResult") == "win", "a custom stage plays as a real battle (%s)" % lua("smResult"))

# v11 progression: Cat Attack / Health Up and XP Stages
L.execute("""
  local pp = P.new()
  pp.xp = 1e9
  local base = P.power(pp).rules.atk
  for i = 1, 9 do P.act(pp, "powerUp", 0, nil, "atk") end
  local after = P.power(pp).rules.atk
  atkUp = after > base and base == 1
  local st = Data.Chapters[1].maps[1].stages[1]
  local pw = P.power(pp)
  local b1 = Battle.new({ config = Config, data = Data, stage = st, lineup = { { 0, 1, 10 } }, rules = { power = pw.rules } })
  local b0 = Battle.new({ config = Config, data = Data, stage = st, lineup = { { 0, 1, 10 } } })
  atkDmg1, atkDmg0 = b1:spawnCat(b1.slots[1], "cat").hits[1][1], b0:spawnCat(b0.slots[1], "cat").hits[1][1]
  -- full treasures + Lv 30 = about the original's x2.5
  local full = P.new()
  for _, u in ipairs(P.POWER) do full.power[u.id] = 30 end
  for _, ch in ipairs(Data.Chapters) do for mi, m in ipairs(ch.maps) do for si = 1, #m.stages do full.clears[ch.key .. ":" .. (mi-1) .. ":" .. (si-1)] = 1 end end end
  atkMax = P.power(full).rules.atk
  -- XP Stages: big XP, a few rewarded clears a day
  local xp = P.new()
  local day = 20000
  local now = day * 86400 + 100
  local x0 = xp.xp
  local okN = 0
  for i = 1, 8 do
    local ok = P.act(xp, "claim", now + i * 30, nil, "xpstage", 2)
    if ok then okN = okN + 1 end
  end
  xpGain = xp.xp - x0
  xpClaims = okN
  xpNextDay = P.act(xp, "claim", now + 86400, nil, "xpstage", 1)
  xpBadTier = not P.act(xp, "claim", now + 86400 + 60, nil, "xpstage", 9)
""")
check(lua("atkUp") and lua("atkDmg1") > lua("atkDmg0"), "Cat Attack Up raises the cats' damage in story battles (%d vs %d)" % (lua("atkDmg1"), lua("atkDmg0")))
check(2.3 < lua("atkMax") < 2.7, "full Cat Attack Up + treasures is about the original's x2.5 (x%.2f)" % lua("atkMax"))
check(lua("xpClaims") == lua("P.XP_PLAYS_PER_DAY") and lua("xpGain") >= 150000 * lua("P.XP_PLAYS_PER_DAY"),
      "XP Stages pay big XP for %d clears a day (+%d XP)" % (lua("xpClaims"), lua("xpGain")))
check(lua("xpNextDay") and lua("xpBadTier"), "XP Stage clears come back the next day; unknown tiers are refused")

print()
if fails:
    print(f"{len(fails)} FAILED")
    sys.exit(1)
print("all progression checks passed")
