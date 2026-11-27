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
local Assets = require(BC:WaitForChild("Assets"))
local DataFolder = BC:WaitForChild("Data")
local Data = { Cats = require(DataFolder:WaitForChild("Cats")), Enemies = require(DataFolder:WaitForChild("Enemies")) }
local Backgrounds = require(DataFolder:WaitForChild("Backgrounds"))
SpriteAtlas.setAssets(Assets)
local Chapters = require(DataFolder:WaitForChild("Chapters"))

local make, C = UI.make, UI.Colors
local player = Players.LocalPlayer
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
local state = { level = Config.DEFAULT_CAT_LEVEL, lineup = {}, chapter = 1, map = 1, selectedSlot = 1 }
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

local showTitle, showStageSelect, showLineup, startBattle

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
					e[2] = (e[2] % #cat.f) + 1
					renderSlots()
				end)
		end
	end
	renderSlots()

	UI.button({ Text = "Remove from slot", Position = UDim2.new(0.44, 0, 0.37, 0), Size = UDim2.new(0.2, 0, 0.065, 0),
		BackgroundColor3 = C.panel, Parent = root }, function() state.lineup[state.selectedSlot] = nil; renderSlots() end)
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
		if e then lineup[#lineup + 1] = { e[1], e[2], state.level } end
	end
	local battle = Battle.new({ config = Config, data = Data, stage = stage, lineup = lineup })
	local speed, acc, resultShown = 1, 0, false

	-- layout
	local topBar = make("Frame", { Size = UDim2.new(1, 0, 0.08, 0), BackgroundColor3 = C.dark, BorderSizePixel = 0, ZIndex = 50, Parent = root })
	UI.label({ Text = stage.name, Position = UDim2.new(0.01, 0, 0.1, 0), Size = UDim2.new(0.35, 0, 0.8, 0), ZIndex = 51,
		TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(255, 255, 255), Parent = topBar })
	local moneyLabel = UI.label({ Position = UDim2.new(0.68, 0, 0.1, 0), Size = UDim2.new(0.31, 0, 0.8, 0), ZIndex = 51,
		TextXAlignment = Enum.TextXAlignment.Right, TextColor3 = C.accent, Parent = topBar })
	local pauseBtn = UI.button({ Text = "Pause", Position = UDim2.new(0.39, 0, 0.12, 0), Size = UDim2.new(0.1, 0, 0.76, 0), ZIndex = 51, Parent = topBar })
	local speedBtn = UI.button({ Text = "x1", Position = UDim2.new(0.5, 0, 0.12, 0), Size = UDim2.new(0.07, 0, 0.76, 0), ZIndex = 51, Parent = topBar })

	local field = make("Frame", { Position = UDim2.new(0, 0, 0.08, 0), Size = UDim2.new(1, 0, 0.7, 0), BorderSizePixel = 0,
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
		local W, H = abs.X, abs.Y
		if not W or W < 2 or H < 2 then W, H = 1000, 1000 / UI.FIELD_ASPECT end
		local maxSiz = H / 510
		local minSiz = math.min(maxSiz, math.max(H / 1530, W / maxWp))
		local siz = maxSiz * (minSiz / maxSiz) ^ cam.zoom
		local groundH = H * 0.2 * (1 - minSiz / maxSiz)
		local midh = H
		if maxSiz > minSiz then midh = H + groundH * (siz - maxSiz) / (maxSiz - minSiz) end
		-- keep the world point in the middle of the screen fixed, then stay inside the stage
		local pos = math.clamp(W / 2 - cam.cx * siz, W - maxWp * siz, 0)
		cam.cx = (W / 2 - pos) / siz
		cam.W, cam.H, cam.siz, cam.pos, cam.midh = W, H, siz, pos, midh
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
	local bottom = make("Frame", { Position = UDim2.new(0, 0, 0.78, 0), Size = UDim2.new(1, 0, 0.22, 0), BorderSizePixel = 0,
		BackgroundColor3 = Color3.fromRGB(92, 64, 44), Parent = root })
	local workerBtn = UI.button({ Position = UDim2.new(0.01, 0, 0.1, 0), Size = UDim2.new(0.14, 0, 0.8, 0), Parent = bottom },
		function() battle:upgradeWallet() end)
	local cannonBtn = UI.button({ Position = UDim2.new(0.85, 0, 0.1, 0), Size = UDim2.new(0.14, 0, 0.8, 0), Text = "", Parent = bottom },
		function() battle:fireCannon() end)
	local cannonFill = make("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.new(0, 0, 0.18, 0),
		BackgroundColor3 = C.blue, BorderSizePixel = 0, Parent = cannonBtn }, { UI.corner(0.3) })
	local cannonLabel = UI.label({ Size = UDim2.new(1, 0, 0.78, 0), Text = "CAT CANNON", Parent = cannonBtn })

	local slotsFrame = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.16, 0, 0.05, 0), Size = UDim2.new(0.68, 0, 0.9, 0), Parent = bottom })
	make("UIGridLayout", { CellSize = UDim2.new(0.19, 0, 0.47, 0), CellPadding = UDim2.new(0.0125, 0, 0.06, 0),
		SortOrder = Enum.SortOrder.LayoutOrder, Parent = slotsFrame })
	local slotUI = {}
	for i, slot in ipairs(battle.slots) do
		local b = UI.button({ LayoutOrder = i, Text = "", Parent = slotsFrame }, function() battle:deploy(i) end)
		local nameLabel = UI.label({ Text = slot.name, Size = UDim2.new(1, 0, 0.62, 0), Parent = b })
		UI.label({ Text = slot.cost .. "c", Position = UDim2.new(0, 0, 0.62, 0), Size = UDim2.new(1, 0, 0.38, 0),
			TextXAlignment = Enum.TextXAlignment.Right, Parent = b })
		local cd = make("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.new(1, 0, 0, 0),
			BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.45, BorderSizePixel = 0, ZIndex = 3, Parent = b })
		slotUI[i] = { button = b, cd = cd, nameLabel = nameLabel }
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
	end)

	-- effects
	local effects = {}
	local function banner(text, color)
		local l = UI.label({ Text = text, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.35, 0),
			Size = UDim2.new(0.6, 0, 0.18, 0), TextColor3 = color, TextStrokeTransparency = 0, ZIndex = 41, Parent = fx })
		effects[#effects + 1] = { inst = l, life = 45, kind = "banner" }
	end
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
	-- battle.effects (waves, surges) -> frames
	local effectFrames = {}
	local function renderEffects()
		local seen = {}
		for _, e in ipairs(battle.effects) do
			seen[e] = true
			local f = effectFrames[e]
			if not f then
				local surge = e.kind == "surge" or e.kind == "minisurge"
				local color = surge and Color3.fromRGB(255, 110, 40) or Color3.fromRGB(150, 225, 255)
				if e.side == "enemy" then color = surge and Color3.fromRGB(200, 60, 200) or Color3.fromRGB(255, 120, 150) end
				f = make("Frame", { AnchorPoint = Vector2.new(0, 1), BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = 39, Parent = fx },
					{ UI.corner(surge and 0.3 or 0.6) })
				effectFrames[e] = f
			end
			local surge = e.kind == "surge" or e.kind == "minisurge"
			local x1, x2 = worldX(e.x1), worldX(e.x2)
			local hp = surge and 120 or ((e.kind == "miniwave") and 40 or 70)
			f.Position = UDim2.new(x1, 0, groundY(9), 0)
			f.Size = UDim2.new(math.max(0, x2 - x1), 0, pY(hp), 0)
			f.BackgroundTransparency = 0.35 + 0.65 * (1 - e.t / e.life)
		end
		for e, f in pairs(effectFrames) do
			if not seen[e] then f:Destroy(); effectFrames[e] = nil end
		end
	end

	local visuals = {}
	local function processEvents()
		for _, ev in ipairs(battle.events) do
			local k, u = ev.kind, ev.a
			if k == "spawn" then
				local v = Sprites.create(u, unitsLayer, Config, { sx = pX, sy = pY })
				visuals[u.id] = v
			elseif k == "hit" then
				local v = visuals[u.id]
				if v then v.flash = 4 end
			elseif k == "remove" then
				local v = visuals[u.id]
				if v then v.root:Destroy(); visuals[u.id] = nil end
			elseif k == "boss" then
				banner("BOSS!", C.red); shake = 20
			elseif k == "cannon" then
				local beam = make("Frame", { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(worldX(ev.a), 0, groundY(9), 0),
					Size = UDim2.new(worldX(battle.catBase.x) - worldX(ev.a), 0, pY(90), 0), BackgroundColor3 = Color3.fromRGB(255, 255, 210),
					BackgroundTransparency = 0.1, BorderSizePixel = 0, ZIndex = 41, Parent = fx }, { UI.corner(0.5) })
				effects[#effects + 1] = { inst = beam, life = 20, kind = "fade" }
				shake = 8
			elseif k == "basehit" then
				local bv = (u == "enemy") and enemyBaseV or catBaseV
				if bv then bv.shake = 4 end
			elseif k == "wallet" then
				banner("Worker Cat Lv " .. ev.a, C.accent)
			elseif k == "proc" and Config.SHOW_ABILITY_TEXT and popups < 14 then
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

		for i, s in ipairs(battle.slots) do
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
			field.Position = UDim2.new((math.random() - 0.5) * 0.01 * shake / 10, 0, 0.08, 0)
		else
			field.Position = UDim2.new(0, 0, 0.08, 0)
		end
	end

	local function showResult()
		local win = battle.result == "win"
		local panel = UI.panel({ AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.45, 0), Size = UDim2.new(0.42, 0, 0.5, 0), ZIndex = 90, Parent = root })
		UI.label({ Text = win and "VICTORY!" or "DEFEAT...", Size = UDim2.new(1, 0, 0.3, 0), ZIndex = 91,
			TextColor3 = win and C.green or C.red, Parent = panel })
		local secs = math.floor(battle.frame / Config.FPS)
		UI.label({ Text = string.format("%s  -  %d:%02d", stage.name, math.floor(secs / 60), secs % 60),
			Position = UDim2.new(0, 0, 0.3, 0), Size = UDim2.new(1, 0, 0.12, 0), ZIndex = 91, Parent = panel })
		local nextSi, nextMi = si + 1, mi
		if not map.stages[nextSi] then nextSi, nextMi = 1, mi + 1 end
		local hasNext = chapter.maps[nextMi] ~= nil
		if win and hasNext then
			UI.button({ Text = "Next Stage", Position = UDim2.new(0.08, 0, 0.5, 0), Size = UDim2.new(0.84, 0, 0.16, 0), ZIndex = 91, Parent = panel },
				function() state.map = nextMi; startBattle(ci, nextMi, nextSi) end)
		end
		UI.button({ Text = "Retry", Position = UDim2.new(0.08, 0, 0.7, 0), Size = UDim2.new(0.4, 0, 0.16, 0), ZIndex = 91,
			BackgroundColor3 = C.panel, Parent = panel }, function() startBattle(ci, mi, si) end)
		UI.button({ Text = "Stages", Position = UDim2.new(0.52, 0, 0.7, 0), Size = UDim2.new(0.4, 0, 0.16, 0), ZIndex = 91,
			BackgroundColor3 = C.panel, Parent = panel }, showStageSelect)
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
		for _, e in ipairs(stage.e) do
			if not seen[e[1]] then seen[e[1]] = true; keys[#keys + 1] = "e" .. e[1] end
		end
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
		for name, fn in pairs({ background = buildBackground, towers = buildBases, icons = addSlotIcons }) do
			local okStep, errStep = pcall(fn)
			if not okStep then warn("[BattleCats] could not show " .. name .. " art: " .. tostring(errStep)) end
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
			banner(battle.result == "win" and "VICTORY!" or "DEFEAT", battle.result == "win" and C.green or C.red)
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
	local zoomIn = UI.button({ Text = "+", Position = UDim2.new(0.58, 0, 0.12, 0), Size = UDim2.new(0.04, 0, 0.76, 0), ZIndex = 51, Parent = topBar },
		function() zoomBy(-0.2) end)
	local zoomOut = UI.button({ Text = "-", Position = UDim2.new(0.625, 0, 0.12, 0), Size = UDim2.new(0.04, 0, 0.76, 0), ZIndex = 51, Parent = topBar },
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
	end
end

showTitle()
