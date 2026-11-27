--!nonstrict
-- Retro scoreboard, shot meter and announcer banner, built entirely in code.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Hoops")
local Config = require(Shared:WaitForChild("Config"))

local HUD = {}

local FONT = Enum.Font.Arcade
local gui: ScreenGui
local refs = {}

local function make(className: string, props: { [string]: any }, parent: Instance?): Instance
	local inst = Instance.new(className)
	for k, v in props do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

local function label(props: { [string]: any }, parent: Instance): TextLabel
	local base = {
		BackgroundTransparency = 1,
		Font = FONT,
		TextScaled = true,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.2,
	}
	for k, v in props do
		base[k] = v
	end
	return make("TextLabel", base, parent) :: TextLabel
end

local function formatClock(seconds: number): string
	seconds = math.max(0, seconds)
	if seconds < 10 then
		return string.format("%.1f", seconds)
	end
	return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

function HUD.build()
	local player = Players.LocalPlayer
	gui = make("ScreenGui", {
		Name = "HardwoodHUD",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, player:WaitForChild("PlayerGui")) :: ScreenGui

	-- Scoreboard ---------------------------------------------------------
	local board = make("Frame", {
		Name = "Scoreboard",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromOffset(520, 58),
		BackgroundColor3 = Color3.fromRGB(18, 16, 28),
		BorderSizePixel = 0,
	}, gui)
	make("UIStroke", { Thickness = 3, Color = Color3.fromRGB(255, 214, 102) }, board)

	local function teamBlock(teamId: string, xScale: number, align: Enum.TextXAlignment)
		local info = Config.Teams[teamId]
		local block = make("Frame", {
			Position = UDim2.fromScale(xScale, 0),
			Size = UDim2.fromScale(0.36, 1),
			BackgroundColor3 = info.Color,
			BorderSizePixel = 0,
		}, board)
		label({
			Position = UDim2.fromScale(0.05, 0.08),
			Size = UDim2.fromScale(0.6, 0.42),
			Text = string.upper(info.City),
			TextXAlignment = align,
			TextColor3 = info.Accent,
		}, block)
		label({
			Position = UDim2.fromScale(0.05, 0.5),
			Size = UDim2.fromScale(0.6, 0.42),
			Text = string.upper(info.Name),
			TextXAlignment = align,
		}, block)
		refs[teamId .. "Score"] = label({
			Position = UDim2.fromScale(0.66, 0.08),
			Size = UDim2.fromScale(0.3, 0.84),
			Text = "0",
		}, block)
		refs[teamId .. "Arrow"] = label({
			Position = UDim2.fromScale(if teamId == "Home" then 0.86 else -0.04, 0.6),
			Size = UDim2.fromScale(0.18, 0.4),
			Text = "*",
			TextColor3 = Color3.fromRGB(255, 214, 102),
			Visible = false,
		}, block)
	end
	teamBlock("Home", 0, Enum.TextXAlignment.Left)
	teamBlock("Away", 0.64, Enum.TextXAlignment.Left)

	refs.Quarter = label({
		Position = UDim2.fromScale(0.36, 0.04),
		Size = UDim2.fromScale(0.28, 0.4),
		Text = "Q1",
		TextColor3 = Color3.fromRGB(255, 214, 102),
	}, board)
	refs.Clock = label({
		Position = UDim2.fromScale(0.36, 0.44),
		Size = UDim2.fromScale(0.28, 0.52),
		Text = "2:00",
	}, board)

	local shotBox = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 76),
		Size = UDim2.fromOffset(64, 34),
		BackgroundColor3 = Color3.fromRGB(10, 10, 10),
		BorderSizePixel = 0,
	}, gui)
	make("UIStroke", { Thickness = 2, Color = Color3.fromRGB(255, 70, 50) }, shotBox)
	refs.ShotClock = label({ Size = UDim2.fromScale(1, 1), Text = "24", TextColor3 = Color3.fromRGB(255, 90, 60) }, shotBox)

	-- Banner -------------------------------------------------------------
	refs.Banner = label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.32),
		Size = UDim2.fromOffset(700, 56),
		Text = "",
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}, gui)

	-- Shot meter ---------------------------------------------------------
	local meter = make("Frame", {
		Name = "ShotMeter",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -150),
		Size = UDim2.fromOffset(34, 180),
		BackgroundColor3 = Color3.fromRGB(20, 20, 30),
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	make("UIStroke", { Thickness = 3, Color = Color3.new(1, 1, 1) }, meter)
	local m = Config.Meter
	local function window(halfWidth: number, color: Color3)
		make("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 1 - m.PerfectCenter),
			Size = UDim2.fromScale(1, halfWidth * 2),
			BackgroundColor3 = color,
			BorderSizePixel = 0,
		}, meter)
	end
	window(m.GoodHalfWidth, Color3.fromRGB(70, 140, 90))
	window(m.PerfectHalfWidth, Color3.fromRGB(80, 255, 120))
	refs.Fill = make("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0),
		BackgroundColor3 = Color3.fromRGB(255, 214, 102),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
	}, meter)
	refs.Meter = meter

	refs.Grade = label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -340),
		Size = UDim2.fromOffset(420, 40),
		Text = "",
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}, gui)

	-- Player card / hints -----------------------------------------------
	refs.Card = label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 14, 1, -14),
		Size = UDim2.fromOffset(330, 24),
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
	}, gui)
	refs.Hints = label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 14, 1, -42),
		Size = UDim2.fromOffset(520, 18),
		Text = "WASD MOVE  SHIFT SPRINT  CLICK/J SHOOT-BLOCK  E/K PASS-STEAL-CALL  C CAMERA",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(200, 200, 210),
	}, gui)
end

function HUD.setHintsVisible(visible: boolean)
	refs.Hints.Visible = visible
end

function HUD.update(state: Instance)
	refs.HomeScore.Text = tostring(state:GetAttribute("HomeScore") or 0)
	refs.AwayScore.Text = tostring(state:GetAttribute("AwayScore") or 0)
	local quarter = state:GetAttribute("Quarter") or 1
	local phase = state:GetAttribute("Phase") or "Pregame"
	if phase == "Pregame" then
		refs.Quarter.Text = "TIP IN"
		refs.Clock.Text = tostring(math.ceil(state:GetAttribute("PhaseEndsIn") or 0))
	elseif phase == "Final" then
		refs.Quarter.Text = "FINAL"
		refs.Clock.Text = "0:00"
	else
		refs.Quarter.Text = if quarter > Config.Quarters then "OT" .. (quarter - Config.Quarters) else "Q" .. quarter
		refs.Clock.Text = formatClock(state:GetAttribute("Clock") or 0)
	end
	local sc = state:GetAttribute("ShotClock") or 24
	refs.ShotClock.Text = if sc < 5 then string.format("%.1f", sc) else tostring(math.ceil(sc))
	local offense = state:GetAttribute("Offense")
	refs.HomeArrow.Visible = offense == "Home"
	refs.AwayArrow.Visible = offense == "Away"

	local player = Players.LocalPlayer
	local team = player:GetAttribute("Team")
	if team == "Spectator" then
		refs.Card.Text = "SPECTATING - ROSTERS FULL"
	elseif team then
		refs.Card.Text = string.format("%s  %s  OVR %s", string.upper(player.DisplayName), string.upper(player:GetAttribute("Archetype") or ""), tostring(player:GetAttribute("Overall") or "--"))
	end
end

local function flash(target: TextLabel, text: string, color: Color3, hold: number)
	target.Text = text
	target.TextColor3 = color
	target.TextTransparency = 0
	target.TextStrokeTransparency = 0
	local scale = target:FindFirstChildOfClass("UIScale") or make("UIScale", {}, target)
	scale.Scale = 1.35
	TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	task.delay(hold, function()
		if target.Text == text then
			TweenService:Create(target, TweenInfo.new(0.35), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

function HUD.banner(text: string, team: string?)
	local info = team and Config.Teams[team]
	flash(refs.Banner, text, if info then info.Accent else Color3.new(1, 1, 1), 1.6)
end

function HUD.grade(text: string, color: Color3)
	flash(refs.Grade, text, color, 1.1)
end

function HUD.setMeter(visible: boolean, fill: number?)
	refs.Meter.Visible = visible
	if fill then
		refs.Fill.Size = UDim2.fromScale(1, math.clamp(fill, 0, 1))
	end
end

return HUD
