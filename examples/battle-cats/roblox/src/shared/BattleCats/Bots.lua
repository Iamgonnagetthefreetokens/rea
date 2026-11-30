--[[
Bots (v12): CPU Farm - computer players you own, customise and TRAIN, like amiibo. Pure Lua
(the server runs it for real; the client runs the same code to show and replay matches).

A CPU is a CatAI brain (CatAI.lua) with
  * a level (1-50) earned from experience: higher levels think faster and make fewer mistakes
    (Lv 1 plays like the Kitten AI, Lv 50 like Mythic);
  * seven personality traits (0-100) that ARE its brain: Aggression, Defense, Greed, Patience,
    Range, Trigger (Cat Cannon) and Caution. You set them; training changes them (unless locked);
  * a team of up to 10 of YOUR cats (at your levels, forms and stars; empty = your active team).

How it learns (real, saved, and you can watch it change):
  * from every match (training, stage runs, cups): each match it tries a slightly different version
    of its traits (exploration). A win moves its traits toward what it tried, a loss away from it
    (a (1+1) evolution strategy). Learning speed and exploration are yours to set, or turn off;
  * from YOU (Spar): fight it in Cat vs Cat and it copies your habits - how many meat shields you
    send, whether you push, the cats' range, how far you take the Worker Cat, when you fire the cannon.

Jobs (idle, real time, collected on the CPU Farm screen):
  * Farm a stage it has cleared: Cat Food and XP every hour (better with its level), up to 12 hours.
  * Explore a chapter: every 2 hours it tries the next stage it hasn't cleared (a real simulated
    battle); each first clear by your CPUs pays that stage's normal reward once.

Bot Cups: knockout tournaments against generated rival CPUs (their own names, levels, traits and
decks), with Cat vs Cat rules (Classic, Fever Rush, Glass Cannon, Penny Pinchers, Mirror, Uber Fest).
Every match is seeded: the match you watch is exactly the match the server plays.

Profile: p.bots = { list = { bot, ... }, slots, titles = { idx, ... }, bcl = { [stageKey] = 1 },
  cupDay = { [cupId] = day }, cupWins = { [cupId] = n }, cup = { id, b, s, round, res, place } }
]]
local function sibling(name)
	local ok, m = pcall(function() return require(script.Parent[name]) end)
	if ok and m then return m end
	return rawget(_G, name)
end
local Rng = sibling("Rng")
local CatAI = sibling("CatAI")
local AIArena = sibling("AIArena")
local Versus = sibling("Versus")
local VersusModes = sibling("VersusModes")

local Bots = {}
local Data, Config, Gacha, Battle, Progression
local yieldFn = nil

function Bots.setup(ctx)
	Data = ctx.Data or Data
	Config = ctx.Config or Config
	Gacha = ctx.Gacha or Gacha
	Battle = ctx.Battle or Battle
	Progression = ctx.Progression or Progression
	if ctx.yield then yieldFn = ctx.yield end
	return Bots
end
-- the server passes task.wait so long simulations don't freeze other players
function Bots.setYield(fn) yieldFn = fn end

Bots.MAX = 6
Bots.SLOT_COST = { 0, 1000, 3000, 6000, 10000, 15000 }   -- Cat Food for CPU slot n
Bots.MAX_LEVEL = 50
Bots.TIME_LIMIT = 3 * 60 * 30          -- cup / training matches: 3 minutes, then the bases decide
Bots.STAGE_FRAMES = 5 * 60 * 30        -- stage runs: 5 minutes, then it counts as a loss
Bots.FARM_HOURS = 12                   -- idle income stops piling up after this
Bots.EXPLORE_EVERY = 2 * 3600          -- an Explore attempt every 2 hours
Bots.EXPLORE_BANK = 6                  -- at most this many attempts waiting
Bots.SIMS_PER_CALL = 8                 -- server work per request (the rest waits for the next collect)
Bots.TRAIN_MAX = 5                     -- matches per Train request
Bots.TRAIN_COOLDOWN = 3                -- seconds of rest per training match (Quick Train x5 = 15 s)
Bots.STAGE_COOLDOWN = 8                -- seconds between stage runs
Bots.CLEAR_MAX = 120                   -- single stage clears remembered per CPU (Explore keeps a counter)

Bots.TRAITS = {
	{ key = "aggro", name = "Aggression", low = "holds back", high = "always pushing",
		desc = "High: sends attackers at once and never stops pushing. Low: holds attackers back until you come close." },
	{ key = "defense", name = "Defense", low = "few meat shields", high = "a wall of shields",
		desc = "How many cheap meat shields it keeps in front of its attackers (1 to 4 kinds)." },
	{ key = "greed", name = "Greed", low = "barely upgrades", high = "max Worker Cat",
		desc = "How far it levels the Worker Cat (Lv 2 to 8). Very greedy CPUs upgrade even under pressure." },
	{ key = "patience", name = "Patience", low = "spends at once", high = "saves for big cats",
		desc = "Above 35 it saves money for its strongest cat (needs CPU Lv 4); higher waits longer." },
	{ key = "range", name = "Range", low = "any cat", high = "long range first",
		desc = "How much it prefers long-range cats when it picks who to send." },
	{ key = "cannon", name = "Trigger", low = "cannon for crowds", high = "fires early",
		desc = "Cat Cannon: low waits for 3 enemies in range, high fires at a single one (needs CPU Lv 3)." },
	{ key = "caution", name = "Caution", low = "calm", high = "panics early",
		desc = "How close enemies get before it throws everything at them to save its base (needs CPU Lv 6)." },
}
Bots.TRAIT_KEYS = {}
for i, t in ipairs(Bots.TRAITS) do Bots.TRAIT_KEYS[i] = t.key end

-- starting personalities (the six Cat vs Cat AI styles, as traits)
Bots.PRESETS = {
	{ key = "balanced", name = "Balanced", g = { aggro = 45, defense = 35, greed = 45, patience = 55, range = 25, cannon = 50, caution = 50 } },
	{ key = "rusher", name = "Rusher", g = { aggro = 85, defense = 15, greed = 10, patience = 10, range = 0, cannon = 100, caution = 30 } },
	{ key = "turtle", name = "Turtle", g = { aggro = 10, defense = 65, greed = 60, patience = 60, range = 50, cannon = 50, caution = 75 } },
	{ key = "economist", name = "Economist", g = { aggro = 40, defense = 35, greed = 95, patience = 60, range = 25, cannon = 0, caution = 50 } },
	{ key = "artillery", name = "Artillery", g = { aggro = 40, defense = 65, greed = 45, patience = 55, range = 100, cannon = 50, caution = 50 } },
	{ key = "swarm", name = "Swarm", g = { aggro = 80, defense = 100, greed = 30, patience = 20, range = 0, cannon = 100, caution = 40 } },
}
Bots.PRESET_BY_KEY = {}
for _, pr in ipairs(Bots.PRESETS) do Bots.PRESET_BY_KEY[pr.key] = pr end

Bots.COLORS = {
	{ 255, 120, 120 }, { 255, 170, 90 }, { 255, 220, 90 }, { 150, 220, 110 }, { 90, 200, 160 }, { 100, 190, 255 },
	{ 130, 140, 255 }, { 190, 130, 255 }, { 255, 130, 210 }, { 200, 170, 130 }, { 160, 160, 170 }, { 70, 70, 80 },
}
Bots.TITLES = { "Rookie", "Kitten Champ", "Alley Boss", "Fever King", "Fighter", "Glass Ace", "Penny Wise", "Mirror Master",
	"Champion", "Uber Lord", "Legend", "Mythic", "Grand Champion" }
Bots.PHRASES = { "Meow!", "Let's go!", "Nyan nyan!", "Prepare to lose!", "Paws for thought...", "Too slow!", "I learned that from you.",
	"Fish please.", "Cat Cannon, fire!", "Hold the line!", "Never give up!", "GG!", "Purrfect.", "Calculated.", "Zzz...", "For the Empire!" }
Bots.LEARN = { [0] = 0, [1] = 0.12, [2] = 0.25, [3] = 0.45 }   -- learning speed: Off / Slow / Normal / Fast
Bots.LEARN_NAMES = { [0] = "Off", [1] = "Slow", [2] = "Normal", [3] = "Fast" }
Bots.EXPLORE = { 6, 12, 20 }                                    -- how far it experiments: Low / Medium / High
Bots.EXPLORE_NAMES = { "Low", "Medium", "High" }
Bots.DIFFS = { { name = "Easy", lv = -6, xp = 0.6 }, { name = "Even", lv = 0, xp = 1 }, { name = "Hard", lv = 6, xp = 1.6 } }

---------------------------------------------------------------- cups
-- lv = the CPU level needed; rivals = their level range; tier = their decks (CatAI.LINEUP_SPEC)
Bots.CUPS = {
	{ id = "kitten", name = "Kitten Cup", lv = 1, size = 8, mode = "classic", rivals = { 1, 6 }, tier = 1, title = 2,
		prize = { food = 150, xp = 15000 }, first = { tickets = 1 } },
	{ id = "alley", name = "Alley Cup", lv = 5, size = 8, mode = "classic", rivals = { 4, 12 }, tier = 2, title = 3,
		prize = { food = 220, xp = 25000 }, first = { tickets = 1 } },
	{ id = "fever", name = "Fever Cup", lv = 8, size = 8, mode = "rush", rivals = { 6, 15 }, tier = 2, title = 4,
		prize = { food = 260, xp = 30000 }, first = { tickets = 1, fruit = 1 } },
	{ id = "fighter", name = "Fighter Cup", lv = 12, size = 8, mode = "classic", rivals = { 10, 20 }, tier = 3, title = 5,
		prize = { food = 320, xp = 40000 }, first = { tickets = 1, fruit = 1 } },
	{ id = "glass", name = "Glass Cup", lv = 16, size = 8, mode = "glass", rivals = { 14, 24 }, tier = 3, title = 6,
		prize = { food = 360, xp = 50000 }, first = { tickets = 1, fruit = 1 } },
	{ id = "penny", name = "Penny Cup", lv = 20, size = 8, mode = "budget", rivals = { 18, 28 }, tier = 4, title = 7,
		prize = { food = 400, xp = 60000 }, first = { tickets = 2, fruit = 1 } },
	{ id = "mirror", name = "Mirror Cup", lv = 24, size = 8, mode = "mirror", rivals = { 22, 32 }, tier = 4, title = 8,
		prize = { food = 450, xp = 70000 }, first = { tickets = 2, fruit = 1 } },
	{ id = "champion", name = "Champion Cup", lv = 28, size = 8, mode = "classic", rivals = { 26, 36 }, tier = 4, title = 9,
		prize = { food = 500, xp = 80000 }, first = { tickets = 2, fruit = 2 } },
	{ id = "uber", name = "Uber Fest Cup", lv = 32, size = 8, mode = "uberfest", rivals = { 30, 40 }, tier = 5, title = 10,
		prize = { food = 600, xp = 100000 }, first = { tickets = 2, fruit = 2 } },
	{ id = "legend", name = "Legend Cup", lv = 38, size = 16, mode = "classic", rivals = { 34, 45 }, tier = 5, title = 11,
		prize = { food = 750, xp = 130000 }, first = { tickets = 3, fruit = 2 } },
	{ id = "mythic", name = "Mythic Cup", lv = 44, size = 16, mode = "classic", rivals = { 40, 50 }, tier = 6, title = 12,
		prize = { food = 900, xp = 160000 }, first = { tickets = 3, fruit = 3 } },
	{ id = "grand", name = "Grand Cat Cup", lv = 50, size = 16, mode = "classic", rivals = { 48, 50 }, tier = 6, title = 13,
		prize = { food = 1200, xp = 200000 }, first = { tickets = 5, fruit = 3 } },
}
Bots.CUP_BY_ID = {}
for i, c in ipairs(Bots.CUPS) do c.index = i; Bots.CUP_BY_ID[c.id] = c end
Bots.CUP_SHARE = { [1] = 1, [2] = 0.4, [4] = 0.2 }   -- prize share by place (else 0.05)
Bots.CUP_REPEAT = 0.25                               -- after the first finish of the day

---------------------------------------------------------------- helpers
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function num(v, lo, hi, d) return clamp(math.floor(tonumber(v) or d), lo, hi) end
local function round1(v) return math.floor(v * 10 + 0.5) / 10 end
local function copyGenes(g)
	local o = {}
	for _, k in ipairs(Bots.TRAIT_KEYS) do o[k] = clamp(tonumber(g and g[k]) or 50, 0, 100) end
	return o
end

function Bots.xpNeed(lv) return 40 + 20 * lv end

-- adds XP; returns levels gained
function Bots.addXp(bot, n)
	n = math.max(0, math.floor(n or 0))
	if bot.lv >= Bots.MAX_LEVEL then return 0 end
	bot.xp = bot.xp + n
	local up = 0
	while bot.lv < Bots.MAX_LEVEL and bot.xp >= Bots.xpNeed(bot.lv) do
		bot.xp = bot.xp - Bots.xpNeed(bot.lv)
		bot.lv = bot.lv + 1
		up = up + 1
	end
	if bot.lv >= Bots.MAX_LEVEL then bot.xp = 0 end
	return up
end

-- the CatAI level a CPU level plays like (1..6)
function Bots.aiLevel(lv) return clamp(1 + math.floor((lv - 1) * 6 / Bots.MAX_LEVEL), 1, #CatAI.LEVELS) end

-- the brain: CatAI numbers from a level (skill) and traits (plan)
function Bots.tweak(lv, g)
	lv = clamp(lv or 1, 1, Bots.MAX_LEVEL)
	local t = (lv - 1) / (Bots.MAX_LEVEL - 1)
	return {
		think = math.floor(40 - 30 * t + 0.5),
		mistake = 0.35 * (1 - t) ^ 2,
		sloppy = 0.55 * (1 - t) ^ 2.5,
		smart = lv >= 6, cannon = lv >= 3,
		save = lv >= 4 and g.patience >= 35,
		saveWait = math.floor(300 + g.patience * 12), saveCap = 1,
		wallet = 2 + math.floor(g.greed / 100 * 6 + 0.5), walletAdd = 0,
		greedy = g.greed >= 80,
		shields = 1 + math.floor(g.defense / 100 * 3 + 0.5),
		push = g.aggro >= 60,
		hold = (g.aggro <= 30) and (0.35 + (30 - g.aggro) / 100) or false,
		cannonMin = 3 - math.floor(g.cannon / 100 * 2 + 0.5),
		rangeBias = g.range / 100 * 1.2,
		dangerFront = 0.15 + g.caution / 100 * 0.25,
		dangerShare = 0.4 + g.caution / 100 * 0.4,
	}
end

-- what the brain does, in words (from the real numbers above)
function Bots.describe(bot, g)
	g = g or bot.g
	local tw = Bots.tweak(bot.lv, g)
	local L = CatAI.LEVELS[Bots.aiLevel(bot.lv)]
	local out = {}
	out[#out + 1] = string.format("Skill: thinks every %d frames, %d%% missed moves - plays like %s", tw.think, math.floor(tw.mistake * 100 + 0.5), L.name)
	out[#out + 1] = "Meat shields: keeps " .. tw.shields .. " kind" .. (tw.shields > 1 and "s" or "") .. " coming"
	out[#out + 1] = "Worker Cat: aims for Lv " .. tw.wallet .. (tw.greedy and " (even under pressure)" or "")
	out[#out + 1] = "Attack: " .. (tw.push and "pushes all the time" or (tw.hold and string.format("holds back until you reach %d%% of the field", math.floor((1 - tw.hold) * 100)) or "behind a front line"))
	out[#out + 1] = "Saving: " .. (tw.save and string.format("saves for its best cat (up to %ds)", math.floor(tw.saveWait / 30)) or (bot.lv < 4 and "not yet (Lv 4)" or "spends at once"))
	out[#out + 1] = string.format("Range preference: x%.1f", 1 + tw.rangeBias)
	out[#out + 1] = "Cat Cannon: " .. (tw.cannon and ("fires at " .. tw.cannonMin .. "+ enemies") or "not yet (Lv 3)")
	out[#out + 1] = "Panics: " .. (tw.smart and string.format("when enemies reach %d%% of the field", math.floor(tw.dangerFront * 100)) or "never (Lv 6)")
	return out
end

---------------------------------------------------------------- CPUs
local FIRST = { "Robo", "Mecha", "Cyber", "Neo", "Ultra", "Hyper", "Pixel", "Turbo", "Atomic", "Omega", "Alpha", "Nano",
	"Giga", "Astro", "Quantum", "Laser", "Sonic", "Jet", "Iron", "Volt" }
local SECOND = { "Whiskers", "Paws", "Tabby", "Mittens", "Neko", "Tom", "Kitty", "Purr", "Claw", "Fluff", "Tiger",
	"Shadow", "Socks", "Biscuit", "Mochi", "Noodle", "Pudding", "Sushi", "Taco", "Ziggy" }

function Bots.randomName(r)
	return FIRST[r(1, #FIRST)] .. " " .. SECOND[r(1, #SECOND)]
end

function Bots.new(seed, name, presetKey)
	seed = num(seed, 1, 2147483646, 1)
	local pr = Bots.PRESET_BY_KEY[presetKey or "balanced"] or Bots.PRESETS[1]
	local r = Rng.new(Rng.derive(seed, 3))
	local b = { n = (type(name) == "string" and name ~= "") and name:sub(1, 16) or Bots.randomName(r),
		c = r(1, #Bots.COLORS), t = 1, ph = r(1, #Bots.PHRASES), lv = 1, xp = 0,
		g = copyGenes(pr.g), set = copyGenes(pr.g), lock = {}, lr = 2, ex = 2, im = true,
		team = {}, w = 0, l = 0, d = 0, m = 0, sw = 0, sl = 0, tro = 0, hist = "", learnt = 0, sd = seed,
		cups = {}, cl = {}, prog = {}, ps = pr.key }
	return b
end

-- keep a loaded CPU sane (DataStore / remote data)
function Bots.cleanBot(b)
	if type(b) ~= "table" then return nil end
	local o = {}
	o.n = (type(b.n) == "string" and b.n ~= "") and b.n:sub(1, 16) or "CPU"
	o.c = num(b.c, 1, #Bots.COLORS, 1)
	o.t = num(b.t, 1, #Bots.TITLES, 1)
	o.ph = num(b.ph, 1, #Bots.PHRASES, 1)
	o.lv = num(b.lv, 1, Bots.MAX_LEVEL, 1)
	o.xp = num(b.xp, 0, 1e7, 0)
	o.g = copyGenes(b.g)
	o.set = copyGenes(type(b.set) == "table" and b.set or b.g)
	o.lock = {}
	if type(b.lock) == "table" then
		for _, k in ipairs(Bots.TRAIT_KEYS) do if b.lock[k] == true then o.lock[k] = true end end
	end
	o.lr = num(b.lr, 0, 3, 2)
	o.ex = num(b.ex, 1, 3, 2)
	o.im = b.im ~= false
	o.team = {}
	if type(b.team) == "table" then
		local seen = {}
		for i = 1, math.min(10, #b.team) do
			local e = b.team[i]
			local id = type(e) == "table" and math.floor(tonumber(e[1]) or -1) or -1
			local cat = Data and Data.Cats[id]
			if cat and not seen[id] then
				seen[id] = true
				o.team[#o.team + 1] = { id, num(e[2], 1, #cat.f, 1) }
			end
		end
	end
	for _, k in ipairs({ "w", "l", "d", "m", "sw", "sl", "tro", "learnt" }) do o[k] = num(b[k], 0, 1e9, 0) end
	o.hist = (type(b.hist) == "string") and b.hist:gsub("[^WLD]", ""):sub(-20) or ""
	o.sd = num(b.sd, 1, 2147483646, 1)
	o.ps = type(b.ps) == "string" and b.ps:sub(1, 12) or nil
	local ic = tonumber(b.ic)
	if ic and Data and Data.Cats[ic] then o.ic = math.floor(ic) end
	o.cups = {}
	if type(b.cups) == "table" then
		for id, place in pairs(b.cups) do
			if Bots.CUP_BY_ID[id] then o.cups[id] = num(place, 1, 16, 16) end
		end
	end
	o.cl = {}
	local n = 0
	if type(b.cl) == "table" then
		for k, v in pairs(b.cl) do
			if type(k) == "string" and #k <= 16 and n < Bots.CLEAR_MAX then o.cl[k] = 1; n = n + 1 end
		end
	end
	o.prog = {}
	if type(b.prog) == "table" then
		for k, v in pairs(b.prog) do
			if type(k) == "string" and #k <= 8 then o.prog[k] = num(v, 0, 9999, 0) end
		end
	end
	if type(b.job) == "table" and (b.job.kind == "farm" or b.job.kind == "explore") then
		o.job = { kind = b.job.kind, t = num(b.job.t, 0, 1e12, 0) }
		if b.job.kind == "farm" then
			o.job.k = (type(b.job.k) == "string" and #b.job.k <= 16) and b.job.k or nil
			if not o.job.k then o.job = nil end
		else
			o.job.ci = num(b.job.ci, 1, 99, 1)
		end
	end
	return o
end

function Bots.clean(t)
	local o = { list = {}, slots = 1, titles = { 1 }, bcl = {}, cupDay = {}, cupWins = {} }
	if type(t) ~= "table" then return o end
	o.slots = num(t.slots, 1, Bots.MAX, 1)
	if type(t.list) == "table" then
		for i = 1, math.min(o.slots, #t.list) do
			local b = Bots.cleanBot(t.list[i])
			if b then o.list[#o.list + 1] = b end
		end
	end
	if type(t.titles) == "table" then
		local seen = { [1] = true }
		for _, v in ipairs(t.titles) do
			local i = math.floor(tonumber(v) or 0)
			if Bots.TITLES[i] and not seen[i] then seen[i] = true; o.titles[#o.titles + 1] = i end
		end
	end
	local n = 0
	if type(t.bcl) == "table" then
		for k in pairs(t.bcl) do
			if type(k) == "string" and #k <= 16 and n < 2000 then o.bcl[k] = 1; n = n + 1 end
		end
	end
	for _, key in ipairs({ "cupDay", "cupWins" }) do
		if type(t[key]) == "table" then
			for id, v in pairs(t[key]) do
				if Bots.CUP_BY_ID[id] then o[key][id] = num(v, -1, 1e9, 0) end
			end
		end
	end
	if type(t.cup) == "table" and Bots.CUP_BY_ID[t.cup.id] then
		local cup = Bots.CUP_BY_ID[t.cup.id]
		local c = { id = cup.id, b = num(t.cup.b, 1, Bots.MAX, 1), s = num(t.cup.s, 1, 2147483646, 1),
			round = num(t.cup.round, 1, 8, 1), res = {}, place = t.cup.place and num(t.cup.place, 1, 16, 16) or nil }
		if type(t.cup.res) == "table" then
			for r = 1, math.min(8, #t.cup.res) do
				local row = {}
				if type(t.cup.res[r]) == "table" then
					for i, v in ipairs(t.cup.res[r]) do row[i] = (v == "a") and "a" or "b" end
				end
				c.res[r] = row
			end
		end
		c.reward = type(t.cup.reward) == "table" and t.cup.reward or nil
		if o.list[c.b] then o.cup = c end
	end
	return o
end

function Bots.titleUnlocked(t, idx)
	for _, v in ipairs(t.titles or {}) do if v == idx then return true end end
	return false
end

---------------------------------------------------------------- matches
-- the CPU's battle lineup: its team of your cats (your levels, forms, stars); empty = your active team
function Bots.lineup(p, bot)
	if Progression and Progression.lineupOf and #bot.team > 0 then
		local l = Progression.lineupOf(p, bot.team)
		if #l > 0 then return l end
	end
	if Progression and Progression.teamLineup then
		local l = Progression.teamLineup(p)
		if #l > 0 then return l end
	end
	local out = {}
	for i, e in ipairs(Config.DEFAULT_LINEUP) do out[i] = { e[1], e[2], Config.DEFAULT_CAT_LEVEL } end
	return out
end

-- the seed of a CPU's next match (its own counter, so the client can replay what the server will play)
function Bots.nextSeed(bot, salt)
	return Rng.derive(bot.sd, (bot.m + 1) * 16 + (salt or 0))
end

-- the traits it plays a match with: its own plus a little seeded experimenting (none when learning is off)
function Bots.variant(bot, seed)
	local g = copyGenes(bot.g)
	if (Bots.LEARN[bot.lr] or 0) <= 0 then return g end
	local r = Rng.new(Rng.derive(seed, 41))
	local sigma = Bots.EXPLORE[bot.ex] or 12
	for _, k in ipairs(Bots.TRAIT_KEYS) do
		if not bot.lock[k] then
			-- (a normal distribution from two uniforms, Box-Muller)
			local u1, u2 = math.max(1e-6, r()), r()
			local z = math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
			g[k] = round1(clamp(g[k] + z * sigma, 0, 100))
		end
	end
	return g
end

-- learn from a result (won = true / false / nil for a draw); weight scales the step
function Bots.learn(bot, played, won, weight)
	local lr = (Bots.LEARN[bot.lr] or 0) * (weight or 1)
	if lr <= 0 or won == nil then return 0 end
	local moved = 0
	for _, k in ipairs(Bots.TRAIT_KEYS) do
		if not bot.lock[k] then
			local d = (played[k] or bot.g[k]) - bot.g[k]
			local step = won and lr * d or -lr * 0.5 * d
			local before = bot.g[k]
			bot.g[k] = round1(clamp(bot.g[k] + step, 0, 100))
			moved = moved + math.abs(bot.g[k] - before)
		end
	end
	return moved
end

local function record(bot, won)
	bot.m = bot.m + 1
	if won == true then bot.w = bot.w + 1; bot.hist = (bot.hist .. "W"):sub(-20)
	elseif won == false then bot.l = bot.l + 1; bot.hist = (bot.hist .. "L"):sub(-20)
	else bot.d = bot.d + 1; bot.hist = (bot.hist .. "D"):sub(-20) end
end

-- a generated rival CPU: name, level, traits (a preset with its own twist) and deck
function Bots.rival(seed, level, tier)
	local r = Rng.new(Rng.derive(seed, 31))
	local pr = Bots.PRESETS[r(1, #Bots.PRESETS)]
	local g = {}
	for _, k in ipairs(Bots.TRAIT_KEYS) do g[k] = clamp(pr.g[k] + r(-15, 15), 0, 100) end
	tier = clamp(tier or 1, 1, #CatAI.LINEUP_SPEC)
	local lineup = CatAI.lineup(Data, Gacha, { level = tier, style = pr.key, rng = Rng.new(Rng.derive(seed, 32)) })
	return { n = Bots.randomName(r), lv = clamp(level or 1, 1, Bots.MAX_LEVEL), g = g, lineup = lineup, ps = pr.key,
		c = r(1, #Bots.COLORS), ph = r(1, #Bots.PHRASES), tier = tier }
end

-- how strong the CPU's cats are, as a rival deck tier (their average level / 10)
function Bots.deckTier(p, bot)
	local l = Bots.lineup(p, bot)
	local sum = 0
	for _, e in ipairs(l) do sum = sum + (e[3] or 1) * (e[4] or 1) end
	local avg = (#l > 0) and sum / #l or 10
	return clamp(math.floor(avg / 10 + 0.5), 1, #CatAI.LINEUP_SPEC)
end

-- a duel between a CPU (side a) and a rival (side b) under a Cat vs Cat mode
local function duelSpec(seed, modeKey, aSide, bSide)
	local m = VersusModes.build(modeKey or "classic", seed, aSide.lineup, bSide.lineup, Data, Gacha, Config)
	local rules = {}
	for k, v in pairs(m.rules or {}) do rules[k] = v end
	if rules.timeLimit == nil then rules.timeLimit = Bots.TIME_LIMIT end
	return { seed = seed, rules = rules, baseHp = m.baseHp, mode = m.key,
		a = { lineup = m.cat, level = Bots.aiLevel(aSide.lv), tweak = Bots.tweak(aSide.lv, aSide.g) },
		b = { lineup = m.enemy, level = Bots.aiLevel(bSide.lv), tweak = Bots.tweak(bSide.lv, bSide.g) } }
end
Bots.duelSpec = duelSpec

local function deps() return { Battle = Battle, Config = Config, Data = Data, Versus = Versus } end
Bots.deps = deps

-- play a duel spec to the end: "a" / "b", frames
function Bots.simulate(spec)
	local sim = AIArena.startDuel(spec, deps())
	local w
	repeat
		w = AIArena.run(sim, 900)
		if not w and yieldFn then yieldFn() end
	until w
	return w, sim.frames, sim
end

-- the next training match of CPU i: spec, rival, the traits it plays with, seed
function Bots.trainSpec(p, i, diff)
	local bot = p.bots.list[i]
	local D = Bots.DIFFS[diff] or Bots.DIFFS[2]
	local seed = Bots.nextSeed(bot, 1)
	local rival = Bots.rival(seed, bot.lv + D.lv, Bots.deckTier(p, bot) + ((diff == 3) and 1 or ((diff == 1) and -1 or 0)))
	local played = Bots.variant(bot, seed)
	local spec = duelSpec(seed, "classic", { lineup = Bots.lineup(p, bot), lv = bot.lv, g = played }, rival)
	return spec, rival, played, seed
end

---------------------------------------------------------------- stages
function Bots.chapterKey(ci)
	local ch = Data.Chapters and Data.Chapters[ci]
	return ch and (ch.key or tostring(ci)) or nil
end

function Bots.parseKey(k)
	if type(k) ~= "string" then return nil end
	local ck, mi, si = k:match("^([^:]+):(%d+):(%d+)$")
	if not ck then return nil end
	for ci, ch in ipairs(Data.Chapters or {}) do
		if (ch.key or tostring(ci)) == ck then
			mi, si = tonumber(mi), tonumber(si)
			if ch.maps[mi] and ch.maps[mi].stages[si] then return ci, mi, si end
		end
	end
	return nil
end

-- stage n (1-based, in story order) of chapter ci: mi, si
function Bots.stageAt(ci, n)
	local ch = Data.Chapters and Data.Chapters[ci]
	if not ch then return nil end
	for mi, map in ipairs(ch.maps) do
		if n <= #map.stages then return mi, n end
		n = n - #map.stages
	end
	return nil
end

function Bots.stageIndex(ci, mi, si)
	local ch = Data.Chapters and Data.Chapters[ci]
	if not ch then return nil end
	local n = 0
	for m = 1, mi - 1 do n = n + #ch.maps[m].stages end
	return n + si
end

function Bots.chapterSize(ci)
	local ch = Data.Chapters and Data.Chapters[ci]
	local n = 0
	for _, map in ipairs(ch and ch.maps or {}) do n = n + #map.stages end
	return n
end

-- has this CPU cleared the stage (a Stage Run, or Explore got that far)?
function Bots.hasCleared(bot, ci, mi, si)
	local k = Progression.stageKey(ci, mi, si)
	if not k then return false end
	if bot.cl[k] then return true end
	local ck = Bots.chapterKey(ci)
	local idx = Bots.stageIndex(ci, mi, si)
	return ck ~= nil and idx ~= nil and (bot.prog[ck] or 0) >= idx
end

-- a story stage battle with the CPU playing your side (your base Power Ups count, like your own battles)
function Bots.stageSim(p, bot, ci, mi, si, seed)
	local _, st = Progression.stageKey(ci, mi, si)
	if not st then return nil end
	local played = Bots.variant(bot, seed)
	local opts = { config = Config, data = Data, stage = st, lineup = Bots.lineup(p, bot), random = Rng.new(seed) }
	local ok, pw = pcall(Progression.power, p)
	if ok and pw then opts.catBaseHp = pw.catBaseHp; opts.rules = { power = pw.rules } end
	local battle = Battle.new(opts)
	local ai = CatAI.new(battle, "cat", { level = Bots.aiLevel(bot.lv), tweak = Bots.tweak(bot.lv, played), rng = Rng.new(Rng.derive(seed, 11)) })
	return { battle = battle, ais = { a = ai }, seed = seed, frames = 0, maxFrames = Bots.STAGE_FRAMES }, played
end

function Bots.runStage(sim)
	repeat
		local w = AIArena.run(sim, 900)
		if w or sim.battle.result then break end
		if yieldFn then yieldFn() end
	until false
	return sim.battle.result == "win" and not sim.timedOut
end

-- the account bonus for your CPUs' first clear of a stage: that stage's normal (repeat) reward, once
local function clearBonus(p, ci, mi, si, now, rng)
	local k = Progression.stageKey(ci, mi, si)
	if not k or p.bots.bcl[k] then return nil end
	p.bots.bcl[k] = 1
	local r = Progression.storyReward(ci, mi, si, false)
	return Progression.grant(p, { food = r.food, xp = r.xp }, rng)
end

local function addClear(bot, k)
	if bot.cl[k] then return end
	local n = 0
	for _ in pairs(bot.cl) do n = n + 1 end
	if n >= Bots.CLEAR_MAX then
		-- forget one (Explore's counter keeps the in-order ones anyway)
		for key in pairs(bot.cl) do bot.cl[key] = nil; break end
	end
	bot.cl[k] = 1
end

---------------------------------------------------------------- jobs (idle)
-- Cat Food / XP per hour farming stage key k: half / all of the stage's repeat reward per hour, x20%..60% by level
function Bots.farmRate(bot, k)
	local ci, mi, si = Bots.parseKey(k)
	if not ci then return { food = 0, xp = 0 } end
	local r = Progression.storyReward(ci, mi, si, false)
	local eff = 0.2 + 0.4 * (bot.lv - 1) / (Bots.MAX_LEVEL - 1)
	return { food = math.floor(r.food * 0.5 * eff + 0.5), xp = math.floor(r.xp * eff + 0.5), eff = eff }
end

-- what a job has earned so far (not collected)
function Bots.pending(bot, now)
	local job = bot.job
	if not job then return nil end
	local secs = math.max(0, now - job.t)
	if job.kind == "farm" then
		local hours = math.min(Bots.FARM_HOURS, secs / 3600)
		local rate = Bots.farmRate(bot, job.k)
		return { food = math.floor(rate.food * hours), xp = math.floor(rate.xp * hours), hours = hours, full = hours >= Bots.FARM_HOURS, rate = rate }
	end
	local tries = math.min(Bots.EXPLORE_BANK, math.floor(secs / Bots.EXPLORE_EVERY))
	return { tries = tries, full = tries >= Bots.EXPLORE_BANK, next = Bots.EXPLORE_EVERY - (secs % Bots.EXPLORE_EVERY) }
end

-- collect one CPU's job; sims = remaining simulation budget; returns result, sims used
local function collect(p, i, now, rng, sims)
	local bot = p.bots.list[i]
	local job = bot.job
	local out = { bot = i, name = bot.n, food = 0, xp = 0, clears = {}, tries = 0, up = 0 }
	if not job then return out, 0 end
	local used = 0
	if job.kind == "farm" then
		local pend = Bots.pending(bot, now)
		local given = Progression.grant(p, { food = pend.food, xp = pend.xp }, rng)
		out.food, out.xp = given.food or 0, given.xp or 0
		out.up = Bots.addXp(bot, math.floor(8 * pend.hours))
		job.t = now
	else
		local secs = math.max(0, now - job.t)
		local tries = math.min(Bots.EXPLORE_BANK, math.floor(secs / Bots.EXPLORE_EVERY))
		tries = math.min(tries, sims)
		local ck = Bots.chapterKey(job.ci)
		local total = Bots.chapterSize(job.ci)
		local done = 0
		-- (stages it already cleared on a stage run are skipped)
		local function skipCleared()
			local n = bot.prog[ck] or 0
			while n < total do
				local mi, si = Bots.stageAt(job.ci, n + 1)
				local k = mi and Progression.stageKey(job.ci, mi, si)
				if not (k and bot.cl[k]) then break end
				n = n + 1
			end
			if n > (bot.prog[ck] or 0) then bot.prog[ck] = n end
		end
		skipCleared()
		for _ = 1, tries do
			local n = (bot.prog[ck] or 0) + 1
			if n > total then break end
			local mi, si = Bots.stageAt(job.ci, n)
			local seed = Bots.nextSeed(bot, 3)
			local sim, played = Bots.stageSim(p, bot, job.ci, mi, si, seed)
			if not sim then break end
			local won = Bots.runStage(sim)
			used = used + 1
			done = done + 1
			record(bot, won)
			Bots.learn(bot, played, won, 0.5)
			out.up = out.up + Bots.addXp(bot, won and 50 or 15)
			if won then
				bot.prog[ck] = n
				local bonus = clearBonus(p, job.ci, mi, si, now, rng)
				skipCleared()
				out.clears[#out.clears + 1] = { ci = job.ci, mi = mi, si = si, bonus = bonus }
				if bonus then out.food = out.food + (bonus.food or 0); out.xp = out.xp + (bonus.xp or 0) end
			else
				out.failed = { ci = job.ci, mi = mi, si = si }
				break
			end
		end
		out.tries = done
		-- (attempts it didn't get to stay banked; a failure uses up the rest of the wait)
		if out.failed or done >= tries then
			if secs >= Bots.EXPLORE_EVERY * Bots.EXPLORE_BANK or out.failed then job.t = now
			else job.t = job.t + done * Bots.EXPLORE_EVERY end
		end
		if (bot.prog[ck] or 0) >= total then out.finished = true end
	end
	return out, used
end

---------------------------------------------------------------- cups
function Bots.cupPlayers(p, c)
	local cup = Bots.CUP_BY_ID[c.id]
	local bot = p.bots.list[c.b]
	local players = { { you = true, n = bot.n, lv = bot.lv, g = bot.g, bot = bot, c = bot.c, ph = bot.ph } }
	for i = 2, cup.size do
		local r = Rng.new(Rng.derive(c.s, 100 + i))
		players[i] = Bots.rival(Rng.derive(c.s, 200 + i), r(cup.rivals[1], cup.rivals[2]), cup.tier)
	end
	local order = {}
	for i = 1, cup.size do order[i] = i end
	Rng.shuffle(order, Rng.new(Rng.derive(c.s, 7)))
	return players, order
end

-- the pairs of round r: { {a = playerIndex, b = playerIndex}, ... } (nil when that round isn't known yet)
function Bots.cupRound(c, order, r)
	local list = {}
	for i = 1, #order, 2 do list[#list + 1] = { a = order[i], b = order[i + 1] } end
	for k = 1, r - 1 do
		local res = c.res[k]
		if not res or #res < #list then return nil end
		local winners = {}
		for i, m in ipairs(list) do winners[i] = (res[i] == "a") and m.a or m.b end
		list = {}
		for i = 1, #winners, 2 do list[#list + 1] = { a = winners[i], b = winners[i + 1] } end
	end
	return list
end

function Bots.cupRounds(cup) return math.floor(math.log(cup.size) / math.log(2) + 0.5) end

function Bots.cupRoundName(cup, r)
	local left = Bots.cupRounds(cup) - r
	if left == 0 then return "Final" elseif left == 1 then return "Semi-final" elseif left == 2 then return "Quarter-final" end
	return "Round " .. r
end

-- a cup match as a duel spec; your CPU is always side a (the left), so you watch from your side
function Bots.cupMatchSpec(p, c, players, pair, r, slot)
	local cup = Bots.CUP_BY_ID[c.id]
	local seed = Rng.derive(c.s, 1000 * r + slot)
	local A, B = players[pair.a], players[pair.b]
	local swapped = false
	if B.you then A, B, swapped = B, A, true end
	local played
	local aSide
	if A.you then
		played = Bots.variant(A.bot, seed)
		aSide = { lineup = Bots.lineup(p, A.bot), lv = A.bot.lv, g = played }
	else
		aSide = A
	end
	return duelSpec(seed, cup.mode, aSide, B), swapped, played, A.you
end

-- the reward for finishing a cup in `place`
function Bots.cupReward(p, cup, place, day)
	local share = Bots.CUP_SHARE[place] or 0.05
	local repeatDay = p.bots.cupDay[cup.id] == day
	if repeatDay then share = share * Bots.CUP_REPEAT end
	local r = { food = math.max(10, math.floor(cup.prize.food * share)), xp = math.floor(cup.prize.xp * share) }
	local firstWin = place == 1 and (p.bots.cupWins[cup.id] or 0) == 0
	if firstWin then
		for k, v in pairs(cup.first or {}) do r[k] = (r[k] or 0) + v end
	end
	return r, firstWin, repeatDay
end

-- play the current round of your cup (every match in it); returns a summary
local function cupPlay(p, now, rng)
	local c = p.bots.cup
	if not c then return nil, "cup" end
	if c.place then return nil, "done" end
	local cup = Bots.CUP_BY_ID[c.id]
	local bot = p.bots.list[c.b]
	if not bot then p.bots.cup = nil; return nil, "bot" end
	local players, order = Bots.cupPlayers(p, c)
	local pairs_ = Bots.cupRound(c, order, c.round)
	if not pairs_ then return nil, "round" end
	local res = {}
	local mine
	for slot, pair in ipairs(pairs_) do
		local spec, swapped, played, isMine = Bots.cupMatchSpec(p, c, players, pair, c.round, slot)
		local w = Bots.simulate(spec)
		local aWon = (w == "a")
		res[slot] = ((aWon and not swapped) or (not aWon and swapped)) and "a" or "b"
		if isMine then
			local rival = players[swapped and pair.a or pair.b]
			record(bot, aWon)
			Bots.learn(bot, played, aWon, 1)
			local up = Bots.addXp(bot, math.floor((aWon and 60 or 30) * (1 + cup.tier * 0.15)))
			mine = { won = aWon, rival = rival.n, rivalLv = rival.lv, up = up }
		end
	end
	c.res[c.round] = res
	local out = { round = c.round, roundName = Bots.cupRoundName(cup, c.round), res = res, mine = mine }
	local rounds = Bots.cupRounds(cup)
	if mine and not mine.won then
		c.place = 2 ^ (rounds - c.round + 1)
		if c.place > 2 then c.place = math.floor(c.place) end
	elseif c.round >= rounds then
		c.place = 1
	else
		c.round = c.round + 1
	end
	if c.place then
		local day = math.floor(now / 86400)
		local reward, firstWin, repeatDay = Bots.cupReward(p, cup, c.place, day)
		p.bots.cupDay[cup.id] = day
		if c.place == 1 then
			p.bots.cupWins[cup.id] = (p.bots.cupWins[cup.id] or 0) + 1
			bot.tro = bot.tro + 3
			if cup.title and not Bots.titleUnlocked(p.bots, cup.title) then
				table.insert(p.bots.titles, cup.title)
				out.title = Bots.TITLES[cup.title]
			end
		elseif c.place == 2 then
			bot.tro = bot.tro + 1
		end
		bot.cups[cup.id] = math.min(bot.cups[cup.id] or 99, c.place)
		local given = Progression.grant(p, reward, rng)
		given.firstWin = firstWin or nil
		given.repeatDay = repeatDay or nil
		c.reward = { food = given.food, xp = given.xp, tickets = given.tickets }
		out.place, out.reward = c.place, given
	end
	return out
end

---------------------------------------------------------------- learning from you (Spar)
-- the client watches your side of a Spar battle: wrap its controller with this
-- habits = { n = deploys, shield = share of cheap cats, push = share of attackers sent with no enemy near,
--   range = average range of attackers, patience = average attacker cost / the dearest, wallet = highest
--   Worker Cat level, fires = Cat Cannon shots, crowd = average enemies in range when fired }
function Bots.recorder(battle, side, ctl)
	local reader = CatAI.new(battle, side, { level = 6 })
	local h = { n = 0, shields = 0, attackers = 0, pushes = 0, rangeSum = 0, costSum = 0, wallet = 1, fires = 0, crowdSum = 0 }
	-- (the wrapped methods live on the proxy itself; everything else reads / writes the real controller)
	local proxy = {}
	function proxy.deploy(_, i, ...)
		local roles = reader:roles()
		local info = reader:read()
		local ok = ctl:deploy(i, ...)
		if ok then
			h.n = h.n + 1
			local me, maxCost = nil, 1
			for _, r in ipairs(roles) do
				if r.i == i then me = r end
				if r.cost > maxCost then maxCost = r.cost end
			end
			if me then
				if me.shield then
					h.shields = h.shields + 1
				else
					h.attackers = h.attackers + 1
					h.rangeSum = h.rangeSum + math.min(me.range, 900)
					h.costSum = h.costSum + me.cost / maxCost
					if info.foes == 0 or info.foeFront > 0.6 then h.pushes = h.pushes + 1 end
				end
			end
		end
		return ok
	end
	function proxy.upgradeWallet(_, ...)
		local ok = ctl:upgradeWallet(...)
		if ok then h.wallet = math.max(h.wallet, ctl.walletLevel or 1) end
		return ok
	end
	function proxy.fireCannon(_, ...)
		local info = reader:read()
		local ok = ctl:fireCannon(...)
		if ok then h.fires = h.fires + 1; h.crowdSum = h.crowdSum + info.cannonNear end
		return ok
	end
	setmetatable(proxy, {
		__index = function(_, k)
			local v = ctl[k]
			if type(v) == "function" then return function(_, ...) return v(ctl, ...) end end
			return v
		end,
		__newindex = function(_, k, v) ctl[k] = v end,
	})
	local function habits()
		local att = math.max(1, h.attackers)
		return { n = h.n, shield = h.shields / math.max(1, h.n), push = h.pushes / att, range = h.rangeSum / att,
			patience = h.costSum / att, wallet = h.wallet, fires = h.fires, crowd = (h.fires > 0) and h.crowdSum / h.fires or 0,
			attackers = h.attackers }
	end
	return proxy, habits
end

-- your habits as trait values (nil = not enough to tell)
function Bots.habitTraits(hb)
	if type(hb) ~= "table" then return {} end
	local n = clamp(tonumber(hb.n) or 0, 0, 10000)
	local t = {}
	if n < 5 then return t end
	local function f(v, lo, hi) return clamp(tonumber(v) or lo, lo, hi) end
	t.defense = clamp((f(hb.shield, 0, 1) - 0.15) / 0.55 * 100, 0, 100)
	if (tonumber(hb.attackers) or 0) >= 3 then
		t.aggro = clamp(f(hb.push, 0, 1) * 120, 0, 100)
		t.range = clamp(f(hb.range, 0, 900) / 700 * 100, 0, 100)
		t.patience = clamp(f(hb.patience, 0, 1) * 110, 0, 100)
	end
	t.greed = clamp((f(hb.wallet, 1, 8) - 2) / 6 * 100, 0, 100)
	if (tonumber(hb.fires) or 0) > 0 then t.cannon = clamp((3 - f(hb.crowd, 0, 10)) / 2 * 100, 0, 100) end
	return t
end

-- move the CPU's traits toward your habits; returns { key = change }
function Bots.imitate(bot, hb)
	local rate = math.min(0.6, (Bots.LEARN[bot.lr] or 0) * 2)
	local out = {}
	if rate <= 0 or not bot.im then return out end
	for k, v in pairs(Bots.habitTraits(hb)) do
		if not bot.lock[k] then
			local before = bot.g[k]
			bot.g[k] = round1(clamp(before + (v - before) * rate, 0, 100))
			out[k] = bot.g[k] - before
		end
	end
	bot.learnt = bot.learnt + 1
	return out
end

---------------------------------------------------------------- actions (server; the client mirrors them offline)
local function botAt(p, i)
	i = math.floor(tonumber(i) or 0)
	return p.bots.list[i], i
end

-- a short per-kind lock (the server yields during long simulations, so a second request must wait)
local function busy(p, now, secs, kind)
	p.bots.busy = type(p.bots.busy) == "table" and p.bots.busy or {}
	local last = tonumber(p.bots.busy[kind]) or 0
	if now - last < secs then return true end
	p.bots.busy[kind] = now
	return false
end

function Bots.act(p, action, now, rng, a, b, c, d)
	p.bots = p.bots or Bots.clean(nil)
	local B = p.bots
	if action == "botNew" then
		if #B.list >= B.slots then
			-- buy the next slot
			local n = B.slots + 1
			if n > Bots.MAX then return false, "max" end
			local cost = Bots.SLOT_COST[n]
			if p.food < cost then return false, "food" end
			p.food = p.food - cost
			B.slots = n
		end
		local preset = Bots.PRESET_BY_KEY[b] and b or "balanced"
		local bot = Bots.new(rng(1, 2147483646), type(a) == "string" and a or nil, preset)
		B.list[#B.list + 1] = bot
		return true, #B.list
	elseif action == "botDelete" then
		local bot, i = botAt(p, a)
		if not bot then return false, "bot" end
		table.remove(B.list, i)
		if B.cup and B.cup.b == i then B.cup = nil
		elseif B.cup and B.cup.b > i then B.cup.b = B.cup.b - 1 end
		return true, #B.list
	elseif action == "botEdit" then
		local bot = botAt(p, a)
		if not bot or type(b) ~= "table" then return false, "bot" end
		local e = b
		if type(e.n) == "string" and e.n:gsub("%s", "") ~= "" then bot.n = e.n:sub(1, 16) end
		if tonumber(e.c) then bot.c = num(e.c, 1, #Bots.COLORS, bot.c) end
		if tonumber(e.ph) then bot.ph = num(e.ph, 1, #Bots.PHRASES, bot.ph) end
		if tonumber(e.t) and Bots.titleUnlocked(B, math.floor(e.t)) then bot.t = num(e.t, 1, #Bots.TITLES, 1) end
		if tonumber(e.lr) then bot.lr = num(e.lr, 0, 3, bot.lr) end
		if tonumber(e.ex) then bot.ex = num(e.ex, 1, 3, bot.ex) end
		if e.im ~= nil then bot.im = e.im == true end
		if tonumber(e.ic) and Data.Cats[math.floor(e.ic)] then bot.ic = math.floor(e.ic) end
		if e.preset and Bots.PRESET_BY_KEY[e.preset] then
			local pr = Bots.PRESET_BY_KEY[e.preset]
			for _, k in ipairs(Bots.TRAIT_KEYS) do
				bot.set[k] = pr.g[k]
				bot.g[k] = pr.g[k]
			end
			bot.ps = pr.key
		end
		if type(e.set) == "table" then
			for _, k in ipairs(Bots.TRAIT_KEYS) do
				local v = tonumber(e.set[k])
				if v then bot.set[k] = clamp(math.floor(v), 0, 100); bot.g[k] = bot.set[k] end
			end
		end
		if type(e.lock) == "table" then
			for _, k in ipairs(Bots.TRAIT_KEYS) do
				if e.lock[k] ~= nil then bot.lock[k] = (e.lock[k] == true) or nil end
			end
		end
		if e.reset == true then bot.g = copyGenes(bot.set) end
		if type(e.team) == "table" then
			local out, seen = {}, {}
			for i2 = 1, math.min(10, #e.team) do
				local t = e.team[i2]
				local id = type(t) == "table" and tonumber(t[1])
				local c2 = id and Progression.entry(p, id)
				if c2 and not seen[id] then
					seen[id] = true
					out[#out + 1] = { math.floor(id), clamp(math.floor(tonumber(t[2]) or c2.f), 1, c2.f) }
				end
			end
			bot.team = out
		end
		return true, bot
	elseif action == "botTrain" then
		local bot, i = botAt(p, a)
		if not bot then return false, "bot" end
		local n = num(b, 1, Bots.TRAIN_MAX, 1)
		local diff = num(c, 1, #Bots.DIFFS, 2)
		-- (rest after a batch: the server simulates every match)
		if now < (tonumber(B.trainNext) or 0) then return false, "busy" end
		B.trainNext = now + Bots.TRAIN_COOLDOWN * n
		local results = {}
		for _ = 1, n do
			local spec, rival, played = Bots.trainSpec(p, i, diff)
			local w = Bots.simulate(spec)
			local won = w == "a"
			record(bot, won)
			local moved = Bots.learn(bot, played, won, 1)
			local up = Bots.addXp(bot, math.floor((won and 60 or 30) * Bots.DIFFS[diff].xp))
			results[#results + 1] = { won = won, rival = rival.n, rivalLv = rival.lv, moved = round1(moved), up = up }
		end
		return true, { results = results, lv = bot.lv }
	elseif action == "botStage" then
		local bot, i = botAt(p, a)
		if not bot then return false, "bot" end
		local ci, mi, si = math.floor(tonumber(b) or 0), math.floor(tonumber(c) or 0), math.floor(tonumber(d) or 0)
		local k = Progression.stageKey(ci, mi, si)
		if not k then return false, "stage" end
		local last = tonumber(B.stageT) or 0
		if now - last < Bots.STAGE_COOLDOWN then return false, "cooldown" end
		B.stageT = now
		local sim, played = Bots.stageSim(p, bot, ci, mi, si, Bots.nextSeed(bot, 2))
		local won = Bots.runStage(sim)
		record(bot, won)
		Bots.learn(bot, played, won, 0.5)
		local up = Bots.addXp(bot, won and 50 or 15)
		local bonus
		if won then
			addClear(bot, k)
			bonus = clearBonus(p, ci, mi, si, now, rng)
		end
		return true, { won = won, up = up, bonus = bonus, frames = sim.frames, timedOut = sim.timedOut or false }
	elseif action == "botJob" then
		-- a = bot, b = "farm" + c = stage key | "explore" + c = chapter | "none"
		local bot, i = botAt(p, a)
		if not bot then return false, "bot" end
		-- (only collecting an Explore job runs battles - and the server yields during those)
		if bot.job and bot.job.kind == "explore" and busy(p, now, 1, "job") then return false, "busy" end
		local got
		if bot.job then got = collect(p, i, now, rng, Bots.SIMS_PER_CALL) end
		if b == "farm" then
			local ci, mi, si = Bots.parseKey(c)
			if not ci or not Bots.hasCleared(bot, ci, mi, si) then return false, "uncleared" end
			bot.job = { kind = "farm", k = c, t = now }
		elseif b == "explore" then
			local ci = math.floor(tonumber(c) or 0)
			if not (Data.Chapters and Data.Chapters[ci]) then return false, "chapter" end
			bot.job = { kind = "explore", ci = ci, t = now }
		else
			bot.job = nil
		end
		return true, got
	elseif action == "botCollect" then
		if busy(p, now, 1, "job") then return false, "busy" end
		local list, budget = {}, Bots.SIMS_PER_CALL
		for i = 1, #B.list do
			if B.list[i].job then
				local r, used = collect(p, i, now, rng, budget)
				budget = math.max(0, budget - used)
				list[#list + 1] = r
			end
		end
		return true, list
	elseif action == "botSpar" then
		local bot = botAt(p, a)
		if not bot then return false, "bot" end
		local last = tonumber(B.sparT) or 0
		if now - last < 20 then return false, "cooldown" end
		B.sparT = now
		-- b = the result from YOUR side ("win" = you beat it), c = your habits
		local botWon = nil
		if b == "lose" then botWon = true elseif b == "win" then botWon = false end
		if botWon == true then bot.sw = bot.sw + 1 elseif botWon == false then bot.sl = bot.sl + 1 end
		local changes = Bots.imitate(bot, c)
		local up = Bots.addXp(bot, botWon and 120 or 80)
		return true, { changes = changes, up = up }
	elseif action == "cupEnter" then
		local cup = Bots.CUP_BY_ID[a]
		local bot, i = botAt(p, b)
		if not cup or not bot then return false, "cup" end
		if bot.lv < cup.lv then return false, "level" end
		B.cup = { id = cup.id, b = i, s = rng(1, 2147483646), round = 1, res = {} }
		return true, B.cup
	elseif action == "cupPlay" then
		if busy(p, now, 1, "cup") then return false, "busy" end
		local res, why = cupPlay(p, now, rng)
		return res ~= nil, res or why
	elseif action == "cupQuit" then
		B.cup = nil
		return true
	end
	return false, "action"
end

return Bots
