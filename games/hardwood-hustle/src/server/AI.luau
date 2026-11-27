--!nonstrict
-- CPU brain for every roster slot not controlled by a human. Each CPU thinks
-- a few times per second: spacing and cutting on offence, man-to-man on
-- defence, crashing the glass on shots and chasing loose balls.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Hoops")
local Config = require(Shared.Config)
local Geometry = require(Shared.Geometry)
local ShotModel = require(Shared.ShotModel)
local Athletes = require(script.Parent.Athletes)
local Ball = require(script.Parent.Ball)
local Match = require(script.Parent.Match)
local Actions = require(script.Parent.Actions)

type Athlete = Athletes.Athlete

local AI = {}

local rng = Random.new()
local THINK_INTERVAL = 0.18

local function gaussian(): number
	local u1 = math.max(rng:NextNumber(), 1e-6)
	local u2 = rng:NextNumber()
	return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
end

local function clampToCourt(p: Vector3): Vector3
	local hl = Config.Court.Length / 2 - 1.5
	local hw = Config.Court.Width / 2 - 1.5
	return Vector3.new(math.clamp(p.X, -hl, hl), 0, math.clamp(p.Z, -hw, hw))
end

local function moveTo(a: Athlete, target: Vector3, sprint: boolean?)
	local h = a.humanoid
	if not h then
		return
	end
	local goal = clampToCourt(target)
	local here = Athletes.position(a)
	local flatDist = Vector3.new(goal.X - here.X, 0, goal.Z - here.Z).Magnitude
	a.sprinting = sprint == true or flatDist > 14
	if flatDist < 0.8 then
		h:Move(Vector3.zero)
	else
		h:MoveTo(Vector3.new(goal.X, here.Y, goal.Z))
	end
end

local function face(a: Athlete, target: Vector3)
	local root = a.root
	if root then
		local p = root.Position
		local look = Vector3.new(target.X, p.Y, target.Z)
		if (look - p).Magnitude > 0.1 then
			root.CFrame = CFrame.lookAt(p, look)
		end
	end
end

local function rimFloor(team: Geometry.TeamId): Vector3
	return Vector3.new(Geometry.rimX(team), 0, 0)
end

local function openness(a: Athlete): number
	local _, d = Athletes.nearest(Athletes.forTeam(Geometry.other(a.team)), Athletes.position(a))
	return d
end

local function indexInTeam(a: Athlete, list: { Athlete }): number
	for i, other in list do
		if other == a then
			return i
		end
	end
	return 1
end

-- Ball handler decisions.
local function runHandler(a: Athlete, now: number)
	local pos = Athletes.position(a)
	local team = a.team
	local rim = rimFloor(team)
	local dist = Geometry.distanceToRim(team, pos.X, pos.Z)
	local defender, dd = Athletes.nearest(Athletes.forTeam(Geometry.other(team)), pos)
	local contest = ShotModel.contest(dd)
	local cpu = a.cpu

	if a.shootStartedAt then
		return -- mid-gather; release is already scheduled
	end
	if Ball.holder ~= cpu.lastHolder then
		cpu.lastHolder = Ball.holder
	end
	cpu.heldSince = cpu.heldSince or now
	local held = now - cpu.heldSince

	local function releaseJumper()
		if Actions.shootStart(a) == "meter" then
			local timing = ShotModel.cpuTiming(a.ratings[if Geometry.isThree(team, pos.X, pos.Z) then "Three" else "Mid"], gaussian)
			task.delay(math.max(0.1, timing * Config.Meter.FillTime), function()
				if Ball.holder == a then
					Actions.shootRelease(a, timing)
				end
			end)
		end
	end

	if dist <= Config.Ranges.Layup then
		Actions.shootStart(a)
		return
	end
	if Match.shotClock < 3 then
		releaseJumper()
		return
	end

	if now >= (cpu.decideAt or 0) then
		cpu.decideAt = now + rng:NextNumber(0.3, 0.55)

		-- A human (or cutter) calling for the ball gets priority.
		for _, mate in Athletes.forTeam(team) do
			if mate ~= a and now - (mate.cpu.calledAt or -10) < 1.5 then
				Actions.pass(a, nil, mate)
				mate.cpu.calledAt = -10
				return
			end
		end

		-- Lob to a cutter near the rim.
		for _, mate in Athletes.forTeam(team) do
			local mp = Athletes.position(mate)
			if mate ~= a and mate.cpu.cutUntil and now < mate.cpu.cutUntil
				and Geometry.distanceToRim(team, mp.X, mp.Z) < Config.Ranges.Layup + 2
				and openness(mate) > 3.5 and rng:NextNumber() < a.ratings.Pass / 140 then
				Actions.pass(a, nil, mate)
				return
			end
		end

		local three = Geometry.isThree(team, pos.X, pos.Z)
		local rating = if three then a.ratings.Three else a.ratings.Mid
		local inRange = if three then dist < Config.Court.ThreeRadius + 4 else dist < 18
		local desire = 0
		if inRange and contest < 0.45 then
			desire = math.max(0, (rating - 48) / 100) * 1.1
		end
		if held > 5 then
			desire += 0.15
		end
		if rng:NextNumber() < desire then
			releaseJumper()
			return
		end

		if contest > 0.55 and rng:NextNumber() < 0.3 + a.ratings.Pass / 300 then
			local best, bestOpen = nil, 0
			for _, mate in Athletes.forTeam(team) do
				if mate ~= a then
					local o = openness(mate)
					if o > bestOpen then
						best, bestOpen = mate, o
					end
				end
			end
			if best and bestOpen > dd + 1 then
				Actions.pass(a, nil, best)
				return
			end
		end

		-- Pick a driving lane: toward the rim, sliding away from the defender.
		local toRim = Vector3.new(rim.X - pos.X, 0, rim.Z - pos.Z)
		toRim = if toRim.Magnitude > 0.01 then toRim.Unit else Vector3.xAxis
		local side = Vector3.new(-toRim.Z, 0, toRim.X)
		local sideSign = 1
		if defender then
			local dp = Athletes.position(defender) - pos
			sideSign = if side:Dot(dp) > 0 then -1 else 1
		end
		local attack = (a.ratings.Inside + a.ratings.Speed) / 200
		local pull = if rng:NextNumber() < attack then 8 else 2
		cpu.driveTarget = pos + toRim * pull + side * sideSign * rng:NextNumber(1, 5)
		cpu.driveSprint = rng:NextNumber() < attack
	end

	moveTo(a, cpu.driveTarget or rim, cpu.driveSprint)
end

local function runOffBall(a: Athlete, now: number)
	local team = a.team
	local mates = Athletes.forTeam(team)
	local idx = indexInTeam(a, mates)
	local cpu = a.cpu

	if cpu.cutUntil and now < cpu.cutUntil then
		local rim = rimFloor(team)
		moveTo(a, rim - Vector3.new(Geometry.attackSign(team) * 2.5, 0, cpu.cutSide or 2), true)
		return
	end
	if now >= (cpu.cutRollAt or 0) then
		cpu.cutRollAt = now + rng:NextNumber(2.5, 5)
		if a.ratings.Dunk >= 70 and rng:NextNumber() < 0.3 then
			cpu.cutUntil = now + 1.6
			cpu.cutSide = rng:NextNumber(-3, 3)
			return
		end
	end
	local x, z = Geometry.spacingSpot(team, idx + 1)
	cpu.jitter = cpu.jitter or Vector3.new(rng:NextNumber(-2, 2), 0, rng:NextNumber(-2, 2))
	moveTo(a, Vector3.new(x, 0, z) + cpu.jitter)
end

local function runDefense(a: Athlete, now: number)
	local opponents = Athletes.forTeam(Geometry.other(a.team))
	local mates = Athletes.forTeam(a.team)
	if #opponents == 0 then
		return
	end
	local idx = indexInTeam(a, mates)
	local man = opponents[((idx - 1) % #opponents) + 1]
	-- Always pick up the ball handler if nobody is closer to him.
	local holder = Ball.holder
	if holder and holder.team ~= a.team then
		local closest = Athletes.nearest(mates, Athletes.position(holder))
		if closest == a then
			man = holder
		end
	end
	local manPos = Athletes.position(man)
	local defendedRim = rimFloor(man.team)
	local toRim = defendedRim - Vector3.new(manPos.X, 0, manPos.Z)
	local onBall = man == holder
	local gap = if onBall then 2.6 else math.clamp(toRim.Magnitude * 0.2, 3, 7)
	local spot = Vector3.new(manPos.X, 0, manPos.Z) + (if toRim.Magnitude > 0.01 then toRim.Unit else Vector3.zero) * gap
	moveTo(a, spot)
	if Athletes.flatDistance(a, spot) < 1.5 then
		face(a, manPos) -- only square up once set, so AutoRotate is not fought
	end

	if onBall then
		local d = Athletes.flatDistance(a, manPos)
		if man.shootStartedAt and d < 6 and rng:NextNumber() < a.ratings.Block / 160 then
			Actions.block(a) -- contest jump
		elseif d < Config.Defense.StealRange - 1 and rng:NextNumber() < 0.05 * a.ratings.Steal / 70 then
			Actions.steal(a)
		end
	end
end

local function runShotInAir(a: Athlete, now: number)
	local f = Ball.flight
	if not f or not f.shooter then
		return
	end
	local shooter = f.shooter :: Athlete
	local rim = rimFloor(shooter.team)
	if shooter.team ~= a.team and a.cpu.blockedFlight ~= Ball.flightId then
		a.cpu.blockedFlight = Ball.flightId
		if Athletes.flatDistance(a, Ball.position()) <= Config.Defense.BlockRange
			and now <= (f.meta.blockUntil or 0)
			and rng:NextNumber() < 0.5 * a.ratings.Block / 70 then
			Actions.block(a)
			return
		end
	end
	-- Crash the glass: bigs go hard, guards drift back toward the arc.
	local crash = a.archetype == "Rim_Protector" or a.archetype == "Slasher" or Athletes.flatDistance(a, rim) < 14
	if crash then
		local off = Vector3.new(-Geometry.attackSign(shooter.team) * 4, 0, (a.slot % 2 == 0) and 3 or -3)
		moveTo(a, rim + off, true)
	end
end

local function runLooseBall(a: Athlete, now: number)
	local ballPos = Ball.position()
	local mates = Athletes.forTeam(a.team)
	local chaser = Athletes.nearest(mates, ballPos)
	if chaser == a then
		moveTo(a, ballPos, true)
	else
		-- Second-nearest also crashes; everyone else holds their spacing.
		local second = Athletes.nearest(mates, ballPos, chaser)
		if second == a then
			moveTo(a, ballPos + Vector3.new(0, 0, 3), true)
		elseif a.team == Match.offense then
			runOffBall(a, now)
		else
			runDefense(a, now)
		end
	end
end

local nextThink: { [number]: number } = {}

function AI.step(now: number)
	if not Match.isLive() then
		for _, a in Athletes.all() do
			if not a.player and a.humanoid then
				a.sprinting = false
			end
		end
		return
	end
	for _, a in Athletes.all() do
		if not a.player and Athletes.active(a) and now >= (nextThink[a.id] or 0) then
			nextThink[a.id] = now + THINK_INTERVAL + rng:NextNumber(0, 0.06)
			if Ball.holder ~= a then
				a.cpu.heldSince = nil
			end
			if Ball.state == "Held" then
				local holder = Ball.holder :: Athlete
				if holder == a then
					runHandler(a, now)
				elseif holder.team == a.team then
					runOffBall(a, now)
				else
					runDefense(a, now)
				end
			elseif Ball.state == "Flight" and Ball.flight and Ball.flight.kind == "Shot" then
				runShotInAir(a, now)
			elseif Ball.state == "Flight" then
				if a.team == Match.offense then
					runOffBall(a, now)
				else
					runDefense(a, now)
				end
			elseif Ball.state == "Loose" then
				runLooseBall(a, now)
			end
		end
	end
end

return AI
