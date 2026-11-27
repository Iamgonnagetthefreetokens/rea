--!nonstrict
-- Hardwood Hustle client: two context-sensitive buttons (like a classic
-- arcade layout), a local shot meter, the broadcast camera and the HUD.
-- The server owns every outcome; the client only reports button timing.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage:WaitForChild("Hoops"):WaitForChild("Config"))
local HUD = require(script.HUD)
local BroadcastCamera = require(script.BroadcastCamera)

local player = Players.LocalPlayer
local remotes = ReplicatedStorage:WaitForChild("HoopsRemotes")
local actionRemote: RemoteEvent = remotes:WaitForChild("Action")
local feedbackRemote: RemoteEvent = remotes:WaitForChild("Feedback")
local state = ReplicatedStorage:WaitForChild("HoopsState")

HUD.build()
HUD.setHintsVisible(not UserInputService.TouchEnabled)
BroadcastCamera.start()

local meterStartedAt: number? = nil
local frozenFill: number? = nil -- meter stays up briefly showing where you let go
local frozenUntil = 0

local function myAthleteId(): number?
	local character = player.Character
	return character and character:GetAttribute("AthleteId")
end

local function hasBall(): boolean
	local id = myAthleteId()
	return id ~= nil and state:GetAttribute("HolderId") == id
end

local function onOffense(): boolean
	return state:GetAttribute("Offense") == player:GetAttribute("Team")
end

local function moveAim(): Vector3
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return if humanoid then humanoid.MoveDirection else Vector3.zero
end

local function localJump()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.Jump = true
	end
end

local function onPrimary(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin then
		if hasBall() then
			meterStartedAt = os.clock()
		else
			localJump()
		end
		actionRemote:FireServer("Primary", true)
	elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
		if meterStartedAt then
			frozenFill = (os.clock() - meterStartedAt) / Config.Meter.FillTime
			frozenUntil = os.clock() + 0.5
			meterStartedAt = nil
		end
		actionRemote:FireServer("Primary", false)
	end
	return Enum.ContextActionResult.Sink
end

local function onSecondary(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin then
		actionRemote:FireServer("Secondary", true, moveAim())
	end
	return Enum.ContextActionResult.Sink
end

local function onSprint(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin then
		actionRemote:FireServer("Sprint", true)
	elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
		actionRemote:FireServer("Sprint", false)
	end
	return Enum.ContextActionResult.Sink
end

local function onCamera(_, inputState: Enum.UserInputState)
	if inputState == Enum.UserInputState.Begin then
		BroadcastCamera.toggle()
	end
	return Enum.ContextActionResult.Sink
end

ContextActionService:BindAction("HH_Primary", onPrimary, true, Enum.UserInputType.MouseButton1, Enum.KeyCode.J, Enum.KeyCode.ButtonX)
ContextActionService:BindAction("HH_Secondary", onSecondary, true, Enum.KeyCode.E, Enum.KeyCode.K, Enum.KeyCode.ButtonY)
ContextActionService:BindAction("HH_Sprint", onSprint, true, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonR2)
ContextActionService:BindAction("HH_Camera", onCamera, true, Enum.KeyCode.C, Enum.KeyCode.ButtonSelect)
ContextActionService:SetPosition("HH_Primary", UDim2.new(1, -95, 1, -170))
ContextActionService:SetPosition("HH_Secondary", UDim2.new(1, -175, 1, -110))
ContextActionService:SetPosition("HH_Sprint", UDim2.new(1, -185, 1, -200))
ContextActionService:SetPosition("HH_Camera", UDim2.new(1, -70, 0, 120))
ContextActionService:SetTitle("HH_Sprint", "RUN")
ContextActionService:SetTitle("HH_Camera", "CAM")

local lastTitles = ""
local function refreshButtonTitles()
	local primary, secondary
	if hasBall() then
		primary, secondary = "SHOOT", "PASS"
	elseif onOffense() then
		primary, secondary = "JUMP", "CALL"
	else
		primary, secondary = "BLOCK", "STEAL"
	end
	local key = primary .. secondary
	if key ~= lastTitles then
		lastTitles = key
		ContextActionService:SetTitle("HH_Primary", primary)
		ContextActionService:SetTitle("HH_Secondary", secondary)
	end
end

feedbackRemote.OnClientEvent:Connect(function(payload)
	if payload.kind == "AutoShot" then
		meterStartedAt = nil
		frozenFill = nil
		HUD.setMeter(false)
	elseif payload.kind == "Shot" then
		meterStartedAt = nil
		local pct = math.floor((payload.chance or 0) * 100 + 0.5)
		local color = Color3.new(1, 1, 1)
		local text = string.upper(payload.shotType or "SHOT")
		if payload.grade == "Perfect" then
			color = Color3.fromRGB(90, 255, 130)
			text = "PERFECT RELEASE"
		elseif payload.grade == "Good" then
			color = Color3.fromRGB(240, 240, 240)
			text = "GOOD RELEASE"
		elseif payload.grade then
			color = Color3.fromRGB(255, 90, 70)
			text = string.upper(payload.grade) .. " RELEASE"
		end
		HUD.grade(string.format("%s  %d%%", text, pct), color)
	elseif payload.kind == "Steal" then
		HUD.grade(if payload.success then "STEAL!" else "REACH", if payload.success then Color3.fromRGB(90, 255, 130) else Color3.fromRGB(255, 90, 70))
	elseif payload.kind == "Block" then
		HUD.grade(if payload.success then "BLOCKED!" else "MISSED BLOCK", if payload.success then Color3.fromRGB(90, 255, 130) else Color3.fromRGB(255, 90, 70))
	end
end)

state:GetAttributeChangedSignal("BannerSeq"):Connect(function()
	local text = state:GetAttribute("Banner")
	if text and text ~= "" then
		HUD.banner(text, state:GetAttribute("BannerTeam"))
	end
end)

RunService.RenderStepped:Connect(function()
	HUD.update(state)
	refreshButtonTitles()
	if meterStartedAt then
		if not hasBall() then
			meterStartedAt = nil
			HUD.setMeter(false)
		else
			local fill = (os.clock() - meterStartedAt) / Config.Meter.FillTime
			HUD.setMeter(true, fill)
		end
	elseif frozenFill and os.clock() < frozenUntil then
		HUD.setMeter(true, frozenFill)
	else
		frozenFill = nil
		HUD.setMeter(false)
	end
end)
