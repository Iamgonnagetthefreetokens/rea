--[[
Account progression (v8): the cats you really own, built with the gacha, and the teams you
make from them. Sandbox / Story / Endless / Daily / Roguelike keep "pick any cat"; the TEAM modes
(Cat vs Cat Classic / Fever Rush / Glass Cannon, Boss Rush, Raids) use your active team.

Pure Lua (no Roblox services) so the server (authoritative, saves to a DataStore) and the client
(shows it) run the very same rules. Call Progression.setup{ Data, Config, Gacha, Battle, Rules }
once (Rules = UpgradeRules.lua) before anything else.

Profile (saved; every table key is a string so DataStores / remotes keep it intact):
  food, tickets, xp           Cat Food (gacha), Rare Tickets (free normal-rate pull), XP (level ups)
  cats["id"] = { lv, f, st, cp, asc }   level, highest form, stars 0-5, spare copies, ascension 0-3
  fruit["itemId"] = count     Catfruit for true / ultra forms
  pity = { u = n }            pulls since the last Uber / Legend
  teams = { { name, slots = { {id, form}, ... } } x3 }, team = active team index
  claims["kind"] = os.time(), daily = last day number, raid = { best = { ["key:tier"] = dmg }, done = {...} }
  stats = { pulls, wins, raids }
  bots = { list, slots, titles, bcl, cup, ... }   v12 CPU Farm / Bot Cups (Bots.lua owns the shape;
                              setup{ ..., Bots = Bots } wires the bot* / cup* actions into Progression.act)

Tiers beyond the original game
  Stars (Awakening)  duplicates become copies; spend 1/2/3/4/5 copies for 1-5 stars, +8% HP & ATK each
  Ascension I-III    needs 5 stars, max level and final form; +10/+12/+15% HP & ATK, costs XP + Cat Food
  Bonds              team make-up bonuses (see BONDS)
  Team Power / Rank  one number for how strong a team is; Raid tiers ask for a rank
]]
local Progression = {}

local Data, Config, Gacha, Battle, Rules

local function sibling(name)
	local ok, m = pcall(function() return require(script.Parent[name]) end)
	if ok and m then return m end
	return rawget(_G, name)
end

function Progression.setup(ctx)
	Data, Config, Gacha, Battle, Rules = ctx.Data, ctx.Config, ctx.Gacha, ctx.Battle, ctx.Rules
	Progression._fruitIds = nil
	-- v12: CPU Farm and Bot Cups (Bots.lua) keep their CPUs in p.bots
	local B = ctx.Bots or sibling("Bots")
	if B then
		Progression.Bots = B
		B.setup({ Data = Data, Config = Config, Gacha = Gacha, Battle = Battle, Progression = Progression })
	end
	return Progression
end

---------------------------------------------------------------- tuning
Progression.VERSION = 1
Progression.REMOTE = "BattleCatsProfile"
Progression.PULL_COST = 150          -- Cat Food per capsule
Progression.ELEVEN_COST = 1500       -- 11 capsules for the price of 10
Progression.UBER_PITY = 90           -- an Uber / Legend by this many pulls without one
Progression.FEATURED = 3             -- banners on offer each day
Progression.TEAMS = 3
Progression.TEAM_SIZE = 10
Progression.NEW_CAT_LEVEL = 1        -- like the original: new cats start at Lv 1
Progression.STAR_COST = { 1, 2, 3, 4, 5 }
Progression.STAR_BONUS = 0.08
Progression.MAX_STARS = 5
Progression.ASCEND = {
	{ name = "Ascended I", xp = 150000, food = 3000, bonus = 0.10 },
	{ name = "Ascended II", xp = 400000, food = 6000, bonus = 0.12 },
	{ name = "Ascended III", xp = 900000, food = 12000, bonus = 0.15 },
}
Progression.MAX_BONUS = 4            -- a cat's stat multiplier from stars / ascension / bonds can't pass this
-- spare copies past 5 stars turn into Cat Food
Progression.COPY_FOOD = { [0] = 10, [1] = 20, [2] = 30, [3] = 80, [4] = 300, [5] = 1000 }
Progression.RARITY_LETTER = { r = 2, s = 3, u = 4, l = 5 }
Progression.RARITY_NAMES = { [0] = "Normal", [1] = "Special", [2] = "Rare", [3] = "Super Rare", [4] = "Uber Rare", [5] = "Legend Rare" }
Progression.START = { food = 1500, tickets = 3, xp = 40000, cats = { 0, 1, 2, 3, 4, 5, 6, 7, 8 }, level = 10 }

Progression.RANKS = {
	{ name = "Bronze", power = 0, color = { 205, 140, 90 } },
	{ name = "Silver", power = 5000, color = { 200, 210, 225 } },      -- e.g. Rare cats at Lv 30
	{ name = "Gold", power = 12000, color = { 255, 210, 80 } },        -- Super Rares at Lv 30
	{ name = "Platinum", power = 30000, color = { 150, 235, 225 } },   -- Ubers at Lv 30
	{ name = "Diamond", power = 60000, color = { 140, 190, 255 } },    -- Ubers at Lv 50, true forms, stars
	{ name = "Mythic", power = 100000, color = { 255, 120, 200 } },    -- maxed, starred, ascended
}

-- team bonuses: fn(counts) -> active?; counts = { byRarity = {[0..5]=n}, total = n }
Progression.BONDS = {
	{ key = "basic", name = "Basic Brigade", desc = "5+ Normal cats: +15% HP & ATK", mult = 0.15,
		on = function(c) return (c.byRarity[0] or 0) >= 5 end },
	{ key = "rare", name = "Rare Pride", desc = "4+ Rare cats: +8% HP & ATK", mult = 0.08,
		on = function(c) return (c.byRarity[2] or 0) >= 4 end },
	{ key = "uber", name = "Uber Alliance", desc = "3+ Uber / Legend cats: +6% HP & ATK", mult = 0.06,
		on = function(c) return (c.byRarity[4] or 0) + (c.byRarity[5] or 0) >= 3 end },
	{ key = "full", name = "Full House", desc = "10 cats incl. a Rare, Super Rare and Uber: +5% HP & ATK", mult = 0.05,
		on = function(c) return c.total >= 10 and (c.byRarity[2] or 0) > 0 and (c.byRarity[3] or 0) > 0
			and ((c.byRarity[4] or 0) + (c.byRarity[5] or 0)) > 0 end },
}

-- rewards for finishing things (the server checks cooldowns / caps)
Progression.FIRST_CLEAR = 3
Progression.STORY_XP = 2.5           -- v11: story XP = stage XP x this (was half)
-- v11: battle items, like the original's (bought with Cat Food, saved on the profile, used up when a
-- story / event battle starts with them switched on)
Progression.ITEMS = {
	{ id = "rich", name = "Rich Cat", desc = "Start the battle with a full wallet and 2 Worker Cat levels", cost = 60 },
	{ id = "sniper", name = "Sniper the Cat", desc = "Knocks back the enemy closest to your base every 4 s", cost = 60 },
	{ id = "cpu", name = "Cat CPU", desc = "The computer plays the battle for you (Champion AI)", cost = 40 },
	{ id = "jobs", name = "Cat Jobs", desc = "x1.5 XP from the battle", cost = 80 },
}
Progression.ITEM_BY_ID = {}
for _, it in ipairs(Progression.ITEMS) do Progression.ITEM_BY_ID[it.id] = it end
Progression.ITEM_MAX = 99
Progression.START_ITEMS = { rich = 3, sniper = 3, cpu = 3, jobs = 2 }
-- daily login (v9): day 1..7 of a streak, then it starts over; missing a day resets it
Progression.LOGIN = {
	{ food = 100 }, { food = 150 }, { food = 200, fruit = 1 }, { food = 250 }, { food = 300, tickets = 1 },
	{ food = 400 }, { food = 600, tickets = 2, fruit = 2 },
}
Progression.REWARDS = {
	-- story (v9): scales with the stage's own XP (food = 40 + xp/100, account XP = xp/2, both capped);
	-- the first clear of a stage pays FIRST_CLEAR times the food, and finishing a map's last stage a Rare Ticket
	-- v11: story XP is the stage's own XP x STORY_XP (the original pays it in full and more with treasures),
	-- so later chapters pay enough to level the cats they need
	story = { cooldown = 20, food = 80, xp = 3000, minFood = 50, maxFood = 400, minXp = 2000, maxXp = 300000 },
	vsai = { cooldown = 30 },        -- by AI level, see rewardFor
	versus = { win = { food = 400, xp = 10000 }, draw = { food = 200, xp = 5000 }, lose = { food = 120, xp = 3000 } },
	bossrush = { cooldown = 60 },
	endless = { cooldown = 60 },
	daily = { food = 500, tickets = 1, fruit = 1, xp = 60000 },
	login = {},                       -- see LOGIN
	rogue = { cooldown = 120, food = 400, xp = 30000 },
	raid = { cooldown = 60 },
	ranked = { cooldown = 25 },       -- ranked vs AI (v10): by AI level, see rewardFor; online ranked is paid by the server
	xpstage = { cooldown = 20 },      -- v11: XP Stages, see XP_STAGES
}

-- v11: XP Stages, like the original's "Sweet XP" event stages: big XP for levelling cats, a few plays a day.
-- stage = the Stage Maker format (StageMaker.toStage turns it into a battle)
Progression.XP_PLAYS_PER_DAY = 6
Progression.XP_STAGES = {
	{ name = "Sweet XP: Easy", xp = 30000, desc = "For new teams (Lv 10+)",
		stage = { n = "Sweet XP: Easy", bg = 3, castle = "ec001", hp = 30000, len = 3600, lim = 15,
			en = { { 0, 200, 0, 5, 0, false }, { 1, 200, 6, 9, 0, false }, { 2, 150, 12, 14, 0, false }, { 3, 300, 30, 45, 2, true } } } },
	{ name = "Sweet XP: Hard", xp = 150000, desc = "Lv 30 evolved cats + some Power Ups",
		stage = { n = "Sweet XP: Hard", bg = 5, castle = "ec010", hp = 300000, len = 4200, lim = 20,
			en = { { 4, 800, 0, 6, 0, false }, { 6, 800, 8, 10, 0, false }, { 7, 1000, 15, 15, 0, false }, { 5, 800, 20, 20, 0, false }, { 3, 2500, 40, 45, 3, true } } } },
	{ name = "Sweet XP: Merciless", xp = 500000, desc = "Lv 45+ teams with Power Ups",
		stage = { n = "Sweet XP: Merciless", bg = 8, castle = "ec020", hp = 600000, len = 4800, lim = 25,
			en = { { 6, 2000, 0, 6, 0, false }, { 8, 2000, 5, 10, 0, false }, { 7, 2500, 10, 12, 0, false }, { 4, 2500, 20, 15, 0, false }, { 3, 5000, 40, 40, 3, true } } } },
}

-- XP Stage plays left today
function Progression.xpPlaysLeft(p, day)
	local c = p.claims or {}
	if tonumber(c.xpday) ~= day then return Progression.XP_PLAYS_PER_DAY end
	return math.max(0, Progression.XP_PLAYS_PER_DAY - (tonumber(c.xpn) or 0))
end

---------------------------------------------------------------- raids
-- one boss a week (the rotation is the same for everyone); every tier makes it tougher
Progression.RAIDS = {
	{ key = "bunbun", name = "Teacher Bun Bun", enemyId = 24, bg = 0, enrage = "ATK x1.5 below half health" },
	{ key = "nyandam", name = "Dark Emperor Nyandam", enemyId = 23, bg = 0, enrage = "ATK x1.5 below half health" },
	{ key = "ururun", name = "Ururun Wolf", enemyId = 45, bg = 0, enrage = "ATK x1.5 below half health" },
	{ key = "black", name = "Bun Bun Black", enemyId = 50, bg = 0, enrage = "ATK x1.5 below half health" },
	{ key = "daboo", name = "Daboo of the Dead", enemyId = 317, bg = 0, enrage = "ATK x1.5 below half health" },
	{ key = "relic", name = "Relic Bun-Bun", enemyId = 406, bg = 0, enrage = "ATK x1.5 below half health" },
}
-- hp = the boss's health (independent of the enemy's own); atk = its attack (%), with every boss's
-- attack first scaled to the same base (Raid.ATK_REF); rank = the Team Rank needed (Progression.RANKS)
-- (tuned with the computer playing: a team of the required rank usually earns Bronze to Silver)
Progression.RAID_TIERS = {
	{ name = "Normal", rank = 1, hp = 40000, atk = 8, time = 120, reward = { food = 300, xp = 8000 } },
	{ name = "Hard", rank = 2, hp = 100000, atk = 12, time = 120, reward = { food = 600, xp = 20000, fruit = 1 } },
	{ name = "Expert", rank = 3, hp = 180000, atk = 20, time = 150, reward = { food = 1000, xp = 50000, fruit = 2 } },
	{ name = "Nightmare", rank = 5, hp = 1200000, atk = 45, time = 150, reward = { food = 1600, xp = 120000, fruit = 3, tickets = 1 } },
	{ name = "Mythic", rank = 6, hp = 4000000, atk = 90, time = 180, reward = { food = 2500, xp = 300000, fruit = 4, tickets = 2 } },
}
-- medals by share of the boss's health removed; the reward is scaled by the medal
Progression.MEDALS = {
	{ name = "Bronze", share = 0.25, scale = 0.4 },
	{ name = "Silver", share = 0.5, scale = 0.7 },
	{ name = "Gold", share = 1, scale = 1 },
}
-- the shared "community" pool: every raider's damage on a server chips at one giant health bar
Progression.COMMUNITY_HP = 200000000
Progression.COMMUNITY_REWARD = { food = 3000, tickets = 3, fruit = 3 }

function Progression.weekNumber(t)
	return math.floor(((t or os.time()) / 86400 + 3) / 7)    -- weeks start on Monday
end

Progression.RAID_OFFSET = 1
function Progression.raidOf(week)
	local list = Progression.RAIDS
	-- v9: shifted so the rotation restarts at the gentlest boss (Teacher Bun Bun) in late November 2026
	return list[((week + Progression.RAID_OFFSET) % #list) + 1]
end

---------------------------------------------------------------- helpers
local function key(id) return tostring(math.floor(id)) end

local function catRarity(id)
	local cat = Data.Cats[id]
	return (cat and cat.r) or 2
end

local function maxLevel(cat)
	return Rules.maxLevel(cat, Config)
end

function Progression.copyFoodValue(id)
	return Progression.COPY_FOOD[catRarity(id)] or 30
end

local function newTeams()
	local teams = {}
	for i = 1, Progression.TEAMS do teams[i] = { name = "Team " .. i, slots = {} } end
	return teams
end

function Progression.new()
	local S = Progression.START
	local p = { v = Progression.VERSION, food = S.food, tickets = S.tickets, xp = S.xp, cats = {}, fruit = {},
		pity = { u = 0 }, teams = newTeams(), team = 1, claims = {}, daily = -1,
		raid = { best = {}, done = {} }, stats = { pulls = 0, wins = 0, raids = 0 },
		clears = {}, login = { day = -1, streak = 0 }, settings = {}, power = {}, items = {}, bests = {} }
	if Progression.Bots then p.bots = Progression.Bots.clean(nil) end
	for k, n in pairs(Progression.START_ITEMS) do p.items[k] = n end
	for _, id in ipairs(S.cats) do
		local cat = Data.Cats[id]
		if cat then
			p.cats[key(id)] = { lv = math.min(S.level, maxLevel(cat)), f = 1, st = 0, cp = 0, asc = 0 }
			local slots = p.teams[1].slots
			slots[#slots + 1] = { id, 1 }
		end
	end
	return p
end

-- fill in anything missing / drop anything invalid (profiles loaded from a DataStore)
function Progression.migrate(p)
	if type(p) ~= "table" then return Progression.new() end
	local fresh = Progression.new()
	for _, k in ipairs({ "food", "tickets", "xp" }) do
		p[k] = math.max(0, math.floor(tonumber(p[k]) or fresh[k]))
	end
	p.v = Progression.VERSION
	p.cats = type(p.cats) == "table" and p.cats or {}
	for k, c in pairs(p.cats) do
		local id = tonumber(k)
		local cat = id and Data.Cats[id]
		if not cat or type(c) ~= "table" then
			p.cats[k] = nil
		else
			c.lv = math.max(1, math.min(math.floor(tonumber(c.lv) or 1), maxLevel(cat)))
			c.f = math.max(1, math.min(math.floor(tonumber(c.f) or 1), #cat.f))
			c.st = math.max(0, math.min(math.floor(tonumber(c.st) or 0), Progression.MAX_STARS))
			c.cp = math.max(0, math.floor(tonumber(c.cp) or 0))
			c.asc = math.max(0, math.min(math.floor(tonumber(c.asc) or 0), #Progression.ASCEND))
		end
	end
	p.fruit = type(p.fruit) == "table" and p.fruit or {}
	p.pity = type(p.pity) == "table" and p.pity or { u = 0 }
	p.pity.u = math.max(0, math.floor(tonumber(p.pity.u) or 0))
	p.teams = type(p.teams) == "table" and p.teams or newTeams()
	for i = 1, Progression.TEAMS do
		local t = p.teams[i]
		if type(t) ~= "table" then t = { name = "Team " .. i, slots = {} }; p.teams[i] = t end
		t.name = type(t.name) == "string" and t.name:sub(1, 20) or ("Team " .. i)
		Progression.setTeam(p, i, t.slots)
	end
	p.team = math.max(1, math.min(math.floor(tonumber(p.team) or 1), Progression.TEAMS))
	p.claims = type(p.claims) == "table" and p.claims or {}
	p.daily = math.floor(tonumber(p.daily) or -1)
	p.raid = type(p.raid) == "table" and p.raid or {}
	p.raid.best = type(p.raid.best) == "table" and p.raid.best or {}
	p.raid.done = type(p.raid.done) == "table" and p.raid.done or {}
	p.stats = type(p.stats) == "table" and p.stats or { pulls = 0, wins = 0, raids = 0 }
	p.clears = type(p.clears) == "table" and p.clears or {}
	p.login = type(p.login) == "table" and p.login or { day = -1, streak = 0 }
	p.login.day = math.floor(tonumber(p.login.day) or -1)
	p.login.streak = math.max(0, math.min(math.floor(tonumber(p.login.streak) or 0), #Progression.LOGIN))
	p.settings = type(p.settings) == "table" and p.settings or {}
	p.power = type(p.power) == "table" and p.power or {}
	for k, v in pairs(p.power) do
		if not Progression.POWER_BY_ID[k] then p.power[k] = nil
		else p.power[k] = math.max(1, math.min(math.floor(tonumber(v) or 1), Progression.POWER_MAX)) end
	end
	p.rank = type(p.rank) == "table" and p.rank or nil
	if p.rank then
		p.rank.elo = math.max(0, math.floor(tonumber(p.rank.elo) or Progression.ELO_START))
		p.rank.w = math.max(0, math.floor(tonumber(p.rank.w) or 0))
		p.rank.l = math.max(0, math.floor(tonumber(p.rank.l) or 0))
		p.rank.d = math.max(0, math.floor(tonumber(p.rank.d) or 0))
		p.rank.best = math.max(p.rank.elo, math.floor(tonumber(p.rank.best) or 0))
	end
	p.friends = type(p.friends) == "table" and p.friends or {}
	-- v11: battle items, best scores of the score modes, saved custom stages / roguelike run
	if type(p.items) ~= "table" then
		p.items = {}
		for k, n in pairs(Progression.START_ITEMS) do p.items[k] = n end
	end
	for k, v in pairs(p.items) do
		if not Progression.ITEM_BY_ID[k] then p.items[k] = nil
		else p.items[k] = math.max(0, math.min(Progression.ITEM_MAX, math.floor(tonumber(v) or 0))) end
	end
	p.jobs = math.max(0, math.min(3, math.floor(tonumber(p.jobs) or 0)))
	p.bests = type(p.bests) == "table" and p.bests or {}
	for k, v in pairs(p.bests) do
		if type(k) ~= "string" or #k > 24 or type(v) ~= "number" then p.bests[k] = nil end
	end
	p.custom = Progression.cleanCustom(p.custom)
	p.rogue = Progression.cleanRogue(p.rogue)
	if Progression.Bots then p.bots = Progression.Bots.clean(p.bots) end
	return p
end

function Progression.entry(p, id)
	return id and p.cats[key(id)] or nil
end

function Progression.owns(p, id)
	return Progression.entry(p, id) ~= nil
end

-- owned ids, sorted by rarity (best first) then id
function Progression.ownedIds(p)
	local ids = {}
	for k in pairs(p.cats) do ids[#ids + 1] = tonumber(k) end
	table.sort(ids, function(a, b)
		local ra, rb = catRarity(a), catRarity(b)
		if ra ~= rb then return ra > rb end
		return a < b
	end)
	return ids
end

function Progression.ownedSet(p)
	local set = {}
	for k in pairs(p.cats) do set[tonumber(k)] = true end
	return set
end

---------------------------------------------------------------- level ups / evolutions (UpgradeRules)
-- the profile as the table UpgradeRules / UpgradeScreen expect (numeric keys)
function Progression.upgradeState(p)
	local st = { xp = p.xp, levels = {}, forms = {}, level = 1,
		fruit = setmetatable({}, { __index = function() return 0 end }) }
	for k, c in pairs(p.cats) do
		local id = tonumber(k)
		st.levels[id] = c.lv
		st.forms[id] = c.f
	end
	for k, n in pairs(p.fruit) do st.fruit[tonumber(k)] = n end
	return st
end

function Progression.applyUpgradeState(p, st)
	p.xp = math.max(0, math.floor(st.xp or p.xp))
	for k, c in pairs(p.cats) do
		local id = tonumber(k)
		c.lv = st.levels[id] or c.lv
		c.f = st.forms[id] or c.f
	end
	for id, n in pairs(st.fruit) do
		if type(id) == "number" then p.fruit[key(id)] = math.max(0, n) end
	end
end

local function upgrade(p, id, fn)
	if not Progression.owns(p, id) then return false, "not owned" end
	local st = Progression.upgradeState(p)
	-- forms count from what the profile unlocked (form 2 needs Lv 10, like the original)
	local ok, extra = fn(st, Config, Data, id)
	if ok then Progression.applyUpgradeState(p, st) end
	return ok, extra
end

function Progression.levelUp(p, id)
	return upgrade(p, id, Rules.levelUp)
end

function Progression.evolve(p, id)
	return upgrade(p, id, Rules.evolve)
end

---------------------------------------------------------------- stars / ascension
function Progression.starCost(c)
	return Progression.STAR_COST[(c.st or 0) + 1]
end

function Progression.starUp(p, id)
	local c = Progression.entry(p, id)
	if not c then return false, "not owned" end
	local cost = Progression.starCost(c)
	if not cost then return false, "max" end
	if c.cp < cost then return false, "copies" end
	c.cp = c.cp - cost
	c.st = c.st + 1
	return true, c.st
end

-- what the next ascension needs, and why it can't happen yet ("ok" | "stars" | "level" | "form" | "xp" | "food" | "max")
function Progression.ascendStatus(p, id)
	local c = Progression.entry(p, id)
	local cat = Data.Cats[id]
	if not c or not cat then return nil, "not owned" end
	local nextA = Progression.ASCEND[c.asc + 1]
	if not nextA then return nil, "max" end
	if c.st < Progression.MAX_STARS then return nextA, "stars" end
	if c.lv < maxLevel(cat) then return nextA, "level" end
	if c.f < #cat.f then return nextA, "form" end
	if p.xp < nextA.xp then return nextA, "xp" end
	if p.food < nextA.food then return nextA, "food" end
	return nextA, "ok"
end

-- can this cat get a star / an ascension right now? (for the "!" markers)
function Progression.canImprove(p, id)
	local c = Progression.entry(p, id)
	if not c then return false end
	local cost = Progression.starCost(c)
	if cost and c.cp >= cost then return true, "star" end
	local _, why = Progression.ascendStatus(p, id)
	if why == "ok" then return true, "ascend" end
	return false
end

function Progression.readyCount(p)
	local n = 0
	for k in pairs(p.cats) do if Progression.canImprove(p, tonumber(k)) then n = n + 1 end end
	return n
end

function Progression.ascend(p, id)
	local nextA, why = Progression.ascendStatus(p, id)
	if why ~= "ok" then return false, why end
	local c = Progression.entry(p, id)
	p.xp = p.xp - nextA.xp
	p.food = p.food - nextA.food
	c.asc = c.asc + 1
	return true, c.asc
end

-- the cat's own stat multiplier (stars x ascension), not counting team bonds
function Progression.catBonus(p, id)
	local c = Progression.entry(p, id)
	if not c then return 1 end
	local m = 1 + Progression.STAR_BONUS * c.st
	for i = 1, c.asc do m = m * (1 + Progression.ASCEND[i].bonus) end
	return m
end

-- "★★★ Ascended I" style tier text
function Progression.tierText(c)
	if not c then return "" end
	local s = string.rep("*", c.st or 0)
	if (c.asc or 0) > 0 then s = s .. (s ~= "" and " " or "") .. Progression.ASCEND[c.asc].name end
	return s
end

---------------------------------------------------------------- teams
-- set team `idx` to `slots` ({ {id, form}, ... }): only owned cats, no repeats, max 10, forms clamped
function Progression.setTeam(p, idx, slots, name)
	local t = p.teams[idx]
	if not t then return false end
	local out, seen = {}, {}
	if type(slots) == "table" then
		for i = 1, Progression.TEAM_SIZE do
			local e = slots[i]
			if type(e) == "table" then
				local id = tonumber(e[1])
				local c = id and Progression.entry(p, id)
				if c and not seen[id] then
					seen[id] = true
					out[#out + 1] = { id, math.max(1, math.min(math.floor(tonumber(e[2]) or c.f), c.f)) }
				end
			end
		end
	end
	t.slots = out
	if type(name) == "string" and name ~= "" then t.name = name:sub(1, 20) end
	return true
end

function Progression.teamCounts(p, idx)
	local t = p.teams[idx or p.team]
	local c = { byRarity = {}, total = 0 }
	for _, e in ipairs(t and t.slots or {}) do
		local r = catRarity(e[1])
		c.byRarity[r] = (c.byRarity[r] or 0) + 1
		c.total = c.total + 1
	end
	return c
end

function Progression.bonds(p, idx)
	local counts, active, mult = Progression.teamCounts(p, idx), {}, 1
	for _, b in ipairs(Progression.BONDS) do
		if b.on(counts) then
			active[#active + 1] = b
			mult = mult * (1 + b.mult)
		end
	end
	return active, mult
end

-- the battle lineup for team `idx` (default active): { {id, form, level, statMult}, ... }
function Progression.teamLineup(p, idx)
	idx = idx or p.team
	local t = p.teams[idx]
	local _, bondMult = Progression.bonds(p, idx)
	local out = {}
	for _, e in ipairs(t and t.slots or {}) do
		local c = Progression.entry(p, e[1])
		if c then
			local m = math.min(Progression.MAX_BONUS, Progression.catBonus(p, e[1]) * bondMult)
			out[#out + 1] = { e[1], math.min(e[2] or c.f, c.f), c.lv, math.floor(m * 1000 + 0.5) / 1000 }
		end
	end
	return out
end

-- v12: a battle lineup from any list of your cats { {id, form}, ... } (CPU Farm teams; no team bonds)
function Progression.lineupOf(p, list)
	local out = {}
	for _, e in ipairs(list or {}) do
		local c = Progression.entry(p, e[1])
		if c then
			local m = math.min(Progression.MAX_BONUS, Progression.catBonus(p, e[1]))
			out[#out + 1] = { e[1], math.min(e[2] or c.f, c.f), c.lv, math.floor(m * 1000 + 0.5) / 1000 }
		end
	end
	return out
end

-- one cat's power: sqrt(health x damage per second) with level, stars, ascension (and bonds via mult)
function Progression.catPower(id, form, level, mult)
	local cat = Data.Cats[id]
	if not cat then return 0 end
	local f = cat.f[math.max(1, math.min(form or 1, #cat.f))]
	local lm = (Battle and Battle.levelMultiplier(cat.g, level or 1) or 1) * (mult or 1)
	local hp = f[1] * lm
	local dps = f[4] * lm * 30 / math.max(f[5] or 30, 10)
	if f[9] == 1 then dps = dps * 1.3 end        -- area attackers hit crowds
	return math.floor(math.sqrt(hp * dps) / 4)
end

function Progression.teamPower(p, idx)
	local total = 0
	for _, e in ipairs(Progression.teamLineup(p, idx)) do
		total = total + Progression.catPower(e[1], e[2], e[3], e[4])
	end
	-- v11: Cat Attack Up / Cat Health Up (and their treasures) count too - every battle vs the computer uses them
	local ok, pw = pcall(Progression.power, p)
	if ok and pw and pw.rules then
		total = total * math.sqrt((pw.rules.atk or 1) * (pw.rules.hp or 1))
	end
	return math.floor(total)
end

function Progression.rankOf(power)
	local idx = 1
	for i, r in ipairs(Progression.RANKS) do
		if power >= r.power then idx = i end
	end
	return Progression.RANKS[idx], idx
end

---------------------------------------------------------------- gacha
-- the banners on offer on `day` (indexes into Gacha.banners); the same for everyone
function Progression.featured(day)
	local list, out, used = (Gacha and Gacha.banners) or {}, {}, {}
	local n = #list
	if n == 0 then return out end
	local s = (day * 2654435761) % 4294967296
	local guard = 0
	while #out < math.min(Progression.FEATURED, n) and guard < 100 do
		guard = guard + 1
		s = (s * 1103515245 + 12345) % 2147483648
		local i = (s % n) + 1
		if not used[i] then used[i] = true; out[#out + 1] = i end
	end
	table.sort(out)
	return out
end

function Progression.isFeatured(day, bannerIndex)
	for _, i in ipairs(Progression.featured(day)) do
		if i == bannerIndex then return true end
	end
	return false
end

local function rollRarity(rng, rates, banner, minRarity)
	local r = rng(1, 10000)
	local acc, rarity = 0, "r"
	for _, k in ipairs({ "l", "u", "s", "r" }) do
		acc = acc + (rates[k] or 0)
		if r <= acc and #(banner[k] or {}) > 0 then rarity = k; break end
	end
	if minRarity == "u" and rarity ~= "u" and rarity ~= "l" then rarity = "u" end
	if minRarity == "s" and rarity == "r" then rarity = "s" end
	if #(banner[rarity] or {}) == 0 then rarity = (#(banner.u or {}) > 0 and (minRarity == "u")) and "u" or "r" end
	return rarity
end

-- give the player one copy of `id`: a new cat, a copy for stars, or Cat Food once fully starred
local function grantCat(p, id)
	local c = Progression.entry(p, id)
	if not c then
		local cat = Data.Cats[id]
		p.cats[key(id)] = { lv = math.min(Progression.NEW_CAT_LEVEL, maxLevel(cat)), f = 1, st = 0, cp = 0, asc = 0 }
		return { new = true }
	end
	-- copies still needed for the remaining stars
	local need = 0
	for s = c.st + 1, Progression.MAX_STARS do need = need + Progression.STAR_COST[s] end
	if c.cp < need then
		c.cp = c.cp + 1
		return { copy = true, copies = c.cp }
	end
	local food = Progression.copyFoodValue(id)
	p.food = p.food + food
	return { food = food }
end

-- pull `count` capsules (1 or 11) from banner `bannerIndex` on `day`. pay = "food" | "ticket"
-- returns { {id, rarity, new, copy, copies, food}, ... } or nil, reason
function Progression.pull(p, bannerIndex, count, pay, day, rng)
	rng = rng or math.random
	local banner = Gacha and Gacha.banners[bannerIndex]
	if not banner then return nil, "banner" end
	if not Progression.isFeatured(day, bannerIndex) then return nil, "not featured" end
	count = (count == 11) and 11 or 1
	if pay == "ticket" then
		if count ~= 1 then return nil, "ticket" end
		if p.tickets < 1 then return nil, "tickets" end
		p.tickets = p.tickets - 1
	else
		local cost = (count == 11) and Progression.ELEVEN_COST or Progression.PULL_COST
		if p.food < cost then return nil, "food" end
		p.food = p.food - cost
	end
	-- Rare Tickets always use the normal rates, like the original
	local rates = (banner.fest and pay ~= "ticket") and Gacha.rates.fest or Gacha.rates.normal
	local results, gotSuper = {}, false
	for i = 1, count do
		local minR
		if p.pity.u + 1 >= Progression.UBER_PITY then minR = "u"
		elseif count == 11 and i == count and not gotSuper then minR = "s" end
		local rarity = rollRarity(rng, rates, banner, minR)
		local list = banner[rarity]
		local id = list[rng(1, #list)]
		if rarity == "u" or rarity == "l" then p.pity.u = 0 else p.pity.u = p.pity.u + 1 end
		if rarity ~= "r" then gotSuper = true end
		local got = grantCat(p, id)
		got.id, got.rarity = id, rarity
		results[#results + 1] = got
	end
	p.stats.pulls = (p.stats.pulls or 0) + count
	return results
end

---------------------------------------------------------------- rewards
-- every Catfruit kind any cat uses
function Progression.fruitIds()
	if Progression._fruitIds then return Progression._fruitIds end
	local set, list = {}, {}
	for _, cat in pairs(Data.Cats) do
		for _, ev in ipairs({ cat.tf or false, cat.uf or false }) do
			if ev then
				for _, m in ipairs(ev[3] or {}) do
					if not set[m[1]] then set[m[1]] = true; list[#list + 1] = m[1] end
				end
			end
		end
	end
	table.sort(list)
	Progression._fruitIds = list
	return list
end

-- `n` Catfruit: what the active team's next evolutions need first, otherwise random kinds
local function giveFruit(p, n, rng)
	local wanted = {}
	for _, e in ipairs((p.teams[p.team] or {}).slots or {}) do
		local c = Progression.entry(p, e[1])
		local cat = Data.Cats[e[1]]
		if c and cat then
			local ev = Rules.evolveData(cat, c.f + 1)
			for _, m in ipairs(ev and ev[3] or {}) do
				if (p.fruit[key(m[1])] or 0) < m[2] then wanted[#wanted + 1] = m[1] end
			end
		end
	end
	local all = Progression.fruitIds()
	local got = {}
	for i = 1, n do
		local id = wanted[i] or all[rng(1, math.max(1, #all))]
		if id then
			p.fruit[key(id)] = (p.fruit[key(id)] or 0) + 1
			got[#got + 1] = id
		end
	end
	return got
end

-- add a reward { food, xp, tickets, fruit = n } to the profile; returns what was given
function Progression.grant(p, reward, rng)
	rng = rng or math.random
	local given = { food = 0, xp = 0, tickets = 0, fruit = {} }
	if not reward then return given end
	given.food = math.floor(reward.food or 0)
	given.xp = math.floor(reward.xp or 0)
	given.tickets = math.floor(reward.tickets or 0)
	p.food = p.food + given.food
	p.xp = p.xp + given.xp
	p.tickets = p.tickets + given.tickets
	if (reward.fruit or 0) > 0 then given.fruit = giveFruit(p, reward.fruit, rng) end
	return given
end

local function scaled(r, s)
	local out = {}
	for k, v in pairs(r) do out[k] = (k == "fruit" or k == "tickets") and math.floor(v * s + 0.5) or math.floor(v * s) end
	return out
end

-- the medal for removing `damage` of a raid tier's health
function Progression.raidMedal(tier, damage)
	local medal, idx = nil, 0
	for i, m in ipairs(Progression.MEDALS) do
		if damage >= tier.hp * m.share - 0.5 then medal, idx = m, i end
	end
	return medal, idx
end

-- the reward for `kind` (args from the client, all checked) or nil, reason
-- story: win | vsai: level, result | bossrush: tier, cleared, total, win | endless: waves | daily: day
-- rogue: win | raid: tierIndex, damage, week
function Progression.stageKey(ci, mi, si)
	local ch = Data and Data.Chapters and Data.Chapters[math.floor(tonumber(ci) or 0)]
	local map = ch and ch.maps[math.floor(tonumber(mi) or 0)]
	local st = map and map.stages[math.floor(tonumber(si) or 0)]
	if not st then return nil end
	return (ch.key or tostring(ci)) .. ":" .. math.floor(mi) .. ":" .. math.floor(si), st, map
end

function Progression.cleared(p, ci, mi, si)
	local k = Progression.stageKey(ci, mi, si)
	return k ~= nil and p.clears[k] ~= nil
end

-- the story reward for a stage (nil stage = the old flat reward); first = first clear
function Progression.storyReward(ci, mi, si, first)
	local R = Progression.REWARDS.story
	local _, st, map = Progression.stageKey(ci, mi, si)
	if not st then return { food = R.food, xp = R.xp } end
	local sxp = tonumber(st.xp) or 0
	local r = { food = math.max(R.minFood, math.min(R.maxFood, 40 + math.floor(sxp / 100))),
		xp = math.max(R.minXp, math.min(R.maxXp, math.floor(sxp * Progression.STORY_XP))) }
	if first then
		r.food = r.food * Progression.FIRST_CLEAR
		-- a map's last stage: a Rare Ticket and a Catfruit (for evolving)
		if math.floor(si) == #map.stages then r.tickets = 1; r.fruit = 1 end
	end
	return r
end

-- the login reward for streak day n (1..7)
function Progression.loginReward(n)
	return Progression.LOGIN[math.max(1, math.min(#Progression.LOGIN, n))]
end

function Progression.rewardFor(p, kind, a, b, c, d)
	if kind == "story" then
		local k = Progression.stageKey(a, b, c)
		return Progression.storyReward(a, b, c, k ~= nil and p.clears[k] == nil)
	elseif kind == "vsai" then
		local lv = math.max(1, math.min(#Progression.AI_ELO, math.floor(tonumber(a) or 1)))
		if b == "win" then return { food = 60 * lv, xp = 5000 * lv } end
		return { food = 15 * lv, xp = 1200 * lv }
	elseif kind == "bossrush" then
		local tier = math.max(1, math.min(4, math.floor(tonumber(a) or 1)))
		local cleared = math.max(0, math.min(12, math.floor(tonumber(b) or 0)))
		local r = { food = 50 * tier * cleared, xp = 6000 * tier * cleared }
		if c == true then
			r.food = r.food + ({ 300, 700, 1500, 2500 })[tier]
			r.fruit = tier
		end
		return r
	elseif kind == "endless" then
		local w = math.max(0, math.min(100, math.floor(tonumber(a) or 0)))
		return { food = 15 * w, xp = 1500 * w, fruit = (w >= 10) and 1 or 0 }
	elseif kind == "daily" then
		local R = Progression.REWARDS.daily
		return { food = R.food, tickets = R.tickets, fruit = R.fruit, xp = R.xp }
	elseif kind == "xpstage" then
		local t = Progression.XP_STAGES[math.floor(tonumber(a) or 0)]
		if not t then return nil, "tier" end
		return { xp = t.xp }
	elseif kind == "rogue" then
		local R = Progression.REWARDS.rogue
		return { food = R.food, xp = R.xp }
	elseif kind == "ranked" then
		local lv = math.max(1, math.min(#Progression.AI_ELO, math.floor(tonumber(a) or 1)))
		if b == "win" then return { food = 80 * lv, xp = 6000 * lv } end
		if b == "draw" then return { food = 40 * lv, xp = 3000 * lv } end
		return { food = 20 * lv, xp = 1500 * lv }
	elseif kind == "raid" then
		local tier = Progression.RAID_TIERS[math.floor(tonumber(a) or 0)]
		if not tier then return nil, "tier" end
		local dmg = math.max(0, math.min(tier.hp, math.floor(tonumber(b) or 0)))
		local medal = Progression.raidMedal(tier, dmg)
		if not medal then return { food = 50, xp = 1000 } end
		return scaled(tier.reward, medal.scale)
	end
	return nil, "kind"
end

-- check and apply a reward claim (server). now = os.time(), day = day number
function Progression.claim(p, kind, now, day, rng, a, b, c, d)
	local R = Progression.REWARDS[kind]
	if not R or kind == "versus" then return nil, "kind" end
	if kind == "daily" then
		if p.daily == day then return nil, "claimed" end
		p.daily = day
	elseif kind == "login" then
		if p.login.day == day then return nil, "claimed" end
		local streak = (p.login.day == day - 1) and (p.login.streak % #Progression.LOGIN) + 1 or 1
		p.login.day, p.login.streak = day, streak
		local res = Progression.grant(p, Progression.loginReward(streak), rng)
		res.streak = streak
		return res
	else
		local last = tonumber(p.claims[kind]) or 0
		if R.cooldown and now - last < R.cooldown then return nil, "cooldown" end
	end
	if kind == "xpstage" then
		if Progression.xpPlaysLeft(p, day) <= 0 then return nil, "plays" end
		if not Progression.XP_STAGES[math.floor(tonumber(a) or 0)] then return nil, "tier" end
		if tonumber(p.claims.xpday) ~= day then p.claims.xpday, p.claims.xpn = day, 0 end
		p.claims.xpn = (tonumber(p.claims.xpn) or 0) + 1
	end
	if kind == "raid" then
		local tier = Progression.RAID_TIERS[math.floor(tonumber(a) or 0)]
		if not tier then return nil, "tier" end
		local _, rankIdx = Progression.rankOf(Progression.teamPower(p))
		if rankIdx < tier.rank then return nil, "rank" end
	end
	local reward, why = Progression.rewardFor(p, kind, a, b, c, d)
	if not reward then return nil, why end
	p.claims[kind] = now
	local firstClear = false
	if kind == "story" then
		local k = Progression.stageKey(a, b, c)
		if k and not p.clears[k] then p.clears[k] = 1; firstClear = true end
		p.stats.clears = (p.stats.clears or 0) + 1
	end
	if kind == "raid" then
		local week = Progression.weekNumber(now)
		local raid = Progression.raidOf(week)
		local k = raid.key .. ":" .. math.floor(tonumber(a))
		local dmg = math.floor(tonumber(b) or 0)
		p.raid.best[k] = math.max(p.raid.best[k] or 0, math.min(dmg, Progression.RAID_TIERS[math.floor(tonumber(a))].hp))
		p.stats.raids = (p.stats.raids or 0) + 1
	end
	if ((kind == "vsai" or kind == "ranked") and b == "win") or (kind == "bossrush" and c == true) then p.stats.wins = (p.stats.wins or 0) + 1 end
	local eloDelta, elo
	if kind == "ranked" then
		local lv = math.max(1, math.min(#Progression.AI_ELO, math.floor(tonumber(a) or 1)))
		local res = (b == "win" or b == "draw") and b or "lose"
		eloDelta, elo = Progression.rankedApply(p, Progression.AI_ELO[lv], res, Progression.ELO_K_AI)
	end
	local jobs = false
	if reward.xp and kind ~= "login" and kind ~= "daily" then
		reward.xp = math.floor(reward.xp * Progression.power(p).xp)
		-- v11: "XP from battles" Cat Combos in your active team (team modes and story use it)
		local cb = Battle and Battle.Combos
		if cb and (kind == "story" or kind == "xpstage" or kind == "endless" or kind == "bossrush" or kind == "raid") then
			local ok, fx = pcall(cb.forLineup, Progression.teamLineup(p))
			if ok and fx and fx.xp then reward.xp = math.floor(reward.xp * (1 + fx.xp / 100)) end
		end
		-- Cat Jobs (item) switched on for this battle
		if p.jobs and p.jobs > 0 then
			p.jobs = p.jobs - 1
			reward.xp = math.floor(reward.xp * 1.5)
			jobs = true
		end
	end
	local given = Progression.grant(p, reward, rng)
	if firstClear then given.first = true end
	if jobs then given.jobs = true end
	if eloDelta then given.eloDelta, given.elo = eloDelta, elo end
	return given
end



---------------------------------------------------------------- ranked (v10)
-- An ELO rating for Cat vs Cat. Online ranked matches (the server) move it by the real opponent's
-- rating; "Ranked vs AI" uses the computer's rating for its level, so servers with nobody else
-- still have a ladder to climb.
Progression.ELO_START = 1000
Progression.ELO_K = 32             -- online
Progression.ELO_K_AI = 20          -- vs the computer
Progression.AI_ELO = { 800, 950, 1100, 1300, 1550, 1800 }   -- v11: Lv 6 Mythic
Progression.RANKED_TIERS = {
	{ name = "Kitten", elo = 0, color = { 200, 200, 200 } },
	{ name = "Alley Cat", elo = 1050, color = { 205, 160, 110 } },
	{ name = "House Cat", elo = 1150, color = { 190, 210, 230 } },
	{ name = "Lion Cat", elo = 1275, color = { 255, 210, 90 } },
	{ name = "Titan Cat", elo = 1425, color = { 120, 220, 230 } },
	{ name = "Dragon Cat", elo = 1600, color = { 255, 120, 110 } },
	{ name = "Legend Cat", elo = 1800, color = { 210, 140, 255 } },
}

function Progression.rankState(p)
	if type(p.rank) ~= "table" then
		p.rank = { elo = Progression.ELO_START, w = 0, l = 0, d = 0, best = Progression.ELO_START }
	end
	return p.rank
end

-- tier, index, next tier (or nil)
function Progression.rankedTier(elo)
	local T, idx = Progression.RANKED_TIERS, 1
	for i, t in ipairs(T) do if elo >= t.elo then idx = i end end
	return T[idx], idx, T[idx + 1]
end

-- rating change for `result` ("win" | "draw" | "lose") between ratings `my` and `opp`
function Progression.eloDelta(my, opp, result, k)
	local expected = 1 / (1 + 10 ^ ((opp - my) / 400))
	local score = (result == "win") and 1 or ((result == "draw") and 0.5 or 0)
	local d = (k or Progression.ELO_K) * (score - expected)
	return (d >= 0) and math.floor(d + 0.5) or -math.floor(-d + 0.5)
end

-- apply a ranked result; returns delta, new rating
function Progression.rankedApply(p, oppElo, result, k)
	local r = Progression.rankState(p)
	local d = Progression.eloDelta(r.elo, oppElo, result, k)
	-- a win always gains at least 1, a loss always costs at least 1
	if result == "win" then d = math.max(1, d) elseif result == "lose" then d = math.min(-1, d) end
	r.elo = math.max(0, r.elo + d)
	r.best = math.max(r.best or 0, r.elo)
	if result == "win" then r.w = (r.w or 0) + 1 elseif result == "lose" then r.l = (r.l or 0) + 1 else r.d = (r.d or 0) + 1 end
	return d, r.elo
end

-- the computer level whose rating is nearest yours (the ranked vs AI opponent)
function Progression.rankedAILevel(p)
	local elo = Progression.rankState(p).elo
	local best, bestGap = 1, math.huge
	for lv, e in ipairs(Progression.AI_ELO) do
		local gap = math.abs(e - elo)
		if gap <= bestGap then best, bestGap = lv, gap end
	end
	return best
end

---------------------------------------------------------------- Power Ups and Treasures (v10)
-- Like the original's "Power Up" screen: spend XP on your base, Cat Cannon, Worker Cat and research.
-- Levels 1-10 are always open; the "plus" levels (11-30) open as you clear story stages.
-- Treasures: every story stage you clear adds a share of its chapter's treasure bonus.
-- per level: how much each level adds (from Lv 1)
Progression.POWER = {
	{ id = "base", name = "Cat Base", desc = "Your base's health", cost = 1500, per = 4000, icon = "B" },
	{ id = "cannon", name = "Cat Cannon Attack", desc = "Cat Cannon damage", cost = 1200, per = 0.1, icon = "C" },
	{ id = "charge", name = "Cat Cannon Charge", desc = "Cat Cannon charges faster", cost = 1200, per = -0.02, icon = "T" },
	{ id = "income", name = "Worker Cat Rate", desc = "Money comes in faster", cost = 1000, per = 0.025, icon = "W" },
	{ id = "wallet", name = "Worker Cat Wallet", desc = "Your wallet holds more", cost = 1000, per = 0.025, icon = "$" },
	{ id = "recharge", name = "Research", desc = "Cats recharge faster", cost = 1000, per = -0.01, icon = "R" },
	{ id = "kill", name = "Accounting", desc = "More money for defeating enemies", cost = 800, per = 0.05, icon = "A" },
	{ id = "study", name = "Study", desc = "More XP from battles", cost = 800, per = 0.03, icon = "S" },
	-- v11: like the original's Into the Future treasures: Strong / Massive / Insane / Resistant / Tough get stronger
	{ id = "trait", name = "Trait Training", desc = "Strong, Massive Damage and Resistant cats hit harder", cost = 1500, per = 1 / 29, icon = "X" },
	-- v11: the original's biggest boost - its Empire of Cats treasures raise every cat's attack and health
	-- (x2.5 at full gold). Here: up to x1.5 from training and up to x1.7 more from the chapters' treasures.
	{ id = "atk", name = "Cat Attack Up", desc = "Every cat hits harder (story, Endless, Daily...)", cost = 2000, per = 0.5 / 29, icon = "+" },
	{ id = "hp", name = "Cat Health Up", desc = "Every cat has more health (story, Endless, Daily...)", cost = 2000, per = 0.5 / 29, icon = "H" },
}
Progression.POWER_BY_ID = {}
for _, u in ipairs(Progression.POWER) do Progression.POWER_BY_ID[u.id] = u end
Progression.POWER_NORMAL = 10        -- levels 1-10
Progression.POWER_MAX = 30           -- + 20 plus levels
Progression.POWER_CLEARS_PER_PLUS = 3   -- story stages cleared (first time) per plus level unlocked

-- the bonus for clearing a whole chapter (shares for part of one)
Progression.TREASURES = {
	EoC = { name = "Empire of Cats", base = 0.50, cannon = 0.50, income = 0.15, atk = 0.40, hp = 0.40 },
	RN = { name = "Stories of Legend", charge = 0.20, kill = 0.50, wallet = 0.10, atk = 0.15, hp = 0.15 },
	RNA = { name = "Uncanny Legends", base = 0.25, recharge = 0.10, atk = 0.15, hp = 0.15 },
	RND = { name = "Zero Legends", base = 0.25, cannon = 0.50, trait = 0.5 },
	PAC = { name = "PAC-MAN Collab", income = 0.10, wallet = 0.10 },
}

function Progression.powerLevel(p, id)
	return (p.power and p.power[id]) or 1
end

-- story stages cleared at least once (all chapters / one chapter key)
function Progression.clearCount(p, chapterKey)
	local n = 0
	for k in pairs(p.clears or {}) do
		if not chapterKey or k:sub(1, #chapterKey + 1) == chapterKey .. ":" then n = n + 1 end
	end
	return n
end

-- the highest level Power Ups can reach right now
function Progression.powerCap(p)
	local plus = math.floor(Progression.clearCount(p) / Progression.POWER_CLEARS_PER_PLUS)
	return math.min(Progression.POWER_MAX, Progression.POWER_NORMAL + plus)
end

-- XP to go from `level` to level + 1 (nil at the top)
function Progression.powerCost(id, level)
	local u = Progression.POWER_BY_ID[id]
	if not u or level >= Progression.POWER_MAX then return nil end
	if level < Progression.POWER_NORMAL then return u.cost * level end
	return u.cost * 2 * level
end

-- cleared / total stages per chapter, and the treasure bonus totals { base = 0.12, ... }
function Progression.treasures(p)
	local total, list = {}, {}
	for ci, ch in ipairs((Data and Data.Chapters) or {}) do
		local t = Progression.TREASURES[ch.key or ""]
		if t then
			local stages = 0
			for _, map in ipairs(ch.maps) do stages = stages + #map.stages end
			local done = Progression.clearCount(p, ch.key)
			local share = stages > 0 and math.min(1, done / stages) or 0
			local row = { key = ch.key, name = t.name, done = done, stages = stages, share = share, bonus = {} }
			for k, v in pairs(t) do
				if k ~= "name" then
					row.bonus[k] = v
					total[k] = (total[k] or 0) + v * share
				end
			end
			list[#list + 1] = row
		end
	end
	return total, list
end

-- the value a Power Up gives at `level` (with the treasure bonus `tb`, e.g. treasures().base)
function Progression.powerValue(id, level, tb)
	local u = Progression.POWER_BY_ID[id]
	tb = tb or 0
	if id == "base" then return math.floor((Config.CAT_BASE_HP + u.per * (level - 1)) * (1 + tb)) end
	if id == "trait" then return math.min(1.5, (level - 1) / 29 + tb) end
	local m = 1 + u.per * (level - 1)
	if u.per < 0 then return math.max(0.3, m * (1 - tb)) end
	return m * (1 + tb)
end

-- what a battle gets from the player's Power Ups and Treasures:
-- catBaseHp, rules.power for Battle.new, and the XP multiplier from Study
function Progression.power(p)
	local tr = Progression.treasures(p)
	local function v(id) return Progression.powerValue(id, Progression.powerLevel(p, id), tr[id]) end
	return {
		catBaseHp = v("base"),
		rules = { income = v("income"), wallet = v("wallet"), cannon = v("cannon"), charge = v("charge"),
			recharge = v("recharge"), kill = v("kill"), trait = Progression.traitValue(p), atk = v("atk"), hp = v("hp") },
		xp = v("study"),
	}
end

-- Trait Training as Battle uses it: 0 (none) .. 1.5; level 30 = 1, Zero Legends treasures add up to 0.5
function Progression.traitValue(p)
	local tr = Progression.treasures(p)
	return Progression.powerValue("trait", Progression.powerLevel(p, "trait"), tr.trait)
end

function Progression.traitText(t)
	-- (Massive Damage grows with it: x3 -> x4.5; Resistant cats take less)
	return string.format("Strong x%.2f", 1.5 + 0.3 * t)
end

---------------------------------------------------------------- battle items (v11)
function Progression.itemCount(p, id) return (p.items and p.items[id]) or 0 end

function Progression.buyItem(p, id, n)
	local it = Progression.ITEM_BY_ID[tostring(id)]
	n = math.max(1, math.min(10, math.floor(tonumber(n) or 1)))
	if not it then return false, "item" end
	local have = Progression.itemCount(p, it.id)
	if have + n > Progression.ITEM_MAX then return false, "max" end
	if p.food < it.cost * n then return false, "food" end
	p.food = p.food - it.cost * n
	p.items[it.id] = have + n
	return true, have + n
end

-- use up the items switched on for a battle; returns the ones actually used { rich = true, ... }
function Progression.useItems(p, list)
	if type(list) ~= "table" then return false, "items" end
	local used = {}
	for _, id in ipairs(list) do
		id = tostring(id)
		if Progression.ITEM_BY_ID[id] and not used[id] and Progression.itemCount(p, id) > 0 then
			p.items[id] = p.items[id] - 1
			used[id] = true
			if id == "jobs" then p.jobs = math.min(3, (p.jobs or 0) + 1) end
		end
	end
	return true, used
end

---------------------------------------------------------------- saved extras (v11)
-- best scores: endless waves, boss rush clears, roguelike floors... (only ever go up)
function Progression.setBest(p, key, value)
	if type(key) ~= "string" or #key > 24 then return false, "key" end
	value = math.floor(tonumber(value) or 0)
	if value < 0 or value > 1e9 then return false, "value" end
	p.bests = p.bests or {}
	if (p.bests[key] or -1) >= value then return true, p.bests[key] end
	local n = 0
	for _ in pairs(p.bests) do n = n + 1 end
	if not p.bests[key] and n >= 40 then return false, "full" end
	p.bests[key] = value
	return true, value
end

Progression.CUSTOM_MAX = 12           -- saved custom stages
-- a custom stage (Stage Maker) as saved: { n = name, bg, castle, hp, len, mag, lim, en = { {id, mag, first, gap, count, boss}, ... } }
local function cleanStage(st)
	if type(st) ~= "table" then return nil end
	local out = { n = type(st.n) == "string" and st.n:sub(1, 24) or "My Stage" }
	out.bg = math.max(0, math.min(9999, math.floor(tonumber(st.bg) or 0)))
	out.castle = type(st.castle) == "string" and st.castle:match("^[%w]+$") and st.castle:sub(1, 8) or "ec000"
	out.hp = math.max(1000, math.min(5000000, math.floor(tonumber(st.hp) or 60000)))
	out.len = math.max(2400, math.min(6000, math.floor(tonumber(st.len) or 3600)))
	out.lim = math.max(0, math.min(50, math.floor(tonumber(st.lim) or 20)))
	out.en = {}
	if type(st.en) == "table" then
		for i = 1, math.min(10, #st.en) do
			local e = st.en[i]
			if type(e) == "table" then
				local id = math.floor(tonumber(e[1]) or -1)
				if Data and Data.Enemies and Data.Enemies[id] then
					out.en[#out.en + 1] = { id, math.max(10, math.min(10000, math.floor(tonumber(e[2]) or 100))),
						math.max(0, math.min(600, math.floor(tonumber(e[3]) or 0))), math.max(1, math.min(120, math.floor(tonumber(e[4]) or 10))),
						math.max(0, math.min(99, math.floor(tonumber(e[5]) or 0))), e[6] == true }
				end
			end
		end
	end
	return out
end
Progression.cleanStage = cleanStage

function Progression.cleanCustom(c)
	local out = {}
	if type(c) == "table" then
		for i = 1, math.min(Progression.CUSTOM_MAX, #c) do
			local st = cleanStage(c[i])
			if st then out[#out + 1] = st end
		end
	end
	return out
end

function Progression.saveCustom(p, idx, st)
	p.custom = p.custom or {}
	idx = math.floor(tonumber(idx) or 0)
	if st == nil then
		if p.custom[idx] then table.remove(p.custom, idx) end
		return true, #p.custom
	end
	st = cleanStage(st)
	if not st then return false, "stage" end
	if idx < 1 or idx > #p.custom then
		if #p.custom >= Progression.CUSTOM_MAX then return false, "full" end
		idx = #p.custom + 1
	end
	p.custom[idx] = st
	return true, idx
end

-- the roguelike run in progress (so leaving the game doesn't lose it), as Roguelike.save makes it:
-- { wave, best, catfood, balls, xp, level, lives, cats = { {id, lv, form} }, lineup = { id x10 }, fruit = { {id, n} }, relics, choice }
function Progression.cleanRogue(r)
	if type(r) ~= "table" or type(r.cats) ~= "table" then return nil end
	local function num(v, lo, hi, d) return math.max(lo, math.min(hi, math.floor(tonumber(v) or d))) end
	local out = { wave = num(r.wave, 0, 9999, 0), best = num(r.best, 0, 9999, 0), catfood = num(r.catfood, 0, 1e7, 0),
		balls = num(r.balls, 0, 999, 0), xp = num(r.xp, 0, 1e9, 0), level = num(r.level, 1, 130, 5), lives = num(r.lives, 0, 9, 0),
		cats = {}, lineup = {}, fruit = {}, relics = {} }
	local owned = {}
	for i = 1, math.min(200, #r.cats) do
		local e = r.cats[i]
		local id = type(e) == "table" and math.floor(tonumber(e[1]) or -1)
		if id and Data and Data.Cats[id] and not owned[id] then
			owned[id] = true
			out.cats[#out.cats + 1] = { id, num(e[2], 1, 130, 1), num(e[3], 1, #Data.Cats[id].f, 1) }
		end
	end
	if #out.cats == 0 then return nil end
	for i = 1, 10 do
		local id = type(r.lineup) == "table" and math.floor(tonumber(r.lineup[i]) or -1) or -1
		out.lineup[i] = owned[id] and id or -1
	end
	if type(r.fruit) == "table" then
		for i = 1, math.min(80, #r.fruit) do
			local f = r.fruit[i]
			if type(f) == "table" and tonumber(f[1]) then out.fruit[#out.fruit + 1] = { math.floor(tonumber(f[1])), num(f[2], 0, 999, 0) } end
		end
	end
	local function strings(list, max)
		local o = {}
		if type(list) == "table" then
			for i = 1, math.min(max, #list) do
				if type(list[i]) == "string" and #list[i] <= 16 then o[#o + 1] = list[i] end
			end
		end
		return o
	end
	out.relics = strings(r.relics, 40)
	local choice = strings(r.choice, 3)
	if #choice > 0 then out.choice = choice end
	return out
end

-- text for a Power Up value ("44,000 HP", "+25%", "-10%")
function Progression.powerText(id, value)
	if id == "trait" then return Progression.traitText(value) end
	if id == "base" then
		local s = tostring(math.floor(value))
		local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
		return (out:gsub("^,", "")) .. " HP"
	end
	local pct = math.floor((value - 1) * 100 + 0.5)
	return (pct >= 0 and "+" or "") .. pct .. "%"
end

function Progression.powerUp(p, id)
	local u = Progression.POWER_BY_ID[id]
	if not u then return false, "power" end
	local lv = Progression.powerLevel(p, id)
	if lv >= Progression.powerCap(p) then return false, lv >= Progression.POWER_MAX and "max" or "locked" end
	local cost = Progression.powerCost(id, lv)
	if not cost then return false, "max" end
	if p.xp < cost then return false, "xp" end
	p.xp = p.xp - cost
	p.power[id] = lv + 1
	return true, lv + 1
end

-- how many Power Ups could be bought right now (a badge on the menu button)
function Progression.powerReady(p)
	local n, cap = 0, Progression.powerCap(p)
	for _, u in ipairs(Progression.POWER) do
		local lv = Progression.powerLevel(p, u.id)
		local c = Progression.powerCost(u.id, lv)
		if lv < cap and c and p.xp >= c then n = n + 1 end
	end
	return n
end

---------------------------------------------------------------- client <-> server actions
-- one entry point for everything a player can ask the server to do with their profile
-- returns ok, result
function Progression.act(p, action, now, rng, a, b, c, d)
	now = now or os.time()
	local day = math.floor(now / 86400)
	if action == "pull" then
		local res, why = Progression.pull(p, tonumber(a), tonumber(b), c, day, rng)
		return res ~= nil, res or why
	elseif action == "levelUp" then
		return Progression.levelUp(p, tonumber(a))
	elseif action == "evolve" then
		return Progression.evolve(p, tonumber(a))
	elseif action == "starUp" then
		return Progression.starUp(p, tonumber(a))
	elseif action == "ascend" then
		return Progression.ascend(p, tonumber(a))
	elseif action == "setTeam" then
		local idx = math.floor(tonumber(a) or 0)
		return Progression.setTeam(p, idx, b, c), idx
	elseif action == "useTeam" then
		local idx = math.floor(tonumber(a) or 0)
		if not p.teams[idx] then return false end
		p.team = idx
		return true, idx
	elseif action == "settings" then
		-- small saved preferences (battle speed, last tab...): plain keys, short values only
		if type(a) ~= "table" then return false, "settings" end
		local n = 0
		for k, v in pairs(a) do
			n = n + 1
			if n > 24 then break end
			if type(k) == "string" and #k <= 24 and (type(v) == "number" or type(v) == "boolean" or (type(v) == "string" and #v <= 40)) then
				p.settings[k] = v
			end
		end
		return true, p.settings
	elseif action == "powerUp" then
		return Progression.powerUp(p, tostring(a))
	elseif action == "buyItem" then
		return Progression.buyItem(p, a, b)
	elseif action == "useItems" then
		return Progression.useItems(p, a)
	elseif action == "best" then
		return Progression.setBest(p, a, b)
	elseif action == "saveStage" then
		return Progression.saveCustom(p, a, b)
	elseif action == "saveRogue" then
		p.rogue = Progression.cleanRogue(a)
		return true, p.rogue ~= nil
	elseif action == "claim" then
		local res, why = Progression.claim(p, a, now, day, rng, b, c, d)
		return res ~= nil, res or why
	elseif Progression.Bots and type(action) == "string" and (action:sub(1, 3) == "bot" or action:sub(1, 3) == "cup") then
		return Progression.Bots.act(p, action, now, rng, a, b, c, d)
	end
	return false, "action"
end

return Progression
