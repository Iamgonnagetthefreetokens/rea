--[[
The Upgrade screen and the Catfruit Evolution window, built from the original game's own
interface sheets (img022 "Upgrade / Evolve", img008 title bars, img006 buttons, img001 digits,
the catfruit icons) and its evolve animation (evolveAnimation_ThirdForm / _FourthForm).

  UpgradeScreen.show(root, ctx)
    ctx = { state, Data, Config, catId, back = function() end }
    state.levels[catId]   level of each cat (default state.level)
    state.forms[catId]    highest unlocked form (1 normal, 2 evolved, 3 true, 4 ultra)
    state.xp              the player's XP
    state.fruit[itemId]   catfruit / evolution material counts

Cat data (Data/Cats): xp = XP per level step (levels 1-10; x2 for 11-20, x3 for 21-30 ...),
ml / mp = max level / max plus level, tf / uf = { levelNeeded, xpCost, { {fruitId, count}, ... } } | false
]]
local UI = require(script.Parent.UI)
local Sheet = require(script.Parent.Sheet)
local SpriteAtlas = require(script.Parent.SpriteAtlas)
local Anim = require(script.Parent.Anim)
local make = UI.make

local UpgradeScreen = {}

-- the sheets and animations this screen uses
UpgradeScreen.KEYS = { "upower", "utop", "ubtn", "unum", "uxp", "ufruit", "fevolve", "fevolve4" }

---------------------------------------------------------------- rules
function UpgradeScreen.levelOf(state, Config, id)
	return (state.levels and state.levels[id]) or state.level or Config.DEFAULT_CAT_LEVEL
end

function UpgradeScreen.maxLevel(cat, Config)
	local ml = (cat.ml and cat.ml > 0) and cat.ml or (Config.MAX_CAT_LEVEL or 50)
	return ml + (cat.mp or 0)
end

-- XP to go from `level` to level + 1
function UpgradeScreen.levelCost(cat, level)
	local xp = cat.xp or {}
	local base = xp[((level - 1) % 10) + 1] or 0
	if base <= 0 then base = 200 * (((level - 1) % 10) + 1) end
	return base * (math.floor((level - 1) / 10) + 1)
end

-- the evolution data for reaching `form` (3 = true form, 4 = ultra form), or nil
function UpgradeScreen.evolveData(cat, form)
	if form == 3 then return cat.tf or nil end
	if form == 4 then return cat.uf or nil end
	return nil
end

function UpgradeScreen.unlockedForm(state, cat, id)
	local f = state.forms and state.forms[id]
	if f then return math.min(f, #cat.f) end
	-- forms without catfruit requirements are open from the start
	local open = math.min(2, #cat.f)
	for form = 3, #cat.f do
		if UpgradeScreen.evolveData(cat, form) then break end
		open = form
	end
	return open
end

-- can `id` evolve to its next form now? returns nextForm, reason ("ok" | "level" | "fruit" | "xp" | nil)
function UpgradeScreen.evolveStatus(state, Config, Data, id)
	local cat = Data.Cats[id]
	local cur = UpgradeScreen.unlockedForm(state, cat, id)
	local nextForm = cur + 1
	if nextForm > #cat.f then return nil end
	local level = UpgradeScreen.levelOf(state, Config, id)
	if nextForm == 2 then return nextForm, (level >= 10) and "ok" or "level" end
	local ev = UpgradeScreen.evolveData(cat, nextForm)
	if not ev then return nextForm, "ok" end
	if level < ev[1] then return nextForm, "level" end
	for _, m in ipairs(ev[3] or {}) do
		if ((state.fruit or {})[m[1]] or 0) < m[2] then return nextForm, "fruit" end
	end
	if (state.xp or 0) < (ev[2] or 0) then return nextForm, "xp" end
	return nextForm, "ok"
end

function UpgradeScreen.evolve(state, Config, Data, id)
	local nextForm, why = UpgradeScreen.evolveStatus(state, Config, Data, id)
	if why ~= "ok" then return false end
	local cat = Data.Cats[id]
	local ev = UpgradeScreen.evolveData(cat, nextForm)
	if ev then
		for _, m in ipairs(ev[3] or {}) do state.fruit[m[1]] = state.fruit[m[1]] - m[2] end
		state.xp = state.xp - (ev[2] or 0)
	end
	state.forms = state.forms or {}
	state.forms[id] = nextForm
	return true, nextForm
end

function UpgradeScreen.levelUp(state, Config, Data, id)
	local cat = Data.Cats[id]
	local level = UpgradeScreen.levelOf(state, Config, id)
	if level >= UpgradeScreen.maxLevel(cat, Config) then return false end
	local cost = UpgradeScreen.levelCost(cat, level)
	if (state.xp or 0) < cost then return false end
	state.xp = state.xp - cost
	state.levels = state.levels or {}
	state.levels[id] = level + 1
	return true
end

---------------------------------------------------------------- drawing helpers
-- picture `cut` with its top-left at (x, y) (parent scale) and `h` = fraction of the parent's height
local function pic(parent, entry, cut, x, y, h, props)
	props = props or {}
	if not props.Size then
		local a = Sheet.aspect(entry, cut)
		props.SizeConstraint = Enum.SizeConstraint.RelativeYY
		props.Size = UDim2.new(a * h, 0, h, 0)
	end
	props.Position = props.Position or UDim2.new(x, 0, y, 0)
	props.Parent = parent
	return Sheet.image(entry, cut, props)
end

-- a picture used as a button
local function picButton(parent, entry, cut, x, y, h, onClick, props)
	props = props or {}
	local b = make("TextButton", { BackgroundTransparency = 1, Text = props.Name or "", TextTransparency = 1,
		SizeConstraint = Enum.SizeConstraint.RelativeYY, Size = UDim2.new(Sheet.aspect(entry, cut) * h, 0, h, 0),
		Position = UDim2.new(x, 0, y, 0), AnchorPoint = props.AnchorPoint or Vector2.new(0, 0),
		ZIndex = props.ZIndex or 5, Name = props.Name or "Button", Parent = parent })
	Sheet.image(entry, cut, { Size = UDim2.new(1, 0, 1, 0), ZIndex = b.ZIndex, Parent = b })
	if onClick then b.Activated:Connect(onClick) end
	return b
end

-- the original's 9-slice window (img022 cuts 62-67; right side = mirrored left side)
local function window(parent, entry, props)
	local f = make("Frame", { BackgroundTransparency = 1, Position = props.Position, Size = props.Size,
		ZIndex = props.ZIndex or 20, Parent = parent })
	local z = f.ZIndex
	local cw, th = Sheet.size(entry, 62)
	local _, bh = Sheet.size(entry, 64)
	-- corner sizes relative to the window's height
	local hRef = props.cornerScale or 0.16
	local tH, bH = hRef, hRef * bh / th
	local function part(cut, pos, size, flip)
		local l = Sheet.image(entry, cut, { Position = pos, Size = size, ZIndex = z, Parent = f })
		if flip then
			local o, s = l.ImageRectOffset, l.ImageRectSize
			l.ImageRectOffset = Vector2.new(o.X + s.X, o.Y)
			l.ImageRectSize = Vector2.new(-s.X, s.Y)
		end
		return l
	end
	-- the corner width in window-width scale depends on the window's shape: use RelativeYY containers
	local function corner(cut, ax, ay, hh, flip)
		local l = part(cut, UDim2.new(ax, 0, ay, 0), UDim2.new(hh * cw / th, 0, hh, 0), flip)
		l.SizeConstraint = Enum.SizeConstraint.RelativeYY
		l.AnchorPoint = Vector2.new(ax, ay)
		return l
	end
	corner(62, 0, 0, tH, false); corner(62, 1, 0, tH, true)
	corner(64, 0, 1, bH, false); corner(64, 1, 1, bH, true)
	-- edges and the middle (stretched); the edge pictures are inset by the corner width
	local inset = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), ZIndex = z, Parent = f })
	local pad = make("UIPadding", { Parent = inset })
	f:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		local px = f.AbsoluteSize.Y * tH * cw / th
		pad.PaddingLeft = UDim.new(0, px); pad.PaddingRight = UDim.new(0, px)
	end)
	local px0 = (f.AbsoluteSize and f.AbsoluteSize.Y or 0) * tH * cw / th
	pad.PaddingLeft = UDim.new(0, px0); pad.PaddingRight = UDim.new(0, px0)
	part(63, UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, tH, 0)).Parent = inset
	part(65, UDim2.new(0, 0, 1 - bH, 0), UDim2.new(1, 0, bH, 0)).Parent = inset
	part(67, UDim2.new(0, 0, tH, 0), UDim2.new(1, 0, 1 - tH - bH, 0)).Parent = inset
	-- left / right middle strips
	local sideW = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), ZIndex = z, Parent = f })
	local l = part(66, UDim2.new(0, 0, tH, 0), UDim2.new(tH * cw / th, 0, 1 - tH - bH, 0))
	l.Parent = sideW
	local r = part(66, UDim2.new(1, 0, tH, 0), UDim2.new(tH * cw / th, 0, 1 - tH - bH, 0), true)
	r.AnchorPoint = Vector2.new(1, 0)
	r.Parent = sideW
	-- side strips: their width follows the window's height
	for _, s in ipairs({ l, r }) do
		s.Size = UDim2.new(0, px0, 1 - tH - bH, 0)
		f:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			s.Size = UDim2.new(0, f.AbsoluteSize.Y * tH * cw / th, 1 - tH - bH, 0)
		end)
	end
	return f
end

-- an animated unit, `h` = fraction of the parent's height, centred on (cx, cy)
local function unitModel(parent, entry, cx, cy, h, z)
	if not (entry and entry.model) then return nil end
	local draws = Anim.pose(entry.model, 2, 0, true)
	local x0, y0, x1, y1 = Anim.bounds(draws)
	local bh = math.max(1, y1 - y0, (x1 - x0) * 0.6)
	local k = Anim.ART / Anim.Q            -- container fraction per art px at scale 1
	local side = h / (bh * k)
	local box = make("Frame", { BackgroundTransparency = 1, SizeConstraint = Enum.SizeConstraint.RelativeYY,
		Size = UDim2.new(side, 0, side, 0), Position = UDim2.new(cx, 0, cy, 0),
		AnchorPoint = Vector2.new((x0 + x1) / 2 * k, (y0 + y1) / 2 * k), ZIndex = z or 6, Parent = parent })
	local rig = Anim.newRig(box, entry, 1)
	return { box = box, rig = rig, entry = entry }
end

---------------------------------------------------------------- the screen
function UpgradeScreen.show(root, ctx)
	local state, Data, Config = ctx.state, ctx.Data, ctx.Config
	state.levels = state.levels or {}
	state.forms = state.forms or {}
	state.fruit = state.fruit or {}
	state.xp = state.xp or 0
	local id = ctx.catId
	local cat = Data.Cats[id]
	local up, top, btn, num = Sheet.get("upower"), Sheet.get("utop"), Sheet.get("ubtn"), Sheet.get("unum")
	local fruitSheet = Sheet.get("ufruit")

	local screen = make("Frame", { Size = UDim2.new(1, 0, 1, 0), BorderSizePixel = 0, BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 1, Parent = root })
	make("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 226, 150), Color3.fromRGB(214, 150, 70)), Rotation = 90, Parent = screen })
	local running = true
	local conns = {}
	local anims = {}            -- models to animate { rig, ai, t }
	local function close()
		running = false
		for _, c in ipairs(conns) do c:Disconnect() end
		screen:Destroy()
	end

	if not (up and num) then
		-- the interface pictures could not be shown (e.g. image APIs off): same rules, plain buttons
		local info = UI.label({ Text = "", Position = UDim2.new(0.05, 0, 0.08, 0), Size = UDim2.new(0.9, 0, 0.3, 0), Parent = screen })
		local note = UI.label({ Text = "", Position = UDim2.new(0.05, 0, 0.62, 0), Size = UDim2.new(0.9, 0, 0.08, 0), Parent = screen })
		local function refresh()
			local level = UpgradeScreen.levelOf(state, Config, id)
			local form = UpgradeScreen.unlockedForm(state, cat, id)
			ctx.selectedForm = form
			local _, why = UpgradeScreen.evolveStatus(state, Config, Data, id)
			info.Text = string.format("%s\nLevel %d / %d     XP %d\nNext level costs %d XP", cat.n[form] or cat.n[1], level,
				UpgradeScreen.maxLevel(cat, Config), state.xp, UpgradeScreen.levelCost(cat, level))
			note.Text = why and ({ ok = "Ready to evolve!", level = "Evolve: needs a higher level", fruit = "Evolve: needs Catfruit",
				xp = "Evolve: needs XP" })[why] or "Fully evolved"
		end
		UI.button({ Text = "Upgrade!!", Position = UDim2.new(0.2, 0, 0.45, 0), Size = UDim2.new(0.28, 0, 0.13, 0), Parent = screen },
			function() UpgradeScreen.levelUp(state, Config, Data, id); refresh() end)
		UI.button({ Text = "Evolve", Position = UDim2.new(0.52, 0, 0.45, 0), Size = UDim2.new(0.28, 0, 0.13, 0), Parent = screen },
			function() UpgradeScreen.evolve(state, Config, Data, id); refresh() end)
		UI.button({ Text = "Back", Position = UDim2.new(0.4, 0, 0.76, 0), Size = UDim2.new(0.2, 0, 0.12, 0), Parent = screen },
			function() close(); if ctx.back then ctx.back() end end)
		refresh()
		return { close = close, refresh = refresh }
	end

	local levelDigits = { L = 101, M = 102 }
	local matDigits, xpDigits, ownDigits = { x = 43 }, {}, {}
	for d = 0, 9 do
		levelDigits[tostring(d)] = 85 + d
		matDigits[tostring(d)] = 22 + d
		xpDigits[tostring(d)] = 32 + d
		ownDigits[tostring(d)] = 45 + d
	end

	-- title bar (img008): the bar and the "Upgrade" banner
	if top then
		pic(screen, top, 0, 0, 0, 0.12, { ZIndex = 2, Size = UDim2.new(1, 0, 0.12, 0), SizeConstraint = Enum.SizeConstraint.RelativeXY })
		local t = pic(screen, top, 2, 0.015, 0.012, 0.095, { ZIndex = 3 })
		t.SizeConstraint = Enum.SizeConstraint.RelativeYY
	end
	-- the player's XP (top right)
	local xpRow = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.55, 0, 0.025, 0), Size = UDim2.new(0.43, 0, 0.07, 0),
		ZIndex = 3, Parent = screen })
	if btn and Sheet.has(btn, 23) then
		pic(xpRow, btn, 23, 0, 0, 1, { ZIndex = 4 })
	end
	local xpText = Sheet.text(xpRow, num, 83, { align = "right", ZIndex = 4 })

	-- unit panel: the original's unit frame (cuts 68 + 69 + 70), the unit, its name and level
	-- the panel keeps the frame's own shape (left + middle + right pieces side by side)
	local wL, hF = Sheet.size(up, 68)
	local wM = Sheet.size(up, 69)
	local wR = Sheet.size(up, 70)
	local wT = wL + wM + wR
	local panel = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.03, 0, 0.16, 0),
		SizeConstraint = Enum.SizeConstraint.RelativeYY, Size = UDim2.new(0.38 * wT / hF, 0, 0.38, 0), ZIndex = 3, Parent = screen })
	Sheet.image(up, 68, { Position = UDim2.new(0, 0, 0, 0), Size = UDim2.new(wL / wT, 0, 1, 0), ZIndex = 3, Parent = panel })
	Sheet.image(up, 69, { Position = UDim2.new(wL / wT, 0, 0, 0), Size = UDim2.new(wM / wT + 0.002, 0, 1, 0), ZIndex = 3, Parent = panel })
	Sheet.image(up, 70, { Position = UDim2.new((wL + wM) / wT, 0, 0, 0), Size = UDim2.new(wR / wT, 0, 1, 0), ZIndex = 3, Parent = panel })
	local nameLabel = UI.label({ Text = "", Position = UDim2.new(0.33, 0, 0.06, 0), Size = UDim2.new(0.62, 0, 0.16, 0),
		TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(255, 255, 255), TextStrokeTransparency = 0.2,
		ZIndex = 6, Parent = panel })
	local levelRow = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.33, 0, 0.74, 0), Size = UDim2.new(0.62, 0, 0.17, 0),
		ZIndex = 6, Parent = panel })
	local levelText = Sheet.text(levelRow, up, levelDigits, { align = "left", ZIndex = 6 })
	local unitHolder = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), ZIndex = 5, Parent = panel })
	local shownForm, shown = nil, nil

	-- right column: Upgrade!! button + its XP cost, and the Evolve button
	local upBtn = picButton(screen, up, 1, 0.66, 0.2, 0.15, nil, { Name = "Upgrade", ZIndex = 5 })
	local upText = pic(upBtn, up, 2, 0.5, 0.45, 0.62, { ZIndex = 6, AnchorPoint = Vector2.new(0.5, 0.5) })
	local costRow = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.66, 0, 0.37, 0), Size = UDim2.new(0.31, 0, 0.06, 0),
		ZIndex = 5, Parent = screen })
	pic(costRow, up, 19, 0, 0, 1, { ZIndex = 5 })
	local costText = Sheet.text(costRow, up, xpDigits, { align = "right", ZIndex = 5 })
	local evoBtn = picButton(screen, up, 7, 0.66, 0.46, 0.22, nil, { Name = "Evolve", ZIndex = 5 })
	pic(evoBtn, up, 8, 0.5, 0.5, 0.74, { ZIndex = 6, AnchorPoint = Vector2.new(0.5, 0.5) })
	local evoNote = UI.label({ Text = "", Position = UDim2.new(0.76, 0, 0.5, 0), Size = UDim2.new(0.22, 0, 0.14, 0),
		TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(70, 40, 20), ZIndex = 5, Parent = screen })

	-- forms row: pick which unlocked form you see (and use in battle, via the lineup)
	local formsRow = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.03, 0, 0.57, 0), Size = UDim2.new(0.6, 0, 0.17, 0),
		ZIndex = 4, Parent = screen })
	UI.list(formsRow, 0.02, true)

	-- back button (img006 "back")
	local backBtn
	if btn and Sheet.has(btn, 3) then
		backBtn = picButton(screen, btn, 3, 0.02, 0.84, 0.13, nil, { Name = "Back", ZIndex = 5 })
	else
		backBtn = UI.button({ Text = "Back", Position = UDim2.new(0.02, 0, 0.85, 0), Size = UDim2.new(0.14, 0, 0.11, 0), Parent = screen })
	end
	backBtn.Activated:Connect(function() close(); if ctx.back then ctx.back() end end)

	local refresh
	local function showForm(form)
		if shownForm == form and shown then return end
		shownForm = form
		for _, c in ipairs(unitHolder:GetChildren()) do c:Destroy() end
		anims = {}
		local entry = SpriteAtlas.get("c" .. id .. "_" .. form)
		shown = unitModel(unitHolder, entry, 0.17, 0.62, 0.62, 6)
		if shown then anims[#anims + 1] = { rig = shown.rig, ai = 2, t = 0 } end
		nameLabel.Text = cat.n[form] or cat.n[1] or ("Cat " .. id)
	end

	refresh = function()
		local level = UpgradeScreen.levelOf(state, Config, id)
		local maxL = UpgradeScreen.maxLevel(cat, Config)
		local unlocked = UpgradeScreen.unlockedForm(state, cat, id)
		xpText:set(tostring(math.floor(state.xp)))
		levelText:set("L" .. level .. ((level >= maxL) and "M" or ""))
		local cost = UpgradeScreen.levelCost(cat, level)
		costText:set(level >= maxL and "0" or tostring(cost))
		local canUp = level < maxL and state.xp >= cost
		local function tint(inst)
			for _, c in ipairs(inst:GetChildren()) do
				if c:IsA("ImageLabel") then c.ImageColor3 = canUp and Color3.new(1, 1, 1) or Color3.fromRGB(120, 120, 120) end
				tint(c)
			end
		end
		tint(upBtn)
		local nextForm, why = UpgradeScreen.evolveStatus(state, Config, Data, id)
		evoBtn.Visible = nextForm ~= nil
		local notes = { level = "Needs Lv %d", fruit = "Needs Catfruit", xp = "Needs XP" }
		if nextForm then
			local ev = UpgradeScreen.evolveData(cat, nextForm)
			local need = (nextForm == 2) and 10 or (ev and ev[1] or 0)
			evoNote.Text = (why ~= "ok" and notes[why]) and string.format(notes[why], need) or ""
		else
			evoNote.Text = ""
		end
		-- forms
		UI.clear(formsRow)
		local current = ctx.selectedForm or unlocked
		if current > unlocked then current = unlocked end
		ctx.selectedForm = current
		for form = 1, #cat.f do
			local icon = SpriteAtlas.get("i" .. id .. "_" .. form)
			local b = make("TextButton", { BackgroundTransparency = 1, Text = "Form " .. form, TextTransparency = 1,
				SizeConstraint = Enum.SizeConstraint.RelativeYY, Size = UDim2.new(1.29, 0, 1, 0), LayoutOrder = form, ZIndex = 5,
				Parent = formsRow })
			if icon and icon.meta then
				local img = make("ImageLabel", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), ZIndex = 5, Parent = b })
				SpriteAtlas.apply(img, icon)
				SpriteAtlas.setCell(img, icon.meta, 0)
				img.ImageColor3 = (form <= unlocked) and Color3.new(1, 1, 1) or Color3.fromRGB(60, 60, 60)
				if form == current then make("UIStroke", { Thickness = 3, Color = Color3.fromRGB(255, 214, 0), Parent = img }) end
			else
				b.TextTransparency = 0
				b.BackgroundTransparency = 0.3
			end
			b.Activated:Connect(function()
				if form <= unlocked then ctx.selectedForm = form; refresh() end
			end)
		end
		showForm(current)
	end

	upBtn.Activated:Connect(function()
		if UpgradeScreen.levelUp(state, Config, Data, id) then refresh() end
	end)

	-- the evolve animation (the original's), then the new form
	local function playEvolve(newForm)
		local key = (newForm >= 4) and "fevolve4" or "fevolve"
		local entry = SpriteAtlas.get(key)
		local overlay = make("TextButton", { Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.25, Size = UDim2.new(1, 0, 1, 0), ZIndex = 60, Parent = screen })
		local newUnit = unitModel(overlay, SpriteAtlas.get("c" .. id .. "_" .. newForm), 0.5, 0.62, 0.36, 62)
		local total = 140
		local box, rig
		if entry and entry.model then
			total = Anim.length(entry.model, 1)
			-- the animation is laid out on the original 960 x 640 screen
			box = make("Frame", { BackgroundTransparency = 1, SizeConstraint = Enum.SizeConstraint.RelativeYY,
				Size = UDim2.new(1, 0, 1, 0), AnchorPoint = Vector2.new(0.75, 0), Position = UDim2.new(0.5, 0, 0, 0),
				ZIndex = 61, Parent = overlay })
			rig = Anim.newRig(box, entry, Anim.Q / (640 * Anim.ART))
		end
		local t = 0
		local done = false
		local function finish()
			if done then return end
			done = true
			overlay:Destroy()
			ctx.selectedForm = newForm
			refresh()
		end
		overlay.Activated:Connect(function() if t > 30 then finish() end end)
		local RunService = game:GetService("RunService")
		local c
		c = RunService.RenderStepped:Connect(function(dt)
			if not running or done then c:Disconnect(); return end
			t = t + dt * 30
			if rig then Anim.draw(rig, 1, math.min(t, total - 1), false) end
			if newUnit then
				newUnit.box.Visible = t > total * 0.6
				Anim.draw(newUnit.rig, 2, t, true)
			end
			if t >= total + 45 then c:Disconnect(); finish() end
		end)
		conns[#conns + 1] = c
	end

	-- Catfruit Evolution window
	local function openEvolve()
		local nextForm, why = UpgradeScreen.evolveStatus(state, Config, Data, id)
		if not nextForm then return end
		if nextForm == 2 then
			if why == "ok" and UpgradeScreen.evolve(state, Config, Data, id) then playEvolve(2) end
			return
		end
		local ev = UpgradeScreen.evolveData(cat, nextForm) or { 0, 0, {} }
		local shade = make("TextButton", { Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.4, Size = UDim2.new(1, 0, 1, 0), ZIndex = 19, Parent = screen })
		local win = window(screen, up, { Position = UDim2.new(0.06, 0, 0.08, 0), Size = UDim2.new(0.88, 0, 0.86, 0), ZIndex = 20 })
		local content = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), ZIndex = 22, Parent = win })
		local function closeWin() shade:Destroy(); win:Destroy() end
		pic(content, up, 14, 0.035, 0.05, 0.1, { ZIndex = 23 })
		picButton(content, up, 12, 0.96, 0.04, 0.13, closeWin, { Name = "Close", ZIndex = 24, AnchorPoint = Vector2.new(1, 0) })
		-- before -> after
		local cur = UpgradeScreen.unlockedForm(state, cat, id)
		local function iconIn(frameCut, form, x, y, h)
			local f = pic(content, up, frameCut, x, y, h, { ZIndex = 23 })
			local icon = SpriteAtlas.get("i" .. id .. "_" .. form)
			if icon and icon.meta then
				local img = make("ImageLabel", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new(0.5, 0, 0.5, 0), Size = UDim2.new(0.84, 0, 0.84, 0), ScaleType = Enum.ScaleType.Fit,
					ZIndex = 24, Parent = f })
				SpriteAtlas.apply(img, icon)
				SpriteAtlas.setCell(img, icon.meta, 0)
			end
			return f
		end
		iconIn(15, cur, 0.06, 0.24, 0.2)
		pic(content, up, 104, 0.235, 0.29, 0.09, { ZIndex = 23 })
		pic(content, up, 20, 0.3, 0.17, 0.07, { ZIndex = 23 })
		iconIn(16, nextForm, 0.3, 0.24, 0.27)
		local newName = UI.label({ Text = cat.n[nextForm] or "", Position = UDim2.new(0.06, 0, 0.53, 0), Size = UDim2.new(0.42, 0, 0.07, 0),
			TextXAlignment = Enum.TextXAlignment.Left, TextColor3 = Color3.fromRGB(255, 255, 255), ZIndex = 23, Parent = content })
		newName.TextStrokeTransparency = 0.3
		-- materials
		pic(content, up, 21, 0.52, 0.17, 0.075, { ZIndex = 23 })
		local mats = ev[3] or {}
		for i, m in ipairs(mats) do
			local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
			local x, y = 0.52 + col * 0.15, 0.27 + row * 0.25
			local cushion = pic(content, up, 17, x, y, 0.15, { ZIndex = 23 })
			if fruitSheet and fruitSheet.meta.ids then
				for k, fid in ipairs(fruitSheet.meta.ids) do
					if fid == m[1] then
						Sheet.image(fruitSheet, k - 1, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0.92, 0),
							SizeConstraint = Enum.SizeConstraint.RelativeYY, Size = UDim2.new(1, 0, 1, 0), ZIndex = 24, Parent = cushion })
						break
					end
				end
			end
			local need = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0, 0, 1.0, 0), Size = UDim2.new(1, 0, 0.36, 0),
				ZIndex = 24, Parent = cushion })
			Sheet.text(need, up, matDigits, { align = "center", ZIndex = 24 }):set("x" .. m[2])
			local owned = (state.fruit[m[1]] or 0)
			local own = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0, 0, 1.38, 0), Size = UDim2.new(1, 0, 0.24, 0),
				ZIndex = 24, Parent = cushion })
			Sheet.text(own, up, ownDigits, { align = "center", ZIndex = 24 })
				:set(tostring(owned), owned >= m[2] and Color3.new(1, 1, 1) or Color3.fromRGB(255, 90, 90))
		end
		-- XP cost
		local xpNeed = make("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.06, 0, 0.66, 0), Size = UDim2.new(0.4, 0, 0.07, 0),
			ZIndex = 23, Parent = content })
		pic(xpNeed, up, 19, 0, 0, 1, { ZIndex = 23 })
		Sheet.text(xpNeed, up, xpDigits, { align = "right", ZIndex = 23 })
			:set(tostring(ev[2] or 0), state.xp >= (ev[2] or 0) and Color3.new(1, 1, 1) or Color3.fromRGB(255, 90, 90))
		-- Evolve button
		local ok = why == "ok"
		local go = picButton(content, up, ok and 58 or 59, 0.5, 0.75, 0.12, nil, { Name = "Evolve now", ZIndex = 23, AnchorPoint = Vector2.new(0.5, 0) })
		pic(go, up, 18, 0.5, 0.5, 0.8, { ZIndex = 24, AnchorPoint = Vector2.new(0.5, 0.5) })
		if why == "level" then
			UI.label({ Text = "Reach Lv " .. ev[1] .. " first", Position = UDim2.new(0.5, 0, 0.63, 0), AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.new(0.3, 0, 0.06, 0),
				TextColor3 = Color3.fromRGB(255, 120, 100), ZIndex = 23, Parent = content })
		end
		go.Activated:Connect(function()
			local okEvo, newForm = UpgradeScreen.evolve(state, Config, Data, id)
			if okEvo then
				closeWin()
				playEvolve(newForm)
			end
		end)
	end
	evoBtn.Activated:Connect(openEvolve)

	-- animate the shown unit
	local RunService = game:GetService("RunService")
	conns[#conns + 1] = RunService.RenderStepped:Connect(function(dt)
		if not running then return end
		for _, a in ipairs(anims) do
			a.t = a.t + dt * 30
			Anim.draw(a.rig, a.ai, a.t, true)
		end
	end)
	refresh()
	return { close = close, refresh = refresh, openEvolve = openEvolve }
end

-- drawing helpers shared with the battle result screen
UpgradeScreen.ui = { pic = pic, picButton = picButton, window = window }

return UpgradeScreen
