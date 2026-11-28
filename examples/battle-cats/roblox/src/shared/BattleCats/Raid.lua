--[[
Raid battles (v8): one giant boss with its own health bar, a time limit, an enrage at half health,
and a damage score that earns a medal (Progression.MEDALS) and feeds the server's shared pool.
Pure Lua: the client plays it, the tests play it headless.

  local rb = Raid.new(Battle, Config, Data, Progression, lineup, raidIndex | raid, tierIndex)
  every frame:  rb.battle:step(); Raid.step(rb)
  rb.damage, rb.killed, rb.left (frames), rb.enraged, rb.medal / rb.medalIndex (when it ends)

Built for more later: a raid only needs { enemyId } plus a tier { hp, atk, time }, so co-op raids
(several players hitting the same boss), extra phases, or new bosses plug into the same pieces.
]]
local Raid = {}

Raid.ATK_REF = 2250           -- every boss's attack is scaled to this base (Teacher Bun Bun's) x tier.atk %
Raid.ENRAGE_AT = 0.5          -- share of health left when the boss enrages
Raid.ENRAGE_ATK = 1.5
Raid.SPAWN_DELAY = 3          -- seconds before the boss walks in
Raid.BASE_HP = 150000         -- your base is sturdier than usual: a raid is a damage race
Raid.BOSS_KB = 1              -- no knockbacks mid-fight (they push the boss out of reach); the enrage is phase 2

-- attack magnification (%) so that every boss hits about as hard on the same tier
function Raid.attackMag(Data, raid, tier)
	local e = Data.Enemies[raid.enemyId]
	local atk = (e and e.s and e.s[4]) or Raid.ATK_REF
	return math.max(5, math.floor(tier.atk * Raid.ATK_REF / math.max(1, atk)))
end

function Raid.stage(raid, tier)
	return { name = raid.name .. " (" .. tier.name .. ")", width = 4200, baseHp = 1000000, maxEnemies = 0,
		bg = raid.bg or 0, castle = "ec000", xp = 0, energy = 0, e = {} }
end

-- power: Progression.power(profile) (v10: Power Ups count in raids too; the base never has less than BASE_HP)
function Raid.new(Battle, Config, Data, Progression, lineup, raid, tierIndex, random, power)
	if type(raid) == "number" then raid = Progression.RAIDS[raid] end
	local tier = Progression.RAID_TIERS[tierIndex]
	local stage = Raid.stage(raid, tier)
	local battle = Battle.new({ config = Config, data = Data, stage = stage, lineup = lineup, random = random,
		rules = { protectEnemyBase = true, walletStart = 4, startMoney = 3000, income = 2, power = power and power.rules or nil } })
	local hp = math.max(Raid.BASE_HP, power and power.catBaseHp or 0)
	battle.catBase.hp, battle.catBase.maxHp = hp, hp
	return {
		battle = battle, raid = raid, tier = tier, tierIndex = tierIndex, stage = stage, cfg = Config, P = Progression,
		mag = Raid.attackMag(Data, raid, tier),
		wait = Raid.SPAWN_DELAY * Config.FPS, left = tier.time * Config.FPS,
		damage = 0, lastHp = nil, boss = nil, killed = false, enraged = false,
	}
end

local function inField(b, u)
	for _, x in ipairs(b.units) do if x == u then return true end end
	return false
end

local function finish(rb)
	local b = rb.battle
	rb.medal, rb.medalIndex = rb.P.raidMedal(rb.tier, rb.damage)
	b.result = (rb.killed or rb.medal) and "win" or "lose"
	b.timeUp = not rb.killed
	b:emit("result", b.result)
end

-- run after every battle:step()
function Raid.step(rb)
	local b = rb.battle
	if b.result then return end
	if not rb.boss then
		rb.wait = rb.wait - 1
		if rb.wait <= 0 then
			rb.boss = b:spawnUnit({ kind = "enemy", id = rb.raid.enemyId, mag = rb.mag, hp = rb.tier.hp, boss = true }, "enemy")
			if rb.boss then
				rb.boss.kb = math.min(rb.boss.kb or Raid.BOSS_KB, Raid.BOSS_KB)
				rb.lastHp = rb.boss.hp
			else
				rb.wait = 1
			end
		end
		return
	end
	local u = rb.boss
	-- damage counts every drop in health (a reviving boss keeps the score going)
	local hp = math.max(0, u.hp or 0)
	if rb.lastHp and hp < rb.lastHp then rb.damage = math.min(rb.tier.hp, rb.damage + (rb.lastHp - hp)) end
	rb.lastHp = hp
	-- enrage: hits harder below half health
	if not rb.enraged and hp > 0 and hp <= u.maxHp * Raid.ENRAGE_AT then
		rb.enraged = true
		for _, h in ipairs(u.hits or {}) do h[1] = math.floor(h[1] * Raid.ENRAGE_ATK) end
		b:emit("proc", u, "ENRAGED!")
	end
	local gone = (not inField(b, u)) or (u.state == "dead" and (u.reviveLeft or 0) == 0)
	if rb.damage >= rb.tier.hp or gone then
		rb.killed = true
		rb.damage = rb.tier.hp
		return finish(rb)
	end
	rb.left = rb.left - 1
	if rb.left <= 0 then return finish(rb) end
end

return Raid
