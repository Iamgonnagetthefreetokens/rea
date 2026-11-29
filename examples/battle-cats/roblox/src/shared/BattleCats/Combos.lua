--[[
Cat Combos (v11): the original game's lineup combos (Data/Combos.lua, generated from the game's own
NyancomboData.csv by bc_combos.py). Put all of a combo's cats in one lineup, each in at least the
form it asks for, and the whole lineup gets its effect. Combos stack.

  Combos.setup({ Data = Data, List = require(Data.Combos) })
  local active = Combos.active(lineup)        -- lineup = { {catId, form, ...}, ... }
  local fx = Combos.effects(active)           -- { atk = 25, hp = 10, startMoney = 300, ... } (see EFFECTS)
  Combos.text(combo) / Combos.effectText(key, value)
  Combos.forCat(id)                           -- every combo that uses a cat
  Combos.near(lineup, owned)                  -- combos one or two cats away (for team building)

Battle.new takes the result as opts.combos = { cat = fx, enemy = fx }; every number shown in the
game comes from the same table that Battle applies, so what a combo says is what it does.
]]
local Combos = {}

local Data, List

-- type -> what it does. key = the effect field; text = how it reads; unit = "%" / "" / "money"
-- (the effect types and their Sm / M / L / XL values come from the game's NyancomboParam.tsv)
Combos.EFFECTS = {
	[0] = { key = "atk", text = "Attack +%d%%" },
	[1] = { key = "hp", text = "Health +%d%%" },
	[2] = { key = "speed", text = "Movement speed +%d%%" },
	[3] = { key = "cannonStart", text = "Cat Cannon starts %d%% charged" },
	[4] = { key = "walletStart", text = "Worker Cat starts %d level(s) higher" },
	[5] = { key = "startMoney", text = "Start with +%d money" },
	[6] = { key = "cannonAtk", text = "Cat Cannon damage +%d%%" },
	[7] = { key = "cannonSpeed", text = "Cat Cannon charges %d%% faster", scale = 0.5 },
	[8] = { key = "cannonRange", text = "Cat Cannon range +%d%%" },
	[9] = { key = "walletMax", text = "Worker Cat holds +%d%% money" },
	[10] = { key = "baseHp", text = "Cat Base health +%d%%" },
	[11] = { key = "recharge", text = "Recharge %d%% faster", scale = 0.5 },
	[12] = { key = "killMoney", text = "Money from defeated enemies +%d%%" },
	[13] = { key = "xp", text = "XP from battles +%d%%" },
	[14] = { key = "strong", text = "\"Strong\" effect +%d%%" },
	[15] = { key = "massive", text = "\"Massive Damage\" effect +%d%%" },
	[16] = { key = "resist", text = "\"Resistant\" effect +%d%%" },
	[17] = { key = "kb", text = "Knockback distance +%d%%" },
	[18] = { key = "slow", text = "Slow lasts %d%% longer" },
	[19] = { key = "freeze", text = "Freeze lasts %d%% longer" },
	[20] = { key = "weaken", text = "Weaken lasts %d%% longer" },
	[21] = { key = "strengthen", text = "\"Strengthen\" boost +%d%%" },
	[22] = { key = "witch", text = "Witch Killer damage +%d%%", scale = 0.05 },
	[23] = { key = "eva", text = "Eva Angel Killer damage +%d%%", scale = 0.05 },
	[24] = { key = "crit", text = "Critical hit chance +%d%%" },
}
Combos.SIZES = { "Sm", "M", "L", "XL" }
-- caps so stacked combos stay sane
Combos.CAPS = { atk = 100, hp = 150, speed = 60, cannonStart = 100, walletStart = 6, startMoney = 4000, cannonAtk = 400,
	cannonSpeed = 60, cannonRange = 100, walletMax = 100, baseHp = 300, recharge = 60, killMoney = 150, xp = 100,
	strong = 100, massive = 100, resist = 100, kb = 100, slow = 100, freeze = 100, weaken = 100, strengthen = 200,
	witch = 100, eva = 100, crit = 10 }

function Combos.setup(ctx)
	Data, List = ctx.Data, ctx.List or { list = {}, values = {} }
	Combos._byCat = nil
	return Combos
end

-- the value of a combo's effect (after the effect's scale)
function Combos.value(combo)
	local vals = (List.values or {})[combo.t]
	local v = vals and vals[combo.s] or 0
	local e = Combos.EFFECTS[combo.t]
	if e and e.scale then v = math.floor(v * e.scale + 0.5) end
	return v
end

function Combos.effectText(t, v)
	local e = Combos.EFFECTS[t]
	if not e then return "?" end
	return string.format(e.text, v)
end

function Combos.text(combo)
	return Combos.effectText(combo.t, Combos.value(combo))
end

function Combos.sizeName(combo) return Combos.SIZES[combo.s] or "" end

local function catNameOf(id, form)
	local cat = Data and Data.Cats[id]
	if not cat then return "Cat " .. id end
	return cat.n[math.max(1, math.min(form or 1, #cat.n))] or cat.n[1] or ("Cat " .. id)
end
Combos.catName = catNameOf

-- the cats needed, as words ("Cat, Tank Cat (Evolved form)...")
function Combos.members(combo)
	local out = {}
	for _, m in ipairs(combo.c) do
		out[#out + 1] = catNameOf(m[1], m[2]) .. ((m[2] >= 3) and " (True form)" or "")
	end
	return table.concat(out, ", ")
end

function Combos.forCat(id)
	if not Combos._byCat then
		local by = {}
		for _, c in ipairs(List.list or {}) do
			for _, m in ipairs(c.c) do
				by[m[1]] = by[m[1]] or {}
				table.insert(by[m[1]], c)
			end
		end
		Combos._byCat = by
	end
	return Combos._byCat[id] or {}
end

-- lineup -> { [catId] = form }
local function formsOf(lineup)
	local forms = {}
	for _, e in ipairs(lineup or {}) do
		local id = tonumber(e[1])
		if id then forms[id] = math.max(forms[id] or 0, tonumber(e[2]) or 1) end
	end
	return forms
end

function Combos.isActive(combo, forms)
	for _, m in ipairs(combo.c) do
		local f = forms[m[1]]
		if not f or f < m[2] then return false end
	end
	return true
end

-- the combos a lineup has, in the game's order
function Combos.active(lineup)
	local forms = formsOf(lineup)
	local seen, out = {}, {}
	for id in pairs(forms) do
		for _, c in ipairs(Combos.forCat(id)) do
			if not seen[c] then
				seen[c] = true
				if Combos.isActive(c, forms) then out[#out + 1] = c end
			end
		end
	end
	table.sort(out, function(a, b) return a.id < b.id end)
	return out
end

-- every active combo added together: { key = value }
function Combos.effects(active)
	local fx = {}
	for _, c in ipairs(active or {}) do
		local e = Combos.EFFECTS[c.t]
		if e then fx[e.key] = (fx[e.key] or 0) + Combos.value(c) end
	end
	for k, v in pairs(fx) do
		local cap = Combos.CAPS[k]
		if cap and v > cap then fx[k] = cap end
	end
	return fx
end

function Combos.forLineup(lineup)
	return Combos.effects(Combos.active(lineup))
end

-- combos a lineup is close to: missing at most `maxMissing` cats (owned = set of ids you have,
-- nil = any cat). -> { { combo, missing = { {id, form}, ... } }, ... } best (fewest missing) first
function Combos.near(lineup, owned, maxMissing)
	maxMissing = maxMissing or 1
	local forms = formsOf(lineup)
	local seen, out = {}, {}
	for id in pairs(forms) do
		for _, c in ipairs(Combos.forCat(id)) do
			if not seen[c] then
				seen[c] = true
				local missing, possible = {}, true
				for _, m in ipairs(c.c) do
					local f = forms[m[1]]
					if not f or f < m[2] then
						missing[#missing + 1] = m
						if owned and not owned[m[1]] then possible = false end
					end
				end
				if possible and #missing > 0 and #missing <= maxMissing then
					out[#out + 1] = { combo = c, missing = missing }
				end
			end
		end
	end
	table.sort(out, function(a, b)
		if #a.missing ~= #b.missing then return #a.missing < #b.missing end
		return a.combo.id < b.combo.id
	end)
	return out
end

-- one line per effect, for the screens ("Attack +25%  |  Start with +300 money")
function Combos.summary(fx)
	local parts = {}
	for t = 0, 24 do
		local e = Combos.EFFECTS[t]
		if e and fx[e.key] and fx[e.key] ~= 0 then parts[#parts + 1] = string.format(e.text, fx[e.key]) end
	end
	return parts
end

return Combos
