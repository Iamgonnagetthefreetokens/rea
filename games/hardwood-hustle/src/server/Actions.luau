--!nonstrict
-- Gameplay verbs shared by humans (via remotes) and the CPU brain:
-- shoot (meter or auto), pass, steal, block, call-for-ball, sprint.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Hoops")
local Config = require(Shared.Config)
local Geometry = require(Shared.Geometry)
local ShotModel = require(Shared.ShotModel)
local Athletes = require(script.Parent.Athletes)
local Ball = require(script.Parent.Ball)
local Match = require(script.Parent.Match)
local Remotes = require(script.Parent.Remotes)

type Athlete = Athletes.Athlete

local Actions = {}

local rng = Random.new()
local now = 0

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function rimPosition(team: Geometry.TeamId): Vector3
	return Vector3.new(Geometry.rimX(team), Config.Court.RimHeight, 0)
end

local function isAirborne(a: Athlete): boolean
	local h = a.humanoid
	if not h then
		return false
	end
	local s = h:GetState()
	return s == Enum.HumanoidStateType.Jumping or s == Enum.HumanoidStateType.Freefall
end

local function contestFor(shooter: Athlete): number
	local defender, d = Athletes.nearest(Athletes.forTeam(Geometry.other(shooter.team)), Athletes.position(shooter))
	local c = ShotModel.contest(d)
	if defender and d < 5 and isAirborne(defender) then
		c = math.min(1, c + 0.25)
	end
	return c
end

local function ratingFor(a: Athlete, shotType: ShotModel.ShotType): number
	local r = a.ratings
	if shotType == "Three" then
		return r.Three
	elseif shotType == "Mid" then
		return r.Mid
	elseif shotType == "Dunk" then
		return r.Dunk
	end
	return r.Inside
end

local function jump(a: Athlete)
	local h = a.humanoid
	if h then
		h.Jump = true
	end
end

-- Resolve and launch a shot. `timing` is nil for rim attacks without a meter.
function Actions.shoot(a: Athlete, timing: number?, opts: { alleyOop: boolean? }?)
	if Ball.holder ~= a or not Match.isLive() then
		return
	end
	a.shootStartedAt = nil
	local alleyOop = opts ~= nil and opts.alleyOop == true
	local pos = Athletes.position(a)
	local rim = rimPosition(a.team)
	local dist = Geometry.distanceToRim(a.team, pos.X, pos.Z)
	local three = Geometry.isThree(a.team, pos.X, pos.Z)
	local canDunk = a.ratings.Dunk >= 60 and (a.sprinting or alleyOop or a.ratings.Dunk >= 80)
	local shotType = ShotModel.classify(dist, three, canDunk)
	if alleyOop and shotType == "Layup" and a.ratings.Dunk >= 60 then
		shotType = "Dunk"
	end
	local chance = ShotModel.makeChance({
		shotType = shotType,
		distance = dist,
		rating = ratingFor(a, shotType),
		timing = timing,
		contest = contestFor(a),
		alleyOop = alleyOop,
	})
	local grade, mult = nil, 1
	if timing then
		grade, mult = ShotModel.grade(timing)
	end
	local made = rng:NextNumber() < chance
	local points = if shotType == "Three" then 3 else 2

	Remotes.feedback(a.player, {
		kind = "Shot",
		grade = grade,
		shotType = shotType,
		chance = chance,
		made = made,
	})

	jump(a)
	local from = Ball.position()
	local isRim = shotType == "Dunk" or shotType == "Layup"
	local duration = if shotType == "Dunk" then 0.32 else 0.5 + dist * 0.022
	local arc = if shotType == "Dunk" then 1.2 elseif shotType == "Layup" then 1.8 else 2.6 + dist * 0.16
	local label = if alleyOop then "ALLEY-OOP!" elseif shotType == "Dunk" then "SLAM!" else nil
	if grade == "Perfect" and not isRim then
		label = "GREEN!"
	end

	local meta = { shotType = shotType, distance = dist, made = made, blockUntil = now + Config.Defense.BlockWindow }
	local team = a.team

	if made then
		Ball.launch({
			kind = "Shot",
			from = from,
			to = rim + Vector3.new(0, if shotType == "Dunk" then 0.9 else 0.4, 0),
			arc = arc,
			duration = duration,
			elapsed = 0,
			startedAt = now,
			shooter = a,
			meta = meta,
			onArrive = function()
				Ball.launch({
					kind = "Net",
					from = rim + Vector3.new(0, 0.4, 0),
					to = rim - Vector3.new(0, 2.4, 0),
					arc = 0,
					duration = if shotType == "Dunk" then 0.12 else 0.22,
					elapsed = 0,
					startedAt = now,
					shooter = a,
					meta = {},
					onArrive = function()
						Match.scored(team, points, a, label)
					end,
				})
			end,
		})
		return
	end

	-- Misses: badly mistimed jumpers are air balls, everything else rims out.
	local airBall = timing ~= nil and mult <= 0.2 and not isRim
	local toward = flat(from - rim)
	toward = if toward.Magnitude > 0.01 then toward.Unit else Vector3.xAxis
	local target: Vector3
	if airBall then
		target = rim + toward * 2.8 - Vector3.new(0, 1.5, 0)
	else
		local angle = rng:NextNumber(0, math.pi * 2)
		target = rim + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (Config.Court.RimRadius + 0.3) + Vector3.new(0, 0.3, 0)
	end
	Ball.launch({
		kind = "Shot",
		from = from,
		to = target,
		arc = arc,
		duration = duration,
		elapsed = 0,
		startedAt = now,
		shooter = a,
		meta = meta,
		onArrive = function()
			if airBall then
				Match.announce("AIR BALL")
				Ball.loose(target, toward * -4 + Vector3.new(0, 2, 0))
				return
			end
			Match.rimHit()
			local spin = rng:NextNumber(-0.9, 0.9)
			local dir = CFrame.Angles(0, spin, 0):VectorToWorldSpace(toward)
			local out = dir * rng:NextNumber(7, 15) + Vector3.new(0, rng:NextNumber(9, 16), 0)
			Ball.loose(target + Vector3.new(0, 0.5, 0), out)
		end,
	})
end

function Actions.shootStart(a: Athlete): string?
	if Ball.holder ~= a or not Match.isLive() or a.shootStartedAt then
		return nil
	end
	local pos = Athletes.position(a)
	local dist = Geometry.distanceToRim(a.team, pos.X, pos.Z)
	if dist > Config.Ranges.MaxShot then
		return nil
	end
	if dist <= Config.Ranges.Layup then
		Remotes.feedback(a.player, { kind = "AutoShot" })
		Actions.shoot(a, nil)
		return "auto"
	end
	a.shootStartedAt = now
	return "meter"
end

-- `timing` override is for the CPU, which simulates its own release.
function Actions.shootRelease(a: Athlete, timing: number?)
	local started = a.shootStartedAt
	if not started then
		return
	end
	local fraction = timing or (now - started) / Config.Meter.FillTime
	Actions.shoot(a, fraction)
end

local function bestPassTarget(a: Athlete, aim: Vector3?): Athlete?
	local pos = Athletes.position(a)
	local best, bestScore = nil, -math.huge
	for _, mate in Athletes.forTeam(a.team) do
		if mate ~= a then
			local offset = flat(Athletes.position(mate) - pos)
			local d = offset.Magnitude
			local score = -d * 0.03
			if aim and aim.Magnitude > 0.1 and d > 0.1 then
				score += offset.Unit:Dot(flat(aim).Unit) * 2
			end
			local _, guard = Athletes.nearest(Athletes.forTeam(Geometry.other(a.team)), Athletes.position(mate))
			score += math.min(guard, 10) * 0.08
			if now - (mate.cpu.calledAt or -10) < 2 then
				score += 3
			end
			if score > bestScore then
				best, bestScore = mate, score
			end
		end
	end
	return best
end

local function segmentDistance(p: Vector3, a: Vector3, b: Vector3): (number, number)
	local ab = b - a
	local len2 = ab:Dot(ab)
	if len2 < 1e-6 then
		return (p - a).Magnitude, 0
	end
	local t = math.clamp((p - a):Dot(ab) / len2, 0, 1)
	return (p - (a + ab * t)).Magnitude, t
end

function Actions.pass(a: Athlete, aim: Vector3?, forced: Athlete?)
	if Ball.holder ~= a or not Match.isLive() or a.shootStartedAt then
		return
	end
	local receiver = forced or bestPassTarget(a, aim)
	if not receiver or not receiver.root then
		return
	end
	local from = Ball.position()
	local rPos = Athletes.position(receiver)
	local travel = (flat(rPos) - flat(from)).Magnitude / Config.Ball.PassSpeed
	local lead = flat((receiver.root :: BasePart).AssemblyLinearVelocity) * travel
	local to = rPos + lead + Vector3.new(0, 1, 0)
	local dist = (to - from).Magnitude
	local duration = math.max(0.18, dist / Config.Ball.PassSpeed)

	local rimDist = Geometry.distanceToRim(receiver.team, to.X, to.Z)
	local lob = rimDist < Config.Ranges.Layup + 3 and receiver.ratings.Dunk >= 65
	if lob then
		to = Vector3.new(to.X, Config.Court.RimHeight + 1, to.Z)
		duration += 0.25
	end

	-- Interceptions: defenders near the lane may jump it.
	local interceptor: Athlete? = nil
	local bestT = math.huge
	if not lob then
		for _, d in Athletes.forTeam(Geometry.other(a.team)) do
			local lane, t = segmentDistance(flat(Athletes.position(d)), flat(from), flat(to))
			if t > 0.15 and t < 0.95 and t < bestT and rng:NextNumber() < ShotModel.interceptChance(d.ratings.Steal, lane) then
				interceptor, bestT = d, t
			end
		end
	end

	if interceptor then
		local thief = interceptor
		local grab = from:Lerp(to, bestT)
		Ball.launch({
			kind = "Pass", from = from, to = grab, arc = dist * 0.03, duration = duration * bestT,
			elapsed = 0, startedAt = now, shooter = a, meta = {},
			onArrive = function()
				Match.announce("PICKED OFF!", thief.team)
				Ball.give(thief)
			end,
		})
		return
	end

	Ball.launch({
		kind = "Pass", from = from, to = to, arc = if lob then 4 else dist * 0.035, duration = duration,
		elapsed = 0, startedAt = now, shooter = a, meta = {},
		onArrive = function()
			if not Athletes.active(receiver) or Athletes.flatDistance(receiver, to) > 5.5 then
				Ball.loose(to, Vector3.new(0, -2, 0))
				return
			end
			Ball.give(receiver)
			if lob and Geometry.distanceToRim(receiver.team, Athletes.position(receiver).X, Athletes.position(receiver).Z) <= Config.Ranges.Layup + 1 then
				Actions.shoot(receiver, nil, { alleyOop = true })
			end
		end,
	})
end

function Actions.steal(a: Athlete)
	local holder = Ball.holder
	if not holder or holder.team == a.team or not Match.isLive() or now < a.stealReadyAt then
		return
	end
	a.stealReadyAt = now + Config.Defense.StealCooldown
	if Athletes.flatDistance(a, Athletes.position(holder)) > Config.Defense.StealRange then
		a.reachUntil = now + Config.Movement.ReachPenaltyTime
		return
	end
	local success = rng:NextNumber() < ShotModel.stealChance(a.ratings.Steal, holder.ratings.Handle)
	Remotes.feedback(a.player, { kind = "Steal", success = success })
	if not success then
		a.reachUntil = now + Config.Movement.ReachPenaltyTime
		return
	end
	holder.shootStartedAt = nil
	Match.announce("STOLEN!", a.team)
	if rng:NextNumber() < 0.6 then
		Ball.give(a)
	else
		local away = flat(Athletes.position(a) - Athletes.position(holder))
		away = if away.Magnitude > 0.01 then away.Unit else Vector3.zAxis
		Ball.lastTouch = a
		Ball.loose(Ball.position(), away * 10 + Vector3.new(0, 5, 0))
	end
end

function Actions.block(a: Athlete)
	if now < a.blockReadyAt then
		return
	end
	a.blockReadyAt = now + Config.Defense.BlockCooldown
	jump(a)
	local f = Ball.flight
	if Ball.state ~= "Flight" or not f or f.kind ~= "Shot" then
		return
	end
	local shooter = f.shooter
	if not shooter or shooter.team == a.team or now > (f.meta.blockUntil or 0) then
		return
	end
	if Athletes.flatDistance(a, Ball.position()) > Config.Defense.BlockRange then
		return
	end
	local success = rng:NextNumber() < ShotModel.blockChance(a.ratings.Block, f.meta.shotType, f.meta.distance)
	Remotes.feedback(a.player, { kind = "Block", success = success })
	if success then
		Match.announce("REJECTED!", a.team)
		local away = flat(Ball.position() - rimPosition(shooter.team))
		away = if away.Magnitude > 0.01 then away.Unit else Vector3.xAxis
		Ball.lastTouch = a
		Ball.loose(Ball.position(), away * 14 + Vector3.new(rng:NextNumber(-4, 4), 8, rng:NextNumber(-4, 4)))
	end
end

function Actions.callForBall(a: Athlete)
	a.cpu.calledAt = now
end

function Actions.setSprint(a: Athlete, on: boolean)
	a.sprinting = on
end

-- Context-sensitive buttons, mirroring a two-button arcade layout.
function Actions.primary(a: Athlete, pressed: boolean)
	if pressed then
		if Ball.holder == a then
			Actions.shootStart(a)
		elseif Match.offense ~= a.team or Ball.state == "Flight" then
			Actions.block(a)
		end
	else
		Actions.shootRelease(a)
	end
end

function Actions.secondary(a: Athlete, aim: Vector3?)
	if Ball.holder == a then
		Actions.pass(a, aim)
	elseif Ball.holder and Ball.holder.team ~= a.team then
		Actions.steal(a)
	elseif Ball.holder and Ball.holder.team == a.team then
		Actions.callForBall(a)
	end
end

function Actions.step(t: number)
	now = t
	-- Force-release shots held far too long.
	for _, a in Athletes.all() do
		local started = a.shootStartedAt
		if started and (now - started) / Config.Meter.FillTime >= Config.Meter.AutoReleaseAt then
			Actions.shootRelease(a)
		end
		if started and Ball.holder ~= a then
			a.shootStartedAt = nil
		end
	end
end

return Actions
