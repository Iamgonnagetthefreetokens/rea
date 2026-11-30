--[[
Computer opponents for Cat vs Cat (pure Lua, unit-tested outside Studio).

  local ai = VersusAI.new(battle, "enemy", level, rng, style)   -- level 1..#VersusAI.LEVELS
  ai:step()                                                     -- call once before every battle:step()
  VersusAI.lineup(level, Data, Gacha, rng, style) -> { {catId, form, level}, ... }

v11: the thinking lives in CatAI.lua (the same brain plays Cat CPU and AI vs AI). Each level is a
stronger opponent: better cats (basic cats first, then Rares, Super Rares and Ubers from the game's
own Rare Cat Capsule sets), higher cat levels and evolved forms, faster decisions, fewer mistakes,
saving up for its best cats, Worker Cat timing and Cat Cannon shots at crowds. Every match it
builds a NEW random lineup and picks a random playing style, so no two opponents feel the same.
]]
local function sibling(name)
	local ok, m = pcall(function() return require(script.Parent[name]) end)
	if ok and m then return m end
	return rawget(_G, name)
end
local CatAI = sibling("CatAI")

local VersusAI = {}
VersusAI.__index = VersusAI

-- the five ranked / Cat vs Cat levels (CatAI has a 6th, Mythic, for AI vs AI)
VersusAI.LEVELS = {}
for i = 1, #CatAI.LEVELS do
	local L, S = CatAI.LEVELS[i], CatAI.LINEUP_SPEC[i]
	VersusAI.LEVELS[i] = { name = L.name, lv = S.catLevel, form = S.form, think = L.think }
end

local function defaultRng(a, b) return math.random(a, b) end

function VersusAI.pickStyle(level, rng)
	rng = rng or defaultRng
	-- weaker opponents play plainly; stronger ones use every style
	if level <= 1 then return "balanced" end
	local order = CatAI.STYLE_ORDER
	return order[rng(1, #order)]
end

function VersusAI.lineup(level, Data, Gacha, rng, style)
	level = math.max(1, math.min(level or 1, #CatAI.LINEUP_SPEC))
	return CatAI.lineup(Data, Gacha, { level = level, style = style, rng = rng or defaultRng })
end

function VersusAI.new(battle, side, level, rng, style)
	return CatAI.new(battle, side or "enemy", { level = level or 1, rng = rng or defaultRng, style = style or "balanced" })
end

VersusAI.STYLES = CatAI.STYLES
return VersusAI
