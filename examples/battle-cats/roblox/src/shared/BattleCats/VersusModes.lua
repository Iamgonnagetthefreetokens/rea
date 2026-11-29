--[[
Cat vs Cat game modes (pure Lua; used by the server, every client and the tests).

Every mode turns a seed and the two players' own lineups into the actual match:

  local m = VersusModes.build(key, seed, lineupA, lineupB, Data, Gacha, Config)
  m.cat, m.enemy     the lineups ({ {catId, form, level}, ... }) of the "cat" and "enemy" side
  m.rules            Battle rules (money, recharge, roulette, ...; see Battle.new)
  m.baseHp           both bases' health
  m.pulls            { cat = { {id, rarity}, ... }, enemy = ... } for modes that roll capsules (shown before the fight)
  m.banner           the capsule banner's name, if any
  m.preload          extra { {catId, form} } whose art is needed (Roulette)

Everything is decided by the seed, so the server and both players build exactly the same match.
]]

local VersusModes = {}

local BASE_HP = 60000

VersusModes.LIST = {
	{ key = "classic", name = "Classic", color = { 255, 214, 90 }, team = true,
		desc = "Your own team, levels, stars and forms against theirs. The original Cat vs Cat." },
	{ key = "gacha", name = "Gacha Battle", color = { 255, 150, 200 }, reveal = true,
		desc = "A random real capsule set, 10 rolls each at Battle Capsule rates (40% Rare, 38% Super Rare, 20% Uber, 2% Legend). Your pulls are your lineup (Lv 30)." },
	{ key = "uberfest", name = "Uber Fest", color = { 255, 120, 90 }, reveal = true,
		desc = "10 random Uber and Legend Rare cats each, at Lv 50 in their strongest form. Pure chaos." },
	{ key = "mirror", name = "Mirror Match", color = { 150, 220, 255 }, reveal = true,
		desc = "Both players get the SAME 10 random cats. No luck, just skill." },
	{ key = "roulette", name = "Roulette", color = { 180, 255, 150 },
		desc = "Every time you send out a cat, its slot spins into a random new cat. Adapt or lose!" },
	{ key = "rush", name = "Fever Rush", color = { 255, 90, 60 }, team = true,
		desc = "Triple money, half recharge, a fast Cat Cannon and smaller bases. 2 minutes of madness." },
	{ key = "glass", name = "Glass Cannon", color = { 210, 190, 255 }, team = true,
		desc = "Every unit has a third of its health and double damage. One mistake and it's over." },
	{ key = "budget", name = "Penny Pinchers", color = { 200, 200, 160 },
		desc = "10 random cheap cats each (600 money or less), at Lv 40. Half income, so spend wisely." },
}

-- Gacha Battle's capsule (per 10000): far more Super Rares and Ubers than a normal capsule
VersusModes.BATTLE_RATES = { r = 4000, s = 3800, u = 2000, l = 200 }

VersusModes.BY_KEY = {}
for i, m in ipairs(VersusModes.LIST) do
	m.index = i
	VersusModes.BY_KEY[m.key] = m
end

-- the shared seeded generator (Rng.lua, v11). Every stream gets its own, well mixed seed: before v11
-- the streams started at seed * 11 + 1 / seed * 13 + 2 of a bare Park-Miller generator, whose first
-- numbers for related seeds are related too, so matches looked alike.
local function sibling(name)
	local ok, m = pcall(function() return require(script.Parent[name]) end)
	if ok and m then return m end
	return rawget(_G, name)
end
local Rng = sibling("Rng")
local function rng(seed, salt)
	return Rng.new(Rng.derive(seed or 1, salt or 0))
end

-- the cats that appear in the game's capsule sets, by rarity (so every one has art); sorted for determinism
local poolCache = setmetatable({}, { __mode = "k" })
local function pools(Data, Gacha)
	if Gacha and poolCache[Gacha] then return poolCache[Gacha] end
	local out = { r = {}, s = {}, u = {}, l = {} }
	local seen = {}
	for _, b in ipairs((Gacha and Gacha.banners) or {}) do
		for _, key in ipairs({ "r", "s", "u", "l" }) do
			for _, id in ipairs(b[key] or {}) do
				if Data.Cats[id] and not seen[id] then
					seen[id] = true
					table.insert(out[key], id)
				end
			end
		end
	end
	if #out.r == 0 then
		for id, c in pairs(Data.Cats) do
			local key = ({ [2] = "r", [3] = "s", [4] = "u", [5] = "l" })[c.r]
			if key then table.insert(out[key], id) end
		end
	end
	for _, list in pairs(out) do table.sort(list) end
	if Gacha then poolCache[Gacha] = out end
	return out
end

local function formUpTo(Data, id, f)
	local cat = Data.Cats[id]
	return math.max(1, math.min(f, cat and #cat.f or 1))
end

-- roll one capsule from a banner with the game's rates
local function rollBanner(r, banner, rates)
	local roll = r(1, 10000)
	local order = { { "l", rates.l or 0 }, { "u", rates.u or 0 }, { "s", rates.s or 0 }, { "r", rates.r or 0 } }
	local acc = 0
	for _, o in ipairs(order) do
		acc = acc + o[2]
		local list = banner[o[1]]
		if roll <= acc and list and #list > 0 then return list[r(1, #list)], o[1] end
	end
	for _, key in ipairs({ "r", "s", "u", "l" }) do
		local list = banner[key]
		if list and #list > 0 then return list[r(1, #list)], key end
	end
	return nil
end

-- 10 different cats from `pick()` (gives id, rarity); falls back to anything when it keeps repeating
local function tenOf(pick, Data, form, level)
	local lineup, pulls, used = {}, {}, {}
	local guard = 0
	while #lineup < 10 and guard < 300 do
		guard = guard + 1
		local id, rar = pick()
		if id and Data.Cats[id] and (not used[id] or guard > 200) then
			used[id] = true
			lineup[#lineup + 1] = { id, formUpTo(Data, id, form), level }
			pulls[#pulls + 1] = { id, rar or "r" }
		end
	end
	return lineup, pulls
end

local function weightedPicker(r, P, weights)
	return function()
		local total = 0
		for _, w in ipairs(weights) do if #P[w[1]] > 0 then total = total + w[2] end end
		local x, acc = r(1, math.max(1, total)), 0
		for _, w in ipairs(weights) do
			local list = P[w[1]]
			if #list > 0 then
				acc = acc + w[2]
				if x <= acc then return list[r(1, #list)], w[1] end
			end
		end
		return nil
	end
end

local function copyLineup(l)
	local out = {}
	for i, e in ipairs(l or {}) do out[i] = { e[1], e[2], e[3], e[4] } end
	return out
end

function VersusModes.build(key, seed, lineupA, lineupB, Data, Gacha, Config)
	local mode = VersusModes.BY_KEY[key] or VersusModes.BY_KEY.classic
	local r = rng(seed, 100 + mode.index)
	local P = pools(Data, Gacha)
	local m = { key = mode.key, name = mode.name, rules = {}, baseHp = BASE_HP, cat = copyLineup(lineupA), enemy = copyLineup(lineupB) }

	if mode.key == "gacha" then
		local banners = (Gacha and Gacha.banners) or {}
		local banner = banners[r(1, math.max(1, #banners))]
		if banner then
			-- the Battle Capsule: boosted rates, so a lineup isn't seven of the same 25 Rare cats
			-- (every Rare Cat Capsule shares one Rare / Super Rare pool; the Ubers are what differ)
			local rates = VersusModes.BATTLE_RATES
			if #(banner.l or {}) == 0 then rates = { r = rates.r, s = rates.s, u = rates.u + rates.l, l = 0 } end
			m.banner = banner.n
			m.rates = rates
			local ra, rb = rng(seed, 201), rng(seed, 202)
			local pa, pb
			m.cat, pa = tenOf(function() return rollBanner(ra, banner, rates) end, Data, 2, 30)
			m.enemy, pb = tenOf(function() return rollBanner(rb, banner, rates) end, Data, 2, 30)
			m.pulls = { cat = pa, enemy = pb }
		end
	elseif mode.key == "uberfest" then
		local pick = weightedPicker(r, P, { { "u", 92 }, { "l", 8 } })
		local pa, pb
		m.cat, pa = tenOf(pick, Data, 3, 50)
		m.enemy, pb = tenOf(pick, Data, 3, 50)
		m.pulls = { cat = pa, enemy = pb }
	elseif mode.key == "mirror" then
		local pick = weightedPicker(r, P, { { "r", 45 }, { "s", 35 }, { "u", 20 } })
		local pulls
		m.cat, pulls = tenOf(pick, Data, 2, 30)
		m.enemy = copyLineup(m.cat)
		m.pulls = { cat = pulls, enemy = pulls }
	elseif mode.key == "roulette" then
		-- one shared pool of 24 cats; both lineups start as 10 random picks from it
		local pick = weightedPicker(r, P, { { "r", 45 }, { "s", 35 }, { "u", 20 } })
		local poolLineup = {}
		local used = {}
		local guard = 0
		while #poolLineup < 24 and guard < 400 do
			guard = guard + 1
			local id = pick()
			if id and not used[id] then used[id] = true; poolLineup[#poolLineup + 1] = id end
		end
		-- 10 different cats from the pool for each side
		local function ten()
			local ids = {}
			for i, id in ipairs(poolLineup) do ids[i] = id end
			Rng.shuffle(ids, r)
			local out = {}
			for i = 1, math.min(10, #ids) do out[i] = { ids[i], formUpTo(Data, ids[i], 2), 30 } end
			return out
		end
		m.cat, m.enemy = ten(), ten()
		m.rules.roulette = { cat = poolLineup, enemy = poolLineup, level = 30, form = 2 }
		m.preload = {}
		for _, id in ipairs(poolLineup) do m.preload[#m.preload + 1] = { id, formUpTo(Data, id, 2) } end
	elseif mode.key == "rush" then
		m.rules = { income = 3, recharge = 0.5, cannonCharge = 0.4, startMoney = 500, timeLimit = 30 * 60 * 2 }
		m.baseHp = 30000
	elseif mode.key == "glass" then
		m.rules = { hpMult = 1 / 3, atkMult = 2 }
	elseif mode.key == "budget" then
		local cheap = { r = {}, s = {}, u = {}, l = {} }
		local function isCheap(id)
			local cat = Data.Cats[id]
			local f = cat and cat.f[formUpTo(Data, id, 2)]
			return f ~= nil and f[7] <= 600
		end
		for _, k in ipairs({ "r", "s", "u" }) do
			for _, id in ipairs(P[k]) do
				if isCheap(id) then table.insert(cheap[k], id) end
			end
		end
		-- the basic cats (Cat, Tank, Axe, Gross, Cow, Bird, Fish, Lizard, Titan) that are cheap enough
		for id = 0, 8 do
			if isCheap(id) then table.insert(cheap.r, id) end
		end
		local pick = weightedPicker(r, cheap, { { "r", 50 }, { "s", 35 }, { "u", 15 } })
		local pa, pb
		m.cat, pa = tenOf(pick, Data, 2, 40)
		m.enemy, pb = tenOf(pick, Data, 2, 40)
		m.pulls = { cat = pa, enemy = pb }
		m.rules = { income = 0.5 }
	end
	if #m.cat == 0 or #m.enemy == 0 then
		local fallback = {}
		for i, e in ipairs(Config.DEFAULT_LINEUP) do fallback[i] = { e[1], e[2], Config.DEFAULT_CAT_LEVEL } end
		if #m.cat == 0 then m.cat = copyLineup(fallback) end
		if #m.enemy == 0 then m.enemy = copyLineup(fallback) end
	end
	return m
end

VersusModes.RARITY_NAMES = { r = "Rare", s = "Super Rare", u = "Uber", l = "Legend" }
VersusModes.RARITY_COLORS = { r = { 200, 200, 210 }, s = { 255, 210, 90 }, u = { 255, 110, 200 }, l = { 120, 230, 255 } }

return VersusModes
