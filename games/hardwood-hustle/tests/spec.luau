-- Unit tests for the pure shared modules. Bundled and run by tests/run.mjs.
local Config = require("Config")
local Geometry = require("Geometry")
local ShotModel = require("ShotModel")
local Roster = require("Roster")

local failed = 0
local function check(name: string, cond: boolean, detail: string?)
	if cond then
		emit("ok    " .. name)
	else
		failed += 1
		emit("FAIL  " .. name .. (if detail then " (" .. detail .. ")" else ""))
	end
end

local function near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end

-- Geometry -------------------------------------------------------------
local court = Config.Court
check("home attacks +X", Geometry.rimX("Home") > 0)
check("away attacks -X", Geometry.rimX("Away") < 0)
check("rims mirror", near(Geometry.rimX("Home"), -Geometry.rimX("Away")))
check("other team", Geometry.other("Home") == "Away" and Geometry.other("Away") == "Home")

local rim = Geometry.rimX("Home")
check("top of key just inside arc is a two", not Geometry.isThree("Home", rim - (court.ThreeRadius - 0.5), 0))
check("top of key past arc is a three", Geometry.isThree("Home", rim - (court.ThreeRadius + 0.5), 0))
check("corner beyond straight line is a three", Geometry.isThree("Home", rim, court.CornerThreeZ + 0.3))
check("corner inside straight line is a two", not Geometry.isThree("Home", rim, court.CornerThreeZ - 0.3))
check("behind the rim in the corner is a three", Geometry.isThree("Home", rim + 2, -(court.CornerThreeZ + 0.5)))
check("away mirror three", Geometry.isThree("Away", -rim + (court.ThreeRadius + 0.5), 0))
check("layup is never a three", not Geometry.isThree("Away", -rim + 2, 0))
check("distance to rim", near(Geometry.distanceToRim("Home", rim - 3, 4), 5))
check("in bounds centre", Geometry.inBounds(0, 0))
check("out past baseline", not Geometry.inBounds(court.Length / 2 + 0.5, 0))
check("grace allows edge", Geometry.inBounds(court.Length / 2 + 0.5, 0, 0.75))

for i = 1, 5 do
	local x, z = Geometry.spacingSpot("Home", i)
	check("spacing spot " .. i .. " in bounds on attacking half", Geometry.inBounds(x, z) and x > 0)
	local tx = Geometry.tipOffSpot("Home", i)
	check("home tip-off spot " .. i .. " on own half", tx < 0)
	local ax = Geometry.tipOffSpot("Away", i)
	check("away tip-off spot " .. i .. " on own half", ax > 0)
end

-- Shot model ---------------------------------------------------------------
local m = Config.Meter
check("perfect grade at centre", (ShotModel.grade(m.PerfectCenter)) == "Perfect")
check("good grade inside window", (ShotModel.grade(m.PerfectCenter + m.GoodHalfWidth - 0.01)) == "Good")
check("early grade", (ShotModel.grade(0.3)) == "Early")
check("late grade", (ShotModel.grade(1.2)) == "Late")
local _, perfectMult = ShotModel.grade(m.PerfectCenter)
local _, lateMult = ShotModel.grade(1.3)
check("perfect beats late", perfectMult > lateMult)
check("very late floors at 0.15", near(lateMult, 0.15))

check("classify three", ShotModel.classify(23, true, true) == "Three")
check("classify dunk", ShotModel.classify(3, false, true) == "Dunk")
check("classify layup when no dunk", ShotModel.classify(3, false, false) == "Layup")
check("classify mid", ShotModel.classify(14, false, true) == "Mid")

check("contest wide open", ShotModel.contest(12) == 0)
check("contest smothered", ShotModel.contest(1) == 1)

local function chance(over)
	local base = { shotType = "Three", distance = 22, rating = 75, timing = m.PerfectCenter, contest = 0 }
	for k, v in over or {} do
		base[k] = v
	end
	return ShotModel.makeChance(base)
end
check("green open three is likely", chance() > 0.5, tostring(chance()))
check("bad timing hurts", chance({ timing = 0.4 }) < chance() * 0.5)
check("contest hurts", chance({ contest = 1 }) < chance())
check("rating helps", chance({ rating = 95 }) > chance({ rating = 50 }))
check("deep threes fall off", chance({ distance = 34 }) < chance({ distance = 22 }))
check("chance clamped high", chance({ rating = 200 }) <= 0.97)
check("chance clamped low", chance({ rating = -200, timing = 2, contest = 1 }) >= 0.02)
check("open dunk is near-automatic", ShotModel.makeChance({ shotType = "Dunk", distance = 2, rating = 85, contest = 0 }) > 0.9)
local layupBad = ShotModel.makeChance({ shotType = "Layup", distance = 5, rating = 70, timing = 0.3, contest = 0 })
local jumperBad = ShotModel.makeChance({ shotType = "Mid", distance = 14, rating = 70, timing = 0.3, contest = 0 })
check("rim attacks lean less on timing", layupBad > jumperBad)

-- CPU timing: deterministic normal samples.
check("cpu timing centred", near(ShotModel.cpuTiming(80, function() return 0 end), m.PerfectCenter))
local eliteSpread = math.abs(ShotModel.cpuTiming(99, function() return 1 end) - m.PerfectCenter)
local poorSpread = math.abs(ShotModel.cpuTiming(40, function() return 1 end) - m.PerfectCenter)
check("better shooters release tighter", eliteSpread < poorSpread)

check("steal chance bounded", ShotModel.stealChance(99, 25) <= 0.5 and ShotModel.stealChance(25, 99) >= 0.04)
check("good stealer beats loose handle", ShotModel.stealChance(90, 50) > ShotModel.stealChance(50, 90))
check("block favours rim protectors", ShotModel.blockChance(90, "Mid", 6) > ShotModel.blockChance(40, "Mid", 6))
check("threes are hard to block", ShotModel.blockChance(80, "Three", 3) < ShotModel.blockChance(80, "Mid", 3))
check("no interception outside lane", ShotModel.interceptChance(99, Config.Ball.InterceptLane + 0.1) == 0)
check("interception inside lane", ShotModel.interceptChance(80, 0.2) > 0)

-- Roster ---------------------------------------------------------------
local seed = 12345
local function rand(lo: number, hi: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return lo + seed % (hi - lo + 1)
end
local lineup = Roster.lineup(5, rand)
check("lineup size", #lineup == 5)
local names = {}
local unique = true
for _, p in lineup do
	if names[p.name] then
		unique = false
	end
	names[p.name] = true
	for key, value in p.ratings do
		if value < 25 or value > 99 then
			check("rating range " .. key, false, tostring(value))
		end
	end
end
check("unique names", unique)
check("first slot is the playmaker", lineup[1].archetype == "Playmaker")
check("sharpshooter shoots better than rim protector", lineup[2].ratings.Three > lineup[3].ratings.Three)
local ovr = Roster.overall(lineup[1].ratings)
check("overall in range", ovr >= 25 and ovr <= 99, tostring(ovr))
check("display archetype", Roster.displayArchetype("Rim_Protector") == "Rim Protector")

emit(string.format("%d spec failure(s)", failed))
return failed
