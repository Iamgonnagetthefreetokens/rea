#!/usr/bin/env python3
"""Headless test of Battle.lua with real generated data, using a real Lua 5.1
runtime (pip install lupa). Plays stages with a simple bot.

    python tests/test_battle.py
"""
import pathlib
import sys

from lupa import lua51

ROOT = pathlib.Path(__file__).resolve().parents[1] / "src" / "shared" / "BattleCats"


def load_module(L, path: pathlib.Path):
    return L.execute(path.read_text("utf-8"))


def merged(L, folder: pathlib.Path):
    t = L.table()
    for p in sorted(folder.glob("Part*.lua")):
        for k, v in load_module(L, p).items():
            t[k] = v
    return t


def make_env():
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute("math.randomseed(1234)")
    cfg = load_module(L, ROOT / "Config.lua")
    battle_mod = load_module(L, ROOT / "Battle.lua")
    data = L.table(Cats=merged(L, ROOT / "Data" / "Cats"), Enemies=merged(L, ROOT / "Data" / "Enemies"))
    chapters = {p.stem: load_module(L, p) for p in (ROOT / "Data" / "Chapters").glob("*.lua") if p.name != "init.lua"}
    return L, cfg, battle_mod, data, chapters


BOT = """
return function(Battle, cfg, data, stage, level, maxFrames)
  local lineup = {}
  for i, e in ipairs(cfg.DEFAULT_LINEUP) do lineup[i] = { e[1], 3, level } end
  local b = Battle.new({ config = cfg, data = data, stage = stage, lineup = lineup })
  local maxCats, maxEnemies, spawned = 0, 0, 0
  while not b.result and b.frame < maxFrames do
    if b:cannonReady() then b:fireCannon() end
    if b.walletLevel < 4 and b:walletUpgradeCost() and b.money >= b:walletUpgradeCost() + 200 then b:upgradeWallet() end
    for i = #b.slots, 1, -1 do b:deploy(i) end
    b:step()
    local c, e = b:countSide("cat"), b:countSide("enemy")
    if c > maxCats then maxCats = c end
    if e > maxEnemies then maxEnemies = e end
    for _, ev in ipairs(b.events) do if ev.kind == "spawn" then spawned = spawned + 1 end end
    b.events = {}
  end
  return b.result or "timeout", b.frame, b.enemyBase.hp, b.catBase.hp, maxCats, maxEnemies, spawned
end
"""


def main() -> int:
    L, cfg, Battle, data, chapters = make_env()
    bot = L.execute(BOT)
    failures = 0
    cases = [("EoC", 0, 0, 10), ("EoC", 0, 10, 20), ("EoC", 0, 47, 30),
             ("RN", 0, 0, 30), ("RN", 0, 1, 30), ("RN", 5, 3, 40), ("RNA", 0, 0, 50), ("PAC", 0, 0, 20), ("PAC", 2, 0, 30)]
    for key, m, s, level in cases:
        stage = chapters[key].maps[m + 1].stages[s + 1]
        res = bot(Battle, cfg, data, stage, level, 30 * 60 * 6)
        result, frames, ebase, cbase, mc, me, spawned = res
        print(f"{key:4} map {m:2} stage {s:2} lvl {level:2} {stage.name[:22]:22} -> {result:7} "
              f"{frames / 30:6.1f}s  enemyBase {ebase:>7}/{stage.baseHp:<7} catBase {cbase:>5}  "
              f"peak cats {mc:2} enemies {me:2} spawns {spawned}")
        if result == "timeout" and spawned == 0:
            failures += 1
    # sanity: every stage constructs and runs 300 frames
    count = 0
    for key, ch in chapters.items():
        for mp in ch.maps.values():
            for st in mp.stages.values():
                b = Battle.new(L.table(config=cfg, data=data, stage=st,
                                       lineup=L.table(L.table(0, 1, 10), L.table(2, 1, 10))))
                for _ in range(300):
                    b.step(b)
                count += 1
    print(f"smoke-ran {count} stages for 300 frames each")
    failures += ability_test(L, cfg, Battle, data, chapters)
    failures += stuck_test(L, cfg, Battle, data, chapters)
    return 1 if failures else 0


STUCK_BOT = """
return function(Battle, cfg, data, stage, lineup, frames)
  -- every frame, check each unit: a unit standing still (idle / attack) must have something to
  -- fight, and it must start a new attack within its attack interval. Report the worst offender.
  local b = Battle.new({ config = cfg, data = data, stage = stage, lineup = lineup })
  b.money = 99999
  local still, lonely, worst, worstName, bad = {}, {}, 0, "", 0
  while not b.result and b.frame < frames do
    b.money = math.max(b.money, 5000)
    for i = #b.slots, 1, -1 do b:deploy(i) end
    b:step()
    b.events = {}
    for _, u in ipairs(b.units) do
      if u.state == "idle" or u.state == "attack" then
        local targets, base = b:targetsInRange(u)
        -- (a frozen unit keeps its pose; a target dying this frame is noticed on the next one)
        if u.state == "idle" and not targets[1] and not base and u.frozen == 0 then
          lonely[u.id] = (lonely[u.id] or 0) + 1
          if lonely[u.id] > 1 then bad = bad + 1 end
        else
          lonely[u.id] = 0
        end
        if u.state == "attack" and u.t == 1 then still[u.id] = 0 else still[u.id] = (still[u.id] or 0) + 1 end
        local limit = u.animEnd + u.cdAfter + 2
        if u.frozen == 0 and u.slowed == 0 and still[u.id] > limit and still[u.id] - limit > worst then
          worst = still[u.id] - limit; worstName = tostring(u.name) .. " (" .. u.side .. ")"
        end
      else
        still[u.id] = 0
      end
    end
  end
  return worst, worstName, bad
end
"""


def stuck_test(L, cfg, Battle, data, chapters) -> int:
    """Regression: units must never freeze after attacking."""
    bot = L.execute(STUCK_BOT)
    failures = 0
    lineups = [[(0, 1), (1, 1), (2, 1), (3, 1), (4, 1), (5, 1), (6, 1), (7, 1), (8, 1), (9, 1)],
               [(25, 2), (34, 2), (43, 2), (44, 2), (196, 1), (240, 1), (300, 1), (138, 1), (10, 2), (11, 2)]]
    for key, m, s in [("EoC", 0, 3), ("RN", 1, 2), ("RN", 6, 1), ("PAC", 0, 0)]:
        stage = chapters[key].maps[m + 1].stages[s + 1]
        for lu in lineups:
            lineup = L.table(*[L.table(c, f, 30) for c, f in lu])
            worst, name, bad = bot(Battle, cfg, data, stage, lineup, 30 * 90)
            print(f"stuck check {key} {m}/{s}: longest overdue wait {worst} frames ({name}), idle-without-target frames {bad}")
            if worst > 0 or bad > 0:
                failures += 1
    return failures


ABILITY_BOT = """
return function(Battle, cfg, data, stage, lineup, frames, tally)
  local b = Battle.new({ config = cfg, data = data, stage = stage, lineup = lineup })
  b.money = 99999
  while not b.result and b.frame < frames do
    b.money = math.max(b.money, 5000)
    for i = #b.slots, 1, -1 do b:deploy(i) end
    b:step()
    for _, ev in ipairs(b.events) do
      if ev.kind == "proc" then tally[ev.b] = (tally[ev.b] or 0) + 1 end
    end
    b.events = {}
  end
  return b.result or "timeout"
end
"""


def ability_test(L, cfg, Battle, data, chapters) -> int:
    """Lineups of ability cats against stages with ability enemies; every ability must fire."""
    want_cat = ["freeze", "slow", "weaken", "kb", "crit", "wave", "surge", "barrierbreak", "savage", "ld", "multi", "curse"]
    want_enemy = ["barrier", "burrow", "revive", "warp", "wave", "surge", "curse", "toxic", "dodge"]
    by_ab = {}
    for cid, cat in data.Cats.items():
        for fi, f in cat.f.items():
            if f[12]:
                for k in f[12].keys():
                    # (a full wave, not a mini wave: those count separately)
                    if k == "wave" and f[12][k][3] == 1:
                        continue
                    by_ab.setdefault(k, []).append((cid, fi))
    lineup = []
    for k in want_cat:
        if k in by_ab and len(lineup) < 10:
            lineup.append(by_ab[k][0])
    enemy_stage = {}
    for key, ch in chapters.items():
        for mp in ch.maps.values():
            for st in mp.stages.values():
                for e in st.e.values():
                    en = data.Enemies[e[1]]
                    if en and en.ab:
                        for k in en.ab.keys():
                            enemy_stage.setdefault(k, st)
    bot = L.execute(ABILITY_BOT)
    tally = L.table()
    lt = L.table(*[L.table(c, f, 50) for c, f in lineup])
    for k in want_enemy:
        if k in enemy_stage:
            bot(Battle, cfg, data, enemy_stage[k], lt, 30 * 120, tally)
    got = dict(tally.items())
    print("ability lineup:", [(data.Cats[c].n[f], ) for c, f in lineup])
    print("procs fired:", dict(sorted(got.items())))
    expect = ["FREEZE", "SLOW", "WEAKEN", "KNOCKBACK", "CRITICAL", "WAVE", "BARRIER", "BURROW", "DOWN", "WARP"]
    missing = [e for e in expect if not got.get(e)]
    if missing:
        print("MISSING procs:", missing)
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
