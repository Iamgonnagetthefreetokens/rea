--[[
Extras: the logic behind the v7 additions (kept out of the client so the tests can check it).

  Extras.describe(form)                    -> { "Strong vs Red, Black", "Freeze 40% for 2.0 s", ... }
  Extras.storyEnemies(Chapters, Data)      -> every enemy met in the story, weakest first
  Extras.endlessWave(pool, wave, rng, FPS) -> the spawns of one Endless Survival wave
  Extras.dayNumber(t) / Extras.daily(Chapters, day) -> today's Daily Challenge (same for everybody)
]]

local Extras = {}

---------------------------------------------------------------- Cat Guide: plain-words abilities
local TRAIT_NAMES = { red = "Red", floating = "Floating", black = "Black", metal = "Metal", angel = "Angel",
	alien = "Alien", zombie = "Zombie", relic = "Relic", traitless = "Traitless", witch = "Witch", eva = "Eva" }
local IMM_NAMES = { weaken = "Weaken", freeze = "Freeze", slow = "Slow", kb = "Knockback", wave = "Waves",
	surge = "Surges", warp = "Warp", curse = "Curse", toxic = "Toxic", boss = "Boss shockwaves" }

local function secs(frames) return string.format("%.1f s", (frames or 0) / 30) end

local function joinTraits(list)
	local out = {}
	for _, t in ipairs(list or {}) do out[#out + 1] = TRAIT_NAMES[t] or t end
	return table.concat(out, ", ")
end

-- cat form = { hp, kb, speed, atk, tba, range, cost, recharge, area, pre, targetTraits, abilities|false, animLen, soul }
function Extras.describe(form)
	local out = {}
	local ab = form[12] or {}
	local targets = joinTraits(form[11])
	local vs = targets ~= "" and (" vs " .. targets) or ""
	if ab.only then out[#out + 1] = "Only attacks" .. vs end
	if ab.strong then out[#out + 1] = "Strong" .. vs end
	if ab.massive then out[#out + 1] = "Massive damage" .. vs end
	if ab.insane then out[#out + 1] = "Insane damage" .. vs end
	if ab.resist then out[#out + 1] = "Resistant" .. vs end
	if ab.tough then out[#out + 1] = "Insanely tough" .. vs end
	if ab.freeze then out[#out + 1] = string.format("Freeze%s (%d%%, %s)", vs, ab.freeze[1], secs(ab.freeze[2])) end
	if ab.slow then out[#out + 1] = string.format("Slow%s (%d%%, %s)", vs, ab.slow[1], secs(ab.slow[2])) end
	if ab.weaken then out[#out + 1] = string.format("Weaken%s to %d%% (%d%%, %s)", vs, ab.weaken[3], ab.weaken[1], secs(ab.weaken[2])) end
	if ab.kb then out[#out + 1] = string.format("Knockback%s (%d%%)", vs, ab.kb) end
	if ab.curse then out[#out + 1] = string.format("Curse%s (%d%%, %s)", vs, ab.curse[1], secs(ab.curse[2])) end
	if ab.crit then out[#out + 1] = string.format("Critical hit (%d%%)", ab.crit) end
	if ab.wave then out[#out + 1] = string.format("%s level %d (%d%%)", (ab.wave[3] == 1) and "Mini-wave" or "Wave", ab.wave[2], ab.wave[1]) end
	if ab.surge then out[#out + 1] = string.format("%s at %d to %d (%d%%)", (ab.surge[5] == 1) and "Mini-surge" or "Surge", ab.surge[2], math.max(ab.surge[2], ab.surge[3]), ab.surge[1]) end
	if ab.savage then out[#out + 1] = string.format("Savage blow (%d%%, +%d%%)", ab.savage[1], ab.savage[2]) end
	if ab.strengthen then out[#out + 1] = string.format("Strengthens +%d%% below %d%% HP", ab.strengthen[2], ab.strengthen[1]) end
	if ab.survive then out[#out + 1] = string.format("Survives a lethal hit (%d%%)", ab.survive) end
	if ab.dodge then out[#out + 1] = string.format("Dodge%s (%d%%, %s)", vs, ab.dodge[1], secs(ab.dodge[2])) end
	if ab.ld then out[#out + 1] = string.format("Long distance (%d to %d)", ab.ld[1], ab.ld[1] + ab.ld[2]) end
	if ab.multi then out[#out + 1] = #ab.multi .. "-hit attack" end
	if ab.barrierbreak then out[#out + 1] = string.format("Breaks barriers (%d%%)", ab.barrierbreak) end
	if ab.zkill then out[#out + 1] = "Zombie killer" end
	if ab.wkill then out[#out + 1] = "Witch killer" end
	if ab.ekill then out[#out + 1] = "Eva Angel killer" end
	if ab.bounty then out[#out + 1] = "Double money from kills" end
	if ab.base then out[#out + 1] = "Base destroyer" end
	if ab.metal then out[#out + 1] = "Metal (takes 1 damage)" end
	if ab.imm and #ab.imm > 0 then
		local names = {}
		for _, k in ipairs(ab.imm) do names[#names + 1] = IMM_NAMES[k] or k end
		out[#out + 1] = "Immune to " .. table.concat(names, ", ")
	end
	if #out == 0 and targets ~= "" then out[#out + 1] = "Targets " .. targets end
	return out
end

---------------------------------------------------------------- Endless Survival
-- every enemy that appears in the story (lowest strength it shows up with), weakest first
function Extras.storyEnemies(Chapters, Data)
	local best = {}
	for _, ch in ipairs(Chapters) do
		for _, map in ipairs(ch.maps or {}) do
			for _, st in ipairs(map.stages or {}) do
				for _, e in ipairs(st.e or {}) do
					local en = Data.Enemies[e[1]]
					if en and en.s then
						local m = math.max(100, e[8] or 100)
						local cur = best[e[1]]
						if not cur or m < cur.mag then
							local metal = false
							for _, t in ipairs(en.t or {}) do if t == "metal" then metal = true end end
							local s, k = en.s, m / 100
							best[e[1]] = { id = e[1], mag = m, metal = metal, bg = st.bg, boss = (cur and cur.boss) or e[7] == 1,
								score = (s[1] * k) * (s[4] * k) / math.max(s[5] or 0, 10) }
						elseif e[7] == 1 then
							cur.boss = true
						end
					end
				end
			end
		end
	end
	local list = {}
	for _, v in pairs(best) do list[#list + 1] = v end
	table.sort(list, function(a, b) if a.score ~= b.score then return a.score < b.score end return a.id < b.id end)
	return list
end

Extras.ENDLESS_WAVE_TIME = 75   -- seconds before the next wave comes even if this one isn't beaten

-- one wave: a handful of enemies from a window of the story's enemies that climbs every wave;
-- past the strongest ones they just keep getting stronger. A boss joins every 5th wave.
function Extras.endlessWave(pool, wave, rng, FPS)
	rng = rng or math.random
	FPS = FPS or 30
	local usable, bosses = {}, {}
	for _, e in ipairs(pool) do
		if wave >= 6 or not e.metal then
			usable[#usable + 1] = e
			if e.boss then bosses[#bosses + 1] = e end
		end
	end
	local function window(list)
		local n = #list
		local p = math.min(1, 0.05 + 0.045 * wave)
		local hi = math.max(1, math.floor(n * p))
		local lo = math.max(1, math.floor(n * math.max(0, p - 0.2)))
		return list[rng(lo, math.max(lo, hi))]
	end
	local boost = 1 + 0.12 * math.max(0, wave - 18)
	local count = math.min(3 + math.floor(wave / 2), 12)
	local spawns = {}
	for k = 1, count do
		local e = window(usable)
		if e then
			spawns[#spawns + 1] = { id = e.id, mag = math.floor(e.mag * boost), boss = false, at = (k - 1) * math.floor(1.5 * FPS) }
		end
	end
	if wave % 5 == 0 and #bosses > 0 then
		local b = window(bosses)
		spawns[#spawns + 1] = { id = b.id, mag = math.floor(b.mag * boost), boss = true, at = count * math.floor(1.5 * FPS) }
	end
	return spawns
end

-- XP for reaching `waves` cleared waves
function Extras.endlessXp(waves)
	local xp = 0
	for w = 1, waves do xp = xp + 400 * w end
	return xp
end

---------------------------------------------------------------- Daily Challenge
Extras.DAILY_TWISTS = {
	{ name = "Glass Cannons", desc = "Everyone has a third of their HP but hits twice as hard.", rules = { hpMult = 1 / 3, atkMult = 2 } },
	{ name = "Payday", desc = "Money comes in twice as fast and you start with 1500.", rules = { income = 2, startMoney = 1500 } },
	{ name = "Quick Draw", desc = "Cats recharge in half the time.", rules = { recharge = 0.5 } },
	{ name = "Cannon Fever", desc = "The Cat Cannon charges three times faster.", rules = { cannonCharge = 1 / 3 } },
	{ name = "Big Spender", desc = "Your Worker Cat starts at level 8.", rules = { walletStart = 8 } },
	{ name = "Tough Crowd", desc = "Everyone has double HP: battles last longer.", rules = { hpMult = 2 }, xp = 4 },
	{ name = "Shoestring", desc = "Money comes in 40% slower. Bigger reward!", rules = { income = 0.6 }, xp = 5 },
}

function Extras.dayNumber(t)
	return math.floor((t or os.time()) / 86400)
end

-- a small deterministic generator so every player gets the same challenge on the same day
local function seeded(seed)
	local s = (seed * 2654435761) % 4294967296
	return function(a, b)
		s = (s * 1103515245 + 12345) % 2147483648
		return a + (s % (b - a + 1))
	end
end

-- -> { ci, mi, si, stage, twist, xpMult } using the first two chapters (Empire of Cats, Stories of Legend)
function Extras.daily(Chapters, day)
	local r = seeded(day + 7)
	local choices = {}
	for ci, ch in ipairs(Chapters) do
		if ci <= 2 then
			for mi, map in ipairs(ch.maps or {}) do
				for si, st in ipairs(map.stages or {}) do
					if st.e and #st.e > 0 then choices[#choices + 1] = { ci, mi, si, st } end
				end
			end
		end
	end
	local pick = choices[r(1, #choices)]
	local twist = Extras.DAILY_TWISTS[r(1, #Extras.DAILY_TWISTS)]
	return { ci = pick[1], mi = pick[2], si = pick[3], stage = pick[4], twist = twist, xpMult = twist.xp or 3,
		chapter = Chapters[pick[1]].name, map = Chapters[pick[1]].maps[pick[2]].name }
end

return Extras
