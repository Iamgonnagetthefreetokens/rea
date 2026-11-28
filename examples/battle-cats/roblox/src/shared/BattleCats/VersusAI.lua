--[[
Computer opponents for Cat vs Cat (pure Lua, unit-tested outside Studio).

  local ai = VersusAI.new(battle, "enemy", level, rng)   -- level 1..#VersusAI.LEVELS
  ai:step()                                              -- call once before every battle:step()
  VersusAI.lineup(level, Data, Gacha, rng) -> { {catId, form, level}, ... }

Each level is a stronger opponent:
  * better cats: the basic cats first, then Rares, Super Rares and Ubers from the game's own
    Rare Cat Capsule sets (Data/Gacha.lua),
  * higher cat levels and evolved forms,
  * quicker thinking, smarter Worker Cat upgrades and better-timed Cat Cannon shots.
]]

local VersusAI = {}
VersusAI.__index = VersusAI

-- think = frames between decisions, lv = cat level, form = highest form used,
-- pool = rarities picked from (0 basic, 2 rare, 3 super rare, 4 uber), wallet = upgrades the Worker Cat,
-- cannon = fires the Cat Cannon, save = waits to afford its best cats
VersusAI.LEVELS = {
	{ name = "Kitten",   think = 40, lv = 10, form = 1, pool = { 0 },          wallet = 0, cannon = false, save = false },
	{ name = "Alley Cat", think = 24, lv = 20, form = 2, pool = { 0, 2 },       wallet = 3, cannon = true,  save = false },
	{ name = "Fighter",  think = 15, lv = 30, form = 2, pool = { 0, 2, 3 },    wallet = 5, cannon = true,  save = true },
	{ name = "Champion", think = 9,  lv = 40, form = 3, pool = { 0, 3, 4 },    wallet = 9, cannon = true,  save = true },
	{ name = "Legend",   think = 5,  lv = 50, form = 3, pool = { 3, 4 },       wallet = 11, cannon = true,  save = true },
}

local BASIC = { 0, 1, 2, 3, 4, 5, 6, 7, 8 }

local function defaultRng(a, b) return math.random(a, b) end

-- cats of a rarity that appear in the game's capsule sets (so every one has art)
local function poolOf(rarity, Data, Gacha)
	local out, seen = {}, {}
	local key = ({ [2] = "r", [3] = "s", [4] = "u" })[rarity]
	if Gacha and key then
		for _, b in ipairs(Gacha.banners or {}) do
			for _, id in ipairs(b[key] or {}) do
				if not seen[id] and Data.Cats[id] then seen[id] = true; out[#out + 1] = id end
			end
		end
	end
	if #out == 0 then
		for id, c in pairs(Data.Cats) do
			if c.r == rarity then out[#out + 1] = id end
		end
		table.sort(out)
	end
	return out
end

function VersusAI.lineup(level, Data, Gacha, rng)
	rng = rng or defaultRng
	local L = VersusAI.LEVELS[math.max(1, math.min(level or 1, #VersusAI.LEVELS))]
	local picks, used = {}, {}
	local function add(id)
		local cat = Data.Cats[id]
		if not cat or used[id] or #picks >= 10 then return end
		used[id] = true
		picks[#picks + 1] = { id, math.min(L.form, #cat.f), L.lv }
	end
	-- a wall of cheap meat shields first (every opponent needs them), then the attackers
	add(0); add(1)
	local pools = {}
	for _, r in ipairs(L.pool) do
		pools[#pools + 1] = (r == 0) and BASIC or poolOf(r, Data, Gacha)
	end
	local guard = 0
	while #picks < 10 and guard < 400 do
		guard = guard + 1
		local pool = pools[((guard - 1) % #pools) + 1]
		if #pool > 0 then add(pool[rng(1, #pool)]) end
	end
	for _, id in ipairs(BASIC) do add(id) end
	return picks
end

function VersusAI.new(battle, side, level, rng)
	local L = VersusAI.LEVELS[math.max(1, math.min(level or 1, #VersusAI.LEVELS))]
	local self = setmetatable({ battle = battle, side = side or "enemy", L = L, level = level or 1,
		rng = rng or defaultRng, wait = L.think }, VersusAI)
	self.ctl = battle:view(self.side)
	return self
end

-- foe units close to this AI's base (for the cannon), and the strongest threat
function VersusAI:threat()
	local b, ctl = self.battle, self.ctl
	local base = ctl.catBase
	local near, hp = 0, 0
	for _, u in ipairs(b.units) do
		if u.side ~= self.side and u.state ~= "dead" and not u.dying then
			if math.abs(u.x - base.x) < b.cfg.CANNON_RANGE * 0.8 then
				near = near + 1
				hp = hp + u.hp
			end
		end
	end
	return near, hp
end

function VersusAI:step()
	local b, ctl, L = self.battle, self.ctl, self.L
	if b.result or b.paused then return end
	self.wait = self.wait - 1
	if self.wait > 0 then return end
	self.wait = L.think + self.rng(0, L.think)

	-- Cat Cannon: when several foes are pushing at the base
	if L.cannon and ctl:cannonReady() then
		local near = self:threat()
		if near >= ((self.level >= 4) and 3 or 2) then ctl:fireCannon() end
	end
	-- Worker Cat: upgrade early while the field is quiet
	local cost = ctl:walletUpgradeCost()
	if cost and ctl.walletLevel <= L.wallet and ctl.money >= cost then
		local near = self:threat()
		if near == 0 or ctl.money >= cost * 2 then
			ctl:upgradeWallet()
			return
		end
	end
	-- deploy: meat shields (the two cheapest) keep coming; the rest when affordable
	local slots = ctl.slots
	local order = {}
	for i, s in ipairs(slots) do order[#order + 1] = { i, s } end
	table.sort(order, function(x, y) return x[2].cost < y[2].cost end)
	local best = order[#order]
	for rank, o in ipairs(order) do
		local i, s = o[1], o[2]
		if s.cooldown <= 0 and ctl.money >= s.cost then
			-- smarter opponents save up for their strongest cat instead of spending everything
			local saving = L.save and best and best[2].cooldown <= 0 and rank > 2 and o ~= best
				and ctl.money < best[2].cost and self.rng(1, 100) <= 50
			if not saving then
				if ctl:deploy(i) then
					if self.level <= 2 then return end   -- weak opponents do one thing at a time
				end
			end
		end
	end
end

return VersusAI
