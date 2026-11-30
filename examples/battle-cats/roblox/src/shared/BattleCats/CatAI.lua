--[[
CatAI (v11): one computer player brain for every mode. Pure Lua (unit-tested outside Studio).

  local ai = CatAI.new(battle, side, { level = 1..6, style = "balanced", rng = fn })
  ai:step()                 -- call once before every battle:step()

It plays whichever side it is given, through battle:view(side), so the same brain is
  * the Cat vs Cat opponent (VersusAI.lua wraps it),
  * the "Cat CPU" battle item (it plays your side of a story stage),
  * both players in AI vs AI (exhibitions, the AI League and the Stage Gauntlet).

How it plays (what a good human does):
  * reads the field every few frames: how close the enemy is to its base, how strong they are,
    where its own front line is;
  * keeps cheap "meat shields" coming while there are enemies, so its attackers stay safe;
  * sends its attackers when it can afford them and SAVES for its strongest cat instead of
    wasting money on weak ones (better levels);
  * upgrades the Worker Cat when the field is quiet (how far depends on its style);
  * fires the Cat Cannon at a crowd or at a push on its base, not at a single cat;
  * panics properly: everything goes out when its base is in danger.

Levels make it think faster, make fewer mistakes and use more of these tricks.
Styles change its plan: Balanced, Rusher, Turtle, Economist, Artillery and Swarm.
]]
local CatAI = {}
CatAI.__index = CatAI

local function sibling(name)
	local ok, m = pcall(function() return require(script.Parent[name]) end)
	if ok and m then return m end
	return rawget(_G, name)
end
local Rng = sibling("Rng")

-- (tuned in v11 with round-robin AI-vs-AI matches: over-investing in the Worker Cat loses Cat vs Cat
-- battles, so the best levels upgrade it only as far as they need; deciding every frame is not better
-- than every ~10 frames - it just over-spends on shields)
-- think = frames between decisions; mistake = chance to skip a decision; save = saves for its best cat;
-- wallet = Worker Cat levels it aims for; cannon = uses the Cat Cannon; smart = reads threats / panics;
-- sloppy = chance a decision is a beginner's one (whatever cat is ready, the cannon at nothing)
CatAI.LEVELS = {
	{ name = "Kitten",    think = 40, mistake = 0.35, sloppy = 0.55, save = false, wallet = 2, cannon = false, smart = false, saveWait = 900, saveCap = 1 },
	{ name = "Alley Cat", think = 24, mistake = 0.18, sloppy = 0.3,  save = false, wallet = 3, cannon = true,  smart = false, saveWait = 900, saveCap = 1 },
	{ name = "Fighter",   think = 18, mistake = 0.1,  sloppy = 0.1,  save = true,  wallet = 8, cannon = true,  smart = true,  saveWait = 900, saveCap = 1 },
	{ name = "Champion",  think = 14, mistake = 0.05, sloppy = 0.03, save = true,  wallet = 6, cannon = true,  smart = true,  saveWait = 900, saveCap = 1 },
	{ name = "Legend",    think = 12, mistake = 0.02, sloppy = 0,    save = true,  wallet = 5, cannon = true,  smart = true,  saveWait = 900, saveCap = 1 },
	{ name = "Mythic",    think = 10, mistake = 0,    sloppy = 0,    save = true,  wallet = 4, cannon = true,  smart = true,  saveWait = 900, saveCap = 1 },
}

-- shields = meat shields it keeps on the field; walletAdd = Worker Cat levels on top of its level's;
-- push = sends attackers without waiting for a front line; hold = keeps attackers back until the enemy
-- is this close (share of the field); cannonMin = enemies in range to fire; rangeBias = prefers range
CatAI.STYLES = {
	balanced  = { name = "Balanced",  shields = 2, walletAdd = 0,  push = false, hold = nil,  cannonMin = 2, rangeBias = 0.3,
		desc = "Shields up front, attackers behind, saves for its best cats." },
	rusher    = { name = "Rusher",    shields = 1, walletAdd = -3, push = true,  hold = nil,  cannonMin = 1, rangeBias = 0,
		desc = "Spends everything at once and never stops pushing." },
	turtle    = { name = "Turtle",    shields = 3, walletAdd = 1,  push = false, hold = 0.55, cannonMin = 2, rangeBias = 0.6,
		desc = "Defends its half and counter-attacks once you are worn down." },
	economist = { name = "Economist", shields = 2, walletAdd = 3,  push = false, hold = nil,  cannonMin = 3, rangeBias = 0.3,
		desc = "Maxes the Worker Cat first, then floods the field with big cats." },
	artillery = { name = "Artillery", shields = 3, walletAdd = 0,  push = false, hold = nil,  cannonMin = 2, rangeBias = 1.2,
		desc = "A wall of shields and the longest-range cats it has." },
	swarm     = { name = "Swarm",     shields = 4, walletAdd = -1, push = true,  hold = nil,  cannonMin = 1, rangeBias = 0,
		desc = "Cheap cats, all the time. Quantity has a quality of its own." },
}
CatAI.STYLE_ORDER = { "balanced", "rusher", "turtle", "economist", "artillery", "swarm" }

local function defaultRng(a, b) return math.random(a, b) end

function CatAI.new(battle, side, opts)
	opts = opts or {}
	local level = math.max(1, math.min(math.floor(tonumber(opts.level) or 3), #CatAI.LEVELS))
	local style = CatAI.STYLES[opts.style or "balanced"] and (opts.style or "balanced") or "balanced"
	local self = setmetatable({
		battle = battle, side = side or "enemy", level = level, L = CatAI.LEVELS[level],
		styleKey = style, S = CatAI.STYLES[style], rng = opts.rng or defaultRng,
		wait = 1 + (opts.delay or 0), decisions = 0, deployed = 0,
	}, CatAI)
	if opts.tweak then
		-- tests / experiments: override level or style numbers
		local L2, S2 = {}, {}
		for k, v in pairs(self.L) do L2[k] = v end
		for k, v in pairs(self.S) do S2[k] = v end
		for k, v in pairs(opts.tweak) do
			if L2[k] ~= nil then L2[k] = v else S2[k] = v end
		end
		self.L, self.S = L2, S2
	end
	self.ctl = battle:view(self.side)
	return self
end

-- what every lineup slot is good for (recomputed each think: Roulette changes slots)
function CatAI:roles()
	local slots = self.ctl.slots
	local list, maxCost = {}, 0
	for i, s in ipairs(slots) do
		local f, m = s.stats, s.mult or 1
		local hp = f[1] * m
		local dps = f[4] * m * 30 / math.max(f[5] or 30, 10)
		if f[9] == 1 then dps = dps * 1.25 end
		local ab = type(f[12]) == "table" and f[12] or {}
		-- waves / surges hit through a wall of cheap cats (and the base behind it)
		if ab.wave or ab.surge then dps = dps * 1.3 end
		if ab.ld then dps = dps * 1.1 end
		local range = f[6] or 100
		local value = math.sqrt(math.max(1, hp) * math.max(1, dps)) * (1 + self.S.rangeBias * math.min(range, 900) / 900)
		list[#list + 1] = { i = i, s = s, hp = hp, dps = dps, range = range, cost = s.cost, value = value }
		if s.cost > maxCost then maxCost = s.cost end
	end
	-- meat shields: the cheapest cats with the best health for their price
	local byCost = {}
	for _, r in ipairs(list) do byCost[#byCost + 1] = r end
	table.sort(byCost, function(a, b)
		if a.cost ~= b.cost then return a.cost < b.cost end
		return a.i < b.i
	end)
	local want = self.S.shields
	for k, r in ipairs(byCost) do
		if k <= want and r.cost <= math.max(450, maxCost * 0.2) then r.shield = true end
	end
	table.sort(list, function(a, b)
		if a.value ~= b.value then return a.value > b.value end
		return a.i < b.i
	end)
	return list
end

-- the field from this player's point of view
function CatAI:read()
	local b, ctl = self.battle, self.ctl
	local myBase, foeBase = ctl.catBase, ctl.enemyBase
	local length = math.max(1, math.abs(foeBase.x - myBase.x))
	local info = { length = length, foes = 0, near = 0, nearHp = 0, cannonNear = 0, mine = 0, myShields = 0,
		foeFront = 1, myFront = 0, bossNear = false, foeHp = 0, myHp = 0, byCat = {} }
	local cannonRange = b.cfg.CANNON_RANGE or 1600
	for _, u in ipairs(b.units) do
		if u.state ~= "dead" and not u.dying and u.state ~= "revive" then
			local d = math.abs(u.x - myBase.x) / length        -- 0 = at my base, 1 = at theirs
			if u.side == self.side then
				info.mine = info.mine + 1
				if u.catId then info.byCat[u.catId] = (info.byCat[u.catId] or 0) + 1 end
				info.myHp = info.myHp + u.hp
				if d > info.myFront then info.myFront = d end
			else
				info.foes = info.foes + 1
				info.foeHp = info.foeHp + u.hp
				if d < info.foeFront then info.foeFront = d end
				if d < 0.45 then info.near = info.near + 1; info.nearHp = info.nearHp + u.hp end
				if math.abs(u.x - myBase.x) <= cannonRange * 0.9 then
					info.cannonNear = info.cannonNear + 1
					if u.boss or u.hp > 20000 then info.bossNear = true end
				end
			end
		end
	end
	info.myBaseShare = myBase.hp / math.max(1, myBase.maxHp)
	info.foeBaseShare = foeBase.hp / math.max(1, foeBase.maxHp)
	return info
end

function CatAI:mistake()
	local p = self.L.mistake
	return p > 0 and self.rng(1, 1000) <= p * 1000
end

function CatAI:tryDeploy(r)
	if r.s.cooldown > 0 or self.ctl.money < r.s.cost then return false end
	if self.ctl:deploy(r.i) then
		self.deployed = self.deployed + 1
		return true
	end
	return false
end

function CatAI:step()
	local b, ctl, L, S = self.battle, self.ctl, self.L, self.S
	if b.result or b.paused then return end
	self.wait = self.wait - 1
	if self.wait > 0 then return end
	self.wait = L.think + self.rng(0, math.max(1, math.floor(L.think / 2)))
	self.decisions = self.decisions + 1
	if self:mistake() then return end
	-- beginner moves: send whatever is ready (often the wrong cat at the wrong time), waste the cannon
	local sl = self.L.sloppy or 0
	if sl > 0 and self.rng(1, 1000) <= sl * 1000 then
		local ready = {}
		for i, s in ipairs(ctl.slots) do
			if s.cooldown <= 0 and ctl.money >= s.cost then ready[#ready + 1] = i end
		end
		if #ready > 0 then
			if ctl:deploy(ready[self.rng(1, #ready)]) then self.deployed = self.deployed + 1 end
		elseif L.cannon and ctl:cannonReady() and self.rng(1, 3) == 1 then
			ctl:fireCannon()
		end
		return
	end

	local info = self:read()
	local roles = self:roles()
	-- (v12: trained CPUs tune how early they panic - their Caution)
	local dFront, dShare = S.dangerFront or 0.28, S.dangerShare or 0.6
	local danger = L.smart and info.foes > 0 and (info.foeFront < dFront or (info.myBaseShare < dShare and info.foeFront < dFront + 0.17))

	-- 1) Cat Cannon: a crowd near the base, a boss pushing, or (smart) a big wave in range
	if L.cannon and ctl:cannonReady() then
		local need = S.cannonMin
		if (info.cannonNear >= need) or (L.smart and info.bossNear) or (danger and info.cannonNear >= 1) then
			ctl:fireCannon()
		end
	end

	-- 2) Worker Cat: when the field is quiet enough
	local cost = ctl:walletUpgradeCost()
	local cap = math.max(1, L.wallet + S.walletAdd)
	-- later in a long battle, room for the big cats
	if L.lateWallet and (b.frame or 0) >= (L.lateAt or 3600) then cap = cap + L.lateWallet end
	if cost and ctl.walletLevel < cap and ctl.money >= cost and not danger then
		local cheapest = math.huge
		for _, r in ipairs(roles) do if r.shield and r.cost < cheapest then cheapest = r.cost end end
		local quiet = info.near == 0 or self.styleKey == "economist" or S.greedy
		if quiet or ctl.money >= cost + (cheapest < math.huge and cheapest or 0) then
			if ctl:upgradeWallet() and self.level <= 2 then return end
		end
	end

	-- 3) panic: everything that can go, goes (best first)
	if danger then
		for _, r in ipairs(roles) do self:tryDeploy(r) end
		return
	end

	-- the best attacker it could ever afford with this wallet, and whether to save for it
	local walletMax = ctl:walletMax()
	local overflow = ctl.money >= walletMax * 0.92
	local income = math.max(0.5, (b.cfg.WALLET.perFrame[ctl.walletLevel] or 1) * ((b.rules and b.rules.income) or 1))
	local best, second
	for _, r in ipairs(roles) do
		if not r.shield and r.s.cooldown <= 0 and r.cost <= walletMax then
			if not best then best = r elseif not second then second = r end
		end
	end
	local saving = false
	if L.save and best and ctl.money < best.cost and not overflow and ctl.money < walletMax * L.saveCap then
		local wait = (best.cost - ctl.money) / income
		-- worth waiting for: much stronger than the next best thing, and not too long
		local gap = second and best.value / math.max(1, second.value) or 2
		-- (only with a front line to hold the enemy meanwhile, and nobody near the base)
		saving = wait <= L.saveWait and gap >= 1.4 and info.near == 0 and (info.mine >= 3 or info.foes == 0)
	end

	-- 4) meat shields while there are enemies (or to lead a push); fewer while saving up
	-- (a wall of shields that never dies only clogs the field, so smart players cap it and keep
	-- room for attackers: the field holds at most MAX_CATS_ON_FIELD of a side's units)
	local wantShields = info.foes > 0 or S.push or info.mine == 0
	if saving and info.near == 0 and info.mine > 0 then wantShields = false end
	if wantShields then
		local alive = 0
		for _, r in ipairs(roles) do
			if r.shield then alive = alive + (info.byCat[r.s.catId] or 0) end
		end
		local maxField = b.cfg.MAX_CATS_ON_FIELD or 50
		local limit = L.smart and math.min(S.shields * 3, math.floor(maxField * 0.35)) or math.min(S.shields * 5, maxField)
		if saving then limit = math.min(limit, S.shields + 1) end
		for _, r in ipairs(roles) do
			if r.shield and alive < limit and (not L.smart or info.mine < maxField - 6) then
				if self:tryDeploy(r) then
					alive = alive + 1
					if self.level <= 1 then return end
				end
			end
		end
	end

	-- 5) attackers. Turtles wait until the enemy comes close (or is beaten down)
	if S.hold and info.foes > 0 and info.foeFront > S.hold and info.foeBaseShare > 0.5 and info.mine > 0 and not overflow then
		return
	end
	-- wait for a meat shield that is about to come back before sending attackers into enemies
	if info.mine == 0 and info.foes > 0 and not S.push and not overflow and info.foeFront < 0.6 then
		for _, r in ipairs(roles) do
			if r.shield and r.s.cooldown > 0 and r.s.cooldown < 45 then return end
		end
	end
	if best and ctl.money >= best.cost then
		if self:tryDeploy(best) and self.level <= 2 then return end
	end
	-- while saving, only cats that are about as good for their price as the one it saves for
	local bestRate = best and best.value / math.max(1, best.cost) or 0
	for _, r in ipairs(roles) do
		if not r.shield and r.s.cooldown <= 0 and ctl.money >= r.s.cost then
			local efficient = r.value / math.max(1, r.cost) >= bestRate * 0.8
			if not saving or efficient then
				if self:tryDeploy(r) and self.level <= 2 then return end
			end
		end
	end
end

---------------------------------------------------------------- lineups
-- cats that appear in the game's capsule sets (all have art), by rarity 0..5
local poolCache = setmetatable({}, { __mode = "k" })
function CatAI.pools(Data, Gacha)
	local key = Gacha or Data
	if poolCache[key] then return poolCache[key] end
	local out, seen = { [0] = { 0, 1, 2, 3, 4, 5, 6, 7, 8 }, [1] = {}, [2] = {}, [3] = {}, [4] = {}, [5] = {} }
	local KEYS = { r = 2, s = 3, u = 4, l = 5 }
	seen = {}
	for _, b in ipairs((Gacha and Gacha.banners) or {}) do
		for k, rar in pairs(KEYS) do
			for _, id in ipairs(b[k] or {}) do
				if not seen[id] and Data.Cats[id] then seen[id] = true; table.insert(out[rar], id) end
			end
		end
	end
	if #out[2] == 0 then
		for id, c in pairs(Data.Cats) do
			if c.r and c.r >= 2 and c.r <= 5 then table.insert(out[c.r], id) end
		end
	end
	for r = 1, 5 do table.sort(out[r]) end
	poolCache[key] = out
	return out
end

local function formUpTo(cat, f) return math.max(1, math.min(f, #cat.f)) end

-- a random lineup for an AI: shields first, then attackers from its pools (rarity weights),
-- shaped by its style (cheap cats for Swarm / Rusher, range for Artillery)
-- spec = { level = 1..6, style = key, rng = fn, catLevel = n, form = n, pool = { rarities } }
CatAI.LINEUP_SPEC = {
	{ catLevel = 10, form = 1, pool = { [0] = 10 } },
	{ catLevel = 20, form = 2, pool = { [0] = 5, [2] = 5 } },
	{ catLevel = 30, form = 2, pool = { [0] = 2, [2] = 4, [3] = 4 } },
	{ catLevel = 40, form = 3, pool = { [2] = 2, [3] = 4, [4] = 4 } },
	{ catLevel = 50, form = 3, pool = { [3] = 3, [4] = 6, [5] = 1 } },
	{ catLevel = 60, form = 3, pool = { [3] = 1, [4] = 7, [5] = 2 } },
}

function CatAI.lineup(Data, Gacha, spec)
	spec = spec or {}
	local rng = spec.rng or defaultRng
	local lvl = math.max(1, math.min(math.floor(tonumber(spec.level) or 3), #CatAI.LINEUP_SPEC))
	local base = CatAI.LINEUP_SPEC[lvl]
	local catLevel = spec.catLevel or base.catLevel
	local form = spec.form or base.form
	local style = CatAI.STYLES[spec.style or "balanced"] or CatAI.STYLES.balanced
	local P = CatAI.pools(Data, Gacha)
	local out, used = {}, {}
	local function stats(id)
		local cat = Data.Cats[id]
		if not cat then return nil end
		local f = formUpTo(cat, form)
		return cat.f[f], f, cat
	end
	local function add(id)
		if used[id] or #out >= 10 then return false end
		local st, f, cat = stats(id)
		if not st then return false end
		local maxLv = ((cat.ml and cat.ml > 0) and cat.ml or 50) + (cat.mp or 0)
		used[id] = true
		out[#out + 1] = { id, f, math.max(1, math.min(catLevel, maxLv)) }
		return true
	end
	-- shields: cheap cats (basic Cat / Tank Cat for weak AIs, cheap Rares and Supers for strong ones)
	local cheap = {}
	for r = 0, (lvl >= 3) and 3 or 0 do
		for _, id in ipairs(P[r]) do
			local st = stats(id)
			-- (a shield has to come back quickly: long recharges make useless walls)
			if st and st[7] <= 300 and st[1] > 0 and (st[8] or 0) <= 500 then cheap[#cheap + 1] = id end
		end
	end
	Rng.shuffle(cheap, rng)
	table.sort(cheap, function(a, b)
		local sa, sb = stats(a), stats(b)
		-- best health per cost first, with a little luck so lineups differ
		return sa[1] / math.max(sa[7], 1) > sb[1] / math.max(sb[7], 1)
	end)
	local shieldCount = math.min(style.shields, 4)
	local top = {}
	for k = 1, math.min(#cheap, shieldCount + 3) do top[k] = cheap[k] end
	Rng.shuffle(top, rng)
	for k = 1, math.min(shieldCount, #top) do add(top[k]) end
	-- what a deck needs besides shields: no near-useless cats, a few quick cats, not too many slow ones
	local long, quick = 0, 0
	local function junk(st)
		local dps = (st[4] or 0) * 30 / math.max(st[5] or 30, 10)
		return (st[4] or 0) < 30 or dps * 40 < (st[1] or 0) * 0.05 and (st[4] or 0) < 300
	end
	-- attackers by rarity weight
	local weights, total = {}, 0
	for r = 0, 5 do
		local w = base.pool[r]
		if w and #P[r] > 0 then weights[#weights + 1] = { r, w }; total = total + w end
	end
	local guard = 0
	while #out < 10 and guard < 400 and total > 0 do
		guard = guard + 1
		local x, acc, rar = rng(1, total), 0, weights[1][1]
		for _, w in ipairs(weights) do
			acc = acc + w[2]
			if x <= acc then rar = w[1]; break end
		end
		local list = P[rar]
		local id = list[rng(1, #list)]
		local st = stats(id)
		local ok = st ~= nil
		if ok and (spec.style == "swarm" or spec.style == "rusher") and st[7] > 2400 and guard < 300 then ok = false end
		if ok and spec.style == "artillery" and st[6] < 350 and guard < 250 and rng(1, 3) > 1 then ok = false end
		if ok and guard < 350 then
			local slow = (st[8] or 0) > 3000
			local isQuick = (st[8] or 0) <= 1500 and st[7] <= 1500
			if junk(st) then ok = false
			elseif slow and long >= 3 then ok = false
			elseif #out >= 8 and quick < 2 and not isQuick then ok = false end
		end
		if ok and add(id) then
			if (st[8] or 0) > 3000 then long = long + 1 end
			if (st[8] or 0) <= 1500 and st[7] <= 1500 then quick = quick + 1 end
		end
	end
	return out
end

---------------------------------------------------------------- AI players (AI League, Stage Gauntlet)
local FIRST = { "Sir", "Lady", "Captain", "Doctor", "Professor", "Baron", "Agent", "Little", "Big", "Mega",
	"Turbo", "Lucky", "Sneaky", "Grumpy", "Sleepy", "Fluffy", "Iron", "Golden", "Shadow", "Cosmic" }
local SECOND = { "Whiskers", "Mittens", "Paws", "Biscuit", "Noodle", "Tofu", "Pudding", "Mochi", "Nyanko", "Tabby",
	"Socks", "Pickles", "Waffles", "Sushi", "Pepper", "Nugget", "Ziggy", "Momo", "Taco", "Bean" }

-- n AI players from a seed: names, styles, levels and lineups (the same seed gives the same players)
function CatAI.players(n, seed, Data, Gacha, opts)
	opts = opts or {}
	local r = Rng.new(Rng.derive(seed or 1, 77))
	local out, names = {}, {}
	local minL, maxL = opts.minLevel or 1, opts.maxLevel or #CatAI.LEVELS
	for i = 1, n do
		local name
		for _ = 1, 20 do
			name = FIRST[r(1, #FIRST)] .. " " .. SECOND[r(1, #SECOND)]
			if not names[name] then break end
		end
		if names[name] then name = name .. " " .. i end
		names[name] = true
		local style = CatAI.STYLE_ORDER[r(1, #CatAI.STYLE_ORDER)]
		local level = r(minL, maxL)
		local lineupSeed = r(1, 2147483646)
		out[i] = { id = i, name = name, style = style, level = level, seed = lineupSeed,
			lineup = CatAI.lineup(Data, Gacha, { level = level, style = style, rng = Rng.new(lineupSeed) }) }
	end
	return out
end

function CatAI.describe(pl)
	local L = CatAI.LEVELS[pl.level] or CatAI.LEVELS[1]
	local S = CatAI.STYLES[pl.style] or CatAI.STYLES.balanced
	return L.name .. " " .. S.name
end

return CatAI
