--!nonstrict
-- Procedurally builds the arena from plain Parts, so the place needs no
-- uploaded meshes or decals. Returns the hoop positions the game logic uses.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")

local Shared = ReplicatedStorage:WaitForChild("Hoops")
local Config = require(Shared.Config)
local Geometry = require(Shared.Geometry)

local Court = {}

local court = Config.Court
local LINE_W = 0.22
local LINE_H = 0.04
local LINE_Y = 0.02
local LINE_COLOR = Color3.fromRGB(250, 246, 235)

local function part(parent: Instance, props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for key, value in props do
		(p :: any)[key] = value
	end
	p.Parent = parent
	return p
end

local function line(parent: Instance, a: Vector3, b: Vector3, color: Color3?)
	local mid = (a + b) / 2
	local length = (b - a).Magnitude
	part(parent, {
		Name = "Line",
		Size = Vector3.new(LINE_W, LINE_H, length + LINE_W),
		CFrame = CFrame.lookAt(mid, b),
		Color = color or LINE_COLOR,
	})
end

local function arc(parent: Instance, center: Vector3, radius: number, from: number, to: number, segments: number)
	local prev: Vector3? = nil
	for i = 0, segments do
		local t = from + (to - from) * (i / segments)
		local p = center + Vector3.new(math.cos(t) * radius, 0, math.sin(t) * radius)
		if prev then
			line(parent, prev, p)
		end
		prev = p
	end
end

local function v(x: number, z: number): Vector3
	return Vector3.new(x, LINE_Y, z)
end

local function buildHalf(parent: Instance, team: Geometry.TeamId)
	local sign = Geometry.attackSign(team)
	local teamInfo = Config.Teams[team]
	local baseX = sign * court.Length / 2
	local rimX = Geometry.rimX(team)
	local hw = court.PaintWidth / 2
	local ftX = baseX - sign * court.PaintLength

	-- Painted key in the attacking team's colour.
	part(parent, {
		Name = "Paint",
		Size = Vector3.new(court.PaintLength, 0.03, court.PaintWidth),
		CFrame = CFrame.new((baseX + ftX) / 2, 0.01, 0),
		Color = teamInfo.Color:Lerp(Color3.fromRGB(120, 70, 40), 0.35),
	})
	line(parent, v(baseX, -hw), v(ftX, -hw))
	line(parent, v(baseX, hw), v(ftX, hw))
	line(parent, v(ftX, -hw), v(ftX, hw))

	-- Free-throw circle (top half).
	local facing = if sign > 0 then math.pi else 0
	arc(parent, v(ftX, 0), hw * 0.83, facing - math.pi / 2, facing + math.pi / 2, 14)

	-- Three-point line: corner straights then the arc.
	local cornerBreak = math.sqrt(court.ThreeRadius ^ 2 - court.CornerThreeZ ^ 2)
	local breakX = rimX - sign * cornerBreak
	line(parent, v(baseX, -court.CornerThreeZ), v(breakX, -court.CornerThreeZ))
	line(parent, v(baseX, court.CornerThreeZ), v(breakX, court.CornerThreeZ))
	local theta = math.atan2(court.CornerThreeZ, cornerBreak)
	arc(parent, v(rimX, 0), court.ThreeRadius, facing - theta, facing + theta, 36)

	-- Restricted-area arc.
	arc(parent, v(rimX, 0), 3.6, facing - math.pi / 2, facing + math.pi / 2, 10)

	-- Stanchion, backboard, rim and net.
	local boardX = baseX - sign * (court.RimInset - 1.15)
	part(parent, {
		Name = "Stanchion",
		Size = Vector3.new(1.2, court.RimHeight + 3, 1.2),
		CFrame = CFrame.new(baseX + sign * 3, (court.RimHeight + 3) / 2, 0),
		Color = Color3.fromRGB(40, 40, 48),
		CanCollide = true,
	})
	part(parent, {
		Name = "Arm",
		Size = Vector3.new(math.abs(baseX + sign * 3 - boardX), 0.6, 0.6),
		CFrame = CFrame.new((baseX + sign * 3 + boardX) / 2, court.RimHeight + 2.5, 0),
		Color = Color3.fromRGB(40, 40, 48),
	})
	part(parent, {
		Name = "Backboard",
		Size = Vector3.new(0.2, 3.3, 5.4),
		CFrame = CFrame.new(boardX, court.RimHeight + 1.4, 0),
		Color = Color3.fromRGB(235, 245, 255),
		Transparency = 0.35,
		Material = Enum.Material.Glass,
		CanCollide = true,
	})
	part(parent, {
		Name = "BoardSquare",
		Size = Vector3.new(0.05, 1.2, 1.8),
		CFrame = CFrame.new(boardX - sign * 0.13, court.RimHeight + 0.85, 0),
		Color = teamInfo.Color,
	})

	local segments = 16
	for i = 1, segments do
		local a0 = (i - 1) / segments * math.pi * 2
		local a1 = i / segments * math.pi * 2
		local p0 = Vector3.new(rimX + math.cos(a0) * court.RimRadius, court.RimHeight, math.sin(a0) * court.RimRadius)
		local p1 = Vector3.new(rimX + math.cos(a1) * court.RimRadius, court.RimHeight, math.sin(a1) * court.RimRadius)
		part(parent, {
			Name = "Rim",
			Size = Vector3.new(0.12, 0.12, (p1 - p0).Magnitude + 0.05),
			CFrame = CFrame.lookAt((p0 + p1) / 2, p1),
			Color = Color3.fromRGB(255, 96, 32),
			Material = Enum.Material.Metal,
		})
	end
	part(parent, {
		Name = "Net",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1.6, court.RimRadius * 1.8, court.RimRadius * 1.8),
		CFrame = CFrame.new(rimX, court.RimHeight - 0.85, 0) * CFrame.Angles(0, 0, math.pi / 2),
		Color = Color3.new(1, 1, 1),
		Transparency = 0.55,
		Material = Enum.Material.ForceField,
	})

	return Vector3.new(rimX, court.RimHeight, 0)
end

local function buildStands(parent: Instance)
	local rows = 7
	local crowdColors = {
		Color3.fromRGB(200, 70, 60), Color3.fromRGB(60, 110, 200), Color3.fromRGB(230, 200, 80),
		Color3.fromRGB(90, 170, 110), Color3.fromRGB(220, 220, 220), Color3.fromRGB(150, 90, 180),
	}
	local rng = Random.new(42)
	for row = 1, rows do
		local z = -(court.Width / 2 + 7 + row * 2.4)
		local y = row * 1.6
		part(parent, {
			Name = "Bleacher",
			Size = Vector3.new(court.Length + 20, 1.6, 2.4),
			CFrame = CFrame.new(0, y - 0.8, z),
			Color = Color3.fromRGB(70, 60, 78),
			CanCollide = true,
		})
		-- Blocky fans; deterministic so every server looks the same.
		for x = -court.Length / 2 - 8, court.Length / 2 + 8, 2.2 do
			if rng:NextNumber() < 0.8 then
				part(parent, {
					Name = "Fan",
					Size = Vector3.new(1.1, 1.8, 0.9),
					CFrame = CFrame.new(x + rng:NextNumber(-0.3, 0.3), y + 0.9, z),
					Color = crowdColors[rng:NextInteger(1, #crowdColors)],
				})
			end
		end
	end
end

function Court.build(): { [string]: Vector3 }
	local existing = workspace:FindFirstChild("Arena")
	if existing then
		existing:Destroy()
	end
	local arena = Instance.new("Folder")
	arena.Name = "Arena"
	arena.Parent = workspace

	local apron = part(arena, {
		Name = "Apron",
		Size = Vector3.new(court.Length + 30, 1, court.Width + 24),
		CFrame = CFrame.new(0, -0.5, 0),
		Color = Color3.fromRGB(58, 44, 52),
		CanCollide = true,
	})
	apron.Material = Enum.Material.Concrete
	local floor = part(arena, {
		Name = "Hardwood",
		Size = Vector3.new(court.Length + 6, 0.05, court.Width + 6),
		CFrame = CFrame.new(0, 0.005, 0),
		Color = Color3.fromRGB(214, 164, 108),
	})
	floor.Material = Enum.Material.WoodPlanks

	local hl, hw = court.Length / 2, court.Width / 2
	line(arena, v(-hl, -hw), v(hl, -hw))
	line(arena, v(-hl, hw), v(hl, hw))
	line(arena, v(-hl, -hw), v(-hl, hw))
	line(arena, v(hl, -hw), v(hl, hw))
	line(arena, v(0, -hw), v(0, hw))
	arc(arena, v(0, 0), 5.4, 0, math.pi * 2, 28)
	part(arena, {
		Name = "CenterLogo",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.03, 6, 6),
		CFrame = CFrame.new(0, 0.015, 0) * CFrame.Angles(0, 0, math.pi / 2),
		Color = Color3.fromRGB(176, 120, 70),
	})

	local hoops = {
		Home = buildHalf(arena, "Home"),
		Away = buildHalf(arena, "Away"),
	}

	-- Invisible walls keep players and loose balls near the floor.
	local wallH = 40
	for _, spec in
		{
			{ Vector3.new(court.Length + 30, wallH, 1), Vector3.new(0, wallH / 2, hw + 12) },
			{ Vector3.new(court.Length + 30, wallH, 1), Vector3.new(0, wallH / 2, -hw - 12) },
			{ Vector3.new(1, wallH, court.Width + 24), Vector3.new(hl + 15, wallH / 2, 0) },
			{ Vector3.new(1, wallH, court.Width + 24), Vector3.new(-hl - 15, wallH / 2, 0) },
		}
	do
		part(arena, { Name = "Wall", Size = spec[1], CFrame = CFrame.new(spec[2]), Transparency = 1, CanCollide = true })
	end

	buildStands(arena)

	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "BenchSpawn"
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Size = Vector3.new(6, 0.2, 4)
	spawn.CFrame = CFrame.new(0, 0.1, hw + 6)
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.Duration = 0
	spawn.Parent = arena

	Lighting.ClockTime = 20
	Lighting.Brightness = 2
	Lighting.Ambient = Color3.fromRGB(120, 110, 120)
	Lighting.OutdoorAmbient = Color3.fromRGB(140, 130, 140)
	Lighting.GlobalShadows = false

	return hoops
end

return Court
