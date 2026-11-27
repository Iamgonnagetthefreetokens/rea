--!nonstrict
-- The single, server-authoritative ball. States:
--   Held   - attached to an athlete (dribbling or gathered overhead)
--   Flight - scripted parabolic path (shots, passes, net drop)
--   Loose  - real physics; anyone in reach picks it up
--   Dead   - parked during whistles and inbounds

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Hoops")
local Config = require(Shared.Config)
local Geometry = require(Shared.Geometry)
local Athletes = require(script.Parent.Athletes)

type Athlete = Athletes.Athlete

export type Flight = {
	kind: "Shot" | "Pass" | "Net",
	from: Vector3,
	to: Vector3,
	arc: number,
	duration: number,
	elapsed: number,
	startedAt: number,
	shooter: Athlete?,
	meta: { [string]: any },
	onArrive: () -> (),
}

local Ball = {}

Ball.state = "Dead" :: "Held" | "Flight" | "Loose" | "Dead"
Ball.holder = nil :: Athlete?
Ball.flight = nil :: Flight?
Ball.lastTouch = nil :: Athlete?
Ball.flightId = 0

-- Wired by Match.
Ball.onPossess = function(_athlete: Athlete) end
Ball.onOutOfBounds = function(_lastTouch: Athlete?) end

local part: Part
local looseSince = 0
local now = 0

function Ball.init()
	part = Instance.new("Part")
	part.Name = "Ball"
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.one * Config.Ball.Diameter
	part.Color = Color3.fromRGB(232, 110, 38)
	part.Material = Enum.Material.SmoothPlastic
	part.CustomPhysicalProperties = PhysicalProperties.new(0.35, 0.6, 0.78, 1, 1)
	part.Anchored = true
	part.CanCollide = false
	part.Parent = workspace

	-- Seam stripes so spin reads on screen.
	for i, rot in { CFrame.Angles(0, 0, 0), CFrame.Angles(0, math.pi / 2, 0) } do
		local seam = Instance.new("Part")
		seam.Name = "Seam" .. i
		seam.Shape = Enum.PartType.Cylinder
		seam.Size = Vector3.new(0.05, Config.Ball.Diameter + 0.02, Config.Ball.Diameter + 0.02)
		seam.Color = Color3.fromRGB(30, 20, 15)
		seam.CanCollide = false
		seam.Massless = true
		seam.CFrame = part.CFrame * rot
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = part
		weld.Part1 = seam
		weld.Parent = seam
		seam.Parent = part
	end
end

function Ball.part(): Part
	return part
end

function Ball.position(): Vector3
	return part.Position
end

local function anchor()
	part.Anchored = true
	part.CanCollide = false
	part.AssemblyLinearVelocity = Vector3.zero
	part.AssemblyAngularVelocity = Vector3.zero
end

function Ball.give(athlete: Athlete)
	anchor()
	Ball.state = "Held"
	Ball.holder = athlete
	Ball.flight = nil
	Ball.lastTouch = athlete
	Ball.onPossess(athlete)
end

function Ball.launch(flight: Flight)
	anchor()
	Ball.flightId += 1
	Ball.state = "Flight"
	Ball.holder = nil
	flight.elapsed = 0
	flight.startedAt = now
	Ball.flight = flight
	part.CFrame = CFrame.new(flight.from)
end

function Ball.loose(pos: Vector3, velocity: Vector3)
	Ball.state = "Loose"
	Ball.holder = nil
	Ball.flight = nil
	looseSince = now
	part.CFrame = CFrame.new(pos)
	part.Anchored = false
	part.CanCollide = true
	part:SetNetworkOwner(nil)
	part.AssemblyLinearVelocity = velocity
	part.AssemblyAngularVelocity = Vector3.new(math.random() * 8, math.random() * 8, math.random() * 8)
end

function Ball.dead(pos: Vector3)
	anchor()
	Ball.state = "Dead"
	Ball.holder = nil
	Ball.flight = nil
	part.CFrame = CFrame.new(pos)
end

local function heldPosition(a: Athlete, t: number): Vector3?
	local root = a.root
	if not root then
		return nil
	end
	if a.shootStartedAt then
		return root.CFrame:PointToWorldSpace(Vector3.new(0.3, 3.4, -0.8))
	end
	local side = root.CFrame:PointToWorldSpace(Vector3.new(1.35, 0, -1.1))
	local floorY = root.Position.Y - 3
	local bounce = math.abs(math.sin(t * Config.Ball.DribbleRate))
	return Vector3.new(side.X, floorY + Config.Ball.Diameter / 2 + bounce * 2.3, side.Z)
end

local function tryPickup()
	if now - looseSince < 0.12 then
		return
	end
	local pos = part.Position
	if pos.Y > Config.Ball.PickupMaxHeight then
		return
	end
	local best, bestD = Athletes.nearest(Athletes.all(), pos)
	if best and bestD <= Config.Ball.PickupRadius then
		Ball.give(best)
	end
end

function Ball.step(dt: number, t: number)
	now = t
	if Ball.state == "Held" then
		local holder = Ball.holder
		local pos = holder and heldPosition(holder, t)
		if pos then
			part.CFrame = CFrame.new(pos) * CFrame.Angles(t * 6, 0, 0)
		else
			-- Holder vanished (left, died, despawned): drop it where it was.
			Ball.loose(part.Position, Vector3.new(0, 4, 0))
		end
	elseif Ball.state == "Flight" then
		local f = Ball.flight :: Flight
		f.elapsed += dt
		local s = math.clamp(f.elapsed / f.duration, 0, 1)
		local p = f.from:Lerp(f.to, s) + Vector3.new(0, 4 * f.arc * s * (1 - s), 0)
		part.CFrame = CFrame.new(p) * CFrame.Angles(-t * 14, 0, 0)
		if s >= 1 then
			local id = Ball.flightId
			f.onArrive()
			-- onArrive may launch a follow-up flight; only clear if it did not.
			if Ball.flightId == id and Ball.state == "Flight" then
				Ball.loose(p, Vector3.zero)
			end
		end
	elseif Ball.state == "Loose" then
		local pos = part.Position
		local outside = not Geometry.inBounds(pos.X, pos.Z, Config.Court.OutOfBoundsGrace)
		-- Low and over the line, or well past it (e.g. resting in the stands).
		if outside and (pos.Y < 5 or not Geometry.inBounds(pos.X, pos.Z, 6)) then
			Ball.dead(Vector3.new(pos.X, Config.Ball.Diameter / 2, pos.Z))
			Ball.onOutOfBounds(Ball.lastTouch)
			return
		end
		if pos.Y < -20 then
			Ball.dead(Vector3.new(0, 1, 0))
			Ball.onOutOfBounds(Ball.lastTouch)
			return
		end
		-- Ball parked out of reach (e.g. on top of the backboard): drop it back in.
		if now - looseSince > 5 and pos.Y > Config.Ball.PickupMaxHeight and part.AssemblyLinearVelocity.Magnitude < 1 then
			Ball.loose(Vector3.new(pos.X * 0.85, 6, pos.Z), Vector3.zero)
			return
		end
		tryPickup()
	end
end

function Ball.flightProgress(): number
	local f = Ball.flight
	return if f then f.elapsed / f.duration else 0
end

return Ball
