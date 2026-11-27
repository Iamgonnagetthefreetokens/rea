-- Unit visuals: a real sprite from Assets when one is mapped, otherwise a
-- hand-drawn placeholder built from GUI frames (white cat / trait-coloured enemy).
local UI = require(script.Parent.UI)
local make = UI.make

local Sprites = {}

local function eyes(parent, color)
	for _, x in ipairs({ 0.32, 0.68 }) do
		make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(x, 0, 0.42, 0),
			Size = UDim2.new(0.11, 0, 0.13, 0), BackgroundColor3 = color, BorderSizePixel = 0, Parent = parent,
		}, { UI.corner(1) })
	end
end

local function placeholderCat(body)
	-- body is a transparent container; ears first so the head (later sibling, higher ZIndex) covers them
	for _, x in ipairs({ 0.2, 0.8 }) do
		make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(x, 0, 0.1, 0), ZIndex = 1,
			Size = UDim2.new(0.26, 0, 0.3, 0), Rotation = 45,
			BackgroundColor3 = Color3.fromRGB(255, 255, 255), BorderSizePixel = 0, Parent = body,
		}, { make("UIStroke", { Thickness = 2, Color = UI.Colors.ink }) })
	end
	local head = make("Frame", {
		Name = "Head", Size = UDim2.new(1, 0, 1, 0), ZIndex = 2, BorderSizePixel = 0,
		BackgroundColor3 = Color3.fromRGB(255, 255, 255), Parent = body,
	}, { UI.corner(0.35), make("UIStroke", { Thickness = 2, Color = UI.Colors.ink }) })
	eyes(head, UI.Colors.ink)
	UI.label({ Text = "ω", Position = UDim2.new(0.3, 0, 0.5, 0), Size = UDim2.new(0.4, 0, 0.3, 0), Parent = head })
	return head
end

local function placeholderEnemy(body, color)
	body.BackgroundColor3 = color
	body.BackgroundTransparency = 0
	make("UICorner", { CornerRadius = UDim.new(0.45, 0), Parent = body })
	make("UIStroke", { Thickness = 2, Color = UI.Colors.ink, Parent = body })
	eyes(body, Color3.fromRGB(255, 255, 255))
	return body
end

-- Returns a visual table: { root, body, hp, hpFill, sprite }
function Sprites.create(unit, field, Config, Assets)
	local isCat = unit.side == "cat"
	local scale = unit.boss and Config.BOSS_SCALE or 1
	local asset
	if isCat then asset = Assets.Cats[unit.catId .. "_" .. unit.form]
	else asset = Assets.Enemies[unit.enemyId] end
	local aspect = 1
	if asset and asset.w and asset.h and asset.h > 0 then aspect = asset.w / asset.h end

	local root = make("Frame", {
		Name = "Unit" .. unit.id, AnchorPoint = Vector2.new(0.5, 1), BackgroundTransparency = 1,
		Size = UDim2.new(0, 0, Config.UNIT_HEIGHT * scale, 0), Parent = field,
	}, { make("UIAspectRatioConstraint", { AspectRatio = aspect, DominantAxis = Enum.DominantAxis.Height }) })

	local body, tint
	if asset then
		body = make("ImageLabel", {
			Name = "Body", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0),
			Image = asset.image, ScaleType = Enum.ScaleType.Fit, Parent = root,
		})
		-- Original sprites face left for cats and right for enemies already.
	else
		body = make("Frame", {
			Name = "Body", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 0),
			Size = UDim2.new(0.9, 0, 0.8, 0), BorderSizePixel = 0, BackgroundTransparency = 1, Parent = root,
		})
		if isCat then tint = placeholderCat(body)
		else tint = placeholderEnemy(body, Config.TRAIT_COLORS[unit.traits] or Config.TRAIT_COLORS.traitless) end
		UI.label({
			Name = "Tag", Text = unit.name or "", AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 1.02, 0), Size = UDim2.new(1.6, 0, 0.2, 0),
			TextColor3 = Color3.fromRGB(255, 255, 255), TextStrokeTransparency = 0.3, Parent = root,
		})
	end
	if unit.boss then
		UI.label({
			Text = "BOSS", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, -0.08, 0),
			Size = UDim2.new(0.9, 0, 0.18, 0), TextColor3 = UI.Colors.red, TextStrokeTransparency = 0, Parent = root,
		})
	end

	local hp = make("Frame", {
		Name = "HP", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, -0.02, 0),
		Size = UDim2.new(0.8, 0, 0.06, 0), BackgroundColor3 = UI.Colors.dark, BorderSizePixel = 0,
		Visible = false, Parent = root,
	})
	local hpFill = make("Frame", {
		Size = UDim2.new(1, 0, 1, 0), BorderSizePixel = 0,
		BackgroundColor3 = isCat and UI.Colors.green or UI.Colors.red, Parent = hp,
	})
	return { root = root, body = body, tint = tint or body, hp = hp, hpFill = hpFill, isImage = asset ~= nil, flash = 0,
		baseColor = (tint and tint.BackgroundColor3) or nil }
end

return Sprites
