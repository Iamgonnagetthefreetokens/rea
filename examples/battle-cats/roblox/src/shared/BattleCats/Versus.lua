--[[
Cat vs Cat: shared rules for the multiplayer mode (used by the server and every client, and by
the tests). Pure Lua.

Multiplayer works in "lockstep": the server runs the authoritative battle, decides on which frame
each player's button press happens, and sends the presses to both players. Both players' games run
the very same simulation (same seed, same presses on the same frames), so they always show the same
battle without sending whole battle states over the network.

  Versus.stage(Config)                     the battlefield (no enemy waves, two cat bases)
  Versus.sanitizeLineup(lineup, Data, Config)
  Versus.newBattle(Battle, Config, Data, seed, catLineup, enemyLineup, rules, baseHp)
  Versus.apply(battle, input)              input = { f = frame, s = "cat"|"enemy", a = "deploy"|"wallet"|"cannon", i = slot }
]]

local Versus = {}

Versus.WIDTH = 4600
Versus.BASE_HP = 60000
Versus.REMOTE = "BattleCatsVersus"
Versus.TICK_EVERY = 2            -- the server sends the confirmed frame every N frames
Versus.MAX_INPUTS_PER_SECOND = 20

function Versus.stage(Config)
	return {
		name = "Cat vs Cat", width = Versus.WIDTH, baseHp = Versus.BASE_HP, maxEnemies = 0,
		bg = Config.VERSUS_BACKGROUND or 0, castle = "ec000", xp = 0, energy = 0, e = {},
	}
end

-- the shared seeded generator (Rng.lua, v11): exact in double precision, so the server and every
-- client produce the same numbers from the same seed
local function sibling(name)
	local ok, m = pcall(function() return require(script.Parent[name]) end)
	if ok and m then return m end
	return rawget(_G, name)
end
local Rng = sibling("Rng")
Versus.Rng = Rng

function Versus.rng(seed)
	return Rng.new(seed or 1)
end

-- keep only real cats, valid forms and levels, at most 10
function Versus.sanitizeLineup(lineup, Data, Config)
	local out, seen = {}, {}
	if type(lineup) ~= "table" then return out end
	for _, e in ipairs(lineup) do
		if #out >= 10 then break end
		if type(e) == "table" then
			local id, form, level = tonumber(e[1]), tonumber(e[2]) or 1, tonumber(e[3]) or Config.DEFAULT_CAT_LEVEL
			local cat = id and Data.Cats[id]
			if cat and not seen[id] then
				seen[id] = true
				form = math.max(1, math.min(math.floor(form), #cat.f))
				local maxLv = ((cat.ml and cat.ml > 0) and cat.ml or Config.MAX_CAT_LEVEL) + (cat.mp or 0)
				level = math.max(1, math.min(math.floor(level), maxLv))
				-- [4] = the roster's stat bonus (Progression.lua), kept within sane bounds
				local bonus = tonumber(e[4])
				out[#out + 1] = { id, form, level, bonus and math.max(1, math.min(bonus, 4)) or nil }
			end
		end
	end
	if #out == 0 then
		for i, e in ipairs(Config.DEFAULT_LINEUP) do out[i] = { e[1], e[2], Config.DEFAULT_CAT_LEVEL } end
	end
	return out
end

-- rules / baseHp: from a game mode (VersusModes.build); stage: optional battlefield override (sandbox)
function Versus.newBattle(Battle, Config, Data, seed, catLineup, enemyLineup, rules, baseHp, stage)
	local hp = baseHp or Versus.BASE_HP
	return Battle.new({
		config = Config, data = Data, stage = stage or Versus.stage(Config), random = Versus.rng(seed),
		lineup = catLineup, enemyLineup = enemyLineup,
		catBaseHp = hp, enemyBaseHp = hp, rules = rules,
	})
end

function Versus.apply(battle, input)
	local s = (input.s == "enemy") and "enemy" or "cat"
	if input.a == "deploy" then return battle:deploy(tonumber(input.i) or 0, s)
	elseif input.a == "wallet" then return battle:upgradeWallet(s)
	elseif input.a == "cannon" then return battle:fireCannon(s) end
	return false
end

return Versus
