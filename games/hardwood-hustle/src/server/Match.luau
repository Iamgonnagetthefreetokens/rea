--!nonstrict
-- Game flow: tip-off, clocks, scoring, possessions, violations, quarters,
-- overtime and the final buzzer. Publishes everything the HUD needs as
-- attributes on ReplicatedStorage.HoopsState.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Hoops")
local Config = require(Shared.Config)
local Geometry = require(Shared.Geometry)
local Athletes = require(script.Parent.Athletes)
local Ball = require(script.Parent.Ball)
local Remotes = require(script.Parent.Remotes)

type Athlete = Athletes.Athlete
type TeamId = Geometry.TeamId

local Match = {}

export type Phase = "Pregame" | "Live" | "Dead" | "Break" | "Final"

Match.phase = "Pregame" :: Phase
Match.offense = "Home" :: TeamId
Match.score = { Home = 0, Away = 0 }
Match.quarter = 1
Match.clock = Config.QuarterLength
Match.shotClock = Config.ShotClock
Match.points = {} :: { [number]: number }

local phaseEndsAt = 0
local afterPause: (() -> ())? = nil
local rimWasHit = false
local bannerSeq = 0
local now = 0
local lastPublish = -math.huge
local PUBLISH_INTERVAL = 0.05

local state = Remotes.State

local function publish(force: boolean?)
	if not force and now - lastPublish < PUBLISH_INTERVAL then
		return
	end
	lastPublish = now
	state:SetAttribute("Phase", Match.phase)
	state:SetAttribute("Quarter", Match.quarter)
	state:SetAttribute("Clock", math.max(0, Match.clock))
	state:SetAttribute("ShotClock", math.max(0, Match.shotClock))
	state:SetAttribute("HomeScore", Match.score.Home)
	state:SetAttribute("AwayScore", Match.score.Away)
	state:SetAttribute("Offense", Match.offense)
	local holder = Ball.holder
	state:SetAttribute("HolderId", if holder then holder.id else 0)
	state:SetAttribute("PhaseEndsIn", math.max(0, phaseEndsAt - now))
end

function Match.announce(text: string, team: TeamId?)
	bannerSeq += 1
	state:SetAttribute("Banner", text)
	state:SetAttribute("BannerTeam", team or "")
	state:SetAttribute("BannerSeq", bannerSeq)
end

function Match.isLive(): boolean
	return Match.phase == "Live"
end

local function pause(seconds: number, phase: Phase, after: () -> ())
	Match.phase = phase
	phaseEndsAt = now + seconds
	afterPause = after
end

local function addPoints(a: Athlete, pts: number)
	Match.points[a.id] = (Match.points[a.id] or 0) + pts
	local player = a.player
	if player then
		local stats = player:FindFirstChild("leaderstats")
		local value = stats and stats:FindFirstChild("PTS") :: IntValue?
		if value then
			value.Value += pts
		end
	end
end

-- Give the ball to `team`, choosing whoever is nearest `spot` and walking
-- them to an in-bounds point there.
local function inbound(team: TeamId, spot: Vector3)
	local x = math.clamp(spot.X, -Config.Court.Length / 2 + 1, Config.Court.Length / 2 - 1)
	local z = math.clamp(spot.Z, -Config.Court.Width / 2 + 1, Config.Court.Width / 2 - 1)
	local receiver = Athletes.nearest(Athletes.forTeam(team), Vector3.new(x, 0, z))
	if not receiver then
		Match.offense = team
		Ball.dead(Vector3.new(x, 1, z))
		pause(1, "Dead", function()
			inbound(team, spot)
		end)
		return
	end
	Athletes.teleport(receiver, x, z, Geometry.rimX(team))
	Match.offense = team
	Match.shotClock = Config.ShotClock
	rimWasHit = false
	Match.phase = "Live"
	Ball.give(receiver)
end

function Match.tipOff()
	for _, a in Athletes.all() do
		if Athletes.active(a) then
			local x, z = Geometry.tipOffSpot(a.team, a.slot)
			Athletes.teleport(a, x, z, 0)
			a.shootStartedAt = nil
		end
	end
	Match.shotClock = Config.ShotClock
	rimWasHit = false
	Match.phase = "Live"
	Ball.loose(Vector3.new(0, 9, 0), Vector3.new(0, 18, 0))
	Match.announce(if Match.quarter > Config.Quarters then "OVERTIME!" else "TIP-OFF!")
end

local function newGame()
	Match.score = { Home = 0, Away = 0 }
	Match.points = {}
	Match.quarter = 1
	Match.clock = Config.QuarterLength
	for _, player in Players:GetPlayers() do
		local stats = player:FindFirstChild("leaderstats")
		local value = stats and stats:FindFirstChild("PTS") :: IntValue?
		if value then
			value.Value = 0
		end
	end
	Ball.dead(Vector3.new(0, 1, 0))
	Match.announce("NEW GAME")
	pause(Config.PregameCountdown, "Pregame", Match.tipOff)
end

local function endOfPeriod()
	for _, a in Athletes.all() do
		a.shootStartedAt = nil
	end
	local home, away = Match.score.Home, Match.score.Away
	if Match.quarter >= Config.Quarters and home ~= away then
		local winner: TeamId = if home > away then "Home" else "Away"
		local info = Config.Teams[winner]
		Ball.dead(Vector3.new(0, 1, 0))
		Match.announce(string.format("FINAL  %s %s WIN", string.upper(info.City), string.upper(info.Name)), winner)
		pause(Config.PostgameDuration, "Final", newGame)
		return
	end
	local label = if Match.quarter >= Config.Quarters then "END OF REGULATION" else "END OF Q" .. Match.quarter
	if Match.quarter > Config.Quarters then
		label = "END OF OT"
	end
	Match.announce(label)
	Ball.dead(Vector3.new(0, 1, 0))
	pause(4, "Break", function()
		Match.quarter += 1
		Match.clock = if Match.quarter > Config.Quarters
			then math.max(30, Config.QuarterLength / 2)
			else Config.QuarterLength
		Match.tipOff()
	end)
end

function Match.turnover(team: TeamId, reason: string, spot: Vector3)
	if Match.phase ~= "Live" then
		return
	end
	for _, a in Athletes.all() do
		a.shootStartedAt = nil
	end
	Match.announce(reason, team)
	Ball.dead(Vector3.new(spot.X, Config.Ball.Diameter / 2, spot.Z))
	pause(Config.DeadBallPause, "Dead", function()
		inbound(team, spot)
	end)
end

function Match.scored(team: TeamId, pts: number, shooter: Athlete?, label: string?)
	if Match.phase ~= "Live" then
		return
	end
	Match.score[team] += pts
	if shooter then
		addPoints(shooter, pts)
	end
	local who = if shooter then string.upper(shooter.name) else ""
	Match.announce(string.format("+%d %s%s", pts, who, if label then "  " .. label else ""), team)
	local receiving = Geometry.other(team)
	local baselineX = Geometry.attackSign(team) * (Config.Court.Length / 2 - 1)
	Ball.dead(Vector3.new(Geometry.rimX(team), 0.7, 0))
	pause(Config.DeadBallPause, "Dead", function()
		inbound(receiving, Vector3.new(baselineX, 0, 3))
	end)
end

function Match.rimHit()
	rimWasHit = true
end

function Match.handlePossession(a: Athlete)
	if a.team ~= Match.offense then
		Match.offense = a.team
		Match.shotClock = Config.ShotClock
	elseif rimWasHit then
		Match.shotClock = math.max(Match.shotClock, Config.OffensiveReboundShotClock)
	end
	rimWasHit = false
	publish(true) -- HUD/buttons should flip to SHOOT/PASS immediately
end

function Match.handleOutOfBounds(lastTouch: Athlete?)
	local pos = Ball.position()
	local team: TeamId = if lastTouch then Geometry.other(lastTouch.team) else Geometry.other(Match.offense)
	Match.turnover(team, "OUT OF BOUNDS", pos)
end

function Match.init()
	Ball.onPossess = Match.handlePossession
	Ball.onOutOfBounds = Match.handleOutOfBounds
	Ball.dead(Vector3.new(0, 1, 0))
	pause(Config.PregameCountdown, "Pregame", Match.tipOff)
	publish(true)
end

function Match.step(dt: number, t: number)
	now = t
	if Match.phase ~= "Live" then
		if afterPause and now >= phaseEndsAt then
			local fn = afterPause
			afterPause = nil
			fn()
		end
		publish()
		return
	end

	Match.clock -= dt
	-- The shot clock is off while a shot is in the air or after it hits rim.
	local shotInAir = Ball.state == "Flight" and Ball.flight ~= nil and (Ball.flight :: any).kind ~= "Pass"
	if not shotInAir and not rimWasHit then
		Match.shotClock -= dt
	end

	if Match.clock <= 0 then
		Match.clock = 0
		if not shotInAir then
			endOfPeriod()
			publish()
			return
		end
	end

	if Match.shotClock <= 0 and not shotInAir and not rimWasHit then
		Match.shotClock = 0
		local spot = if Ball.holder then Athletes.position(Ball.holder :: Athlete) else Ball.position()
		Match.turnover(Geometry.other(Match.offense), "SHOT CLOCK VIOLATION", spot)
	end

	local holder = Ball.holder
	if holder and Match.phase == "Live" then
		local p = Athletes.position(holder)
		if not Geometry.inBounds(p.X, p.Z, Config.Court.OutOfBoundsGrace) then
			Match.turnover(Geometry.other(holder.team), "STEPPED OUT", p)
		end
	end

	publish()
end

return Match
