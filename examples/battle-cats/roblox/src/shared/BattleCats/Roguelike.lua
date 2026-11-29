--[[
Roguelike mode (pure Lua, unit-tested outside Studio).

A run is an endless series of waves. Each wave is one of the game's real stages, taken in
order of difficulty (Empire of Cats -> Stories of Legend -> Uncanny Legends -> Zero Legends),
and every 5th wave is a boss stage. Enemies get stronger as the run goes on (later stages, and
a growing strength multiplier). You start with the normal lineup at a low level; clearing a
wave gives XP (to level up), Cat Food, Catfruit (to evolve) and, after a boss, Gacha Balls.
Gacha Balls roll the game's own Rare Cat Capsules (Data/Gacha.lua, real sets and rates).

  local run = Roguelike.new(Config, Data)
  local stage = Roguelike.waveStage(run, Chapters)          -- next wave (a stage table for Battle.new)
  local lineup = Roguelike.battleLineup(run, Config)        -- { {catId, form, level}, ... }
  local reward = Roguelike.clearWave(run, stage, Data, Config, rng)
  local got = Roguelike.roll(run, Gacha, banner, Data, Config, rng)

v11: RELICS - after every boss wave you pick 1 of 3. They last the whole run and work through the
same battle effects as Cat Combos (Battle.lua), so what a relic says is exactly what it does.
LIVES - a run starts with 1 extra life: losing a wave with a life left lets you try it again.
A run is saved on your profile (Roguelike.save / Roguelike.load) so leaving the game doesn't end it.
]]

local Roguelike = {}

Roguelike.BOSS_EVERY = 5
Roguelike.START_LEVEL = 5
Roguelike.START_XP = 5000
Roguelike.BALL_PRICE = 150          -- Cat Food for one Gacha Ball (one Rare Cat Capsule roll costs 150 in the game)
Roguelike.CHAPTER_ORDER = { "EoC", "RN", "RNA", "RND" }
Roguelike.START_LIVES = 1

-- fx keys are Battle's combo effects (see Combos.EFFECTS); max = how many times it can be taken
Roguelike.RELICS = {
	{ key = "claws", name = "Sharp Claws", desc = "Cats deal +15% damage", fx = { atk = 15 }, max = 3 },
	{ key = "fur", name = "Thick Fur", desc = "Cats have +20% health", fx = { hp = 20 }, max = 3 },
	{ key = "paws", name = "Swift Paws", desc = "Cats move 15% faster", fx = { speed = 15 }, max = 2 },
	{ key = "piggy", name = "Piggy Bank", desc = "Start every wave with +500 money", fx = { startMoney = 500 }, max = 3 },
	{ key = "worker", name = "Hard Worker", desc = "Worker Cat starts 1 level higher", fx = { walletStart = 1 }, max = 3 },
	{ key = "wallet", name = "Big Wallet", desc = "Worker Cat holds 25% more money", fx = { walletMax = 25 }, max = 2 },
	{ key = "battery", name = "Cannon Battery", desc = "Cat Cannon starts 50% charged and charges 10% faster", fx = { cannonStart = 50, cannonSpeed = 10 }, max = 2 },
	{ key = "blast", name = "Big Blast", desc = "Cat Cannon deals +100% damage", fx = { cannonAtk = 100 }, max = 2 },
	{ key = "lab", name = "Research Lab", desc = "Cats recharge 15% faster", fx = { recharge = 15 }, max = 2 },
	{ key = "walls", name = "Castle Walls", desc = "Your base has +50% health", fx = { baseHp = 50 }, max = 2 },
	{ key = "bounty", name = "Bounty Hunter", desc = "+50% money from defeated enemies", fx = { killMoney = 50 }, max = 2 },
	{ key = "focus", name = "Focus", desc = "Strong / Massive Damage / Resistant cats +20% stronger", fx = { strong = 20, massive = 20, resist = 20 }, max = 2 },
	{ key = "life", name = "Nine Lives", desc = "+1 extra life (try a lost wave again)", lives = 1, max = 3 },
	{ key = "lucky", name = "Lucky Charm", desc = "+2 Gacha Balls right now", balls = 2, max = 9 },
	{ key = "study", name = "Night School", desc = "+50% XP from every wave", xpMult = 0.5, max = 2 },
}
Roguelike.RELIC_BY_KEY = {}
for _, r in ipairs(Roguelike.RELICS) do Roguelike.RELIC_BY_KEY[r.key] = r end

local function defaultRng(a, b) return math.random(a, b) end

local function copy(t)
	if type(t) ~= "table" then return t end
	local o = {}
	for k, v in pairs(t) do o[k] = copy(v) end
	return o
end

function Roguelike.new(Config, Data)
	local run = {
		wave = 0, best = 0, catfood = 0, balls = 0,
		xp = Roguelike.START_XP, level = Roguelike.START_LEVEL,
		levels = {}, forms = {}, owned = {}, lineup = {}, history = {},
		fruit = setmetatable({}, { __index = function() return 0 end }),
		lives = Roguelike.START_LIVES, relics = {},
	}
	for i, e in ipairs(Config.DEFAULT_LINEUP) do
		run.lineup[i] = { e[1], 1 }
		run.owned[e[1]] = true
		run.levels[e[1]] = Roguelike.START_LEVEL
		run.forms[e[1]] = 1
	end
	return run
end

-- every real stage, easiest first
local poolCache = setmetatable({}, { __mode = "k" })
function Roguelike.stagePool(Chapters)
	if poolCache[Chapters] then return poolCache[Chapters] end
	local byKey = {}
	for _, ch in ipairs(Chapters) do byKey[ch.key or ch.name] = ch end
	local pool = {}
	for _, key in ipairs(Roguelike.CHAPTER_ORDER) do
		local ch = byKey[key]
		if ch then
			for _, map in ipairs(ch.maps) do
				for _, st in ipairs(map.stages) do
					local boss = false
					for _, e in ipairs(st.e) do if e[7] == 1 then boss = true end end
					pool[#pool + 1] = { stage = st, boss = boss, map = map.name, chapter = ch.name }
				end
			end
		end
	end
	if #pool == 0 then
		for _, ch in ipairs(Chapters) do
			for _, map in ipairs(ch.maps) do
				for _, st in ipairs(map.stages) do
					local boss = false
					for _, e in ipairs(st.e) do if e[7] == 1 then boss = true end end
					pool[#pool + 1] = { stage = st, boss = boss, map = map.name, chapter = ch.name }
				end
			end
		end
	end
	poolCache[Chapters] = pool
	return pool
end

function Roguelike.isBossWave(n)
	return n % Roguelike.BOSS_EVERY == 0
end

-- how far into the stage list wave n reaches, and the extra strength multiplier (%)
function Roguelike.difficulty(n, poolSize)
	local pos = math.floor(2 * (n - 1) ^ 1.45) + 1
	local over = 0
	if pos > poolSize then
		over = pos - poolSize
		pos = poolSize
	end
	-- +3 % per wave, and +10 % per wave once the last stages are reached
	local mult = 100 + 3 * (n - 1) + math.floor(over / 2) * 10
	return pos, mult
end

-- The stage for the run's next wave (does not advance the run)
function Roguelike.waveStage(run, Chapters, rng)
	rng = rng or defaultRng
	local n = run.wave + 1
	local pool = Roguelike.stagePool(Chapters)
	local pos, mult = Roguelike.difficulty(n, #pool)
	local boss = Roguelike.isBossWave(n)
	local pick
	if boss then
		-- the nearest boss stage around this point
		for d = 0, #pool do
			for _, i in ipairs({ pos + d, pos - d }) do
				local p = pool[i]
				if p and p.boss and not pick then pick = p end
			end
			if pick then break end
		end
	else
		local lo, hi = math.max(1, pos - 3), math.min(#pool, pos + 3)
		pick = pool[rng(lo, hi)]
	end
	pick = pick or pool[pos]
	local st = copy(pick.stage)
	for _, e in ipairs(st.e) do
		e[8] = math.max(1, math.floor((e[8] or 100) * mult / 100))
	end
	st.baseHp = math.max(1, math.floor(st.baseHp * mult / 100))
	st.name = "Wave " .. n .. ": " .. pick.stage.name
	st.wave, st.boss, st.mult, st.source = n, boss, mult, pick.chapter .. " - " .. pick.map
	return st
end

-- the lineup with the run's levels and evolved forms
function Roguelike.battleLineup(run, Config)
	local out = {}
	for i = 1, 10 do
		local e = run.lineup[i]
		if e and run.owned[e[1]] then
			-- cats always fight in their newest form (evolving is the reward)
			local form = run.forms[e[1]] or 1
			out[#out + 1] = { e[1], form, run.levels[e[1]] or run.level }
		end
	end
	return out
end

-- Wave won: rewards (and the run moves on). Returns { xp, catfood, balls, fruit = n }
function Roguelike.clearWave(run, stage, Data, Config, rng, evolveNeeds)
	rng = rng or defaultRng
	local n = (stage and stage.wave) or (run.wave + 1)
	run.wave = n
	if n > run.best then run.best = n end
	local boss = stage and stage.boss
	local xp = math.floor((((stage and stage.xp) or 1000) * 2 + 400 * n) * (1 + Roguelike.relicXp(run)))
	local food = 30 + 2 * n + (boss and 50 or 0)
	local balls = boss and (1 + math.floor(n / 20)) or 0
	run.xp = run.xp + xp
	run.catfood = run.catfood + food
	run.balls = run.balls + balls
	-- Catfruit for the evolutions the lineup needs next (boss waves give more)
	local fruit = 0
	local needs = evolveNeeds or {}
	for _ = 1, boss and 3 or 1 do
		if #needs > 0 then
			local fid = needs[rng(1, #needs)]
			run.fruit[fid] = run.fruit[fid] + 1
			fruit = fruit + 1
		end
	end
	run.history[#run.history + 1] = { wave = n, name = stage and stage.name or "", xp = xp }
	-- after a boss: pick a relic (the choice is kept on the run until made)
	if boss then run.relicChoice = Roguelike.offerRelics(run, rng) end
	return { xp = xp, catfood = food, balls = balls, fruit = fruit, boss = boss, relic = run.relicChoice ~= nil }
end

---------------------------------------------------------------- relics and lives (v11)
function Roguelike.relicCount(run, key)
	local n = 0
	for _, k in ipairs(run.relics or {}) do if k == key then n = n + 1 end end
	return n
end

function Roguelike.offerRelics(run, rng)
	rng = rng or defaultRng
	local pool = {}
	for _, r in ipairs(Roguelike.RELICS) do
		if Roguelike.relicCount(run, r.key) < (r.max or 1) then pool[#pool + 1] = r.key end
	end
	local out = {}
	while #out < 3 and #pool > 0 do
		out[#out + 1] = table.remove(pool, rng(1, #pool))
	end
	return out
end

function Roguelike.takeRelic(run, key)
	local r = Roguelike.RELIC_BY_KEY[key]
	if not r or not run.relicChoice then return false end
	local offered = false
	for _, k in ipairs(run.relicChoice) do if k == key then offered = true end end
	if not offered then return false end
	run.relics = run.relics or {}
	run.relics[#run.relics + 1] = key
	run.relicChoice = nil
	if r.lives then run.lives = (run.lives or 0) + r.lives end
	if r.balls then run.balls = run.balls + r.balls end
	return true, r
end

-- every battle effect the run's relics give (added to the lineup's Cat Combos)
function Roguelike.relicFx(run)
	local fx = {}
	for _, key in ipairs(run.relics or {}) do
		local r = Roguelike.RELIC_BY_KEY[key]
		for k, v in pairs((r and r.fx) or {}) do fx[k] = (fx[k] or 0) + v end
	end
	return fx
end

function Roguelike.relicXp(run)
	local m = 0
	for _, key in ipairs(run.relics or {}) do
		local r = Roguelike.RELIC_BY_KEY[key]
		if r and r.xpMult then m = m + r.xpMult end
	end
	return m
end

-- a lost wave: use a life (true = try the same wave again) or the run is over (false)
function Roguelike.loseWave(run)
	if (run.lives or 0) > 0 then
		run.lives = run.lives - 1
		return true
	end
	return false
end

---------------------------------------------------------------- saving (v11)
-- the run as plain numbers / strings for the profile (Progression.cleanRogue checks it again)
function Roguelike.save(run)
	local cats = {}
	for id in pairs(run.owned) do cats[#cats + 1] = { id, run.levels[id] or run.level, run.forms[id] or 1 } end
	table.sort(cats, function(a, b) return a[1] < b[1] end)
	local lineup = {}
	for i = 1, 10 do lineup[i] = run.lineup[i] and run.lineup[i][1] or -1 end
	local fruit = {}
	for fid, n in pairs(run.fruit) do if n > 0 then fruit[#fruit + 1] = { fid, n } end end
	local relics = {}
	for i, k in ipairs(run.relics or {}) do relics[i] = k end
	local choice
	if run.relicChoice then choice = {}; for i, k in ipairs(run.relicChoice) do choice[i] = k end end
	return { wave = run.wave, best = run.best, catfood = run.catfood, balls = run.balls, xp = run.xp, level = run.level,
		lives = run.lives or 0, cats = cats, lineup = lineup, fruit = fruit, relics = relics, choice = choice }
end

function Roguelike.load(Config, Data, t)
	if type(t) ~= "table" or type(t.cats) ~= "table" or #t.cats == 0 then return nil end
	local run = Roguelike.new(Config, Data)
	run.owned, run.levels, run.forms, run.lineup = {}, {}, {}, {}
	for _, c in ipairs(t.cats) do
		local id = c[1]
		if Data.Cats[id] then
			run.owned[id] = true
			run.levels[id] = c[2] or 1
			run.forms[id] = math.min(c[3] or 1, #Data.Cats[id].f)
		end
	end
	for i = 1, 10 do
		local id = t.lineup and t.lineup[i]
		if id and run.owned[id] then run.lineup[i] = { id, run.forms[id] } end
	end
	for _, f in ipairs(t.fruit or {}) do run.fruit[f[1]] = f[2] end
	run.wave, run.best, run.catfood, run.balls = t.wave or 0, t.best or 0, t.catfood or 0, t.balls or 0
	run.xp, run.level, run.lives = t.xp or 0, t.level or Roguelike.START_LEVEL, t.lives or 0
	run.relics = {}
	for _, k in ipairs(t.relics or {}) do if Roguelike.RELIC_BY_KEY[k] then run.relics[#run.relics + 1] = k end end
	if type(t.choice) == "table" and #t.choice > 0 then run.relicChoice = t.choice end
	return run
end

function Roguelike.buyBall(run)
	if run.catfood < Roguelike.BALL_PRICE then return false end
	run.catfood = run.catfood - Roguelike.BALL_PRICE
	run.balls = run.balls + 1
	return true
end

-- three capsule sets to pick from after a boss (they rotate like the game's events)
function Roguelike.offerBanners(run, Gacha, rng)
	rng = rng or defaultRng
	local list = (Gacha and Gacha.banners) or {}
	local out, used = {}, {}
	local tries = 0
	while #out < math.min(3, #list) and tries < 50 do
		tries = tries + 1
		local i = rng(1, #list)
		if not used[i] then used[i] = true; out[#out + 1] = list[i] end
	end
	return out
end

local RARITY_NAMES = { r = "Rare", s = "Super Rare", u = "Uber Super Rare", l = "Legend Rare" }
Roguelike.RARITY_NAMES = RARITY_NAMES
-- the capsule-opening animation (gatya_000_get_rarity*) shown for each rarity
Roguelike.RARITY_ANIM = { r = "fgr0", s = "fgr1", u = "fgr2", l = "fgr4" }

-- One Gacha Ball -> one roll of `banner` with the game's rates. New cats join the run at the
-- run's level; duplicates give the cat +1 level (like the game's "+1" for owned cats).
function Roguelike.roll(run, Gacha, banner, Data, Config, rng)
	rng = rng or defaultRng
	if run.balls <= 0 or not banner then return nil end
	local rates = (banner.fest and Gacha.rates.fest) or Gacha.rates.normal
	local r = rng(1, 10000)
	local order = { "l", "u", "s", "r" }
	local acc, rarity = 0, "r"
	for _, k in ipairs(order) do
		acc = acc + (rates[k] or 0)
		if r <= acc and #(banner[k] or {}) > 0 then rarity = k; break end
	end
	local list = banner[rarity]
	if not list or #list == 0 then rarity = "r"; list = banner.r end
	if not list or #list == 0 then return nil end
	run.balls = run.balls - 1
	local id = list[rng(1, #list)]
	local cat = Data.Cats[id]
	local isNew = not run.owned[id]
	if isNew then
		run.owned[id] = true
		run.levels[id] = math.max(1, math.floor(run.level))
		run.forms[id] = 1
		-- a free lineup slot gets the new cat
		for i = 1, 10 do
			if not run.lineup[i] then run.lineup[i] = { id, 1 }; break end
		end
	else
		local maxLv = (cat and ((cat.ml or 0) > 0 and cat.ml or (Config.MAX_CAT_LEVEL or 50)) + (cat.mp or 0)) or 50
		run.levels[id] = math.min(maxLv, (run.levels[id] or 1) + 1)
	end
	return { id = id, rarity = rarity, rarityName = RARITY_NAMES[rarity], new = isNew,
		name = cat and cat.n[1] or ("Cat " .. id), level = run.levels[id] }
end

return Roguelike
