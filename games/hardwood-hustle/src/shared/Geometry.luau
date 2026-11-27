--!strict
-- Pure court geometry on the floor plane (x along the court, z across it).
-- Kept free of Roblox types so it can be unit-tested outside Studio.

local Config = require(script.Parent.Config)

local Geometry = {}

export type TeamId = "Home" | "Away"

local court = Config.Court

-- Home attacks the hoop at +X, Away attacks the hoop at -X.
function Geometry.attackSign(team: TeamId): number
	return if team == "Home" then 1 else -1
end

function Geometry.other(team: TeamId): TeamId
	return if team == "Home" then "Away" else "Home"
end

function Geometry.rimX(team: TeamId): number
	return Geometry.attackSign(team) * (court.Length / 2 - court.RimInset)
end

function Geometry.distanceToRim(team: TeamId, x: number, z: number): number
	local dx = x - Geometry.rimX(team)
	return math.sqrt(dx * dx + z * z)
end

-- Distance measured from the rim toward half court (negative = behind the rim).
function Geometry.alongFromRim(team: TeamId, x: number): number
	return (Geometry.rimX(team) - x) * Geometry.attackSign(team)
end

-- Three-point test: straight lines in the corners, an arc everywhere else.
function Geometry.isThree(team: TeamId, x: number, z: number): boolean
	local along = Geometry.alongFromRim(team, x)
	local cornerBreak = math.sqrt(court.ThreeRadius ^ 2 - court.CornerThreeZ ^ 2)
	if along < cornerBreak then
		return math.abs(z) >= court.CornerThreeZ
	end
	return Geometry.distanceToRim(team, x, z) >= court.ThreeRadius
end

function Geometry.inBounds(x: number, z: number, grace: number?): boolean
	local g = grace or 0
	return math.abs(x) <= court.Length / 2 + g and math.abs(z) <= court.Width / 2 + g
end

-- Floor spots (x, z) an offence spreads to, relative to the hoop it attacks.
-- Index 1 is the ball handler's preferred spot.
local SPACING = {
	{ along = 24, z = 0 }, -- top of the key
	{ along = 15, z = -17 }, -- left wing
	{ along = 15, z = 17 }, -- right wing
	{ along = 2, z = -20.5 }, -- left corner
	{ along = 4, z = 6 }, -- dunker spot / short roll
}

function Geometry.spacingSpot(team: TeamId, index: number): (number, number)
	local spot = SPACING[((index - 1) % #SPACING) + 1]
	local x = Geometry.rimX(team) - Geometry.attackSign(team) * spot.along
	return x, spot.z
end

-- Starting positions for the tip-off: each team lines up on its own half.
function Geometry.tipOffSpot(team: TeamId, index: number): (number, number)
	local sign = Geometry.attackSign(team)
	local zs = { 0, -10, 10, -18, 18 }
	local x = -sign * (if index == 1 then 3 else 10 + index)
	return x, zs[((index - 1) % #zs) + 1]
end

return Geometry
