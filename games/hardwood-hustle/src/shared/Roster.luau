--!strict
-- Original fictional rosters and archetype-driven ratings.
-- Randomness is injected (`rand(lo, hi)` returning an integer) for testability.

local Roster = {}

export type Ratings = {
	Three: number,
	Mid: number,
	Inside: number,
	Dunk: number,
	Pass: number,
	Handle: number,
	Steal: number,
	Block: number,
	Speed: number,
}

export type Prospect = {
	name: string,
	archetype: string,
	ratings: Ratings,
}

local FIRST = {
	"Dex", "Marlo", "Jalen", "Tobi", "Kenji", "Rafa", "Quill", "Bo", "Ezra", "Niko",
	"Cyrus", "Lonnie", "Arlo", "Desmond", "Theo", "Ozzie", "Malik", "Iggy", "Rory", "Sol",
}

local LAST = {
	"Hartwell", "Okafor-Bell", "Vance", "Pikes", "Lindqvist", "Moreau", "Battle", "Quarles",
	"Ashby", "Truitt", "Nwosu", "Castellano", "Brightwater", "Fenn", "Delacroix", "Ruddock",
}

-- Each archetype: rating centre for every attribute (+/- spread at roll time).
local ARCHETYPES: { [string]: Ratings } = {
	Sharpshooter = { Three = 88, Mid = 80, Inside = 58, Dunk = 45, Pass = 62, Handle = 66, Steal = 52, Block = 35, Speed = 70 },
	Slasher = { Three = 55, Mid = 64, Inside = 85, Dunk = 86, Pass = 58, Handle = 76, Steal = 58, Block = 45, Speed = 86 },
	Playmaker = { Three = 70, Mid = 70, Inside = 66, Dunk = 52, Pass = 90, Handle = 88, Steal = 70, Block = 34, Speed = 82 },
	Rim_Protector = { Three = 30, Mid = 50, Inside = 82, Dunk = 88, Pass = 52, Handle = 40, Steal = 50, Block = 90, Speed = 58 },
	Two_Way = { Three = 70, Mid = 70, Inside = 70, Dunk = 66, Pass = 64, Handle = 68, Steal = 80, Block = 64, Speed = 74 },
}

local ORDER = { "Playmaker", "Sharpshooter", "Rim_Protector", "Slasher", "Two_Way" }

local function clampRating(v: number): number
	return math.max(25, math.min(99, v))
end

function Roster.archetypes(): { string }
	return table.clone(ORDER)
end

function Roster.displayArchetype(archetype: string): string
	return (string.gsub(archetype, "_", " "))
end

function Roster.roll(archetype: string, rand: (number, number) -> number, spread: number?): Ratings
	local centre = ARCHETYPES[archetype] or ARCHETYPES.Two_Way
	local s = spread or 6
	local out = {} :: any
	for key, value in centre do
		out[key] = clampRating(value + rand(-s, s))
	end
	return out :: Ratings
end

-- Builds a lineup whose slots follow a balanced archetype order.
function Roster.lineup(size: number, rand: (number, number) -> number): { Prospect }
	local used: { [string]: boolean } = {}
	local lineup = {}
	for i = 1, size do
		local archetype = ORDER[((i - 1) % #ORDER) + 1]
		local name
		repeat
			name = FIRST[rand(1, #FIRST)] .. " " .. LAST[rand(1, #LAST)]
		until not used[name]
		used[name] = true
		table.insert(lineup, {
			name = name,
			archetype = archetype,
			ratings = Roster.roll(archetype, rand),
		})
	end
	return lineup
end

-- Overall shown on the HUD/name tags.
function Roster.overall(r: Ratings): number
	local best = math.max(r.Three, r.Inside, r.Pass, r.Block, r.Steal)
	local avg = (r.Three + r.Mid + r.Inside + r.Dunk + r.Pass + r.Handle + r.Steal + r.Block + r.Speed) / 9
	return math.floor(avg * 0.7 + best * 0.3 + 0.5)
end

return Roster
