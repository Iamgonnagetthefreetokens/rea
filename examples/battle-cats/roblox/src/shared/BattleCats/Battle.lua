--[[
Battle simulation (pure Lua, no Roblox APIs, so it can be unit-tested outside Studio).

World axis: the enemy base sits on the left (small x), the cat base on the right.
Cats walk left (dir = -1), enemies walk right (dir = +1). Positions follow the
original (BCU StageBasis): enemy base at 800, cat base at stage length - 800,
enemies appear at 700 and cats at length - 700. A unit's x is its FRONT edge,
and attack ranges are measured from it. One call to step()
advances one 30 fps game frame. The renderer reads `battle.units`,
`battle.effects`, `battle.enemyBase`, `battle.catBase`, and drains `battle.events`.

Stat layout (generated Data modules, see bc_roblox.py):
  cat form = { hp, kb, speed, atk, tba, range, cost, recharge, area, pre, targetTraits, abilities|false, animLen, soul }
  enemy    = { n = name, s = { hp, kb, speed, atk, tba, range, money, area, pre }, t = traits, ab = abilities|false, al = animLen, d = soul (-1 none) }
  stage .e = { enemyId, count(0=inf), first, respawnMin, respawnMax, baseHpTrigger%, boss, mag%, layerFront, layerBack }

Abilities follow the original game / BCU rules:
  trait-based (need the target to have one of the cat's traits, and are disabled by curse):
    strong (x1.5 dealt, x0.5 taken), massive (x3), insane (x5), resist (x0.25 taken), tough (x1/6 taken),
    only (attacks only those traits), kb / freeze / slow / weaken procs
  always: crit (x2, pierces metal), savage, wave / mini wave, surge / mini surge, long distance,
    multi-hit, base destroyer (x4 to bases), barrier breaker, zombie/witch/eva killer, metal body,
    bounty (x2 money), survive, strengthen, dodge, immunities
  enemies: barrier, burrow, revive, warp, curse, toxic, plus all of the above procs

Cat vs Cat (opts.enemyLineup): the enemy side is a second player with its own lineup of cats,
wallet, Worker Cat and Cat Cannon (`battle.foe`). Every player action takes a side:
deploy(slot, side), upgradeWallet(side), fireCannon(side), with side = "cat" (default) or "enemy".
battle:view("enemy") gives the enemy player's view (its money / slots / bases / result).
The simulation only uses opts.random, so two copies fed the same seed and inputs stay identical
(the multiplayer mode relies on that).
]]

local Battle = {}
Battle.__index = Battle

local WAVE_REACH = 332.5    -- first wave segment, then +200 per level
local WAVE_STEP = 200
local WAVE_WIDTH = 400
local SURGE_WIDTH = 250
local SURGE_TICK = 20
local EFFECT_FRAMES = 18

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function toSet(list)
	local s = {}
	if list then for _, v in ipairs(list) do s[v] = true end end
	return s
end

-- Level multiplier from the unit's growth table (unitlevel.csv: % of base per level, in blocks of 10)
function Battle.levelMultiplier(growth, level)
	local m = 1
	for l = 1, (level or 1) - 1 do
		local g = growth and growth[math.floor((l - 1) / 10) + 1] or 20
		m = m + (g or 20) / 100
	end
	return m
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
	self.effects = {}
	self.nextId = 1
	self.events = {}
	self.result = nil
	self.paused = false
	--[[ rules (optional; game modes and the sandbox). All deterministic, so online matches stay in sync.
	  income        money per frame x this            startMoney   money at the start (both sides)
	  walletStart   starting Worker Cat level         recharge     recharge times x this
	  cannonCharge  Cat Cannon charge time x this     hpMult / atkMult   every unit's HP / damage x this
	  timeLimit     frames (Cat vs Cat); false = no limit
	  roulette      { cat = {ids}, enemy = {ids}, level, form }: a slot turns into a random cat
	                from its side's pool every time it is used
	  sandbox switches (can be changed during the battle):
	  freeMoney     wallets stay full                 instantRecharge  no recharge time
	  godBases      bases take no damage
	  protectEnemyBase  only the enemy base takes no damage (Boss Rush: the bosses are the goal)
	  power         the player's Power Ups and Treasures (Progression.power): only the "cat" side gets them
	                { income, wallet, cannon (damage), charge (time), recharge, kill (money) } multipliers
	]]
	self.rules = opts.rules or {}
	local rules = self.rules
	self.power = type(rules.power) == "table" and rules.power or {}
	--[[ v11: Cat Combos (Combos.lua) for each side: opts.combos = { cat = fx, enemy = fx }, or rules.combos
	  (Cat vs Cat sends them inside the rules so both players' games agree) ]]
	-- with Battle.Combos set (the game does it at start; tests don't), every battle works out both lineups' combos
	local combos = opts.combos or rules.combos
	self.comboList = { cat = {}, enemy = {} }
	if not combos and Battle.Combos and not rules.noCombos then
		self.comboList.cat = Battle.Combos.active(opts.lineup)
		if opts.enemyLineup then self.comboList.enemy = Battle.Combos.active(opts.enemyLineup) end
		combos = { cat = Battle.Combos.effects(self.comboList.cat), enemy = Battle.Combos.effects(self.comboList.enemy) }
	end
	combos = combos or {}
	self.combo = { cat = combos.cat or {}, enemy = combos.enemy or {} }
	local cfx, efx = self.combo.cat, self.combo.enemy
	self.cannonFrames = math.max(1, math.floor(cfg.CANNON_CHARGE_FRAMES * (rules.cannonCharge or 1)))
	self.catCannonFrames = math.max(1, math.floor(self.cannonFrames * (self.power.charge or 1) * (1 - (cfx.cannonSpeed or 0) / 100)))
	self.foeCannonFrames = math.max(1, math.floor(self.cannonFrames * (1 - (efx.cannonSpeed or 0) / 100)))

	self.enemyBase = { x = cfg.BASE_MARGIN, hp = stage.baseHp, maxHp = stage.baseHp }
	local catHp = math.floor((opts.catBaseHp or cfg.CAT_BASE_HP) * (1 + (cfx.baseHp or 0) / 100))
	self.catBase = { x = stage.width - cfg.BASE_MARGIN, hp = catHp, maxHp = catHp }
	-- spawn points (and the movement limits): just behind each base
	self.enemySpawnX = cfg.BASE_MARGIN - cfg.SPAWN_BEHIND_BASE
	self.catSpawnX = stage.width - cfg.BASE_MARGIN + cfg.SPAWN_BEHIND_BASE

	self.killValue = { cat = 0, enemy = 0 }
	local maxWallet = #cfg.WALLET.maxMoney
	self.walletLevel = math.min(maxWallet, (rules.walletStart or 1) + (cfx.walletStart or 0) + ((rules.richCat and 2) or 0))
	self.cannon = math.floor(self.catCannonFrames * math.min(100, cfx.cannonStart or 0) / 100)

	-- Lineup slots: { catId, formIndex, level }
	self.slots = Battle.buildSlots(self, opts.lineup, self.power.recharge, "cat")
	-- Cat vs Cat: the enemy side is another player with cats
	if opts.enemyLineup then
		self.versus = true
		self.foe = { walletLevel = math.min(maxWallet, (rules.walletStart or 1) + (efx.walletStart or 0)),
			money = (rules.startMoney or 0) + (efx.startMoney or 0),
			cannon = math.floor(self.foeCannonFrames * math.min(100, efx.cannonStart or 0) / 100),
			slots = Battle.buildSlots(self, opts.enemyLineup, nil, "enemy") }
		local hp = math.floor((opts.enemyBaseHp or self.catBase.maxHp) * (1 + (efx.baseHp or 0) / 100))
		self.enemyBase.hp, self.enemyBase.maxHp = hp, hp
		self.foe.money = math.min(self.foe.money, self:walletMax("enemy"))
	end
	self.money = math.min((rules.startMoney or 0) + (cfx.startMoney or 0), self:walletMax())
	-- Rich Cat (battle item): the wallet starts full
	if rules.richCat then self.money = self:walletMax() end
	self.sniperFrames = 0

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

function Battle.buildSlots(self, lineup, powerRecharge, side)
	local cfg, slots = self.cfg, {}
	local fx = (self.combo and self.combo[side or "cat"]) or {}
	for _, entry in ipairs(lineup or {}) do
		local cat = self.data.Cats[entry[1]]
		if cat and #slots < 10 then
			local formIndex = clamp(entry[2] or 1, 1, #cat.f)
			local f = cat.f[formIndex]
			local level = entry[3] or cfg.DEFAULT_CAT_LEVEL
			local recharge = math.max(cfg.RECHARGE_MIN, f[8] - cfg.RECHARGE_REDUCTION)
			local rm = self.rules and self.rules.recharge
			if rm then recharge = math.max(1, math.floor(recharge * rm)) end
			if powerRecharge then recharge = math.max(1, math.floor(recharge * powerRecharge)) end
			if fx.recharge then recharge = math.max(1, math.floor(recharge * (1 - fx.recharge / 100))) end
			slots[#slots + 1] = {
				catId = entry[1], form = formIndex, level = level,
				name = cat.n[formIndex] or cat.n[1] or ("Cat " .. entry[1]),
				cost = math.min(f[7], cfg.MAX_DEPLOY_COST or f[7]), recharge = recharge, cooldown = 0, stats = f,
				-- entry[4]: the account roster's stat bonus (stars, ascension, team bonds; Progression.lua)
				mult = Battle.levelMultiplier(cat.g, level) * math.max(0.1, math.min(tonumber(entry[4]) or 1, 4)),
				bonus = entry[4],
				-- v11: Cat Combos
				-- (+ v11: the Cat Attack Up / Cat Health Up power ups and treasures, cat side only)
				hpMult = (1 + (fx.hp or 0) / 100) * ((side ~= "enemy" and self.power and self.power.hp) or 1),
				atkMult = (1 + (fx.atk or 0) / 100) * ((side ~= "enemy" and self.power and self.power.atk) or 1),
				speedMult = 1 + (fx.speed or 0) / 100,
			}
		end
	end
	return slots
end

-- the wallet / cannon / slots of a side ("cat" = this table itself, "enemy" = battle.foe)
local function own(self, side)
	if side == "enemy" then return self.foe end
	return self
end

function Battle:emit(kind, a, b)
	self.events[#self.events + 1] = { kind = kind, a = a, b = b }
end

function Battle:roll(chance)
	return chance and chance > 0 and self.random(1, 100) <= chance
end

local function alive(u)
	return u.state ~= "dead" and u.state ~= "revive" and not u.dying
end

-- can be hit / targeted
local function targetable(u)
	return u.state ~= "dead" and u.state ~= "revive" and u.state ~= "burrow" and u.state ~= "warp" and not u.dying
end

function Battle:countSide(side)
	local n = 0
	for _, u in ipairs(self.units) do
		if u.side == side and u.state ~= "dead" and not u.dying then n = n + 1 end
	end
	return n
end

--[[ st = { hp, kb, speed, range, area, tba, al, hits = {{atk, pre, procs}}, ab, traits, targets } ]]
local function newUnit(self, side, x, st, extra)
	local ab = st.ab or {}
	local hits, lastPre = st.hits, 0
	for _, h in ipairs(hits) do
		h[2] = math.max(1, h[2])
		if h[2] > lastPre then lastPre = h[2] end
	end
	local tba = st.tba or 0
	local al = (st.al and st.al > 0) and st.al or (lastPre + 8)
	local animEnd = math.max(lastPre + 1, al)
	local interval = lastPre + math.max(tba - 1, al - lastPre)
	local u = {
		id = self.nextId, side = side, x = x,
		dir = (side == "cat") and -1 or 1,
		hp = st.hp, maxHp = st.hp, kb = math.max(1, st.kb),
		speed = st.speed, range = st.range, area = st.area,
		hits = hits, atk = hits[1][1], fore = hits[1][2], lastPre = lastPre,
		animEnd = animEnd, cdAfter = math.max(0, interval - animEnd), cd = 0,
		ab = ab, imm = toSet(ab.imm), traitSet = toSet(st.traits), targets = st.targets or {},
		state = "move", t = 0,
		frozen = 0, slowed = 0, weakened = 0, weakMult = 100, cursed = 0, dodging = 0,
		strengthened = false, survived = false,
		barrier = ab.barrier or 0,
		burrowLeft = ab.burrow and ab.burrow[1] or 0,
		reviveLeft = ab.revive and ab.revive[1] or 0,
	}
	-- legacy field used by older renderers
	u.cycle = animEnd + u.cdAfter
	for k, v in pairs(extra) do u[k] = v end
	u.isCat = u.catId ~= nil
	-- depth layer 0..9 (drawn 4 p lower per layer, higher layers in front), like the original
	local lo, hi = 0, 9
	if extra.layerRange then lo, hi = extra.layerRange[1], extra.layerRange[2] end
	lo, hi = clamp(math.floor(lo), 0, 9), clamp(math.floor(hi), 0, 9)
	if hi < lo then lo, hi = hi, lo end
	u.layer = self.random(lo, hi)
	u.lane = u.layer / 9
	self.nextId = self.nextId + 1
	self.units[#self.units + 1] = u
	self:emit("spawn", u)
	return u
end

local function buildHits(base, ab, mult)
	if ab and ab.multi then
		local hits = {}
		for i, h in ipairs(ab.multi) do
			hits[i] = { math.floor(h[1] * mult), h[2], h[3] == 1 }
		end
		-- a multi-hit unit whose flags are all zero still applies abilities on hit 1
		local any = false
		for _, h in ipairs(hits) do any = any or h[3] end
		if not any then hits[1][3] = true end
		return hits
	end
	return { { math.floor(base[1] * mult), base[2], true } }
end

-- rules.hpMult / atkMult
local function modeMult(self)
	local r = self.rules or {}
	return r.hpMult or 1, r.atkMult or 1
end

function Battle:spawnEnemy(sp, side)
	local e = self.data.Enemies[sp.enemyId]
	if not e then return end
	side = side or "enemy"
	local s, m = e.s, sp.mag / 100
	local hm, am = modeMult(self)
	local ab = e.ab or nil
	-- raid bosses: sp.hp sets the health directly (the attack still follows mag)
	local hp = sp.hp and math.floor(sp.hp) or math.floor(s[1] * m * hm)
	local u = newUnit(self, side, (side == "cat") and self.catSpawnX or self.enemySpawnX, {
		hp = math.max(1, hp), kb = s[2], speed = s[3], tba = s[5], range = s[6],
		area = s[8] == 1, al = e.al, ab = ab, traits = e.t,
		hits = buildHits({ s[4], s[9] }, ab, m * am),
	}, { enemyId = sp.enemyId, name = e.n, traits = e.t, boss = sp.boss, money = s[7], layerRange = sp.layer, soul = e.d })
	if sp.boss and side == "enemy" then
		self:emit("boss", sp.enemyId)
		for _, u in ipairs(self.units) do
			if u.side == "cat" and targetable(u) and u.x - self.enemyBase.x < self.cfg.BOSS_SHOCK_RANGE then
				self:knockback(u, "sw")
			end
		end
	end
	return u
end

function Battle:deploy(slotIndex, side)
	side = (side == "enemy" and self.foe) and "enemy" or "cat"
	local o = own(self, side)
	local slot = o.slots[slotIndex]
	if not slot or self.result then return false end
	if slot.cooldown > 0 or o.money < slot.cost then return false end
	if self:countSide(side) >= self.cfg.MAX_CATS_ON_FIELD then return false end
	o.money = o.money - slot.cost
	slot.cooldown = slot.recharge
	self:spawnCat(slot, side)
	-- Roulette: the used slot turns into another random cat from this side's pool
	local rl = self.rules.roulette
	local pool = rl and rl[side]
	if pool and #pool > 0 then
		local id = pool[self.random(1, #pool)]
		local new = Battle.buildSlots(self, { { id, rl.form or 1, rl.level or self.cfg.DEFAULT_CAT_LEVEL } }, side == "cat" and self.power.recharge or nil, side)[1]
		if new then
			new.cooldown = slot.cooldown
			o.slots[slotIndex] = new
			self:emit("slot", slotIndex, side)
		end
	end
	return true
end

-- put a cat on the field for `side` from a slot table (see buildSlots); no money / recharge involved
function Battle:spawnCat(slot, side)
	local f, mult = slot.stats, slot.mult
	local hm, am = modeMult(self)
	local ab = f[12] or nil
	return newUnit(self, side, (side == "cat") and self.catSpawnX or self.enemySpawnX, {
		hp = math.max(1, math.floor(f[1] * mult * hm * (slot.hpMult or 1))), kb = f[2], speed = f[3] * (slot.speedMult or 1), tba = f[5], range = f[6],
		area = f[9] == 1, al = f[13], ab = ab, targets = f[11],
		hits = buildHits({ f[4], f[10] }, ab, mult * am * (slot.atkMult or 1)),
	}, { catId = slot.catId, form = slot.form, name = slot.name, targetTraits = f[11], soul = f[14],
		-- v11: this side's combo effects and (story) Trait Training, used by the ability maths
		fx = self.combo and self.combo[side] or nil, trait = (side == "cat") and (self.power.trait or 0) or 0,
		-- Cat vs Cat: defeating a cat pays the other player part of its cost
		money = self.versus and math.floor(slot.cost * (self.cfg.VERSUS_KILL_MONEY or 0.5)) or nil })
end

--[[ Sandbox: spawn anything on either side.
  spec = { kind = "cat", id = catId, form = 1.., level = 1.. }  or  { kind = "enemy", id = enemyId, mag = 100, boss = false }
]]
function Battle:spawnUnit(spec, side)
	side = (side == "enemy") and "enemy" or "cat"
	if self.result then return nil end
	if spec.kind == "enemy" then
		return self:spawnEnemy({ enemyId = spec.id, mag = spec.mag or 100, hp = spec.hp, boss = spec.boss, layer = { 0, 9 } }, side)
	end
	local slot = Battle.buildSlots(self, { { spec.id, spec.form or 1, spec.level or self.cfg.DEFAULT_CAT_LEVEL } }, nil, side)[1]
	if not slot then return nil end
	return self:spawnCat(slot, side)
end

-- Sandbox helpers
function Battle:clearField(side)
	for _, u in ipairs(self.units) do
		if (side == nil or u.side == side) and u.state ~= "dead" and u.state ~= "revive" and not u.dying then
			u.hp = 0
			u.reviveLeft = 0
			u.dying = true
			u.kbTime = nil
			u.state = "move"
			self:knockback(u, "hb")
			self:emit("death", u)
		end
	end
end

function Battle:healBases()
	self.catBase.hp = self.catBase.maxHp
	self.enemyBase.hp = self.enemyBase.maxHp
end

function Battle:walletUpgradeCost(side)
	return self.cfg.WALLET.upgradeCost[own(self, side).walletLevel]
end

function Battle:upgradeWallet(side)
	local o = own(self, side)
	if not o then return false end
	local cost = self:walletUpgradeCost(side)
	if not cost or o.money < cost or self.result then return false end
	o.money = o.money - cost
	o.walletLevel = o.walletLevel + 1
	self:emit("wallet", o.walletLevel, side or "cat")
	return true
end

function Battle:walletMax(side)
	local m = self.cfg.WALLET.maxMoney[own(self, side).walletLevel]
	if side ~= "enemy" and self.power.wallet then m = math.floor(m * self.power.wallet) end
	local fx = self.combo and self.combo[(side == "enemy") and "enemy" or "cat"]
	if fx and fx.walletMax then m = math.floor(m * (1 + fx.walletMax / 100)) end
	return m
end

-- frames the Cat Cannon needs to charge for this side
function Battle:cannonFramesFor(side)
	return (side == "enemy") and self.foeCannonFrames or self.catCannonFrames
end

function Battle:cannonReady(side)
	local o = own(self, side)
	return o ~= nil and o.cannon >= self:cannonFramesFor(side)
end

function Battle:fireCannon(side)
	side = (side == "enemy" and self.foe) and "enemy" or "cat"
	if not self:cannonReady(side) or self.result then return false end
	own(self, side).cannon = 0
	local fx = self.combo[side] or {}
	local range = self.cfg.CANNON_RANGE * (1 + (fx.cannonRange or 0) / 100)
	local reach
	if side == "cat" then reach = self.catBase.x - range else reach = self.enemyBase.x + range end
	for _, u in ipairs(self.units) do
		local inRange = (side == "cat" and u.x >= reach) or (side == "enemy" and u.x <= reach)
		if u.side ~= side and targetable(u) and inRange then
			if u.barrier > 0 then
				u.barrier = 0
				self:emit("proc", u, "BREAK")
			end
			self:damage(u, math.floor(self.cfg.CANNON_DAMAGE * ((side == "cat" and self.power.cannon) or 1) * (1 + (fx.cannonAtk or 0) / 100)), true)
		end
	end
	self:emit("cannon", reach, side)
	return true
end

-- The battle as one player sees it. "cat" = the battle itself. "enemy" (Cat vs Cat) = a view where
-- money / slots / wallet / cannon are the enemy player's, catBase is that player's own base,
-- enemyBase the opponent's, result is from that player's side, and the actions act for it.
function Battle:view(side)
	if side ~= "enemy" or not self.foe then return self end
	local b = self
	local v = {}
	local FOE = { money = true, walletLevel = true, cannon = true, slots = true }
	function v.deploy(_, i) return b:deploy(i, "enemy") end
	function v.upgradeWallet(_) return b:upgradeWallet("enemy") end
	function v.fireCannon(_) return b:fireCannon("enemy") end
	function v.walletMax(_) return b:walletMax("enemy") end
	function v.walletUpgradeCost(_) return b:walletUpgradeCost("enemy") end
	function v.cannonReady(_) return b:cannonReady("enemy") end
	v.side = "enemy"
	return setmetatable(v, {
		__index = function(_, k)
			if FOE[k] then return b.foe[k] end
			if k == "catBase" then return b.enemyBase end
			if k == "enemyBase" then return b.catBase end
			if k == "result" then
				local r = b.result
				if r == "win" then return "lose" elseif r == "lose" then return "win" end
				return r
			end
			return b[k]
		end,
		__newindex = function(_, k, val) b[k] = val end,
	})
end

-- Knockback types, as in the original (BCU Data.KB_TIME / KB_DIS):
--   "kb" = knockback ability (165 over 11 frames, ease-out), "hb" = HP-threshold / death knockback
--   (345 over 23 frames), "sw" = boss shockwave (705 over 47 frames)
local KB_TYPES = { kb = { 11, 165 }, hb = { 23, 345 }, sw = { 47, 705 } }
function Battle:knockback(u, kind)
	if not targetable(u) and not (u.dying and u.state ~= "kb") then return end
	if u.state == "kb" and kind ~= "sw" and not u.dying then return end
	local k = KB_TYPES[kind or "hb"] or KB_TYPES.hb
	u.state = "kb"
	u.kbType = kind or "hb"
	u.t = k[1]
	u.kbDur = k[1]
	u.kbDis = k[2]
	u.kbFrom = u.x
	u.frozen = 0
	self:emit("kb", u)
end

-- Does `cat` get its trait-based abilities against `other`? (cats themselves have no traits,
-- so in Cat vs Cat these never apply - the same for both players)
local function catEffective(cat, other)
	if not cat.isCat or cat.cursed > 0 then return false end
	for _, tr in ipairs(cat.targets) do
		if other.traitSet[tr] then return true end
	end
	return false
end

-- Does the cat in this exchange get its trait-based abilities?
function Battle:effective(a, t)
	if a.isCat then return catEffective(a, t) end
	if t.isCat then return catEffective(t, a) end
	return false
end

function Battle:damage(u, amount, forceKb, src)
	if not alive(u) then return end
	local before = u.hp
	u.hp = u.hp - amount
	self:emit("hit", u, amount)
	if u.hp <= 0 then
		local sv = u.ab.survive
		if sv and not u.survived and before > 1 and self:roll(sv) then
			u.survived = true
			u.hp = 1
			self:emit("proc", u, "SURVIVE")
			self:knockback(u, "hb")
			return
		end
		u.hp = 0
		local zkilled = src and src.ab.zkill and u.traitSet.zombie
		if u.reviveLeft ~= 0 and not zkilled then
			u.reviveLeft = u.reviveLeft - 1
			u.state = "revive"
			u.t = math.max(1, u.ab.revive[2])
			self:emit("proc", u, "DOWN")
			return
		end
		-- like the original: the unit is knocked back, and only then turns into a soul
		u.dying = true
		u.kbTime = nil
		u.state = "move"
		self:knockback(u, "hb")
		-- v11: the value of what each side defeated (Cat vs Cat breaks a time-up tie with it)
		local kv = self.killValue
		if kv then
			local killer = (u.side == "cat") and "enemy" or "cat"
			kv[killer] = kv[killer] + (u.money or 0)
		end
		if u.side == "enemy" and u.money then
			local gain = u.money * self.cfg.KILL_MONEY_SCALE * (self.power.kill or 1) * (1 + (self.combo.cat.killMoney or 0) / 100)
			if src and src.ab.bounty then gain = gain * 2 end
			self.money = math.min(self.money + math.floor(gain), self:walletMax())
		elseif u.side == "cat" and u.money and self.foe then
			local gain = u.money * (1 + (self.combo.enemy.killMoney or 0) / 100)
			if src and src.ab.bounty then gain = gain * 2 end
			self.foe.money = math.min(self.foe.money + math.floor(gain), self:walletMax("enemy"))
		end
		self:emit("death", u)
		return
	end
	local st = u.ab.strengthen
	if st and not u.strengthened and u.hp <= u.maxHp * st[1] / 100 then
		u.strengthened = true
		self:emit("proc", u, "STRENGTHEN")
	end
	-- Knockback each time HP crosses a maxHp/kb threshold
	local step = u.maxHp / u.kb
	local crossed = math.floor((u.maxHp - u.hp) / step) > math.floor((u.maxHp - before) / step)
	if crossed or forceKb then self:knockback(u, "hb") end
end

function Battle:outgoing(a, atk)
	local dmg = atk
	if a.weakened > 0 then dmg = dmg * a.weakMult / 100 end
	if a.strengthened then dmg = dmg * (1 + a.ab.strengthen[2] / 100 * (1 + ((a.fx and a.fx.strengthen) or 0) / 100)) end
	return dmg
end

function Battle:applyProcs(a, t, eff)
	local ab, imm = a.ab, t.imm
	local status = (not a.isCat) or eff
	if status then
		local fx = a.fx or {}
		if ab.freeze and not imm.freeze and self:roll(ab.freeze[1]) then
			t.frozen = math.floor(ab.freeze[2] * (1 + (fx.freeze or 0) / 100)); self:emit("proc", t, "FREEZE")
		end
		if ab.slow and not imm.slow and self:roll(ab.slow[1]) then
			t.slowed = math.floor(ab.slow[2] * (1 + (fx.slow or 0) / 100)); self:emit("proc", t, "SLOW")
		end
		if ab.weaken and not imm.weaken and self:roll(ab.weaken[1]) then
			t.weakened = math.floor(ab.weaken[2] * (1 + (fx.weaken or 0) / 100)); t.weakMult = ab.weaken[3]; self:emit("proc", t, "WEAKEN")
		end
		if ab.curse and not imm.curse and t.isCat and self:roll(ab.curse[1]) then
			t.cursed = ab.curse[2]; self:emit("proc", t, "CURSE")
		end
	end
	if ab.toxic and not imm.toxic and t.isCat and self:roll(ab.toxic[1]) then
		self:emit("proc", t, "TOXIC")
		self:damage(t, math.max(1, math.floor(t.maxHp * ab.toxic[2] / 100)), false, a)
		if not targetable(t) then return end
	end
	if ab.warp and not imm.warp and t.isCat and self:roll(ab.warp[1]) then
		t.state = "warp"; t.t = math.max(1, ab.warp[2]); t.warpDist = ab.warp[3]
		self:emit("proc", t, "WARP")
		return
	end
	if status and ab.kb and not imm.kb and self:roll(ab.kb) then
		self:emit("proc", t, "KNOCKBACK")
		self:knockback(t, "kb")
		if a.fx and a.fx.kb and t.state == "kb" then t.kbDis = t.kbDis * (1 + a.fx.kb / 100) end
	end
end

-- One attack landing on one unit. kind = "hit" | "wave" | "surge"
function Battle:strike(a, t, atk, procs, kind)
	if not targetable(t) then return end
	local ab, tab = a.ab, t.ab
	local eff = self:effective(a, t)
	local dmg = self:outgoing(a, atk)
	-- v11: Trait Training (power.trait 0..1, like the original's trait treasures: Strong x1.5 -> x1.8,
	-- Massive x3 -> x4, Insane x5 -> x6, Resistant 1/4 -> 1/5, Insanely Tough 1/6 -> 1/7) and Cat Combos
	if a.isCat then
		if catEffective(a, t) then
			local tm, fx = a.trait or 0, a.fx or {}
			local big = 1 + (fx.massive or 0) / 100
			if ab.insane then dmg = dmg * (5 + tm) * big elseif ab.massive then dmg = dmg * (3 + tm) * big end
			if ab.strong then dmg = dmg * (1.5 + 0.3 * tm) * (1 + (fx.strong or 0) / 100) end
		end
		local fx = a.fx or {}
		if ab.wkill and t.traitSet.witch then dmg = dmg * 5 * (1 + (fx.witch or 0) / 100) end
		if ab.ekill and t.traitSet.eva then dmg = dmg * 5 * (1 + (fx.eva or 0) / 100) end
	end
	if t.isCat then
		if catEffective(t, a) then
			local tm, fx = t.trait or 0, t.fx or {}
			if tab.strong then dmg = dmg * (0.5 - 0.1 * tm) / (1 + (fx.strong or 0) / 100) end
			if tab.tough then dmg = dmg / (6 + tm) / (1 + (fx.resist or 0) / 100)
			elseif tab.resist then dmg = dmg * (0.25 - 0.05 * tm) / (1 + (fx.resist or 0) / 100) end
		end
		if tab.wkill and a.traitSet.witch then dmg = dmg * 0.1 end
		if tab.ekill and a.traitSet.eva then dmg = dmg * 0.2 end
	end
	if kind == "wave" and t.imm.wave then self:emit("proc", t, "IMMUNE"); return end
	if kind == "surge" and t.imm.surge then self:emit("proc", t, "IMMUNE"); return end

	local crit = false
	if procs and kind == "hit" then
		if ab.crit and self:roll(ab.crit + ((a.fx and a.fx.crit) or 0)) then crit = true; dmg = dmg * 2 end
		if ab.savage and self:roll(ab.savage[1]) then
			dmg = dmg * (1 + ab.savage[2] / 100); self:emit("proc", t, "SAVAGE")
		end
	end
	local metal = (not t.isCat and t.traitSet.metal) or (t.isCat and tab.metal)
	if metal and not crit then dmg = 1 end

	if t.dodging > 0 then self:emit("proc", t, "DODGE"); return end
	if tab.dodge and self:roll(tab.dodge[1]) then
		t.dodging = tab.dodge[2]; self:emit("proc", t, "DODGE"); return
	end
	if t.barrier > 0 then
		if procs and ab.barrierbreak and self:roll(ab.barrierbreak) then
			t.barrier = 0; self:emit("proc", t, "BREAK"); return
		elseif dmg >= t.barrier then
			t.barrier = 0; self:emit("proc", t, "BREAK"); return
		end
		self:emit("proc", t, "BARRIER")
		return
	end
	if crit then self:emit("proc", t, "CRITICAL") end
	-- the hit spark the original shows on every landed attack (renderer: smoke / critical / metal)
	self:emit("impact", t, { crit = crit, metal = metal and not crit, ld = (a.ab.ld ~= nil) or kind == "surge", kind = kind })
	self:damage(t, math.max(1, math.floor(dmg)), false, a)
	if procs and targetable(t) then self:applyProcs(a, t, eff) end
end

function Battle:damageBase(base, amount, side)
	if self.result then return end
	if self.rules.godBases or (self.rules.protectEnemyBase and base == self.enemyBase) then
		self:emit("basehit", side, amount)
		return
	end
	base.hp = math.max(0, base.hp - amount)
	self:emit("basehit", side, amount)
	if base.hp <= 0 then
		self.result = (side == "enemy") and "win" or "lose"
		self:emit("result", self.result)
	end
end

function Battle:hitBase(a, atk)
	local dmg = self:outgoing(a, atk)
	if a.ab.base then dmg = dmg * 4 end
	local side = (a.side == "cat") and "enemy" or "cat"
	self:damageBase((a.side == "cat") and self.enemyBase or self.catBase, math.max(1, math.floor(dmg)), side)
end

-- does `o` qualify as a target for `u` (attacks-only units ignore other traits)
function Battle:canTarget(u, o)
	if o.side == u.side or not targetable(o) then return false end
	if u.isCat and u.ab.only then return catEffective(u, o) end
	return true
end

-- Units in [lo, hi] that `u` can hit, nearest first, plus whether the opposing base is inside
function Battle:collect(u, lo, hi)
	local list = {}
	for _, o in ipairs(self.units) do
		if o.x >= lo and o.x <= hi and self:canTarget(u, o) then list[#list + 1] = o end
	end
	table.sort(list, function(a, b) return math.abs(a.x - u.x) < math.abs(b.x - u.x) end)
	local base = (u.dir < 0) and self.enemyBase or self.catBase
	return list, base.x >= lo and base.x <= hi
end

-- Engagement check uses the plain range stat
function Battle:targetsInRange(u)
	local lo, hi
	if u.dir < 0 then lo, hi = u.x - u.range, u.x else lo, hi = u.x, u.x + u.range end
	return self:collect(u, lo, hi)
end

-- Where a hit lands: long distance units hit [start, start + range] in front of them
function Battle:hitArea(u)
	local ld = u.ab.ld
	if ld then
		local a, b = u.x + u.dir * ld[1], u.x + u.dir * (ld[1] + ld[2])
		return math.min(a, b), math.max(a, b)
	end
	if u.dir < 0 then return u.x - u.range, u.x end
	return u.x, u.x + u.range
end

function Battle:spawnWave(u, atk, wave)
	local lv, mini = wave[2], wave[3] == 1
	local reach = WAVE_REACH + WAVE_STEP * (lv - 1)
	local a, b = u.x + u.dir * 50, u.x + u.dir * (reach + WAVE_WIDTH / 2)
	local lo, hi = math.min(a, b), math.max(a, b)
	local dmg = mini and atk * 0.2 or atk
	-- x0 / dir / n: where the wave's segments appear (one every 200 units, like the original)
	self.effects[#self.effects + 1] = { kind = mini and "miniwave" or "wave", side = u.side, x1 = lo, x2 = hi,
		x0 = u.x + u.dir * (WAVE_REACH - WAVE_STEP), dir = u.dir, n = lv, t = EFFECT_FRAMES, life = EFFECT_FRAMES }
	self:emit("proc", u, mini and "MINI WAVE" or "WAVE")
	local list, base = self:collect(u, lo, hi)
	for _, o in ipairs(list) do self:strike(u, o, dmg, true, "wave") end
	if base then self:hitBase(u, dmg) end
end

function Battle:spawnSurge(u, atk, surge)
	local lo, hi = surge[2], math.max(surge[2], surge[3])
	local pos = u.x + u.dir * self.random(math.floor(lo), math.floor(hi))
	local mini = surge[5] == 1
	local dur = math.max(SURGE_TICK, surge[4])
	self.effects[#self.effects + 1] = {
		kind = mini and "minisurge" or "surge", side = u.side, src = u, x = pos,
		x1 = pos - SURGE_WIDTH / 2, x2 = pos + SURGE_WIDTH / 2,
		atk = mini and atk * 0.2 or atk, t = dur, life = dur, tick = 0,
	}
	self:emit("proc", u, mini and "MINI SURGE" or "SURGE")
end

function Battle:performHit(u, h)
	local atk, procs = h[1], h[3]
	local lo, hi = self:hitArea(u)
	local list, baseHit = self:collect(u, lo, hi)
	if u.area then
		for _, o in ipairs(list) do self:strike(u, o, atk, procs, "hit") end
		if baseHit then self:hitBase(u, atk) end
	elseif list[1] then
		self:strike(u, list[1], atk, procs, "hit")
	elseif baseHit then
		self:hitBase(u, atk)
	end
	if procs then
		local ab = u.ab
		if ab.wave and self:roll(ab.wave[1]) then self:spawnWave(u, atk, ab.wave) end
		if ab.surge and self:roll(ab.surge[1]) then self:spawnSurge(u, atk, ab.surge) end
	end
	self:emit("attack", u)
end

function Battle:updateEffects()
	local keep = {}
	for _, e in ipairs(self.effects) do
		if e.kind == "surge" or e.kind == "minisurge" then
			if e.tick % SURGE_TICK == 0 then
				local u = e.src
				local list, base = self:collect(u, e.x1, e.x2)
				for _, o in ipairs(list) do self:strike(u, o, e.atk, false, "surge") end
				if base then self:hitBase(u, e.atk) end
			end
			e.tick = e.tick + 1
		end
		e.t = e.t - 1
		if e.t > 0 then keep[#keep + 1] = e end
	end
	self.effects = keep
end

function Battle:updateUnit(u)
	local cfg = self.cfg
	if u.state == "dead" then
		u.t = u.t - 1
		return
	end
	if u.state == "revive" then
		u.t = u.t - 1
		if u.t <= 0 then
			u.hp = math.max(1, math.floor(u.maxHp * u.ab.revive[3] / 100))
			u.state = "move"; u.t = 0
			self:emit("proc", u, "REVIVE")
		end
		return
	end
	if u.state == "kb" then
		local dur, dis = u.kbDur or cfg.KB_FRAMES, u.kbDis or cfg.KB_DISTANCE
		local time = dur - u.t + 1
		local moved
		if u.kbType == "kb" then
			local p = time / dur
			moved = dis * p * (2 - p)            -- ease-out
		else
			moved = dis * time / dur             -- constant speed
		end
		u.x = clamp((u.kbFrom or u.x) - u.dir * moved, self.enemySpawnX, self.catSpawnX)
		u.t = u.t - 1
		if u.t <= 0 then
			if u.dying then
				u.state = "dead"
				u.t = cfg.DEATH_FRAMES
				self:emit("soul", u)
			else
				u.state = "move"; u.t = 0
			end
		end
		return
	end
	if u.state == "warp" then
		u.t = u.t - 1
		if u.t <= 0 then
			u.x = clamp(u.x - u.dir * (u.warpDist or 0), self.enemySpawnX, self.catSpawnX)
			u.state = "move"; u.t = 0
		end
		return
	end
	if u.state == "burrow" then
		local d = math.max(1, u.speed * cfg.SPEED_SCALE)
		u.x = clamp(u.x + u.dir * d, self.enemySpawnX, self.catSpawnX)
		u.burrowDist = u.burrowDist - d
		if u.burrowDist <= 0 or u.x >= self.catBase.x then u.state = "move"; u.t = 0; self:emit("proc", u, "UNBURROW") end
		return
	end

	-- status timers
	if u.slowed > 0 then u.slowed = u.slowed - 1 end
	if u.weakened > 0 then u.weakened = u.weakened - 1 end
	if u.cursed > 0 then u.cursed = u.cursed - 1 end
	if u.dodging > 0 then u.dodging = u.dodging - 1 end
	if u.frozen > 0 then
		u.frozen = u.frozen - 1
		return
	end
	if u.cd > 0 then u.cd = u.cd - 1 end

	if u.state == "attack" then
		-- slowed units animate at a third of the speed
		if u.slowed > 0 and self.frame % 3 ~= 0 then return end
		u.t = u.t + 1
		for _, h in ipairs(u.hits) do
			if u.t == h[2] then
				self:performHit(u, h)
				if self.result or not targetable(u) then return end
			end
		end
		if u.t >= u.animEnd then
			u.state = "move"; u.t = 0
			u.cd = u.cdAfter
		end
		return
	end

	-- move / idle
	local targets, baseHit = self:targetsInRange(u)
	if targets[1] or baseHit then
		if u.burrowLeft ~= 0 and targets[1] and u.ab.burrow then
			u.burrowLeft = u.burrowLeft - 1
			u.state = "burrow"; u.burrowDist = u.ab.burrow[2]; u.t = 0
			self:emit("proc", u, "BURROW")
			return
		end
		if u.cd <= 0 then
			u.state = "attack"; u.t = 0
		else
			u.state = "idle"
		end
		return
	end
	u.state = "move"
	local speed = u.speed
	if u.slowed > 0 then speed = math.min(speed, 1) end
	u.x = u.x + u.dir * speed * cfg.SPEED_SCALE
	u.x = clamp(u.x, self.enemySpawnX, self.catSpawnX)
end

function Battle:step()
	if self.result or self.paused then return end
	local cfg = self.cfg
	self.frame = self.frame + 1

	local rules = self.rules
	local income = rules.income or 1
	local cf = self.cannonFrames
	self.money = math.min(self.money + cfg.WALLET.perFrame[self.walletLevel] * income * (self.power.income or 1), self:walletMax())
	if rules.freeMoney then self.money = self:walletMax() end
	if self.cannon < self.catCannonFrames then self.cannon = self.cannon + 1 end
	for _, s in ipairs(self.slots) do
		if s.cooldown > 0 then s.cooldown = rules.instantRecharge and 0 or (s.cooldown - 1) end
	end
	local foe = self.foe
	if foe then
		foe.money = math.min(foe.money + cfg.WALLET.perFrame[foe.walletLevel] * income, self:walletMax("enemy"))
		if rules.freeMoney then foe.money = self:walletMax("enemy") end
		if foe.cannon < self.foeCannonFrames then foe.cannon = foe.cannon + 1 end
		for _, s in ipairs(foe.slots) do
			if s.cooldown > 0 then s.cooldown = rules.instantRecharge and 0 or (s.cooldown - 1) end
		end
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

	-- Sniper the Cat (battle item): every few seconds knocks back the enemy nearest your base
	if rules.sniper and not self.versus then
		self.sniperFrames = self.sniperFrames + 1
		if self.sniperFrames >= (cfg.SNIPER_FRAMES or 120) then
			self.sniperFrames = 0
			local best
			for _, u in ipairs(self.units) do
				if u.side == "enemy" and targetable(u) and not u.imm.kb and u.state ~= "kb" and (not best or u.x > best.x) then best = u end
			end
			if best then
				self:emit("proc", best, "SNIPED")
				self:emit("sniper", best)
				self:knockback(best, "kb")
			end
		end
	end

	for _, u in ipairs(self.units) do
		self:updateUnit(u)
		if self.result then break end
	end
	if not self.result then self:updateEffects() end

	-- Cat vs Cat time limit: the base with more health left (by share) wins; a tie is a draw
	local limit = cfg.VERSUS_TIME_LIMIT
	if rules.timeLimit ~= nil then limit = rules.timeLimit end
	if self.versus and not self.result and limit and self.frame >= limit then
		local a = self.catBase.hp / self.catBase.maxHp
		local b = self.enemyBase.hp / self.enemyBase.maxHp
		local r = (a > b) and "win" or ((a < b) and "lose" or "draw")
		-- v11: equal bases -> the side that defeated more (by cost) wins; still equal -> a draw
		if r == "draw" and self.killValue then
			local kc, ke = self.killValue.cat, self.killValue.enemy
			if kc > ke * 1.05 + 50 then r = "win"; self.tieBreak = true
			elseif ke > kc * 1.05 + 50 then r = "lose"; self.tieBreak = true end
		end
		self.result = r
		self.timeUp = true
		self:emit("result", self.result)
	end

	-- Remove finished death animations
	local keep = {}
	for _, u in ipairs(self.units) do
		if u.state ~= "dead" or u.t > 0 then
			keep[#keep + 1] = u
		else
			self:emit("remove", u)
		end
	end
	self.units = keep
end

return Battle
