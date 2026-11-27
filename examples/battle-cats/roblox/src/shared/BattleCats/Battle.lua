--[[
Battle simulation (pure Lua, no Roblox APIs, so it can be unit-tested outside Studio).

World axis: the enemy base sits on the left (small x), the cat base on the right.
Cats walk left (dir = -1), enemies walk right (dir = +1). One call to step()
advances one 30 fps game frame. The renderer reads `battle.units`,
`battle.enemyBase`, `battle.catBase`, and drains `battle.events`.

Stat layout (generated Data modules):
  cat form   = { hp, kb, speed, atk, cooldown, range, cost, recharge, area, foreswing, traits }
  enemy .s   = { hp, kb, speed, atk, cooldown, range, money, area, foreswing }
  stage .e   = { enemyId, count(0=inf), first, respawnMin, respawnMax, baseHpTrigger%, boss, mag%, layerFront, layerBack }
]]

local Battle = {}
Battle.__index = Battle

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function levelMultiplier(level)
	-- Simplified original growth: +20% of base per level
	return 1 + 0.2 * (level - 1)
end

function Battle.new(opts)
	local cfg = opts.config
	local stage = opts.stage
	local self = setmetatable({}, Battle)
	self.cfg = cfg
	self.data = opts.data
	self.stage = stage
	self.random = opts.random or function(a, b) return math.random(a, b) end
	self.frame = 0
	self.width = stage.width
	self.units = {}
	self.nextId = 1
	self.events = {}
	self.result = nil
	self.paused = false

	self.enemyBase = { x = cfg.BASE_MARGIN, hp = stage.baseHp, maxHp = stage.baseHp }
	self.catBase = { x = stage.width - cfg.BASE_MARGIN, hp = cfg.CAT_BASE_HP, maxHp = cfg.CAT_BASE_HP }

	self.walletLevel = 1
	self.money = 0
	self.cannon = 0

	-- Lineup slots
	self.slots = {}
	for i, entry in ipairs(opts.lineup) do
		local cat = self.data.Cats[entry[1]]
		if cat then
			local formIndex = clamp(entry[2] or 1, 1, #cat.f)
			local f = cat.f[formIndex]
			local level = entry[3] or cfg.DEFAULT_CAT_LEVEL
			local recharge = math.max(cfg.RECHARGE_MIN, f[8] - cfg.RECHARGE_REDUCTION)
			self.slots[#self.slots + 1] = {
				catId = entry[1], form = formIndex, level = level,
				name = cat.n[formIndex] or cat.n[1] or ("Cat " .. entry[1]),
				cost = f[7], recharge = recharge, cooldown = 0, stats = f,
			}
		end
	end

	-- Enemy spawners
	self.spawners = {}
	for _, e in ipairs(stage.e) do
		local trig = e[6]
		local sp = {
			enemyId = e[1], remaining = (e[2] == 0) and -1 or e[2],
			first = e[3] * cfg.STAGE_TIME_SCALE,
			rmin = e[4] * cfg.STAGE_TIME_SCALE, rmax = e[5] * cfg.STAGE_TIME_SCALE,
			trigger = trig, boss = e[7] == 1, mag = e[8], layer = { e[9] or 0, e[10] or 9 },
			nextFrame = nil,
		}
		if sp.rmax < sp.rmin then sp.rmin, sp.rmax = sp.rmax, sp.rmin end
		if trig >= 100 or trig == 0 then sp.nextFrame = sp.first end
		self.spawners[#self.spawners + 1] = sp
	end
	self.maxEnemies = (stage.maxEnemies and stage.maxEnemies > 0) and stage.maxEnemies or cfg.MAX_ENEMIES_FALLBACK
	return self
end

function Battle:emit(kind, a, b)
	self.events[#self.events + 1] = { kind = kind, a = a, b = b }
end

function Battle:countSide(side)
	local n = 0
	for _, u in ipairs(self.units) do
		if u.side == side and u.state ~= "dead" then n = n + 1 end
	end
	return n
end

local function newUnit(self, side, x, stats, extra)
	local u = {
		id = self.nextId, side = side, x = x,
		dir = (side == "cat") and -1 or 1,
		hp = stats.hp, maxHp = stats.hp, kb = math.max(1, stats.kb), kbTaken = 0,
		speed = stats.speed, atk = stats.atk, range = stats.range,
		fore = math.max(1, stats.fore), cycle = math.max(stats.fore + stats.cooldown, stats.fore + 10),
		area = stats.area, state = "move", t = 0, lane = self.random(0, 100) / 100,
	}
	for k, v in pairs(extra) do u[k] = v end
	self.nextId = self.nextId + 1
	self.units[#self.units + 1] = u
	self:emit("spawn", u)
	return u
end

function Battle:spawnEnemy(sp)
	local e = self.data.Enemies[sp.enemyId]
	if not e then return end
	local s, m = e.s, sp.mag / 100
	newUnit(self, "enemy", self.enemyBase.x, {
		hp = math.max(1, math.floor(s[1] * m)), kb = s[2], speed = s[3],
		atk = math.floor(s[4] * m), cooldown = s[5], range = s[6], area = s[8] == 1, fore = s[9],
	}, { enemyId = sp.enemyId, name = e.n, traits = e.t, boss = sp.boss, money = s[7] })
	if sp.boss then
		self:emit("boss", sp.enemyId)
		for _, u in ipairs(self.units) do
			if u.side == "cat" and u.state ~= "dead" and u.x - self.enemyBase.x < self.cfg.BOSS_SHOCK_RANGE then
				self:knockback(u)
			end
		end
	end
end

function Battle:deploy(slotIndex)
	local slot = self.slots[slotIndex]
	if not slot or self.result then return false end
	if slot.cooldown > 0 or self.money < slot.cost then return false end
	if self:countSide("cat") >= self.cfg.MAX_CATS_ON_FIELD then return false end
	local f, mult = slot.stats, levelMultiplier(slot.level)
	self.money = self.money - slot.cost
	slot.cooldown = slot.recharge
	newUnit(self, "cat", self.catBase.x - self.cfg.SPAWN_OFFSET, {
		hp = math.floor(f[1] * mult), kb = f[2], speed = f[3], atk = math.floor(f[4] * mult),
		cooldown = f[5], range = f[6], area = f[9] == 1, fore = f[10],
	}, { catId = slot.catId, form = slot.form, name = slot.name, traits = f[11] })
	return true
end

function Battle:walletUpgradeCost()
	return self.cfg.WALLET.upgradeCost[self.walletLevel]
end

function Battle:upgradeWallet()
	local cost = self:walletUpgradeCost()
	if not cost or self.money < cost or self.result then return false end
	self.money = self.money - cost
	self.walletLevel = self.walletLevel + 1
	self:emit("wallet", self.walletLevel)
	return true
end

function Battle:cannonReady()
	return self.cannon >= self.cfg.CANNON_CHARGE_FRAMES
end

function Battle:fireCannon()
	if not self:cannonReady() or self.result then return false end
	self.cannon = 0
	local reach = self.catBase.x - self.cfg.CANNON_RANGE
	for _, u in ipairs(self.units) do
		if u.side == "enemy" and u.state ~= "dead" and u.x >= reach then
			self:damage(u, self.cfg.CANNON_DAMAGE, true)
		end
	end
	self:emit("cannon", reach)
	return true
end

function Battle:knockback(u)
	if u.state == "dead" then return end
	u.state = "kb"
	u.t = self.cfg.KB_FRAMES
	self:emit("kb", u)
end

function Battle:damage(u, amount, forceKb)
	if u.state == "dead" then return end
	local before = u.hp
	u.hp = u.hp - amount
	self:emit("hit", u, amount)
	if u.hp <= 0 then
		u.hp = 0
		u.state = "dead"
		u.t = self.cfg.DEATH_FRAMES
		if u.side == "enemy" and u.money then
			self.money = math.min(self.money + math.floor(u.money * self.cfg.KILL_MONEY_SCALE), self:walletMax())
		end
		self:emit("death", u)
		return
	end
	-- Knockback each time HP crosses a maxHp/kb threshold
	local step = u.maxHp / u.kb
	local crossed = math.floor((u.maxHp - u.hp) / step) > math.floor((u.maxHp - before) / step)
	if crossed or forceKb then self:knockback(u) end
end

function Battle:damageBase(base, amount, side)
	if self.result then return end
	base.hp = math.max(0, base.hp - amount)
	self:emit("basehit", side, amount)
	if base.hp <= 0 then
		self.result = (side == "enemy") and "win" or "lose"
		self:emit("result", self.result)
	end
end

function Battle:walletMax()
	return self.cfg.WALLET.maxMoney[self.walletLevel]
end

-- Targets in front of `u` within its range: returns sorted list (nearest first) and base flag
function Battle:targetsInRange(u)
	local list = {}
	local lo, hi
	if u.dir < 0 then lo, hi = u.x - u.range, u.x else lo, hi = u.x, u.x + u.range end
	for _, o in ipairs(self.units) do
		if o.side ~= u.side and o.state ~= "dead" and o.x >= lo and o.x <= hi then
			list[#list + 1] = o
		end
	end
	table.sort(list, function(a, b) return math.abs(a.x - u.x) < math.abs(b.x - u.x) end)
	local base = (u.dir < 0) and self.enemyBase or self.catBase
	local baseHit = base.x >= lo and base.x <= hi
	return list, baseHit
end

function Battle:performAttack(u)
	local targets, baseHit = self:targetsInRange(u)
	if u.area then
		for _, o in ipairs(targets) do self:damage(o, u.atk) end
		if baseHit then self:damageBase((u.side == "cat") and self.enemyBase or self.catBase, u.atk, (u.side == "cat") and "enemy" or "cat") end
	elseif targets[1] then
		self:damage(targets[1], u.atk)
	elseif baseHit then
		self:damageBase((u.side == "cat") and self.enemyBase or self.catBase, u.atk, (u.side == "cat") and "enemy" or "cat")
	end
	self:emit("attack", u)
end

function Battle:updateUnit(u)
	local cfg = self.cfg
	if u.state == "dead" then
		u.t = u.t - 1
		return
	end
	if u.state == "kb" then
		u.x = u.x - u.dir * (cfg.KB_DISTANCE / cfg.KB_FRAMES)
		u.x = clamp(u.x, self.enemyBase.x, self.catBase.x)
		u.t = u.t - 1
		if u.t <= 0 then u.state = "move"; u.t = 0 end
		return
	end
	if u.state == "attack" then
		u.t = u.t + 1
		if u.t == u.fore then self:performAttack(u) end
		if u.t >= u.cycle then u.state = "move"; u.t = 0 end
		return
	end
	-- move
	local targets, baseHit = self:targetsInRange(u)
	if targets[1] or baseHit then
		u.state = "attack"
		u.t = 0
		return
	end
	u.x = u.x + u.dir * u.speed * cfg.SPEED_SCALE
	u.x = clamp(u.x, self.enemyBase.x, self.catBase.x)
end

function Battle:step()
	if self.result or self.paused then return end
	local cfg = self.cfg
	self.frame = self.frame + 1

	self.money = math.min(self.money + cfg.WALLET.perFrame[self.walletLevel], self:walletMax())
	if self.cannon < cfg.CANNON_CHARGE_FRAMES then self.cannon = self.cannon + 1 end
	for _, s in ipairs(self.slots) do
		if s.cooldown > 0 then s.cooldown = s.cooldown - 1 end
	end

	-- Enemy spawning
	local baseHpPct = 100 * self.enemyBase.hp / self.enemyBase.maxHp
	local enemies = self:countSide("enemy")
	for _, sp in ipairs(self.spawners) do
		if sp.remaining ~= 0 then
			if not sp.nextFrame and baseHpPct <= sp.trigger then
				sp.nextFrame = self.frame + sp.first
			end
			if sp.nextFrame and self.frame >= sp.nextFrame and enemies < self.maxEnemies then
				self:spawnEnemy(sp)
				enemies = enemies + 1
				if sp.remaining > 0 then sp.remaining = sp.remaining - 1 end
				sp.nextFrame = self.frame + math.max(1, self.random(sp.rmin, sp.rmax))
			end
		end
	end

	for _, u in ipairs(self.units) do self:updateUnit(u) end

	-- Remove finished death animations
	local alive = {}
	for _, u in ipairs(self.units) do
		if u.state ~= "dead" or u.t > 0 then
			alive[#alive + 1] = u
		else
			self:emit("remove", u)
		end
	end
	self.units = alive
end

return Battle
