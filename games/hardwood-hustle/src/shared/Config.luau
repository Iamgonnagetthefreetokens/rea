--!strict
-- Hardwood Hustle: every gameplay tunable lives here so balancing never
-- requires touching logic. Distances are studs (1 ft ~= 0.9 studs).

local Config = {}

Config.TeamSize = 3 -- players per side; humans replace CPU roster slots
Config.Quarters = 4
Config.QuarterLength = 120 -- seconds of game clock per quarter
Config.ShotClock = 24
Config.OffensiveReboundShotClock = 14
Config.DeadBallPause = 1.25 -- seconds between a whistle and the inbound
Config.PregameCountdown = 6
Config.PostgameDuration = 10

Config.Court = {
	Length = 84,
	Width = 46,
	RimHeight = 9,
	RimInset = 4.7, -- rim centre distance from the baseline
	RimRadius = 0.85,
	ThreeRadius = 21,
	CornerThreeZ = 19.8, -- straight corner-three line distance from the long axis
	PaintWidth = 14.4,
	PaintLength = 17,
	OutOfBoundsGrace = 0.75,
}

-- Shot meter: the bar fills from 0 to 1 over FillTime. Releasing inside the
-- perfect window is a green release; the good window is a clean release.
Config.Meter = {
	FillTime = 0.85,
	PerfectCenter = 0.82,
	PerfectHalfWidth = 0.035,
	GoodHalfWidth = 0.11,
	AutoReleaseAt = 1.35, -- server force-releases a held shot (very late)
}

Config.Ranges = {
	Dunk = 4.5,
	Layup = 8,
	MaxShot = 40,
}

Config.Movement = {
	WalkSpeed = 16,
	SprintSpeed = 23,
	BallHandlerFactor = 0.93,
	ReachPenaltySpeed = 9,
	ReachPenaltyTime = 0.6,
}

Config.Ball = {
	Diameter = 1.25,
	PickupRadius = 3.6,
	PickupMaxHeight = 7.5,
	PassSpeed = 75,
	InterceptLane = 2.6,
	DribbleRate = 9,
}

Config.Defense = {
	StealRange = 6,
	StealCooldown = 1.1,
	BlockRange = 7.5,
	BlockWindow = 0.32, -- seconds after release a shot can still be blocked
	BlockCooldown = 0.9,
}

Config.Teams = {
	Home = {
		Name = "Cranes",
		City = "Columbus",
		Color = Color3.fromRGB(230, 92, 40),
		Accent = Color3.fromRGB(255, 214, 102),
		BrickColor = "Neon orange",
	},
	Away = {
		Name = "Comets",
		City = "Riverside",
		Color = Color3.fromRGB(52, 120, 230),
		Accent = Color3.fromRGB(190, 230, 255),
		BrickColor = "Bright blue",
	},
}

return Config
