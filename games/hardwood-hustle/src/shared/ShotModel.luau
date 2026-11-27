--!strict
-- Pure shot-resolution math. No Roblox APIs: randomness is injected so the
-- model can be unit-tested and the server stays the single source of truth.

local Config = require(script.Parent.Config)

local ShotModel = {}

export type ShotType = "Dunk" | "Layup" | "Mid" | "Three"
export type Grade = "Perfect" | "Good" | "Early" | "Late"

export type ShotInput = {
	shotType: ShotType,
	distance: number,
	rating: number, -- 0..100 rating for this shot type
	timing: number?, -- meter fraction at release; nil = no meter (auto shot)
	contest: number, -- 0 (wide open) .. 1 (smothered)
	alleyOop: boolean?,
}

local BASE: { [ShotType]: number } = {
	Dunk = 0.9,
	Layup = 0.66,
	Mid = 0.46,
	Three = 0.36,
}

local CONTEST_WEIGHT: { [ShotType]: number } = {
	Dunk = 0.25,
	Layup = 0.45,
	Mid = 0.5,
	Three = 0.55,
}

local function clamp(v: number, lo: number, hi: number): number
	return math.max(lo, math.min(hi, v))
end

function ShotModel.classify(distance: number, isThree: boolean, canDunk: boolean): ShotType
	if isThree then
		return "Three"
	elseif distance <= Config.Ranges.Dunk and canDunk then
		return "Dunk"
	elseif distance <= Config.Ranges.Layup then
		return "Layup"
	end
	return "Mid"
end

-- Grade a meter release and return the multiplier applied to make chance.
function ShotModel.grade(timing: number): (Grade, number)
	local m = Config.Meter
	local offset = timing - m.PerfectCenter
	local absOffset = math.abs(offset)
	if absOffset <= m.PerfectHalfWidth then
		return "Perfect", 1.4
	elseif absOffset <= m.GoodHalfWidth then
		return "Good", 1.0
	end
	-- Outside the good window the multiplier decays toward 0.15.
	local miss = absOffset - m.GoodHalfWidth
	local mult = clamp(0.75 - miss * 2.4, 0.15, 0.75)
	return (if offset < 0 then "Early" else "Late"), mult
end

-- 0 when the nearest defender is far away, 1 when they are right on the shooter.
function ShotModel.contest(defenderDistance: number): number
	return clamp((8 - defenderDistance) / 6, 0, 1)
end

function ShotModel.makeChance(input: ShotInput): number
	local chance = BASE[input.shotType]

	-- Ratings swing chance by roughly +/-18 points around a 60 rating.
	chance += (input.rating - 60) / 100 * 0.45

	-- Deep shots fall off past the line.
	if input.shotType == "Three" then
		local deep = input.distance - (Config.Court.ThreeRadius + 2)
		if deep > 0 then
			chance -= deep * 0.025
		end
	elseif input.shotType == "Mid" then
		chance -= math.max(0, input.distance - 12) * 0.006
	end

	chance *= 1 - CONTEST_WEIGHT[input.shotType] * input.contest

	if input.timing ~= nil then
		local _, mult = ShotModel.grade(input.timing)
		-- Rim attacks lean less on timing than jumpers do.
		if input.shotType == "Dunk" or input.shotType == "Layup" then
			mult = 1 + (mult - 1) * 0.5
		end
		chance *= mult
	end

	if input.alleyOop then
		chance = chance * 0.9 + 0.05
	end

	return clamp(chance, 0.02, 0.97)
end

-- How a CPU "releases" the meter: centred on perfect, tighter with rating.
-- `gaussian` must return a standard normal sample.
function ShotModel.cpuTiming(rating: number, gaussian: () -> number): number
	local sd = 0.02 + (100 - clamp(rating, 0, 100)) / 100 * 0.11
	return Config.Meter.PerfectCenter + gaussian() * sd
end

-- Probability a steal attempt succeeds.
function ShotModel.stealChance(steal: number, handle: number): number
	return clamp(0.2 + (steal - handle) / 220, 0.04, 0.5)
end

-- Probability a block attempt succeeds; the shooter's height advantage
-- is folded into the rim-attack penalty.
function ShotModel.blockChance(block: number, shotType: ShotType, distance: number): number
	local base = 0.22 + (block - 60) / 100 * 0.5
	if shotType == "Three" then
		base *= 0.6
	elseif shotType == "Dunk" then
		base *= 0.7
	end
	base *= clamp(1.2 - distance / 10, 0.3, 1.2)
	return clamp(base, 0.03, 0.75)
end

-- Probability that a defender standing `laneDistance` from a pass lane grabs it.
function ShotModel.interceptChance(steal: number, laneDistance: number): number
	if laneDistance > Config.Ball.InterceptLane then
		return 0
	end
	local closeness = 1 - laneDistance / Config.Ball.InterceptLane
	return clamp(closeness * (0.15 + steal / 400), 0, 0.45)
end

return ShotModel
