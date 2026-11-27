--!nonstrict
-- Owns roster slots and the character model filling each slot. A slot is
-- either a CPU rig or a human player's character; humans take over a CPU
-- slot (and its ratings) when they join and hand it back when they leave.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Teams = game:GetService("Teams")

local Shared = ReplicatedStorage:WaitForChild("Hoops")
local Config = require(Shared.Config)
local Geometry = require(Shared.Geometry)
local Roster = require(Shared.Roster)
local NPCAnimator = require(script.Parent.NPCAnimator)

export type Athlete = {
	id: number,
	team: Geometry.TeamId,
	slot: number,
	name: string,
	cpuName: string,
	archetype: string,
	ratings: Roster.Ratings,
	player: Player?,
	model: Model?,
	humanoid: Humanoid?,
	root: BasePart?,
	sprinting: boolean,
	reachUntil: number,
	stealReadyAt: number,
	blockReadyAt: number,
	shootStartedAt: number?,
	cpu: { [string]: any },
}

local Athletes = {}

local slots: { Athlete } = {}
local folder: Folder
local robloxTeams: { [string]: Team } = {}
local removedCallbacks: { (Athlete) -> () } = {}

local SKIN_TONES = {
	Color3.fromRGB(255, 204, 153), Color3.fromRGB(204, 142, 105), Color3.fromRGB(160, 102, 74),
	Color3.fromRGB(105, 64, 40), Color3.fromRGB(234, 184, 146),
}

local function addTag(athlete: Athlete)
	local model = athlete.model
	local head = model and model:FindFirstChild("Head")
	if not head then
		return
	end
	local old = head:FindFirstChild("NameTag")
	if old then
		old:Destroy()
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "NameTag"
	gui.Size = UDim2.fromOffset(170, 34)
	gui.StudsOffset = Vector3.new(0, 2.6, 0)
	gui.AlwaysOnTop = true
	gui.MaxDistance = 250
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Arcade
	label.TextScaled = true
	label.TextColor3 = Config.Teams[athlete.team].Accent
	label.TextStrokeTransparency = 0
	label.TextStrokeColor3 = Config.Teams[athlete.team].Color
	label.Text = string.format("%s  %d", athlete.name, Roster.overall(athlete.ratings))
	label.Parent = gui
	gui.Parent = head
end

local function bindModel(athlete: Athlete, model: Model)
	local humanoid = model:WaitForChild("Humanoid", 10) :: Humanoid?
	local root = model:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	if not humanoid or not root then
		return
	end
	athlete.model = model
	athlete.humanoid = humanoid
	athlete.root = root
	model:SetAttribute("Team", athlete.team)
	model:SetAttribute("AthleteId", athlete.id)
	humanoid.WalkSpeed = Config.Movement.WalkSpeed
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 42
	humanoid.BreakJointsOnDeath = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	addTag(athlete)

	local x, z = Geometry.tipOffSpot(athlete.team, athlete.slot)
	model:PivotTo(CFrame.lookAt(Vector3.new(x, 3, z), Vector3.new(0, 3, z)))

	local function onGone()
		if athlete.model == model then
			athlete.model = nil
			athlete.humanoid = nil
			athlete.root = nil
			for _, cb in removedCallbacks do
				task.spawn(cb, athlete)
			end
		end
	end
	model.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			onGone()
		end
	end)
	humanoid.Died:Connect(onGone)
end

local function spawnCPU(athlete: Athlete)
	if athlete.player then
		return
	end
	local team = Config.Teams[athlete.team]
	local desc = Instance.new("HumanoidDescription")
	local skin = SKIN_TONES[(athlete.id * 7) % #SKIN_TONES + 1]
	desc.HeadColor = skin
	desc.LeftArmColor = skin
	desc.RightArmColor = skin
	desc.TorsoColor = team.Color
	desc.LeftLegColor = team.Accent
	desc.RightLegColor = team.Accent
	desc.HeightScale = if athlete.archetype == "Rim_Protector" then 1.1 else 1
	local model = Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	if athlete.player or athlete.model then
		-- A human claimed this slot (or a rig already exists) while we were building.
		model:Destroy()
		return
	end
	model.Name = athlete.name
	local animate = model:FindFirstChild("Animate")
	if animate then
		animate:Destroy()
	end
	model.Parent = folder
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		root:SetNetworkOwner(nil)
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		NPCAnimator.attach(humanoid)
	end
	bindModel(athlete, model)
end

local function playerTeamCounts(): { [string]: number }
	local counts = { Home = 0, Away = 0 }
	for _, a in slots do
		if a.player then
			counts[a.team] += 1
		end
	end
	return counts
end

function Athletes.init()
	folder = Instance.new("Folder")
	folder.Name = "Athletes"
	folder.Parent = workspace

	for teamId, info in Config.Teams do
		local team = Instance.new("Team")
		team.Name = info.City .. " " .. info.Name
		team.TeamColor = BrickColor.new(info.BrickColor)
		team.AutoAssignable = false
		team.Parent = Teams
		robloxTeams[teamId] = team
	end

	local rng = Random.new()
	local function rand(lo: number, hi: number): number
		return rng:NextInteger(lo, hi)
	end
	local id = 0
	for _, teamId in { "Home", "Away" } :: { Geometry.TeamId } do
		for slot, prospect in Roster.lineup(Config.TeamSize, rand) do
			id += 1
			local athlete: Athlete = {
				id = id,
				team = teamId,
				slot = slot,
				name = prospect.name,
				cpuName = prospect.name,
				archetype = prospect.archetype,
				ratings = prospect.ratings,
				sprinting = false,
				reachUntil = 0,
				stealReadyAt = 0,
				blockReadyAt = 0,
				cpu = {},
			}
			table.insert(slots, athlete)
			task.spawn(spawnCPU, athlete)
		end
	end
end

function Athletes.onRemoved(cb: (Athlete) -> ())
	table.insert(removedCallbacks, cb)
end

function Athletes.assignPlayer(player: Player)
	local counts = playerTeamCounts()
	local preferred: Geometry.TeamId = if counts.Home <= counts.Away then "Home" else "Away"
	local chosen: Athlete? = nil
	for _, teamId in { preferred, Geometry.other(preferred) } do
		for _, a in slots do
			if a.team == teamId and not a.player then
				chosen = a
				break
			end
		end
		if chosen then
			break
		end
	end
	if not chosen then
		player:SetAttribute("Team", "Spectator")
		return
	end
	local athlete = chosen
	athlete.player = player
	athlete.name = player.DisplayName
	player.Team = robloxTeams[athlete.team]
	player:SetAttribute("Team", athlete.team)
	player:SetAttribute("Archetype", Roster.displayArchetype(athlete.archetype))
	player:SetAttribute("Overall", Roster.overall(athlete.ratings))

	local old = athlete.model
	if old then
		old:Destroy()
	end

	local function onCharacter(character: Model)
		if athlete.player ~= player then
			return
		end
		local highlight = Instance.new("Highlight")
		highlight.FillTransparency = 1
		highlight.OutlineColor = Config.Teams[athlete.team].Color
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Parent = character
		bindModel(athlete, character)
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

function Athletes.releasePlayer(player: Player)
	for _, a in slots do
		if a.player == player then
			a.player = nil
			a.name = a.cpuName
			local old = a.model
			if old then
				old:Destroy()
			end
			task.spawn(spawnCPU, a)
		end
	end
end

function Athletes.all(): { Athlete }
	return slots
end

function Athletes.active(a: Athlete): boolean
	local h = a.humanoid
	return a.root ~= nil and h ~= nil and h.Health > 0
end

function Athletes.forTeam(team: Geometry.TeamId): { Athlete }
	local out = {}
	for _, a in slots do
		if a.team == team and Athletes.active(a) then
			table.insert(out, a)
		end
	end
	return out
end

function Athletes.byPlayer(player: Player): Athlete?
	for _, a in slots do
		if a.player == player then
			return a
		end
	end
	return nil
end

function Athletes.position(a: Athlete): Vector3
	local root = a.root
	return if root then root.Position else Vector3.zero
end

function Athletes.flatDistance(a: Athlete, p: Vector3): number
	local d = Athletes.position(a) - p
	return Vector3.new(d.X, 0, d.Z).Magnitude
end

function Athletes.nearest(list: { Athlete }, p: Vector3, exclude: Athlete?): (Athlete?, number)
	local best, bestD = nil, math.huge
	for _, a in list do
		if a ~= exclude and Athletes.active(a) then
			local d = Athletes.flatDistance(a, p)
			if d < bestD then
				best, bestD = a, d
			end
		end
	end
	return best, bestD
end

-- Recomputes walk speed from sprint, ratings, possession and penalties.
function Athletes.updateSpeeds(holder: Athlete?, now: number)
	local m = Config.Movement
	for _, a in slots do
		local h = a.humanoid
		if h and h.Health > 0 then
			local ratingFactor = 0.85 + a.ratings.Speed / 100 * 0.25
			local speed = (if a.sprinting then m.SprintSpeed else m.WalkSpeed) * ratingFactor
			if a == holder then
				speed *= m.BallHandlerFactor
			end
			if a.shootStartedAt then
				speed = 2
			elseif now < a.reachUntil then
				speed = math.min(speed, m.ReachPenaltySpeed)
			end
			h.WalkSpeed = speed
		end
	end
end

function Athletes.teleport(a: Athlete, x: number, z: number, faceX: number?)
	local model = a.model
	if model then
		local pos = Vector3.new(x, 3, z)
		model:PivotTo(CFrame.lookAt(pos, Vector3.new(faceX or 0, 3, z + 0.001)))
	end
end

return Athletes
