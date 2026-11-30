--[[
Team advice (v10): "meta for this level" and meta team suggestions.

  Advisor.setup({ Data = Data, Progression = Progression })
  local th = Advisor.threats(stage)          -- what a stage throws at you (traits by strength, bosses)
  local team = Advisor.suggest(owned, th)    -- the best 10 of your cats for it, with a reason for each
  Advisor.meta(owned)                        -- the best all-round team (no stage)
  Advisor.wishlist(th, ownedSet, 3)          -- cats you don't have yet that would do well here
  Advisor.summary(th)                        -- "Mostly Red (62%) and Black (21%). Boss: ..."

owned: { {id, form, level, mult}, ... } (Progression.teamLineup format; Advisor.ownedList(p) builds it)
Pure Lua (no Roblox), so the server, the client and the tests can all use it.
]]
local Advisor = {}

local Data, Progression

function Advisor.setup(ctx)
	Data, Progression = ctx.Data, ctx.Progression
	return Advisor
end

Advisor.TRAIT_NAMES = {
	red = "Red", floating = "Floating", black = "Black", metal = "Metal", angel = "Angel", alien = "Alien",
	zombie = "Zombie", relic = "Relic", aku = "Aku", traitless = "White", witch = "Witch", eva = "Angel (EVA)",
}
Advisor.MEAT_COST = 450        -- a cheap cat (deploy cost) that walls the enemy
Advisor.MEAT_SHIELDS = 2       -- how many a suggested team starts with

local function traitName(t) return Advisor.TRAIT_NAMES[t] or (t:sub(1, 1):upper() .. t:sub(2)) end
Advisor.traitName = traitName

-- unreleased cats in the data only have a number for a name ("771-1") and test stats: never suggest them
local function placeholder(cat)
	local n = cat and cat.n and cat.n[1]
	return type(n) ~= "string" or n:match("^%d+%-%d+$") ~= nil
end
Advisor.isPlaceholder = function(id) return placeholder(Data.Cats[id]) end

local function formOf(id, form)
	local cat = Data.Cats[id]
	if not cat or placeholder(cat) then return nil end
	return cat.f[math.max(1, math.min(form or 1, #cat.f))], cat
end

-- what a stage throws at you: { weights = {trait = share 0-1}, list = {{trait, share}...}, bosses = {names},
-- abilities = {key = count}, total = strength }
function Advisor.threats(stage)
	local w, total, abil, bosses = {}, 0, {}, {}
	for _, e in ipairs((stage and stage.e) or {}) do
		local en = Data.Enemies[e[1]]
		if en and type(en.s) == "table" then
			local s = en.s
			local mag = (tonumber(e[8]) or 100) / 100
			local count = (e[2] == 0) and 6 or math.min(math.max(e[2] or 1, 1), 6)
			local boss = e[7] == 1
			local strength = math.sqrt(math.max(1, s[1] * mag) * math.max(1, s[4] * mag * 30 / math.max(s[5] or 30, 10)))
				* count * (boss and 3 or 1)
			local traits = (type(en.t) == "table" and #en.t > 0) and en.t or { "traitless" }
			for _, t in ipairs(traits) do w[t] = (w[t] or 0) + strength / #traits end
			total = total + strength
			if type(en.ab) == "table" then
				for k in pairs(en.ab) do abil[k] = (abil[k] or 0) + 1 end
			end
			if boss then bosses[#bosses + 1] = en.n end
		end
	end
	local list = {}
	for t, v in pairs(w) do
		w[t] = total > 0 and v / total or 0
		list[#list + 1] = { trait = t, share = w[t] }
	end
	table.sort(list, function(a, b) return a.share > b.share end)
	return { weights = w, list = list, abilities = abil, bosses = bosses, total = total }
end

function Advisor.summary(th)
	if not th or #th.list == 0 then return "No enemy information for this stage." end
	local parts = {}
	for i = 1, math.min(3, #th.list) do
		local t = th.list[i]
		if t.share >= 0.08 or i == 1 then
			parts[#parts + 1] = traitName(t.trait) .. " (" .. math.floor(t.share * 100 + 0.5) .. "%)"
		end
	end
	local s = "Mostly " .. table.concat(parts, ", ")
	if #th.bosses > 0 then s = s .. ". Boss: " .. th.bosses[1] end
	return s .. "."
end

-- how much better than its raw power a cat is against these enemies, and why
-- returns multiplier (>= 1), reason or nil
function Advisor.counter(f, th)
	if not th or not f then return 1, nil end
	local traits, ab = f[11], type(f[12]) == "table" and f[12] or {}
	local cover, best = 0, nil
	for _, t in ipairs(type(traits) == "table" and traits or {}) do
		local share = th.weights[t] or 0
		cover = cover + share
		if share > 0 and (not best or share > (th.weights[best] or 0)) then best = t end
	end
	local extra, words = 0, nil
	if cover > 0 then
		local hit = 0.25                                   -- targeting alone (most abilities need it)
		if ab.insane then hit, words = 3.0, "Insane damage vs "
		elseif ab.massive then hit, words = 1.6, "Massive damage vs "
		elseif ab.strong then hit, words = 0.8, "Strong vs " end
		if ab.tough then hit, words = hit + 1.0, words or "Insanely tough vs "
		elseif ab.resist then hit, words = hit + 0.5, words or "Resists " end
		if ab.freeze or ab.slow or ab.weaken or ab.kb or ab.curse then
			hit = hit + 0.4
			words = words or (ab.freeze and "Freezes " or ab.slow and "Slows " or ab.weaken and "Weakens " or ab.curse and "Curses " or "Knocks back ")
		end
		if ab.only then hit = hit + 0.15 end
		extra = cover * hit
		words = (words or "Targets ") .. traitName(best)
	end
	-- special killers
	if ab.zkill and (th.weights.zombie or 0) > 0 then
		extra = extra + th.weights.zombie * 1.2
		words = words or "Zombie Killer"
	end
	if ab.crit and (th.weights.metal or 0) > 0 then
		extra = extra + th.weights.metal * 2
		words = words or "Critical hits vs Metal"
	end
	if ab.barrierbreak and (th.abilities.barrier or 0) > 0 then
		extra = extra + 0.4
		words = words or "Breaks barriers"
	end
	if (ab.wkill or ab.ekill) and ((th.weights.witch or 0) + (th.weights.eva or 0)) > 0 then
		extra = extra + 1.5
		words = words or "Special killer"
	end
	return 1 + extra, words
end

-- the cats a profile owns, at their best form and level, with their bonus
function Advisor.ownedList(p)
	local out = {}
	for _, id in ipairs(Progression.ownedIds(p)) do
		local c = Progression.entry(p, id)
		out[#out + 1] = { id, c.f, c.lv, math.min(Progression.MAX_BONUS, Progression.catBonus(p, id)) }
	end
	return out
end

local function isMeat(f)
	return f and f[7] <= Advisor.MEAT_COST and f[1] > 0
end

Advisor.EXPENSIVE = 3000      -- deploy cost of a "big" cat; a team carries at most MAX_EXPENSIVE of them
Advisor.MAX_EXPENSIVE = 7
Advisor.META_SPREAD = 0.8     -- how fast a trait stops mattering once the team counters it (all-round meta team)
Advisor.STAGE_SPREAD = 0.2    -- ... for one stage (stack counters for what it mostly throws at you)

-- v11: what the whole game throws at you (every story stage, later chapters count more) - the meta team
-- is built against this instead of "raw power only", so it covers the traits you will actually meet
local globalTh
function Advisor.globalThreats()
	if globalTh then return globalTh end
	local w, abil, total = {}, {}, 0
	for ci, ch in ipairs((Data and Data.Chapters) or {}) do
		local weight = ci
		for _, m in ipairs(ch.maps or {}) do
			for _, st in ipairs(m.stages or {}) do
				local th = Advisor.threats(st)
				for t, share in pairs(th.weights) do w[t] = (w[t] or 0) + share * weight end
				for k, n in pairs(th.abilities) do abil[k] = (abil[k] or 0) + n * weight end
				total = total + weight
			end
		end
	end
	local list = {}
	for t, v in pairs(w) do
		w[t] = total > 0 and v / total or 0
		list[#list + 1] = { trait = t, share = w[t] }
	end
	table.sort(list, function(a, b) return a.share > b.share end)
	for k, n in pairs(abil) do abil[k] = total > 0 and n / total or 0 end
	globalTh = { weights = w, list = list, abilities = abil, bosses = {}, total = total, meta = true }
	return globalTh
end

-- the same threats, with traits the team already counters worth less (so the next pick covers something new)
local function residual(th, covered)
	if not th then return nil end
	local w = {}
	local decay = th.meta and Advisor.META_SPREAD or Advisor.STAGE_SPREAD
	for t, share in pairs(th.weights) do w[t] = share / (1 + decay * (covered[t] or 0)) end
	return { weights = w, list = th.list, abilities = th.abilities, bosses = th.bosses, total = th.total, meta = th.meta }
end

local function roleOf(f)
	if f[9] == 1 then return "area" end
	if f[6] >= 450 then return "range" end
	return "melee"
end

local function defaultWhy(s)
	return s.f[9] == 1 and "Area attacker" or (s.f[6] >= 450 and "Long range" or "Strong all-rounder")
end

-- the best `size` cats out of `owned` against `th` (nil th = all-round meta)
-- returns { {id, form, why}, ... }, the team as { {id, form} } for Progression.setTeam
-- How it builds a team (the way players clear hard stages in the original):
--   1) 2 meat shields - cheap cats with the most health for their price, to stall enemies in front of the damage
--   2) damage dealers one at a time, each scored by power x how well it counters what is LEFT uncovered,
--      with a bonus for the first long-range and area attacker, and at most MAX_EXPENSIVE big-cost cats
--   3) a Cat Combo swap when a cat you own completes one and costs little power
function Advisor.suggest(owned, th, size)
	size = size or 10
	local scored = {}
	for _, e in ipairs(owned or {}) do
		local f = formOf(e[1], e[2])
		if f then
			local power = Progression.catPower(e[1], e[2], e[3], e[4])
			local mult, why = Advisor.counter(f, th)
			scored[#scored + 1] = { id = e[1], form = e[2], power = power, score = power * mult, why = why, f = f,
				cost = math.max(f[7], 1), role = roleOf(f) }
		end
	end
	local picked, used = {}, {}
	local covered, roles, expensive = {}, {}, 0
	local function take(s, why)
		picked[#picked + 1] = { s.id, s.form, why, s = s }
		used[s.id] = true
		roles[s.role] = (roles[s.role] or 0) + 1
		if s.cost >= Advisor.EXPENSIVE then expensive = expensive + 1 end
		for _, t in ipairs(type(s.f[11]) == "table" and s.f[11] or {}) do covered[t] = (covered[t] or 0) + 1 end
	end
	-- 1) meat shields
	local meats = {}
	for _, s in ipairs(scored) do if isMeat(s.f) then meats[#meats + 1] = s end end
	table.sort(meats, function(a, b)
		local ha, hb = a.f[1] / a.cost, b.f[1] / b.cost
		if ha ~= hb then return ha > hb end
		return a.id < b.id
	end)
	for i = 1, math.min(Advisor.MEAT_SHIELDS, #meats, size) do take(meats[i], "Meat shield (" .. meats[i].cost .. "c)") end
	-- 2) damage dealers, greedy on what is still uncovered
	while #picked < size do
		local rth = residual(th, covered)
		local best, bestV, bestWhy
		for _, s in ipairs(scored) do
			if not used[s.id] and (s.cost < Advisor.EXPENSIVE or expensive < Advisor.MAX_EXPENSIVE) then
				local mult, why = Advisor.counter(s.f, rth)
				local v = s.power * mult
				if (roles[s.role] or 0) == 0 and s.role ~= "melee" then v = v * 1.2 end
				if th and #th.bosses > 0 and s.f[6] >= 450 then v = v * 1.1 end
				if not best or v > bestV or (v == bestV and s.id < best.id) then best, bestV, bestWhy = s, v, why end
			end
		end
		if not best then
			-- only big-cost cats are left: allow them rather than leave the slot empty
			for _, s in ipairs(scored) do
				if not used[s.id] and (not best or s.score > best.score) then best = s end
			end
			if not best then break end
			bestWhy = best.why
		end
		take(best, bestWhy or defaultWhy(best))
	end
	-- 3) one Cat Combo swap: a cat you own completes a combo; it replaces the weakest damage dealer if
	-- that costs at most 15% of the team's score
	local C = Advisor.Combos
	if C and C.near and #picked >= 3 then
		local lineup, ownedSet, byId = {}, {}, {}
		for _, e in ipairs(picked) do lineup[#lineup + 1] = { e[1], e[2] } end
		for _, s in ipairs(scored) do ownedSet[s.id] = true; byId[s.id] = s end
		local total = 0
		for _, e in ipairs(picked) do total = total + e.s.score end
		local ok, near = pcall(C.near, lineup, ownedSet, 1)
		for _, nc in ipairs(ok and near or {}) do
			local m = nc.missing[1]
			local s = byId[m[1]]
			local eff = C.EFFECTS and C.EFFECTS[nc.combo.t]
			if s and s.form >= m[2] and eff and eff.key ~= "xp" and not used[s.id] then
				-- the weakest non-meat, non-member pick
				local members = {}
				for _, cm in ipairs(nc.combo.c) do members[cm[1]] = true end
				local wi
				for i, e in ipairs(picked) do
					if not isMeat(e.s.f) and not members[e[1]] and (not wi or e.s.score < picked[wi].s.score) then wi = i end
				end
				if wi and (picked[wi].s.score - s.score) <= 0.15 * total then
					used[picked[wi][1]] = nil
					used[s.id] = true
					picked[wi] = { s.id, s.form, "Completes combo " .. tostring(nc.combo.n), s = s }
					break
				end
			end
		end
	end
	local slots, out = {}, {}
	for i, e in ipairs(picked) do
		slots[i] = { e[1], e[2] }
		out[i] = { e[1], e[2], e[3] }
	end
	return out, slots
end

-- the best all-round team: built against everything the story throws at you
function Advisor.meta(owned, size)
	local th = Advisor.globalThreats()
	if not th or not next(th.weights) then th = nil end
	return Advisor.suggest(owned, th, size)
end

-- cats you don't own that would do well against `th`: { {id, form, why, rarity} }
function Advisor.wishlist(th, ownedSet, n)
	n = n or 3
	local list = {}
	for id, cat in pairs(Data.Cats) do
		if not (ownedSet and ownedSet[id]) and not placeholder(cat) and type(cat.f) == "table" and cat.r and cat.r >= 3 and cat.u ~= 1 then
			local form = math.min(2, #cat.f)
			local f = cat.f[form]
			local mult, why = Advisor.counter(f, th)
			if why then
				list[#list + 1] = { id, form, why, cat.r, score = Progression.catPower(id, form, 30, 1) * mult }
			end
		end
	end
	table.sort(list, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return a[1] < b[1]
	end)
	local out = {}
	for i = 1, math.min(n, #list) do out[i] = list[i] end
	return out
end

return Advisor
