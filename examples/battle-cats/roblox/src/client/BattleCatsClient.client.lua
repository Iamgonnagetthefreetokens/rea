--[[
Battle Cats - Roblox fan remake (2D). Everything is GUI: no 3D gameplay.
Config.DISPLAY_MODE = "Screen" plays full-screen; "Arcade" plays the same game on
an in-world arcade screen with the camera locked onto it.

Controls: click the buttons, or keys 1-0 = deploy slots, Q = Worker Cat,
E = Cat Cannon, P = pause.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local BC = ReplicatedStorage:WaitForChild("BattleCats")
local Config = require(BC:WaitForChild("Config"))
local Battle = require(BC:WaitForChild("Battle"))
local UI = require(BC:WaitForChild("UI"))
local Sprites = require(BC:WaitForChild("Sprites"))
local SpriteAtlas = require(BC:WaitForChild("SpriteAtlas"))
local Anim = require(BC:WaitForChild("Anim"))
local Effects = require(BC:WaitForChild("Effects"))
local Assets = require(BC:WaitForChild("Assets"))
local Sheet = require(BC:WaitForChild("Sheet"))
local UpgradeScreen = require(BC:WaitForChild("UpgradeScreen"))
local DataFolder = BC:WaitForChild("Data")
local Data = { Cats = require(DataFolder:WaitForChild("Cats")), Enemies = require(DataFolder:WaitForChild("Enemies")) }
local Backgrounds = require(DataFolder:WaitForChild("Backgrounds"))
SpriteAtlas.setAssets(Assets)
local Chapters = require(DataFolder:WaitForChild("Chapters"))

local make, C = UI.make, UI.Colors
local player = Players.LocalPlayer
-- the original battle interface sheets: img002 (buttons) and img001 (digit fonts)
local HUD_KEYS = { "ubattle", "unum", "uresult", "upower", "uxp", "ubtn" }
-- the part of the screen above the battle buttons (the road sits at its bottom when zoomed in);
-- the field itself fills the whole screen and the buttons sit on the ground, like the original
local VIEW_FRAC = 0.74
local playerGui = player:WaitForChild("PlayerGui")

pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false) end)

---------------------------------------------------------------- display
local gui
if Config.DISPLAY_MODE == "Arcade" then
	local model = workspace:FindFirstChild("BattleCatsArcade")
	if not model then
		model = make("Model", { Name = "BattleCatsArcade" })
		make("Part", { Name = "Floor", Anchored = true, Size = Vector3.new(80, 1, 80), Position = Vector3.new(0, -0.5, 0),
			Color = Color3.fromRGB(70, 52, 40), Material = Enum.Material.WoodPlanks, Parent = model })
		make("Part", { Name = "Cabinet", Anchored = true, Size = Vector3.new(19, 16, 4), Position = Vector3.new(0, 8, 0),
			Color = Color3.fromRGB(255, 196, 0), Parent = model })
		make("Part", { Name = "Screen", Anchored = true, Size = Vector3.new(16, 9, 0.2), Position = Vector3.new(0, 9, -2.1),
			Color = Color3.fromRGB(0, 0, 0), Material = Enum.Material.SmoothPlastic, Parent = model })
		model.Parent = workspace
	end
	local screenPart = model:WaitForChild("Screen")
	gui = make("SurfaceGui", {
		Name = "BattleCats", Adornee = screenPart, Face = Enum.NormalId.Front, LightInfluence = 0,
		SizingMode = Enum.SurfaceGuiSizingMode.FixedSize, CanvasSize = Vector2.new(1280, 720),
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, ResetOnSpawn = false, Parent = playerGui,
	})
	local cam = workspace.CurrentCamera
	local function lockCamera()
		cam.CameraType = Enum.CameraType.Scriptable
		cam.FieldOfView = 60
		local front = screenPart.CFrame * CFrame.new(0, 0, -9)
		cam.CFrame = CFrame.lookAt(front.Position, screenPart.Position)
	end
	lockCamera()
	RunService:BindToRenderStep("BattleCatsCamera", Enum.RenderPriority.Camera.Value + 1, lockCamera)
else
	gui = make("ScreenGui", {
		Name = "BattleCats", IgnoreGuiInset = true, ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = playerGui,
	})
end

local letterbox = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0, Parent = gui })
local root = make("Frame", {
	Name = "Game", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0),
	Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = C.bg, BorderSizePixel = 0, ClipsDescendants = true, Parent = letterbox,
}, { make("UIAspectRatioConstraint", { AspectRatio = 16 / 9 }) })

---------------------------------------------------------------- state
local state = { level = Config.DEFAULT_CAT_LEVEL, lineup = {}, chapter = 1, map = 1, selectedSlot = 1,
	levels = {}, forms = {}, xp = Config.START_XP or 0,
	-- Catfruit you have (every kind starts at Config.START_CATFRUIT)
	fruit = setmetatable({}, { __index = function() return Config.START_CATFRUIT or 0 end }) }
for i, e in ipairs(Config.DEFAULT_LINEUP) do state.lineup[i] = { e[1], e[2] } end

local cleanup = nil
local function setScreen()
	if cleanup then cleanup(); cleanup = nil end
	UI.clear(root)
end

local function catName(id, form)
	local c = Data.Cats[id]
	if not c then return "?" end
	return c.n[form] or c.n[1]
end

local function rowHeight(scroller, perScreen)
	local h = scroller.AbsoluteSize.Y
	if h <= 0 then return 48 end
	return math.max(28, math.floor(h / perScreen))
end

local showTitle, showStageSelect, showLineup, startBattle, showUpgrade

---------------------------------------------------------------- upgrade / evolve (the original's screen)
showUpgrade = function(catId, back, lineupEntry)
	setScreen()
	local cat = Data.Cats[catId]
	if not cat then return back() end
	local loading = UI.label({ Text = "Loading...", Position = UDim2.new(0.3, 0, 0.4, 0), Size = UDim2.new(0.4, 0, 0.12, 0), Parent = root })
	local keys = {}
	for _, k in ipairs(UpgradeScreen.KEYS) do keys[#keys + 1] = k end
	for form = 1, #cat.f do
		keys[#keys + 1] = "c" .. catId .. "_" .. form
		keys[#keys + 1] = "i" .. catId .. "_" .. form
	end
	local token = {}
	state.screenToken = token
	task.spawn(function()
		pcall(SpriteAtlas.load, keys)
		if state.screenToken ~= token or not loading.Parent then return end
		loading:Destroy()
		local ctx = { state = state, Data = Data, Config = Config, catId = catId,
			selectedForm = lineupEntry and lineupEntry[2] or nil,
			back = function() back() end }
		local scr = UpgradeScreen.show(root, ctx)
		cleanup = function()
			-- the form picked on the Upgrade screen is the one used in the lineup
			if lineupEntry and ctx.selectedForm then lineupEntry[2] = ctx.selectedForm end
			if scr and scr.close then pcall(scr.close) end
		end
	end)
end

---------------------------------------------------------------- title
showTitle = function()
	setScreen()
	make("Frame", { Size = UDim2.new(1, 0, 1, 0), BorderSizePixel = 0, BackgroundColor3 = Color3.new(1, 1, 1), Parent = root },
		{ make("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 220, 120), Color3.fromRGB(255, 160, 60)), Rotation = 90 }) })
	UI.label({ Text = "THE BATTLE CATS", Position = UDim2.new(0.1, 0, 0.12, 0), Size = UDim2.new(0.8, 0, 0.22, 0),
		TextColor3 = Color3.fromRGB(255, 255, 255), TextStrokeTransparency = 0, Parent = root })
	UI.label({ Text = "2D Roblox fan remake  -  " .. #Chapters .. " chapters of real stage data",
		Position = UDim2.new(0.15, 0, 0.35, 0), Size = UDim2.new(0.7, 0, 0.06, 0), Parent = root })
	UI.button({ Text = "PLAY", Position = UDim2.new(0.36, 0, 0.5, 0), Size = UDim2.new(0.28, 0, 0.13, 0), Parent = root }, showStageSelect)
	UI.button({ Text = "LINEUP", Position = UDim2.new(0.36, 0, 0.67, 0), Size = UDim2.new(0.28, 0, 0.1, 0),
		BackgroundColor3 = C.panel, Parent = root }, function() showLineup(showTitle) end)
	UI.label({ Text = "Keys: 1-0 deploy  |  Q worker  |  E cannon  |  P pause",
		Position = UDim2.new(0.2, 0, 0.88, 0), Size = UDim2.new(0.6, 0, 0.045, 0), Parent = root })
end

---------------------------------------------------------------- stage select
showStageSelect = function()
	setScreen()
	UI.label({ Text = "Select a Stage", Position = UDim2.new(0.02, 0, 0.02, 0), Size = UDim2.new(0.4, 0, 0.08, 0),
		TextXAlignment = Enum.TextXAlignment.Left, Parent = root })
	UI.button({ Text = "Back", Position = UDim2.new(0.62, 0, 0.025, 0), Size = UDim2.new(0.11, 0, 0.07, 0),
		BackgroundColor3 = C.panel, Parent = root }, showTitle)
	UI.button({ Text = "Lineup (Lv " .. state.level .. ")", Position = UDim2.new(0.75, 0, 0.025, 0),
		Size = UDim2.new(0.23, 0, 0.07, 0), Parent = root }, function() showLineup(showStageSelect) end)

	local tabs = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.02, 0, 0.11, 0), Size = UDim2.new(0.96, 0, 0.08, 0), Parent = root })
	UI.list(tabs, 0.01, true)
	local mapsPanel = UI.panel({ Position = UDim2.new(0.02, 0, 0.21, 0), Size = UDim2.new(0.34, 0, 0.76, 0), Parent = root })
	local stagesPanel = UI.panel({ Position = UDim2.new(0.38, 0, 0.21, 0), Size = UDim2.new(0.6, 0, 0.76, 0), Parent = root })
	local maps = UI.scroller({ Position = UDim2.new(0.03, 0, 0.02, 0), Size = UDim2.new(0.94, 0, 0.96, 0), Parent = mapsPanel })
	local stages = UI.scroller({ Position = UDim2.new(0.02, 0, 0.02, 0), Size = UDim2.new(0.96, 0, 0.96, 0), Parent = stagesPanel })
	make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder, Parent = maps })
	make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = stages })

	local renderStages, renderMaps
	renderStages = function()
		UI.clear(stages)
		local chapter = Chapters[state.chapter]
		local map = chapter.maps[state.map]
		if not map then return end
		local h = rowHeight(stages, 6)
		for si, st in ipairs(map.stages) do
			local names, seen, bosses = {}, {}, {}
			for _, e in ipairs(st.e) do
				local en = Data.Enemies[e[1]]
				local n = en and en.n or ("#" .. e[1])
				if e[7] == 1 then bosses[#bosses + 1] = n end
				if not seen[n] then seen[n] = true; names[#names + 1] = n end
			end
			local row = UI.button({
				LayoutOrder = si, Size = UDim2.new(1, -12, 0, h), BackgroundColor3 = (#bosses > 0) and Color3.fromRGB(255, 214, 200) or C.panel,
				Text = "", Parent = stages,
			}, function() startBattle(state.chapter, state.map, si) end)
			UI.label({ Text = si .. ". " .. st.name, Size = UDim2.new(0.62, 0, 0.5, 0), TextXAlignment = Enum.TextXAlignment.Left, Parent = row })
			UI.label({ Text = "Base " .. UI.formatNumber(st.baseHp) .. ((st.energy > 0) and ("  |  " .. st.energy .. " energy") or ""),
				Position = UDim2.new(0.62, 0, 0, 0), Size = UDim2.new(0.38, 0, 0.45, 0), TextXAlignment = Enum.TextXAlignment.Right, Parent = row })
			local sub = table.concat(names, ", ")
			if #bosses > 0 then sub = "BOSS: " .. table.concat(bosses, ", ") .. "  |  " .. sub end
			UI.label({ Text = sub, Position = UDim2.new(0, 0, 0.52, 0), Size = UDim2.new(1, 0, 0.42, 0),
				TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(90, 80, 70), Parent = row })
		end
		stages.CanvasPosition = Vector2.new(0, 0)
	end
	renderMaps = function()
		UI.clear(maps)
		local chapter = Chapters[state.chapter]
		local h = rowHeight(maps, 10)
		for mi, map in ipairs(chapter.maps) do
			UI.button({ LayoutOrder = mi, Size = UDim2.new(1, -12, 0, h), Text = map.name, TextXAlignment = Enum.TextXAlignment.Left,
				BackgroundColor3 = (mi == state.map) and C.accent or C.panel, Parent = maps },
				function() state.map = mi; renderMaps(); renderStages() end)
		end
	end
	for ci, ch in ipairs(Chapters) do
		UI.button({ LayoutOrder = ci, Size = UDim2.new((1 - 0.01 * (#Chapters - 1)) / #Chapters, 0, 1, 0), Text = ch.name,
			BackgroundColor3 = (ci == state.chapter) and C.accent or C.panel, Parent = tabs },
			function() state.chapter = ci; state.map = 1; showStageSelect() end)
	end
	task.defer(function() renderMaps(); renderStages() end)
end

---------------------------------------------------------------- lineup
showLineup = function(back)
	setScreen()
	UI.label({ Text = "Lineup", Position = UDim2.new(0.02, 0, 0.01, 0), Size = UDim2.new(0.2, 0, 0.08, 0),
		TextXAlignment = Enum.TextXAlignment.Left, Parent = root })
	local levelLabel = UI.label({ Text = "", Position = UDim2.new(0.55, 0, 0.02, 0), Size = UDim2.new(0.16, 0, 0.06, 0), Parent = root })
	local function refreshLevel() levelLabel.Text = "All cats Lv " .. state.level end
	refreshLevel()
	UI.button({ Text = "-", Position = UDim2.new(0.49, 0, 0.02, 0), Size = UDim2.new(0.05, 0, 0.06, 0), BackgroundColor3 = C.panel, Parent = root },
		function() state.level = math.max(1, state.level - 5); refreshLevel() end)
	UI.button({ Text = "+", Position = UDim2.new(0.72, 0, 0.02, 0), Size = UDim2.new(0.05, 0, 0.06, 0), BackgroundColor3 = C.panel, Parent = root },
		function() state.level = math.min(Config.MAX_CAT_LEVEL, state.level + 5); refreshLevel() end)
	UI.button({ Text = "Done", Position = UDim2.new(0.84, 0, 0.015, 0), Size = UDim2.new(0.14, 0, 0.07, 0), Parent = root }, back or showTitle)

	local slotRow = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.02, 0, 0.11, 0), Size = UDim2.new(0.96, 0, 0.17, 0), Parent = root })
	local formRow = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.02, 0, 0.29, 0), Size = UDim2.new(0.96, 0, 0.06, 0), Parent = root })
	UI.list(slotRow, 0.008, true)
	UI.list(formRow, 0.008, true)
	local formLetters = { "N", "E", "T", "U" }
	local renderSlots
	renderSlots = function()
		UI.clear(slotRow); UI.clear(formRow)
		for i = 1, 10 do
			local e = state.lineup[i]
			local b = UI.button({ LayoutOrder = i, Size = UDim2.new(0.0928, 0, 1, 0),
				Text = e and catName(e[1], e[2]) or "(empty)",
				BackgroundColor3 = (i == state.selectedSlot) and C.accent or C.panel, Parent = slotRow },
				function() state.selectedSlot = i; renderSlots() end)
			if i == state.selectedSlot then b.UIStroke.Thickness = 4 end
			UI.button({ LayoutOrder = i, Size = UDim2.new(0.0928, 0, 1, 0), BackgroundColor3 = C.panel,
				Text = e and ("Form " .. formLetters[e[2]] .. " >") or "clear", Parent = formRow },
				function()
					if not e then return end
					local cat = Data.Cats[e[1]]
					-- only the forms you have unlocked (true / ultra forms: evolve them on the Upgrade screen)
					e[2] = (e[2] % UpgradeScreen.unlockedForm(state, cat, e[1])) + 1
					renderSlots()
				end)
		end
	end
	renderSlots()

	UI.button({ Text = "Remove from slot", Position = UDim2.new(0.44, 0, 0.37, 0), Size = UDim2.new(0.2, 0, 0.065, 0),
		BackgroundColor3 = C.panel, Parent = root }, function() state.lineup[state.selectedSlot] = nil; renderSlots() end)
	UI.button({ Text = "Upgrade / Evolve", Position = UDim2.new(0.66, 0, 0.37, 0), Size = UDim2.new(0.22, 0, 0.065, 0),
		Parent = root }, function()
			local e = state.lineup[state.selectedSlot]
			if e then showUpgrade(e[1], function() showLineup(back) end, e) end
		end)
	local search = make("TextBox", { PlaceholderText = "Search cats (e.g. Bahamut, Jamiera, Tank)", Text = "",
		Font = UI.Font, TextScaled = true, ClearTextOnFocus = false, BackgroundColor3 = C.panel,
		Position = UDim2.new(0.02, 0, 0.37, 0), Size = UDim2.new(0.4, 0, 0.065, 0), Parent = root }, { UI.corner(0.2), UI.stroke(2) })
	local gridPanel = UI.panel({ Position = UDim2.new(0.02, 0, 0.45, 0), Size = UDim2.new(0.96, 0, 0.53, 0), Parent = root })
	local grid = UI.scroller({ Position = UDim2.new(0.01, 0, 0.02, 0), Size = UDim2.new(0.98, 0, 0.96, 0), Parent = gridPanel })

	local ids = {}
	for id in pairs(Data.Cats) do ids[#ids + 1] = id end
	table.sort(ids)

	local function renderGrid()
		UI.clear(grid)
		for _, c in ipairs(grid:GetChildren()) do if c:IsA("UIGridLayout") then c:Destroy() end end
		local w = grid.AbsoluteSize.X
		local cellW = (w > 0) and math.floor(w / 6) - 8 or 150
		make("UIGridLayout", { CellSize = UDim2.new(0, cellW, 0, math.max(36, math.floor(cellW * 0.38))),
			CellPadding = UDim2.new(0, 6, 0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid })
		local q = string.lower(search.Text)
		local shown = 0
		for _, id in ipairs(ids) do
			local cat = Data.Cats[id]
			local match = (q == "")
			if not match then
				for _, n in ipairs(cat.n) do
					if string.find(string.lower(n), q, 1, true) then match = true; break end
				end
			end
			if match and shown < 150 then
				shown = shown + 1
				local f = cat.f[1]
				local b = UI.button({ LayoutOrder = shown, BackgroundColor3 = C.panel, Text = "", Parent = grid }, function()
					state.lineup[state.selectedSlot] = { id, 1 }
					state.selectedSlot = (state.selectedSlot % 10) + 1
					renderSlots()
				end)
				UI.label({ Text = cat.n[1], Size = UDim2.new(1, 0, 0.6, 0), Parent = b })
				UI.label({ Text = f[7] .. "c  HP " .. f[1] .. "  ATK " .. f[4], Position = UDim2.new(0, 0, 0.6, 0),
					Size = UDim2.new(1, 0, 0.4, 0), TextColor3 = Color3.fromRGB(110, 100, 90), Parent = b })
			end
		end
		grid.CanvasPosition = Vector2.new(0, 0)
	end
	search:GetPropertyChangedSignal("Text"):Connect(renderGrid)
	task.defer(renderGrid)
end

---------------------------------------------------------------- battle
startBattle = function(ci, mi, si)
	setScreen()
	local chapter = Chapters[ci]
	local map = chapter.maps[mi]
	local stage = map.stages[si]
	local lineup = {}
	for i = 1, 10 do
		local e = state.lineup[i]
		if e then
			local cat = Data.Cats[e[1]]
			local form = cat and math.min(e[2], UpgradeScreen.unlockedForm(state, cat, e[1])) or e[2]
			lineup[#lineup + 1] = { e[1], form, UpgradeScreen.levelOf(state, Config, e[1]) }
		end
	end
	local battle = Battle.new({ config = Config, data = Data, stage = stage, lineup = lineup })
	local speed, acc, resultShown = 1, 0, false

	-- layout
	local topBar = make("Frame", { Size = UDim2.new(1, 0, 0.08, 0), BackgroundColor3 = C.dark, BackgroundTransparency = 0.35,
		BorderSizePixel = 0, ZIndex = 50, Parent = root })
	UI.label({ Text = stage.name, Position = UDim2.new(0.2, 0, 0.1, 0), Size = UDim2.new(0.33, 0, 0.8, 0), ZIndex = 51,
		TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(255, 255, 255), Parent = topBar })
	local moneyLabel = UI.label({ Position = UDim2.new(0.68, 0, 0.1, 0), Size = UDim2.new(0.31, 0, 0.8, 0), ZIndex = 51,
		TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = C.accent, Parent = topBar })
	local function topButton(props, fn)
		props.BackgroundColor3 = Color3.fromRGB(30, 26, 22)
		props.BackgroundTransparency = 0.35
		props.TextColor3 = Color3.fromRGB(255, 255, 255)
		local b = UI.button(props, fn)
		for _, st in ipairs(b:GetChildren()) do
			if st:IsA("UIStroke") then st.Color = Color3.fromRGB(255, 255, 255); st.Transparency = 0.5 end
		end
		return b
	end
	local pauseBtn = UI.button({ Text = "Pause", Position = UDim2.new(0.39, 0, 0.12, 0), Size = UDim2.new(0.1, 0, 0.76, 0), ZIndex = 51, Parent = topBar })
	local speedBtn = topButton({ Text = "x1", Position = UDim2.new(0.055, 0, 0.15, 0), Size = UDim2.new(0.05, 0, 0.7, 0), ZIndex = 51, Parent = topBar })

	local field = make("Frame", { Position = UDim2.new(0, 0, 0, 0), Size = UDim2.new(1, 0, 1, 0), BorderSizePixel = 0,
		ClipsDescendants = true, BackgroundColor3 = Color3.new(1, 1, 1), Parent = root })
	local bgColors = Backgrounds[stage.bg] or Backgrounds[0] or {}
	local function rgb(t, fallback) return t and Color3.fromRGB(t[1], t[2], t[3]) or fallback end
	-- sky: the stage's real sky colours (bg.csv)
	make("UIGradient", { Color = ColorSequence.new(rgb(bgColors[1], Color3.fromRGB(110, 180, 255)), rgb(bgColors[2], Color3.fromRGB(220, 240, 255))),
		Rotation = 90, Parent = field })

	------------------------------------------------------------ camera (same maths as the original)
	-- Everything on the battlefield is measured in "p" (original screen units). A stage of length L
	-- is L * 768/2400 + 400 p wide; the view is 510 p tall fully zoomed in and up to 1530 p zoomed out.
	local RATIO, OFF, ROAD_H, DEP = 768 / 2400, 200, 156, 4
	local maxWp = battle.width * RATIO + OFF * 2
	local cam = { zoom = math.clamp(Config.CAMERA_START_ZOOM or 0.35, 0, 1), cx = maxWp, W = 1000, H = 600, siz = 1, pos = 0, midh = 600 }
	local function updateCamera()
		local abs = field.AbsoluteSize
		local W, Hf = abs.X, abs.Y
		if not W or W < 2 or Hf < 2 then W, Hf = 1000, 1000 * 9 / 16 end
		local H = Hf * VIEW_FRAC
		local maxSiz = H / 510
		local minSiz = math.min(maxSiz, math.max(H / 1530, W / maxWp))
		local siz = maxSiz * (minSiz / maxSiz) ^ cam.zoom
		local groundH = H * 0.2 * (1 - minSiz / maxSiz)
		local midh = H
		if maxSiz > minSiz then midh = H + groundH * (siz - maxSiz) / (maxSiz - minSiz) end
		-- keep the world point in the middle of the screen fixed, then stay inside the stage
		local pos = math.clamp(W / 2 - cam.cx * siz, W - maxWp * siz, 0)
		cam.cx = (W / 2 - pos) / siz
		cam.W, cam.H, cam.siz, cam.pos, cam.midh = W, Hf, siz, pos, midh
	end
	updateCamera()
	-- world x (game units) -> field X scale; p -> field scale
	local function worldX(x) return ((x * RATIO + OFF) * cam.siz + cam.pos) / cam.W end
	local function pX(p) return p * cam.siz / cam.W end
	local function pY(p) return p * cam.siz / cam.H end
	local function groundY(layer) return (cam.midh - (ROAD_H - DEP * (layer or 0)) * cam.siz) / cam.H end
	local GROUND = groundY(0)

	-- ground: the stage's ground colours below the road line
	local ground = make("Frame", { Position = UDim2.new(0, 0, cam.midh / cam.H, 0), Size = UDim2.new(1, 0, 1, 0), BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(1, 1, 1), ZIndex = 1, Parent = field })
	make("UIGradient", { Color = ColorSequence.new(rgb(bgColors[3], Color3.fromRGB(110, 170, 70)), rgb(bgColors[4], Color3.fromRGB(196, 160, 100))),
		Rotation = 90, Parent = ground })

	-- the stage's real background picture (768 x 510 p), tiled along the stage with its bottom on the ground line
	local bgLayer = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, ZIndex = 2, Parent = field })
	local bgEntry, bgTiles = nil, {}
	local function buildBackground()
		bgEntry = SpriteAtlas.get("b" .. tostring(stage.bg))
	end
	local function layoutBackground()
		ground.Position = UDim2.new(0, 0, cam.midh / cam.H, 0)
		if not bgEntry then return end
		local m = bgEntry.meta
		local tw, th = (m.mw or 768) * cam.siz, (m.mh or 510) * cam.siz
		local x = cam.pos + OFF * cam.siz - tw
		while x + tw <= 0 do x = x + tw end
		local i = 0
		while x < cam.W do
			i = i + 1
			local t = bgTiles[i]
			if not t then
				t = make("ImageLabel", { BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 2, ScaleType = Enum.ScaleType.Stretch, Parent = bgLayer })
				Sprites.image(t, bgEntry)
				bgTiles[i] = t
			end
			t.Visible = true
			t.Position = UDim2.new(x / cam.W, 0, (cam.midh - th) / cam.H, 0)
			t.Size = UDim2.new(tw / cam.W + 0.002, 0, th / cam.H, 0)
			x = x + tw
		end
		for j = i + 1, #bgTiles do bgTiles[j].Visible = false end
	end

	-- castles: enemy castle right-aligned on its base point, cat base left-aligned (like the original)
	local basesLayer = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, ZIndex = 5, Parent = field })
	local function makeBase(isCat)
		local entry = SpriteAtlas.get(isCat and "kcat" or ("k" .. tostring(stage.castle)))
		local f
		local pw, ph = 128, isCat and 258 or 256
		if entry and entry.meta then
			pw, ph = entry.meta.mw or entry.meta.w, entry.meta.mh or entry.meta.h
			f = make("ImageLabel", { BackgroundTransparency = 1, ZIndex = 5, ScaleType = Enum.ScaleType.Stretch, Parent = basesLayer })
			Sprites.image(f, entry)
		else
			f = make("Frame", { BorderSizePixel = 0, ZIndex = 5,
				BackgroundColor3 = isCat and Color3.fromRGB(250, 250, 250) or Color3.fromRGB(120, 112, 104), Parent = basesLayer },
				{ UI.corner(0.08), UI.stroke(3) })
			if isCat then
				make("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.12, 0), Size = UDim2.new(0.7, 0, 0.3, 0),
					BackgroundColor3 = Color3.fromRGB(255, 255, 255), ZIndex = 6, Parent = f }, { UI.corner(0.4), UI.stroke(2) })
				UI.label({ Text = "• ω •", Position = UDim2.new(0.15, 0, 0.17, 0), Size = UDim2.new(0.7, 0, 0.2, 0), ZIndex = 7, Parent = f })
			else
				make("Frame", { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 0), Size = UDim2.new(0.45, 0, 0.3, 0),
					BackgroundColor3 = Color3.fromRGB(40, 30, 25), ZIndex = 6, Parent = f }, { UI.corner(0.5) })
			end
		end
		local lbl = UI.label({ AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, -0.02, 0), Size = UDim2.new(2.4, 0, 0.12, 0),
			ZIndex = 8, TextColor3 = Color3.fromRGB(255, 255, 255), TextStrokeTransparency = 0, Parent = f })
		lbl.Visible = Config.SHOW_BASE_HP ~= false
		return { frame = f, label = lbl, w = pw, h = ph, cat = isCat, shake = 0 }
	end
	local catBaseV, enemyBaseV
	local function layoutBases()
		for _, bv in ipairs({ catBaseV, enemyBaseV }) do
			if bv then
				local base = bv.cat and battle.catBase or battle.enemyBase
				local x = worldX(base.x) + pX(bv.shake)
				local w, h = pX(bv.w), pY(bv.h)
				local bottom = groundY(0)
				bv.frame.Size = UDim2.new(w, 0, h, 0)
				bv.frame.Position = UDim2.new(bv.cat and x or (x - w), 0, bottom - h, 0)
			end
		end
	end
	local catBaseFrame, catBaseLabel, enemyBaseFrame, enemyBaseLabel
	local function buildBases()
		-- build the new towers first, and only then remove the old ones (so a failure never leaves no towers)
		local c, e = makeBase(true), makeBase(false)
		if catBaseV then catBaseV.frame:Destroy(); enemyBaseV.frame:Destroy() end
		catBaseV, enemyBaseV = c, e
		catBaseFrame, catBaseLabel, enemyBaseFrame, enemyBaseLabel = c.frame, c.label, e.frame, e.label
		layoutBases()
	end
	buildBases()
	local unitsLayer = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, ZIndex = 10, Parent = field })
	local fx = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, ZIndex = 40, Parent = field })

	-- bottom bar
	local bottom = make("Frame", { Position = UDim2.new(0, 0, 0.72, 0), Size = UDim2.new(1, 0, 0.28, 0), BorderSizePixel = 0,
		BackgroundColor3 = Color3.fromRGB(92, 64, 44), Parent = root })
	-- button sizes keep the original pictures' shapes (worker 194 x 121, cannon 194 x 130 px)
	local workerBtn = UI.button({ Position = UDim2.new(0.006, 0, 0.27, 0), Size = UDim2.new(0.18, 0, 0.71, 0), Parent = bottom },
		function() battle:upgradeWallet() end)
	local cannonBtn = UI.button({ Position = UDim2.new(0.814, 0, 0.21, 0), Size = UDim2.new(0.18, 0, 0.77, 0), Text = "", Parent = bottom },
		function() battle:fireCannon() end)
	local cannonFill = make("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.new(0, 0, 0.18, 0),
		BackgroundColor3 = C.blue, BorderSizePixel = 0, Parent = cannonBtn }, { UI.corner(0.3) })
	local cannonLabel = UI.label({ Size = UDim2.new(1, 0, 0.78, 0), Text = "CAT CANNON", Parent = cannonBtn })

	local slotsFrame = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.195, 0, 0.03, 0), Size = UDim2.new(0.61, 0, 0.95, 0), Parent = bottom })
	make("UIGridLayout", { CellSize = UDim2.new(0.19, 0, 0.47, 0), CellPadding = UDim2.new(0.0125, 0, 0.06, 0),
		SortOrder = Enum.SortOrder.LayoutOrder, Parent = slotsFrame })
	local slotUI = {}
	for i, slot in ipairs(battle.slots) do
		local b = UI.button({ LayoutOrder = i, Text = "", Parent = slotsFrame }, function() battle:deploy(i) end)
		local nameLabel = UI.label({ Text = slot.name, Size = UDim2.new(1, 0, 0.62, 0), Parent = b })
		local costLabel = UI.label({ Text = slot.cost .. "c", Position = UDim2.new(0, 0, 0.62, 0), Size = UDim2.new(1, 0, 0.38, 0),
			TextXAlignment = Enum.TextXAlignment.Right, Parent = b })
		local cd = make("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.new(1, 0, 0, 0),
			BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.45, BorderSizePixel = 0, ZIndex = 3, Parent = b })
		slotUI[i] = { button = b, cd = cd, nameLabel = nameLabel, costLabel = costLabel }
	end
	-- once the art is loaded, show each cat's real deploy icon on its button
	local function addSlotIcons()
		for i, slot in ipairs(battle.slots) do
			local entry = SpriteAtlas.get("i" .. slot.catId .. "_" .. slot.form)
			local ui = slotUI[i]
			if entry and entry.meta and not ui.icon then
				local m = entry.meta
				local img = make("ImageLabel", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.02, 0),
					Size = UDim2.new(0.9, 0, 0.62, 0), ZIndex = 2, ScaleType = Enum.ScaleType.Fit, Parent = ui.button })
				Sprites.image(img, entry)
				ui.icon = img
				if ui.nameLabel then ui.nameLabel.Visible = false end
			end
		end
	end

	-- the original's battle buttons and picture fonts (img002 / img001), once their sheets are loaded
	local hud = nil
	local function plain(b)
		b.BackgroundTransparency = 1
		b.TextTransparency = 1      -- (the text stays for keyboard / test lookups, but only the picture shows)
		b.AutoButtonColor = false
		for _, c in ipairs(b:GetChildren()) do
			if c:IsA("UIStroke") or c:IsA("UIPadding") or c:IsA("UICorner") then c:Destroy() end
		end
	end
	local function addHudArt()
		local ub, un = Sheet.get("ubattle"), Sheet.get("unum")
		if not ub or not un or hud then return end
		hud = { ub = ub, un = un }
		bottom.BackgroundTransparency = 1
		topBar.BackgroundTransparency = 1
		for _, c in ipairs(topBar:GetChildren()) do
			if c:IsA("TextLabel") then c.Visible = false end
		end
		-- digits: big money font (0-9, "/" 10, cent 11), small (35-44, cent 45), Level word 13 + digits 14-23,
		-- castle HP (57-66, "/" 67), "Max" 81
		local big, small, lvl, castle = { ["/"] = 10, c = 11 }, { c = 45, M = 81 }, { L = 13 }, { ["/"] = 67 }
		for d = 0, 9 do
			big[tostring(d)] = d; small[tostring(d)] = 35 + d; lvl[tostring(d)] = 14 + d; castle[tostring(d)] = 57 + d
		end
		hud.castleChars = castle
		hud.money = Sheet.text(topBar, un, big, { Position = UDim2.new(0.55, 0, 0.12, 0), Size = UDim2.new(0.44, 0, 0.88, 0), align = "right", ZIndex = 52 })
		-- worker cat
		plain(workerBtn)
		hud.worker = Sheet.image(ub, 6, { Size = UDim2.new(1, 0, 1, 0), ZIndex = 2, Parent = workerBtn })
		hud.workerLevel = Sheet.text(workerBtn, un, lvl, { Position = UDim2.new(0.02, 0, -0.27, 0), Size = UDim2.new(0.96, 0, 0.22, 0), ZIndex = 3 })
		hud.workerCost = Sheet.text(workerBtn, un, small, { Position = UDim2.new(0.3, 0, 0.7, 0), Size = UDim2.new(0.62, 0, 0.21, 0), align = "right", ZIndex = 3 })
		-- cat cannon: grey button, the coloured one revealed from the bottom in 10 % strips as it charges
		plain(cannonBtn)
		cannonFill.Visible = false
		cannonLabel.Visible = false
		hud.cannonOff = Sheet.image(ub, 8, { Size = UDim2.new(1, 0, 1, 0), ZIndex = 2, Parent = cannonBtn })
		hud.strips = {}
		local _, topY = ub.meta.cuts[20 * 4 + 1], ub.meta.cuts[20 * 4 + 2]
		local fullH = ub.meta.cuts[8 * 4 + 4]
		for k = 1, 10 do
			local cut = 10 + k
			local cy, ch = ub.meta.cuts[cut * 4 + 2], ub.meta.cuts[cut * 4 + 4]
			hud.strips[k] = Sheet.image(ub, cut, { Position = UDim2.new(0, 0, (cy - topY) / fullH, 0), Size = UDim2.new(1, 0, ch / fullH, 0),
				ZIndex = 3, Visible = false, Parent = cannonBtn })
		end
		hud.cannonBlink = Sheet.image(ub, 7, { Size = UDim2.new(1, 0, 1, 0), ZIndex = 4, Visible = false, Parent = cannonBtn })
		local fw, fh = Sheet.size(ub, 9)
		local cw, chh = Sheet.size(ub, 8)
		hud.fire = Sheet.image(ub, 9, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.66, 0),
			Size = UDim2.new(fw / cw, 0, fh / chh, 0), ZIndex = 5, Visible = false, Parent = cannonBtn })
		-- pause button
		plain(pauseBtn)
		pauseBtn.Position = UDim2.new(0.006, 0, 0.1, 0)
		pauseBtn.Size = UDim2.new(0.0405, 0, 0.9, 0)
		Sheet.image(ub, 2, { Size = UDim2.new(1, 0, 1, 0), ZIndex = 52, Parent = pauseBtn })
		-- speed: the original's "SPEED UP" battle item button (grey when off, green at x2 / x4)
		if Sheet.has(ub, 27) and Sheet.has(ub, 33) then
			plain(speedBtn)
			speedBtn.Position = UDim2.new(0.052, 0, 0.1, 0)
			speedBtn.Size = UDim2.new(0.0405, 0, 0.9, 0)
			hud.speed = Sheet.image(ub, speed > 1 and 27 or 33, { Size = UDim2.new(1, 0, 1, 0), ZIndex = 52, Parent = speedBtn })
			hud.speedTag = UI.label({ Text = speed > 1 and ("x" .. speed) or "", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1.05, 0, 1.05, 0),
				Size = UDim2.new(0.6, 0, 0.42, 0), TextColor3 = Color3.fromRGB(255, 240, 80), TextStrokeTransparency = 0, ZIndex = 53, Parent = speedBtn })
		end
		-- deploy slots: the icon itself is the button, cost in the small money font
		for i, slot in ipairs(battle.slots) do
			local ui = slotUI[i]
			plain(ui.button)
			if ui.costLabel then ui.costLabel.Visible = false end
			ui.cost = Sheet.text(ui.button, un, small, { Position = UDim2.new(0.1, 0, 0.66, 0), Size = UDim2.new(0.8, 0, 0.24, 0), align = "right", ZIndex = 4 })
			ui.cost:set(slot.cost .. "c")
			ui.cd.BackgroundColor3 = Color3.fromRGB(255, 214, 0)
			ui.cd.BackgroundTransparency = 0
			ui.cdBack = make("Frame", { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0.99, 0), Size = UDim2.new(0.74, 0, 0.07, 0),
				BackgroundColor3 = Color3.fromRGB(40, 30, 20), BorderSizePixel = 0, ZIndex = 3, Visible = false, Parent = ui.button })
			ui.cd.Parent = ui.cdBack
			ui.cd.ZIndex = 4
		end
	end
	local function updateHud(frame)
		if not hud then return false end
		local ub = hud.ub
		local blink = math.floor(frame / 6) % 2 == 0
		hud.money:set(math.floor(battle.money) .. "/" .. battle:walletMax() .. "c")
		local cost = battle:walletUpgradeCost()
		local canUp = cost and battle.money >= cost
		Sheet.set(hud.worker, ub, canUp and (blink and 24 or 6) or 5)
		hud.workerLevel:set("L" .. battle.walletLevel)
		hud.workerCost:set(cost and (cost .. "c") or "M")
		local charge = battle.cannon / Config.CANNON_CHARGE_FRAMES
		local ready = battle:cannonReady()
		local shown = ready and 10 or math.floor(charge * 10)
		for k = 1, 10 do hud.strips[k].Visible = k <= shown end   -- strip 1 = the bottom 10 %
		hud.cannonBlink.Visible = ready and blink
		hud.fire.Visible = ready
		if ready then Sheet.set(hud.fire, ub, blink and 10 or 9) end
		for i, s in ipairs(battle.slots) do
			local ui = slotUI[i]
			local ok = s.cooldown <= 0 and battle.money >= s.cost
			if ui.icon then ui.icon.ImageColor3 = ok and Color3.new(1, 1, 1) or Color3.fromRGB(110, 110, 110) end
			ui.cdBack.Visible = s.cooldown > 0
			ui.cd.AnchorPoint = Vector2.new(0, 0)
			ui.cd.Position = UDim2.new(0, 0, 0, 0)
			ui.cd.Size = UDim2.new(1 - s.cooldown / s.recharge, 0, 1, 0)
		end
		for _, bv in ipairs({ catBaseV, enemyBaseV }) do
			if bv then
				if not bv.hpText then
					bv.label.Visible = false
					bv.hpText = Sheet.text(bv.frame, hud.un, hud.castleChars, { AnchorPoint = Vector2.new(0.5, 1),
						Position = UDim2.new(0.5, 0, -0.02, 0), Size = UDim2.new(3, 0, 0.075, 0), align = "center", ZIndex = 8 })
					bv.hpText.holder.Visible = Config.SHOW_BASE_HP ~= false
				end
				local base = bv.cat and battle.catBase or battle.enemyBase
				bv.hpText:set(math.floor(base.hp) .. "/" .. math.floor(base.maxHp))
			end
		end
		return true
	end

	-- pause overlay
	local overlay = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.45,
		Visible = false, ZIndex = 80, Parent = root })
	local function setPaused(p)
		battle.paused = p
		overlay.Visible = p
		pauseBtn.Text = p and "Resume" or "Pause"
	end
	local pausePanel = UI.panel({ AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0), Size = UDim2.new(0.34, 0, 0.4, 0), ZIndex = 81, Parent = overlay })
	UI.label({ Text = "Paused", Size = UDim2.new(1, 0, 0.3, 0), ZIndex = 82, Parent = pausePanel })
	UI.button({ Text = "Resume", Position = UDim2.new(0.15, 0, 0.36, 0), Size = UDim2.new(0.7, 0, 0.22, 0), ZIndex = 82, Parent = pausePanel },
		function() setPaused(false) end)
	UI.button({ Text = "Quit", Position = UDim2.new(0.15, 0, 0.66, 0), Size = UDim2.new(0.7, 0, 0.22, 0), ZIndex = 82,
		BackgroundColor3 = C.panel, Parent = pausePanel }, showStageSelect)
	pauseBtn.Activated:Connect(function() setPaused(not battle.paused) end)
	speedBtn.Activated:Connect(function()
		speed = (speed == 1) and 2 or ((speed == 2) and 4 or 1)
		speedBtn.Text = "x" .. speed
		if hud and hud.speed then
			Sheet.set(hud.speed, hud.ub, speed > 1 and 27 or 33)
			hud.speedTag.Text = speed > 1 and ("x" .. speed) or ""
		end
	end)

	-- effects
	local effects = {}
	local shake = 0
	local popups = 0
	local PROC_COLORS = {
		CRITICAL = Color3.fromRGB(255, 220, 60), FREEZE = Color3.fromRGB(140, 210, 255), SLOW = Color3.fromRGB(200, 170, 255),
		WEAKEN = Color3.fromRGB(200, 200, 200), KNOCKBACK = Color3.fromRGB(255, 170, 90), WAVE = Color3.fromRGB(140, 230, 255),
		["MINI WAVE"] = Color3.fromRGB(140, 230, 255), SURGE = Color3.fromRGB(255, 120, 60), ["MINI SURGE"] = Color3.fromRGB(255, 120, 60),
		BARRIER = Color3.fromRGB(120, 180, 255), BREAK = Color3.fromRGB(255, 255, 255), CURSE = Color3.fromRGB(190, 110, 220),
		WARP = Color3.fromRGB(120, 255, 200), SAVAGE = Color3.fromRGB(255, 80, 80), DODGE = Color3.fromRGB(230, 230, 230),
		SURVIVE = Color3.fromRGB(255, 240, 160), REVIVE = Color3.fromRGB(190, 110, 220), TOXIC = Color3.fromRGB(150, 230, 90),
	}
	-- the original's own effect animations (Effects.lua): waves, surges, hit sparks, souls, the cannon...
	local fxPlayer = Effects.new(fx, { worldX = worldX, groundY = groundY, pX = pX, pY = pY })
	local MAX_FX = 90
	local function spawnFx(key, opts)
		if fxPlayer:count() >= MAX_FX then return nil end
		return fxPlayer:spawn(key, opts)
	end
	-- "_e" = the enemy-side version of an effect, when the original has one
	local function sideKey(key, u)
		if u and u.side == "enemy" and SpriteAtlas.get(key .. "_e") then return key .. "_e" end
		return key
	end
	-- battle.effects (waves, surges) -> their animations, started once per effect
	local startedFx = setmetatable({}, { __mode = "k" })
	local function renderEffects()
		for _, e in ipairs(battle.effects) do
			if not startedFx[e] then
				startedFx[e] = true
				local enemy = e.side == "enemy"
				if e.kind == "wave" or e.kind == "miniwave" then
					local key = ((e.kind == "miniwave") and "fmwave" or "fwave") .. (enemy and "_e" or "")
					-- one wave segment every 200 units, each starting 3 frames after the previous (BCU ContWave)
					for i = 0, (e.n or 1) - 1 do
						spawnFx(key, { x = (e.x0 or e.x1) + (e.dir or -1) * 200 * i, layer = 9, dx = -28, delay = 3 * i, z = 3 })
					end
				elseif e.kind == "surge" or e.kind == "minisurge" then
					local key = ((e.kind == "minisurge") and "fmvolc" or "fvolc") .. (enemy and "_e" or "")
					local entry = SpriteAtlas.get(key)
					if entry and entry.model then
						local l1, l3 = Anim.length(entry.model, 1), Anim.length(entry.model, 3)
						spawnFx(key, { x = e.x, layer = 9, z = 3,
							phases = { { 1, l1 }, { 2, math.max(1, (e.life or 60) - l1 - l3) }, { 3, l3 } } })
					end
				end
			end
		end
		fxPlayer:update(battle.frame)
	end

	-- status effects that stay on a unit while they last
	local STATUS_FX = {
		FREEZE = { "fstop", function(u) return u.frozen > 0 end },
		SLOW = { "fslow", function(u) return u.slowed > 0 end },
		WEAKEN = { "fdown", function(u) return u.weakened > 0 end },
		CURSE = { "fcurse", function(u) return u.cursed > 0 end },
	}
	-- one-shot effects for the other abilities
	local PROC_FX = {
		TOXIC = { "fpoison" }, SAVAGE = { "fsatk" }, DODGE = { "finv" }, IMMUNE = { "fimu" }, STRENGTHEN = { "fup" },
		WARP = { "fwarp", 1 }, DOWN = { "fzombie", 1 }, REVIVE = { "fzombie", 2 }, BREAK = { "fbarrier", 3 },
	}
	local activeStatus = {}

	local visuals = {}
	local function processEvents()
		for _, ev in ipairs(battle.events) do
			local k, u = ev.kind, ev.a
			if k == "spawn" then
				local v = Sprites.create(u, unitsLayer, Config, { sx = pX, sy = pY })
				visuals[u.id] = v
				if u.barrier and u.barrier > 0 then
					spawnFx("fbarrier", { follow = u, anim = 1, loop = true, z = 6,
						alive = function() return u.barrier > 0 and visuals[u.id] ~= nil end })
				end
			elseif k == "hit" then
				-- (the original has no hit flash: the hit spark comes from the "impact" event)
			elseif k == "impact" then
				-- the spark the original draws where an attack lands
				local info = ev.b or {}
				if info.crit then
					spawnFx("fcrit", { x = u.x, layer = u.layer, dy = -60, z = 8 })
				elseif info.metal then
					spawnFx("fmetal", { x = u.x, layer = u.layer, dy = -60, z = 8 })
				end
				spawnFx(info.ld and "fwsmoke" or "fsmoke", { x = u.x + 25 + math.random() * 50, layer = u.layer,
					dy = -75, scale = 1.2, z = 4 + math.random(0, 3) })
			elseif k == "soul" then
				local v = visuals[u.id]
				if u.soul and u.soul >= 0 and SpriteAtlas.get("fsoul" .. u.soul) then
					spawnFx("fsoul" .. u.soul, { x = u.x, layer = u.layer, z = 7 })
					if v then v.hideDead = true end
				end
			elseif k == "remove" then
				local v = visuals[u.id]
				if v then v.root:Destroy(); visuals[u.id] = nil end
			elseif k == "boss" then
				spawnFx("fshock", { x = 700, layer = 9, z = 9 })
				shake = 20
			elseif k == "cannon" then
				-- the Cat Cannon's real beam (castle/001 BASE) sweeping from the base, then blasts (ATK) along the ground
				local from, reach = battle.catBase.x, ev.a
				-- fired from the cannon's mouth on the base (BCU: cany = -134 p); the beam's tip moves
				-- ~122 art px per frame, so it is cut off once it has swept the cannon's range
				local len = (from - reach) * RATIO          -- in p
				local life = math.ceil(len / (122 * Anim.ART)) + 3
				spawnFx("fcannon", { x = from, layer = 0, dy = -134, life = life, z = 12 })
				local x = from - 132.5
				while x > reach - 200 do
					spawnFx("fcannonhit", { x = x, layer = 5, scale = 1.6, z = 11, delay = math.floor(14 * (from - x) / (from - reach)) })
					x = x - 400
				end
				shake = 8
			elseif k == "basehit" then
				local bv = (u == "enemy") and enemyBaseV or catBaseV
				if bv then
					bv.shake = 4
					if battle.frame % 3 == 0 then
						local bx = (u == "enemy") and battle.enemyBase.x or battle.catBase.x
						spawnFx("fsmoke", { x = bx + ((u == "enemy") and -1 or 1) * math.random() * 250, layer = 0,
							dy = -60 - math.random() * 150, scale = 1.2, z = 4 })
					end
				end
			elseif k == "wallet" then
				-- (level shown on the Worker Cat button)
			end
			if k == "proc" and visuals[u.id] then
				local sfx, pfx = STATUS_FX[ev.b], PROC_FX[ev.b]
				if sfx then
					local tag = u.id .. ev.b
					if not activeStatus[tag] then
						local test = sfx[2]
						local e = spawnFx(sideKey(sfx[1], u), { follow = u, loop = true, scale = 0.94, z = 6,
							alive = function()
								local ok = visuals[u.id] ~= nil and u.state ~= "dead" and test(u)
								if not ok then activeStatus[tag] = nil end
								return ok
							end })
						if e then activeStatus[tag] = true end
					end
				elseif pfx then
					spawnFx(sideKey(pfx[1], u), { follow = u, anim = pfx[2] or 1, scale = 0.94, z = 6 })
				end
			end
			if k == "proc" and Config.SHOW_ABILITY_TEXT and popups < 14 then
				local v = visuals[u.id]
				if v and v.root.Parent then
					popups = popups + 1
					local py = groundY(u.layer) - pY(110)
					local l = UI.label({ Text = ev.b, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(worldX(u.x), 0, py, 0),
						Size = UDim2.new(0.14, 0, 0.05, 0), TextColor3 = PROC_COLORS[ev.b] or Color3.fromRGB(255, 255, 255),
						TextStrokeTransparency = 0, ZIndex = 42, Parent = fx })
					effects[#effects + 1] = { inst = l, life = 30, kind = "rise", y = py, x = worldX(u.x) }
				end
			end
		end
		battle.events = {}
	end

	local function render()
		local frame = battle.frame
		updateCamera()
		layoutBackground()
		for _, bv in ipairs({ catBaseV, enemyBaseV }) do
			if bv and bv.shake ~= 0 then bv.shake = (bv.shake > 0) and -(bv.shake - 1) or -(bv.shake + 1) end
		end
		layoutBases()
		local unitSize = UDim2.new(pX(Anim.Q), 0, pY(Anim.Q), 0)
		for _, u in ipairs(battle.units) do
			local v = visuals[u.id]
			if v then
				local hop = Sprites.update(v, u, frame, Config)
				v.root.Position = UDim2.new(worldX(u.x), 0, groundY(u.layer) - pY(hop), 0)
				v.root.Size = unitSize
				-- deeper layers in front; enemies above cats on the same layer (as in the original)
				v.root.ZIndex = 1 + u.layer * 2 + (u.side == "enemy" and 1 or 0)
			end
		end
		renderEffects()
		catBaseLabel.Text = UI.formatNumber(battle.catBase.hp) .. " / " .. UI.formatNumber(battle.catBase.maxHp)
		enemyBaseLabel.Text = UI.formatNumber(battle.enemyBase.hp) .. " / " .. UI.formatNumber(battle.enemyBase.maxHp)
		moneyLabel.Text = math.floor(battle.money) .. " / " .. battle:walletMax() .. " c"

		if not updateHud(frame) then for i, s in ipairs(battle.slots) do
			local ui = slotUI[i]
			local ready = s.cooldown <= 0 and battle.money >= s.cost
			ui.button.BackgroundColor3 = ready and C.accent or C.grey
			ui.cd.Size = UDim2.new(1, 0, s.cooldown / s.recharge, 0)
		end
		local cost = battle:walletUpgradeCost()
		workerBtn.Text = cost and ("Worker Lv " .. battle.walletLevel .. "\n" .. cost .. "c") or ("Worker Lv " .. battle.walletLevel .. "\nMAX")
		workerBtn.BackgroundColor3 = (cost and battle.money >= cost) and C.accent or C.grey
		local charge = battle.cannon / Config.CANNON_CHARGE_FRAMES
		cannonFill.Size = UDim2.new(charge, 0, 0.18, 0)
		cannonLabel.Text = battle:cannonReady() and "FIRE!" or "CAT CANNON"
		cannonBtn.BackgroundColor3 = battle:cannonReady() and C.accent or C.grey
		end

		for i = #effects, 1, -1 do
			local e = effects[i]
			e.life = e.life - 1
			if e.kind == "fade" then e.inst.BackgroundTransparency = 1 - e.life / 20 end
			if e.kind == "rise" then
				e.inst.Position = UDim2.new(e.x, 0, e.y - (30 - e.life) * 0.003, 0)
				e.inst.TextTransparency = math.max(0, 1 - e.life / 12)
			end
			if e.life <= 0 then
				if e.kind == "rise" then popups = popups - 1 end
				e.inst:Destroy(); table.remove(effects, i)
			end
		end
		if shake > 0 then
			shake = shake - 1
			field.Position = UDim2.new((math.random() - 0.5) * 0.01 * shake / 10, 0, 0, 0)
		else
			field.Position = UDim2.new(0, 0, 0, 0)
		end
	end

	-- the result screen: the original's "Victory!" / "Defeat..." (img004), "Gained XP!!" and windows
	local function showResult()
		local win = battle.result == "win"
		local res, up, uxp, btn = Sheet.get("uresult"), Sheet.get("upower"), Sheet.get("uxp"), Sheet.get("ubtn")
		local U = UpgradeScreen.ui
		local overlay = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.45, BorderSizePixel = 0, ZIndex = 88, Parent = root })
		local titleCut = win and 0 or 3
		local title = UI.label({ Text = win and "VICTORY!" or "DEFEAT...", AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.2, 0), Size = UDim2.new(0.6, 0, 0.2, 0), ZIndex = 91,
			TextColor3 = win and C.green or C.red, TextStrokeTransparency = 0, Parent = overlay })
		if Sheet.has(res, titleCut) then
			title.TextTransparency, title.TextStrokeTransparency = 1, 1
			local w, h = Sheet.size(res, titleCut)
			local img = Sheet.image(res, titleCut, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0),
				SizeConstraint = Enum.SizeConstraint.RelativeYY, Size = UDim2.new(1.4 * w / h, 0, 1.4, 0), ZIndex = 92, Parent = title })
			-- drops in big and settles, like the original
			task.spawn(function()
				for k = 1, 8 do
					local s = 1 + (8 - k) * 0.12
					img.Size = UDim2.new(s * w / h, 0, s, 0)
					task.wait(1 / 30)
				end
			end)
		end
		-- rewards: XP and Catfruit (spent on the Upgrade / Evolve screen)
		local xp, got = 0, 0
		if win then
			xp = math.floor((stage.xp or 100) * (Config.XP_REWARD_SCALE or 1))
			state.xp = state.xp + xp
			local needed = {}
			for _, slot in ipairs(battle.slots) do
				local cat = Data.Cats[slot.catId]
				local nextForm = cat and UpgradeScreen.evolveStatus(state, Config, Data, slot.catId)
				local ev = nextForm and UpgradeScreen.evolveData(cat, nextForm)
				for _, m in ipairs(ev and ev[3] or {}) do needed[#needed + 1] = m[1] end
			end
			for _ = 1, (Config.CATFRUIT_DROPS or 0) do
				if #needed > 0 then
					local fid = needed[math.random(1, #needed)]
					state.fruit[fid] = state.fruit[fid] + 1
					got = got + 1
				end
			end
		end
		local box
		if up then
			box = U.window(overlay, up, { Position = UDim2.new(0.27, 0, 0.36, 0), Size = UDim2.new(0.46, 0, 0.5, 0), ZIndex = 89, cornerScale = 0.2 })
		else
			box = UI.panel({ Position = UDim2.new(0.27, 0, 0.36, 0), Size = UDim2.new(0.46, 0, 0.5, 0), ZIndex = 89, Parent = overlay })
		end
		local secs = math.floor(battle.frame / Config.FPS)
		UI.label({ Text = string.format("%s   %d:%02d", stage.name, math.floor(secs / 60), secs % 60),
			Position = UDim2.new(0.08, 0, 0.06, 0), Size = UDim2.new(0.84, 0, 0.12, 0), ZIndex = 93, TextColor3 = Color3.new(1, 1, 1),
			TextStrokeTransparency = 0.3, Parent = box })
		if win then
			-- "Gained XP!!" + the XP in the original's digits
			local row = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.06, 0, 0.22, 0), Size = UDim2.new(0.88, 0, 0.17, 0), ZIndex = 93, Parent = box })
			local rewardText = "+" .. UI.formatNumber(xp) .. " XP" .. ((got > 0) and ("   +" .. got .. " Catfruit") or "")
			if Sheet.has(res, 1) and Sheet.has(res, 2) and uxp then
				U.pic(row, res, 1, 0, 0, 1, { ZIndex = 94 })
				U.pic(row, res, 2, 0.24, 0, 0.9, { ZIndex = 94 })
				local digits = Sheet.text(row, uxp, 0, { Position = UDim2.new(0.5, 0, 0.15, 0), Size = UDim2.new(0.5, 0, 0.75, 0), align = "right", ZIndex = 94 })
				digits:set(tostring(xp))
				rewardText = (got > 0) and ("+" .. got .. " Catfruit") or ""
			end
			UI.label({ Text = rewardText, Position = UDim2.new(0.06, 0, 0.41, 0), Size = UDim2.new(0.88, 0, 0.1, 0), ZIndex = 93,
				TextColor3 = Color3.fromRGB(255, 230, 120), TextStrokeTransparency = 0.3, Parent = box })
		end
		-- buttons: the original's long button (img006 cut 0) with the label written on it
		local function longButton(text, x, y, w, h, onClick)
			if not btn then
				return UI.button({ Text = text, Position = UDim2.new(x, 0, y, 0), Size = UDim2.new(w, 0, h, 0), ZIndex = 93, Parent = box }, onClick)
			end
			local b = make("TextButton", { BackgroundTransparency = 1, Text = text, TextTransparency = 1, Position = UDim2.new(x, 0, y, 0),
				Size = UDim2.new(w, 0, h, 0), ZIndex = 93, Name = text, Parent = box })
			Sheet.image(btn, 0, { Size = UDim2.new(1, 0, 1, 0), ZIndex = 93, Parent = b })
			UI.label({ Text = text, Position = UDim2.new(0.08, 0, 0.18, 0), Size = UDim2.new(0.84, 0, 0.64, 0), ZIndex = 94,
				TextColor3 = Color3.new(1, 1, 1), TextStrokeTransparency = 0, Parent = b })
			b.Activated:Connect(onClick)
			return b
		end
		local nextSi, nextMi = si + 1, mi
		if not map.stages[nextSi] then nextSi, nextMi = 1, mi + 1 end
		local hasNext = chapter.maps[nextMi] ~= nil
		if win and hasNext then
			longButton("Next Stage", 0.1, 0.53, 0.8, 0.18, function() state.map = nextMi; startBattle(ci, nextMi, nextSi) end)
		end
		longButton("Retry", 0.1, 0.75, 0.38, 0.18, function() startBattle(ci, mi, si) end)
		longButton("Stages", 0.52, 0.75, 0.38, 0.18, showStageSelect)
	end

	-- load the real art for this battle (lineup cats, stage enemies, both castles)
	local ready = false
	local loadPanel = UI.panel({ AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.4, 0), Size = UDim2.new(0.36, 0, 0.16, 0),
		ZIndex = 85, Parent = root })
	local loadLabel = UI.label({ Text = "Loading art...", Size = UDim2.new(1, 0, 1, 0), ZIndex = 86, Parent = loadPanel })
	task.spawn(function()
		local keys, seen = { "b" .. tostring(stage.bg), "kcat", "k" .. tostring(stage.castle) }, {}
		for _, slot in ipairs(battle.slots) do
			keys[#keys + 1] = "c" .. slot.catId .. "_" .. slot.form
			keys[#keys + 1] = "i" .. slot.catId .. "_" .. slot.form
		end
		local souls = {}
		for _, slot in ipairs(battle.slots) do
			local sd = slot.stats[14]
			if sd and sd >= 0 then souls[sd] = true end
		end
		for _, e in ipairs(stage.e) do
			if not seen[e[1]] then
				seen[e[1]] = true
				keys[#keys + 1] = "e" .. e[1]
				local en = Data.Enemies[e[1]]
				if en and en.d and en.d >= 0 then souls[en.d] = true end
			end
		end
		-- the original's effect animations, death souls and battle interface sheets
		for _, k in ipairs(Effects.KEYS) do keys[#keys + 1] = k end
		for sd in pairs(souls) do keys[#keys + 1] = "fsoul" .. sd end
		for _, k in ipairs(HUD_KEYS) do keys[#keys + 1] = k end
		local ok, err = pcall(SpriteAtlas.load, keys, function(done, total)
			if total > 0 and loadLabel.Parent then loadLabel.Text = string.format("Loading art %d / %d", done, total) end
		end)
		if ready then return end   -- the safety timer already started the battle
		if not ok then warn("[BattleCats] sprite loading failed: " .. tostring(err)) end
		if battle.closed then return end
		if SpriteAtlas.status ~= "ok" and SpriteAtlas.status ~= "unknown" then
			warn("[BattleCats] using placeholder art (" .. tostring(SpriteAtlas.status) .. "). See SETUP-GUIDE: enable 'Allow Mesh / Image APIs'.")
		end
		-- the battle always starts, even if a piece of art fails to show
		for _, step in ipairs({ { "background", buildBackground }, { "towers", buildBases }, { "icons", addSlotIcons }, { "buttons", addHudArt } }) do
			local okStep, errStep = pcall(step[2])
			if not okStep then warn("[BattleCats] could not show " .. step[1] .. " art: " .. tostring(errStep)) end
		end
		loadPanel:Destroy()
		ready = true
	end)
	-- safety net: if the art takes too long, start the battle with simple shapes
	task.delay(25, function()
		if ready or battle.closed then return end
		warn("[BattleCats] art is taking too long to load; starting with placeholder shapes")
		pcall(buildBases)
		loadPanel:Destroy()
		ready = true
	end)

	local stepDt = 1 / Config.FPS
	local conn = RunService.RenderStepped:Connect(function(dt)
		if not ready then return end
		if not battle.paused and not battle.result then
			acc = acc + dt * speed
			local steps = 0
			while acc >= stepDt and steps < Config.MAX_STEPS_PER_RENDER * speed do
				battle:step()
				acc = acc - stepDt
				steps = steps + 1
			end
			if acc > stepDt * 4 then acc = 0 end
		end
		processEvents()
		render()
		if battle.result and not resultShown then
			resultShown = true
			task.delay(1.2, function() if root.Parent and not battle.closed then showResult() end end)
		end
	end)

	local keyMap = {
		[Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3, [Enum.KeyCode.Four] = 4, [Enum.KeyCode.Five] = 5,
		[Enum.KeyCode.Six] = 6, [Enum.KeyCode.Seven] = 7, [Enum.KeyCode.Eight] = 8, [Enum.KeyCode.Nine] = 9, [Enum.KeyCode.Zero] = 10,
	}
	local dragging, lastX = false, 0
	local function zoomBy(d) cam.zoom = math.clamp(cam.zoom + d, 0, 1) end
	local function scrollBy(px) cam.cx = cam.cx - px / cam.siz end
	local zoomIn = topButton({ Text = "+", Position = UDim2.new(0.1, 0, 0.15, 0), Size = UDim2.new(0.035, 0, 0.7, 0), ZIndex = 51, Parent = topBar },
		function() zoomBy(-0.2) end)
	local zoomOut = topButton({ Text = "-", Position = UDim2.new(0.14, 0, 0.15, 0), Size = UDim2.new(0.035, 0, 0.7, 0), ZIndex = 51, Parent = topBar },
		function() zoomBy(0.2) end)
	local changedConn = UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			zoomBy(-0.1 * (input.Position and input.Position.Z or 0))
		elseif dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local x = input.Position.X
			scrollBy(x - lastX)
			lastX = x
		end
	end)
	local endedConn = UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end
	end)
	local inputConn = UserInputService.InputBegan:Connect(function(input, processed)
		if processed then return end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			-- drag the battlefield to look around (like swiping in the original)
			local fp, fs = field.AbsolutePosition, field.AbsoluteSize
			local pos = input.Position
			if pos and fp and fs and pos.Y >= fp.Y and pos.Y <= fp.Y + fs.Y then dragging, lastX = true, pos.X end
			return
		end
		if input.KeyCode == Enum.KeyCode.Left then scrollBy(120); return end
		if input.KeyCode == Enum.KeyCode.Right then scrollBy(-120); return end
		if input.KeyCode == Enum.KeyCode.Equals or input.KeyCode == Enum.KeyCode.KeypadPlus then zoomBy(-0.2); return end
		if input.KeyCode == Enum.KeyCode.Minus or input.KeyCode == Enum.KeyCode.KeypadMinus then zoomBy(0.2); return end
		local slot = keyMap[input.KeyCode]
		if slot then battle:deploy(slot)
		elseif input.KeyCode == Enum.KeyCode.Q then battle:upgradeWallet()
		elseif input.KeyCode == Enum.KeyCode.E then battle:fireCannon()
		elseif input.KeyCode == Enum.KeyCode.P then setPaused(not battle.paused) end
	end)

	cleanup = function()
		battle.closed = true
		conn:Disconnect()
		inputConn:Disconnect()
		changedConn:Disconnect()
		endedConn:Disconnect()
		fxPlayer:clear()
	end
end

showTitle()
