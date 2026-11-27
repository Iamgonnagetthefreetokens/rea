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
}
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
	return UI.make("TextLabel", p)
end

function UI.button(props, onClick)
	local p = {
		BackgroundColor3 = UI.Colors.accent, Font = UI.Font, TextScaled = true,
		TextColor3 = UI.Colors.ink, AutoButtonColor = true, BorderSizePixel = 0, Text = "",
	}
	for k, v in pairs(props or {}) do p[k] = v end
	local b = UI.make("TextButton", p, { UI.corner(0.2), UI.stroke(2) })
	UI.make("UIPadding", {
		PaddingLeft = UDim.new(0.04, 0), PaddingRight = UDim.new(0.04, 0),
		PaddingTop = UDim.new(0.08, 0), PaddingBottom = UDim.new(0.08, 0), Parent = b,
	})
	if onClick then b.Activated:Connect(onClick) end
	return b
end

function UI.panel(props)
	local p = { BackgroundColor3 = UI.Colors.panel, BorderSizePixel = 0 }
	for k, v in pairs(props or {}) do p[k] = v end
	return UI.make("Frame", p, { UI.corner(0.04), UI.stroke(3) })
end

function UI.list(parent, padding, horizontal)
	return UI.make("UIListLayout", {
		Padding = UDim.new(padding or 0.01, 0), SortOrder = Enum.SortOrder.LayoutOrder,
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

function UI.formatNumber(n)
	n = math.floor(n)
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if out:sub(1, 1) == "," then out = out:sub(2) end
	return out
end

return UI
