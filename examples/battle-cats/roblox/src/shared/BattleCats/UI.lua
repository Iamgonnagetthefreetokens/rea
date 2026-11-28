-- Small GUI toolkit: everything is laid out in Scale units so the same UI works
-- full-screen (ScreenGui) and on the in-world arcade screen (SurfaceGui).
local UI = {}

UI.Colors = {
	bg = Color3.fromRGB(255, 244, 214),
	panel = Color3.fromRGB(255, 255, 255),
	ink = Color3.fromRGB(30, 26, 22),
	accent = Color3.fromRGB(255, 196, 0),
	accentDark = Color3.fromRGB(196, 132, 0),
	red = Color3.fromRGB(220, 64, 52),
	green = Color3.fromRGB(80, 180, 80),
	blue = Color3.fromRGB(60, 130, 220),
	grey = Color3.fromRGB(150, 150, 150),
	dark = Color3.fromRGB(20, 20, 24),
	gold = Color3.fromRGB(255, 214, 90),
	mint = Color3.fromRGB(200, 255, 220),
	sky = Color3.fromRGB(190, 225, 255),
	rose = Color3.fromRGB(255, 190, 180),
	muted = Color3.fromRGB(90, 80, 70),
}
-- rarity colours (Normal, Special, Rare, Super Rare, Uber, Legend)
UI.RarityColors = {
	[0] = Color3.fromRGB(225, 225, 225), [1] = Color3.fromRGB(200, 230, 255), [2] = Color3.fromRGB(190, 240, 190),
	[3] = Color3.fromRGB(255, 225, 140), [4] = Color3.fromRGB(255, 170, 220), [5] = Color3.fromRGB(200, 170, 255),
}
-- player preferences the toolkit itself follows (the client fills these from the saved settings)
UI.prefs = { animations = true, tooltips = true }
UI.Font = Enum.Font.FredokaOne

-- Shape of the battlefield (width / height): the game frame is 16:9 and the field is 70% of its height.
-- World objects size themselves from this so they keep their real proportions.
-- (Never use Size X = 0 + UIAspectRatioConstraint: Roblox shrinks that to 0 x 0 = invisible.)
UI.FIELD_ASPECT = (16 / 9) / 0.7

-- Size for something `h` (fraction of field height) tall with picture aspect `aspect` (width / height)
function UI.fieldSize(h, aspect)
	return UDim2.new(h * aspect / UI.FIELD_ASPECT, 0, h, 0)
end

function UI.make(className, props, children)
	local inst = Instance.new(className)
	local parent
	for k, v in pairs(props or {}) do
		if k == "Parent" then parent = v else inst[k] = v end
	end
	for _, c in ipairs(children or {}) do c.Parent = inst end
	if parent then inst.Parent = parent end
	return inst
end

function UI.corner(radius)
	return UI.make("UICorner", { CornerRadius = UDim.new(radius or 0.15, 0) })
end

function UI.stroke(thickness, color)
	return UI.make("UIStroke", {
		Thickness = thickness or 2, Color = color or UI.Colors.ink,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

function UI.label(props)
	local p = {
		BackgroundTransparency = 1, Font = UI.Font, TextScaled = true,
		TextColor3 = UI.Colors.ink, Text = "", BorderSizePixel = 0,
	}
	for k, v in pairs(props or {}) do p[k] = v end
	local maxText = p.maxText
	p.maxText = nil
	local l = UI.make("TextLabel", p)
	-- maxText: shrink to fit small screens, but never grow past this size on big ones
	if maxText then UI.make("UITextSizeConstraint", { MaxTextSize = maxText, Parent = l }) end
	return l
end

local TweenService
pcall(function() TweenService = game:GetService("TweenService") end)

-- animate `props` of `inst` over `t` seconds (instant when animations are off / unavailable)
function UI.tween(inst, t, props, style)
	if not inst or not inst.Parent then return end
	if UI.prefs.animations and TweenService and TweenInfo then
		local ok = pcall(function()
			TweenService:Create(inst, TweenInfo.new(t or 0.15, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props):Play()
		end)
		if ok then return end
	end
	for k, v in pairs(props) do inst[k] = v end
end

-- the soft top-to-bottom shine every button and panel gets
local function shine(inst, dark)
	UI.make("UIGradient", { Name = "Shine", Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(dark, dark, dark)), Parent = inst })
end
UI.shine = shine

-- grow a little under the mouse, squish when pressed
function UI.feedback(b)
	local scale = UI.make("UIScale", { Name = "Press", Scale = 1, Parent = b })
	local over = false
	local function sig(name) local ok, s = pcall(function() return b[name] end); return ok and s or nil end
	local enter, leave, down, up = sig("MouseEnter"), sig("MouseLeave"), sig("MouseButton1Down"), sig("MouseButton1Up")
	if enter then enter:Connect(function() over = true; UI.tween(scale, 0.08, { Scale = 1.035 }) end) end
	if leave then leave:Connect(function() over = false; UI.tween(scale, 0.1, { Scale = 1 }) end) end
	if down then down:Connect(function() UI.tween(scale, 0.05, { Scale = 0.95 }) end) end
	if up then up:Connect(function() UI.tween(scale, 0.08, { Scale = over and 1.035 or 1 }) end) end
	return scale
end

function UI.button(props, onClick)
	local p = {
		BackgroundColor3 = UI.Colors.accent, Font = UI.Font, TextScaled = true,
		TextColor3 = UI.Colors.ink, AutoButtonColor = true, BorderSizePixel = 0, Text = "",
	}
	for k, v in pairs(props or {}) do p[k] = v end
	local maxText = p.maxText or 34
	p.maxText = nil
	local b = UI.make("TextButton", p, { UI.corner(0.2), UI.stroke(2) })
	UI.make("UIPadding", {
		PaddingLeft = UDim.new(0.04, 0), PaddingRight = UDim.new(0.04, 0),
		PaddingTop = UDim.new(0.1, 0), PaddingBottom = UDim.new(0.1, 0), Parent = b,
	})
	-- big buttons don't get comically large text
	UI.make("UITextSizeConstraint", { MaxTextSize = maxText, Parent = b })
	shine(b, 222)
	UI.feedback(b)
	if onClick then b.Activated:Connect(onClick) end
	return b
end

function UI.panel(props)
	local p = { BackgroundColor3 = UI.Colors.panel, BorderSizePixel = 0 }
	for k, v in pairs(props or {}) do p[k] = v end
	local f = UI.make("Frame", p, { UI.corner(0.04), UI.stroke(3) })
	shine(f, 238)
	return f
end

-- greyed out and not clickable (or back to normal); keeps the button's own colour to restore
function UI.setEnabled(b, on)
	if b:GetAttribute("BaseColor") == nil then b:SetAttribute("BaseColor", b.BackgroundColor3) end
	b.Active = on
	b.AutoButtonColor = on
	b.BackgroundColor3 = on and b:GetAttribute("BaseColor") or Color3.fromRGB(200, 200, 200)
	b.TextTransparency = on and 0 or 0.45
end

-- a small round bubble on a button's corner ("NEW", "!", a count); returns it (nil text = remove)
function UI.badge(parent, text, color)
	local old = parent:FindFirstChild("Badge")
	if old then old:Destroy() end
	if not text or text == "" then return nil end
	local b = UI.label({ Name = "Badge", Text = text, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(1, -4, 0, 4),
		Size = UDim2.new(0, math.max(22, 10 * #text + 8), 0, 22), BackgroundTransparency = 0, BackgroundColor3 = color or UI.Colors.red,
		TextColor3 = Color3.new(1, 1, 1), ZIndex = (parent.ZIndex or 1) + 3, Parent = parent })
	UI.make("UICorner", { CornerRadius = UDim.new(0.5, 0), Parent = b })
	UI.make("UIStroke", { Thickness = 2, Color = Color3.new(1, 1, 1), Parent = b })
	return b
end

-- hovering `target` shows `text` near it, inside `root` (one tooltip at a time)
function UI.tooltip(target, text, root)
	local okE, enter = pcall(function() return target.MouseEnter end)
	local okL, leave = pcall(function() return target.MouseLeave end)
	if not (okE and okL and enter and leave and root) then return end
	local tip
	enter:Connect(function()
		if not UI.prefs.tooltips then return end
		if tip then tip:Destroy() end
		local old = root:FindFirstChild("Tooltip")
		if old then old:Destroy() end
		local ap, as, rp, rs = target.AbsolutePosition, target.AbsoluteSize, root.AbsolutePosition, root.AbsoluteSize
		if not (rs and rs.X > 0 and rs.Y > 0) then return end
		local x = (ap.X - rp.X + as.X / 2) / rs.X
		local below = (ap.Y - rp.Y + as.Y) / rs.Y
		local above = (ap.Y - rp.Y) / rs.Y
		local y = (below < 0.85) and (below + 0.01) or (above - 0.08)
		tip = UI.label({ Name = "Tooltip", Text = text, AnchorPoint = Vector2.new(0.5, 0), ZIndex = 500,
			Position = UDim2.new(math.clamp(x, 0.17, 0.83), 0, y, 0), Size = UDim2.new(0.32, 0, 0.07, 0),
			BackgroundTransparency = 0.08, BackgroundColor3 = UI.Colors.dark, TextColor3 = Color3.new(1, 1, 1), Parent = root })
		UI.make("UICorner", { CornerRadius = UDim.new(0.25, 0), Parent = tip })
		UI.make("UIPadding", { PaddingLeft = UDim.new(0.03, 0), PaddingRight = UDim.new(0.03, 0),
			PaddingTop = UDim.new(0.12, 0), PaddingBottom = UDim.new(0.12, 0), Parent = tip })
	end)
	local function hide() if tip then tip:Destroy(); tip = nil end end
	leave:Connect(hide)
	local okA, act = pcall(function() return target.Activated end)
	if okA and act then act:Connect(hide) end
end

-- a message that slides in at the top of `root` and goes away by itself; several stack up
function UI.toast(root, text, color, seconds)
	if not root or text == nil or text == "" then return end
	local holder = root:FindFirstChild("Toasts")
	if not holder then
		holder = UI.make("Frame", { Name = "Toasts", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0.1, 0), Size = UDim2.new(0.5, 0, 0.4, 0), ZIndex = 400, Parent = root })
		UI.make("UIListLayout", { Padding = UDim.new(0.02, 0), SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center, Parent = holder })
	end
	UI._toastN = (UI._toastN or 0) + 1
	local t = UI.label({ Name = "Toast", Text = text, LayoutOrder = UI._toastN, Size = UDim2.new(1, 0, 0.2, 0), ZIndex = 401,
		BackgroundTransparency = 0.05, BackgroundColor3 = color or UI.Colors.dark, TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.6, Parent = holder })
	UI.make("UICorner", { CornerRadius = UDim.new(0.3, 0), Parent = t })
	UI.make("UIStroke", { Thickness = 2, Color = Color3.new(1, 1, 1), Transparency = 0.3, Parent = t })
	UI.make("UIPadding", { PaddingLeft = UDim.new(0.03, 0), PaddingRight = UDim.new(0.03, 0),
		PaddingTop = UDim.new(0.14, 0), PaddingBottom = UDim.new(0.14, 0), Parent = t })
	-- keep at most 4 on screen
	local list = {}
	for _, c in ipairs(holder:GetChildren()) do if c.Name == "Toast" then list[#list + 1] = c end end
	for i = 1, #list - 4 do list[i]:Destroy() end
	task.delay(seconds or 2.6, function()
		if t.Parent then
			UI.tween(t, 0.25, { BackgroundTransparency = 1, TextTransparency = 1 })
			task.delay(0.3, function() if t.Parent then t:Destroy() end end)
		end
	end)
	return t
end

-- "Are you sure?" box over `root`; onYes runs when confirmed. Esc / No closes it.
function UI.confirm(root, text, yesText, onYes, noText)
	local old = root:FindFirstChild("Confirm")
	if old then old:Destroy() end
	local shade = UI.make("TextButton", { Name = "Confirm", Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 1, 0),
		BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.45, BorderSizePixel = 0, ZIndex = 450, Parent = root })
	local box = UI.panel({ AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0), Size = UDim2.new(0.44, 0, 0.36, 0),
		ZIndex = 451, Parent = shade })
	UI.label({ Text = text, Position = UDim2.new(0.06, 0, 0.08, 0), Size = UDim2.new(0.88, 0, 0.5, 0), ZIndex = 452, Parent = box })
	local function close() if shade.Parent then shade:Destroy() end end
	UI.button({ Name = "ConfirmYes", Text = yesText or "Yes", Position = UDim2.new(0.06, 0, 0.66, 0), Size = UDim2.new(0.42, 0, 0.24, 0), ZIndex = 452,
		BackgroundColor3 = UI.Colors.accent, Parent = box }, function() close(); onYes() end)
	UI.button({ Text = noText or "Cancel", Position = UDim2.new(0.52, 0, 0.66, 0), Size = UDim2.new(0.42, 0, 0.24, 0), ZIndex = 452,
		BackgroundColor3 = UI.Colors.panel, Parent = box }, close)
	return shade, close
end

-- count a label's number up from `from` to `to` (format(n) -> text)
function UI.ticker(label, from, to, format, seconds)
	format = format or UI.formatNumber
	if not UI.prefs.animations or from == to then label.Text = format(to); return end
	local steps = 18
	task.spawn(function()
		for i = 1, steps do
			if not label.Parent then return end
			label.Text = format(from + (to - from) * i / steps)
			task.wait((seconds or 0.6) / steps)
		end
		if label.Parent then label.Text = format(to) end
	end)
end

function UI.list(parent, padding, horizontal)
	return UI.make("UIListLayout", {
		-- padding < 1 = a share of the parent, >= 1 = pixels (use pixels inside scrolling lists)
		Padding = ((padding or 0.01) >= 1) and UDim.new(0, padding) or UDim.new(padding or 0.01, 0), SortOrder = Enum.SortOrder.LayoutOrder,
		FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
		Parent = parent,
	})
end

function UI.scroller(props)
	local p = {
		BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 8,
		CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}
	for k, v in pairs(props or {}) do p[k] = v end
	return UI.make("ScrollingFrame", p)
end

function UI.clear(frame)
	for _, c in ipairs(frame:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
end

-- 1234 -> "1,234", 1234567 -> "1.23M"
function UI.formatShort(n)
	n = math.floor(n or 0)
	if math.abs(n) >= 1e9 then return string.format("%.2fB", n / 1e9) end
	if math.abs(n) >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if math.abs(n) >= 1e5 then return string.format("%.0fK", n / 1e3) end
	return UI.formatNumber(n)
end

-- seconds -> "2d 4h", "3h 12m", "4m 05s"
function UI.formatTime(s)
	s = math.max(0, math.floor(s or 0))
	local d, h, m = math.floor(s / 86400), math.floor(s / 3600) % 24, math.floor(s / 60) % 60
	if d > 0 then return string.format("%dd %dh", d, h) end
	if h > 0 then return string.format("%dh %02dm", h, m) end
	return string.format("%dm %02ds", m, s % 60)
end

function UI.formatNumber(n)
	n = math.floor(n or 0)
	if n < 0 then return "-" .. UI.formatNumber(-n) end
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if out:sub(1, 1) == "," then out = out:sub(2) end
	return out
end

return UI
