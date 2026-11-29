--[[
Cat level-up and evolution rules (no UI, so the server can use them too).
  state.levels[catId] / state.forms[catId] / state.xp / state.fruit[itemId], see UpgradeScreen.lua.
  state.onUpgrade(kind, catId)  optional: called after a successful "levelUp" / "evolve"
    (the account roster uses it to ask the server to do the same upgrade)
]]
local UpgradeRules = {}
function UpgradeRules.levelOf(state, Config, id)
	return (state.levels and state.levels[id]) or state.level or Config.DEFAULT_CAT_LEVEL
end

function UpgradeRules.maxLevel(cat, Config)
	local ml = (cat.ml and cat.ml > 0) and cat.ml or (Config.MAX_CAT_LEVEL or 50)
	return ml + (cat.mp or 0)
end

-- XP to go from `level` to level + 1
function UpgradeRules.levelCost(cat, level)
	local xp = cat.xp or {}
	local base = xp[((level - 1) % 10) + 1] or 0
	if base <= 0 then base = 200 * (((level - 1) % 10) + 1) end
	-- (v11: levels 31+ cost the same as levels 21-30 - the original moves them to Catseyes instead of
	-- ever-bigger XP bills, which made high levels a wall here)
	return base * math.min(3, math.floor((level - 1) / 10) + 1)
end

-- the evolution data for reaching `form` (3 = true form, 4 = ultra form), or nil
function UpgradeRules.evolveData(cat, form)
	if form == 3 then return cat.tf or nil end
	if form == 4 then return cat.uf or nil end
	return nil
end

function UpgradeRules.unlockedForm(state, cat, id)
	local f = state.forms and state.forms[id]
	if f then return math.min(f, #cat.f) end
	-- forms without catfruit requirements are open from the start
	local open = math.min(2, #cat.f)
	for form = 3, #cat.f do
		if UpgradeRules.evolveData(cat, form) then break end
		open = form
	end
	return open
end

-- can `id` evolve to its next form now? returns nextForm, reason ("ok" | "level" | "fruit" | "xp" | nil)
function UpgradeRules.evolveStatus(state, Config, Data, id)
	local cat = Data.Cats[id]
	local cur = UpgradeRules.unlockedForm(state, cat, id)
	local nextForm = cur + 1
	if nextForm > #cat.f then return nil end
	local level = UpgradeRules.levelOf(state, Config, id)
	if nextForm == 2 then return nextForm, (level >= 10) and "ok" or "level" end
	local ev = UpgradeRules.evolveData(cat, nextForm)
	if not ev then return nextForm, "ok" end
	if level < ev[1] then return nextForm, "level" end
	for _, m in ipairs(ev[3] or {}) do
		if ((state.fruit or {})[m[1]] or 0) < m[2] then return nextForm, "fruit" end
	end
	if (state.xp or 0) < (ev[2] or 0) then return nextForm, "xp" end
	return nextForm, "ok"
end

function UpgradeRules.evolve(state, Config, Data, id)
	local nextForm, why = UpgradeRules.evolveStatus(state, Config, Data, id)
	if why ~= "ok" then return false end
	local cat = Data.Cats[id]
	local ev = UpgradeRules.evolveData(cat, nextForm)
	if ev then
		for _, m in ipairs(ev[3] or {}) do state.fruit[m[1]] = state.fruit[m[1]] - m[2] end
		state.xp = state.xp - (ev[2] or 0)
	end
	state.forms = state.forms or {}
	state.forms[id] = nextForm
	if state.onUpgrade then state.onUpgrade("evolve", id) end
	return true, nextForm
end

function UpgradeRules.levelUp(state, Config, Data, id)
	local cat = Data.Cats[id]
	local level = UpgradeRules.levelOf(state, Config, id)
	if level >= UpgradeRules.maxLevel(cat, Config) then return false end
	local cost = UpgradeRules.levelCost(cat, level)
	if (state.xp or 0) < cost then return false end
	state.xp = state.xp - cost
	state.levels = state.levels or {}
	state.levels[id] = level + 1
	if state.onUpgrade then state.onUpgrade("levelUp", id) end
	return true
end

return UpgradeRules
