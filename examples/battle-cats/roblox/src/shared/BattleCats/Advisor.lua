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

-- the best `size` cats out of `owned` against `th` (nil th = all-round meta)
-- returns { {id, form, why}, ... }, the team as { {id, form} } for Progression.setTeam
function Advisor.suggest(owned, th, size)
	size = size or 10
	local scored = {}
	for _, e in ipairs(owned or {}) do
		local f = formOf(e[1], e[2])
		if f then
			local power = Progression.catPower(e[1], e[2], e[3], e[4])
			local mult, why = Advisor.counter(f, th)
			-- long range helps against bosses; area attacks help against crowds
			if th and #th.bosses > 0 and f[6] >= 450 then mult = mult + 0.1 end
			scored[#scored + 1] = { id = e[1], form = e[2], power = power, score = power * mult, why = why, f = f,
				cost = math.max(f[7], 1) }
		end
	end
	local picked, used = {}, {}
	-- 1) meat shields: cheap cats with the most health for their price
	local meats = {}
	for _, s in ipairs(scored) do if isMeat(s.f) then meats[#meats + 1] = s end end
	table.sort(meats, function(a, b)
		local ha, hb = a.f[1] / a.cost, b.f[1] / b.cost
		if ha ~= hb then return ha > hb end
		return a.id < b.id
	end)
	for i = 1, math.min(Advisor.MEAT_SHIELDS, #meats, size) do
		local s = meats[i]
		picked[#picked + 1] = { s.id, s.form, "Meat shield (" .. s.cost .. "c)" }
		used[s.id] = true
	end
	-- 2) everything else by score (power x how well it counters this stage)
	table.sort(scored, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return a.id < b.id
	end)
	for _, s in ipairs(scored) do
		if #picked >= size then break end
		if not used[s.id] then
			used[s.id] = true
			picked[#picked + 1] = { s.id, s.form, s.why or (s.f[9] == 1 and "Area attacker" or (s.f[6] >= 450 and "Long range" or "Strong all-rounder")) }
		end
	end
	local slots = {}
	for i, e in ipairs(picked) do slots[i] = { e[1], e[2] } end
	return picked, slots
end

function Advisor.meta(owned, size)
	return Advisor.suggest(owned, nil, size)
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
