-- Unit visuals.
--   1. the real animated sprite from SpriteAtlas (embedded art, or an uploaded atlas)
--   2. a single uploaded image from Assets (older pipeline)
--   3. a hand-drawn placeholder built from GUI frames (white cat / trait-coloured enemy)
local UI = require(script.Parent.UI)
local SpriteAtlas = require(script.Parent.SpriteAtlas)
local make = UI.make

local Sprites = {}

local WHITE = Color3.new(1, 1, 1)
local STATUS_TINT = {
	frozen = Color3.fromRGB(150, 210, 255),
	slowed = Color3.fromRGB(200, 170, 255),
	weakened = Color3.fromRGB(170, 170, 170),
	cursed = Color3.fromRGB(120, 80, 140),
	hit = Color3.fromRGB(255, 140, 140),
}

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

function Sprites.key(unit)
	if unit.side == "cat" then return "c" .. unit.catId .. "_" .. unit.form end
	return "e" .. unit.enemyId
end

-- Returns a visual table: { root, body, hp, hpFill, atlas, ... }
function Sprites.create(unit, field, Config, Assets)
	local isCat = unit.side == "cat"
	local scale = unit.boss and Config.BOSS_SCALE or 1
	local atlas = SpriteAtlas.get(Sprites.key(unit))
	local asset
	if not atlas then
		if isCat then asset = Assets.Cats[unit.catId .. "_" .. unit.form]
		else asset = Assets.Enemies[unit.enemyId] end
	end

	local root, body, tint
	if atlas then
		local m = atlas.meta
		-- original pixel size -> fraction of the battlefield height, so units keep their real relative sizes
		local h = math.min(Config.SPRITE_MAX_HEIGHT, m.mh * Config.SPRITE_PX * scale)
		root = make("Frame", {
			Name = "Unit" .. unit.id, AnchorPoint = Vector2.new(m.ax, m.ay), BackgroundTransparency = 1,
			Size = UDim2.new(0, 0, h, 0), Parent = field,
		}, { make("UIAspectRatioConstraint", { AspectRatio = m.mw / m.mh, DominantAxis = Enum.DominantAxis.Height }) })
		body = make("ImageLabel", {
			Name = "Body", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0),
			ScaleType = Enum.ScaleType.Stretch, Parent = root,
		})
		SpriteAtlas.apply(body, atlas)
		SpriteAtlas.setCell(body, m, m.walk[1])
	else
		local aspect = 1
		if asset and asset.w and asset.h and asset.h > 0 then aspect = asset.w / asset.h end
		root = make("Frame", {
			Name = "Unit" .. unit.id, AnchorPoint = Vector2.new(0.5, 1), BackgroundTransparency = 1,
			Size = UDim2.new(0, 0, Config.UNIT_HEIGHT * scale, 0), Parent = field,
		}, { make("UIAspectRatioConstraint", { AspectRatio = aspect, DominantAxis = Enum.DominantAxis.Height }) })
		if asset then
			body = make("ImageLabel", {
				Name = "Body", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0),
				Image = asset.image, ScaleType = Enum.ScaleType.Fit, Parent = root,
			})
		else
			body = make("Frame", {
				Name = "Body", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 0),
				Size = UDim2.new(0.9, 0, 0.8, 0), BorderSizePixel = 0, BackgroundTransparency = 1, Parent = root,
			})
			local traitName = type(unit.traits) == "table" and unit.traits[1] or unit.traits
			if isCat then tint = placeholderCat(body)
			else tint = placeholderEnemy(body, Config.TRAIT_COLORS[traitName] or Config.TRAIT_COLORS.traitless) end
			UI.label({
				Name = "Tag", Text = unit.name or "", AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 1.02, 0), Size = UDim2.new(1.6, 0, 0.2, 0),
				TextColor3 = Color3.fromRGB(255, 255, 255), TextStrokeTransparency = 0.3, Parent = root,
			})
		end
	end
	if unit.boss then
		UI.label({
			Text = "BOSS", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, -0.08, 0),
			Size = UDim2.new(0.9, 0, 0.18, 0), TextColor3 = UI.Colors.red, TextStrokeTransparency = 0, Parent = root,
		})
	end
	local status = UI.label({
		Name = "Status", Text = "", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, -0.1, 0),
		Size = UDim2.new(1.4, 0, 0.16, 0), TextColor3 = Color3.fromRGB(255, 255, 255), TextStrokeTransparency = 0.2,
		Visible = false, Parent = root,
	})

	local hp = make("Frame", {
		Name = "HP", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, -0.02, 0),
		Size = UDim2.new(0.8, 0, 0.06, 0), BackgroundColor3 = UI.Colors.dark, BorderSizePixel = 0,
		Visible = false, Parent = root,
	})
	local hpFill = make("Frame", {
		Size = UDim2.new(1, 0, 1, 0), BorderSizePixel = 0,
		BackgroundColor3 = isCat and UI.Colors.green or UI.Colors.red, Parent = hp,
	})
	return {
		root = root, body = body, tint = tint or body, hp = hp, hpFill = hpFill, status = status,
		atlas = atlas, isImage = atlas ~= nil or asset ~= nil, flash = 0, lastCell = -1,
		baseColor = (tint and tint.BackgroundColor3) or nil,
	}
end

local function statusText(u)
	if u.state == "burrow" then return "BURROWED" end
	if u.state == "warp" then return "WARPED" end
	if u.state == "revive" then return "REVIVING" end
	if u.frozen and u.frozen > 0 then return "FROZEN" end
	if u.cursed and u.cursed > 0 then return "CURSED" end
	if u.slowed and u.slowed > 0 then return "SLOW" end
	if u.weakened and u.weakened > 0 then return "WEAK" end
	if u.barrier and u.barrier > 0 then return "BARRIER" end
	return nil
end

-- Per-render update of one unit visual (position is set by the caller)
function Sprites.update(v, u, frame, Config)
	local rot, bob, size, fade = 0, 0, 1, 0
	local st = u.state
	if v.atlas then
		local cell = SpriteAtlas.cellFor(v.atlas.meta, u, frame)
		if cell ~= v.lastCell then
			SpriteAtlas.setCell(v.body, v.atlas.meta, cell)
			v.lastCell = cell
		end
		if st == "kb" then
			bob = 0.12 * math.sin(math.pi * u.t / Config.KB_FRAMES)
		elseif st == "dead" then
			local p = 1 - u.t / Config.DEATH_FRAMES
			bob, fade = p * 0.5, p
		end
	else
		if st == "move" then
			local s = math.sin(frame * 0.35 + u.id)
			bob = math.abs(s) * 0.05
			rot = s * 4
		elseif st == "attack" then
			if u.t < u.fore then rot = u.dir * 12 * (u.t / u.fore)
			else rot = -u.dir * 14 * math.max(0, 1 - (u.t - u.fore) / 8) end
		elseif st == "kb" then
			rot = -u.dir * 25
			bob = 0.15 * math.sin(math.pi * u.t / Config.KB_FRAMES)
		elseif st == "dead" then
			local p = 1 - u.t / Config.DEATH_FRAMES
			bob = p * 0.6
			size = 1 - p * 0.6
		end
	end
	if st == "burrow" then fade = 0.85
	elseif st == "warp" then fade = 1
	elseif st == "revive" then fade = 0.55 end

	v.body.Rotation = rot
	v.body.AnchorPoint = Vector2.new(0.5, 1)
	v.body.Position = UDim2.new(0.5, 0, 1 - bob, 0)
	if v.atlas then
		v.body.Size = UDim2.new(1, 0, 1, 0)
	else
		v.body.Size = v.isImage and UDim2.new(size, 0, size, 0) or UDim2.new(0.9 * size, 0, 0.8 * size, 0)
	end

	local color = WHITE
	if v.flash > 0 then
		v.flash = v.flash - 1
		color = STATUS_TINT.hit
	elseif u.frozen and u.frozen > 0 then color = STATUS_TINT.frozen
	elseif u.cursed and u.cursed > 0 then color = STATUS_TINT.cursed
	elseif u.slowed and u.slowed > 0 then color = STATUS_TINT.slowed
	elseif u.weakened and u.weakened > 0 then color = STATUS_TINT.weakened end
	if v.isImage then
		v.body.ImageColor3 = color
		v.body.ImageTransparency = fade
	elseif color ~= WHITE then
		v.tint.BackgroundColor3 = color
	elseif v.baseColor then
		v.tint.BackgroundColor3 = v.baseColor
	end
	if not v.isImage then v.root.Visible = fade < 1 end

	local text = statusText(u)
	v.status.Visible = text ~= nil and st ~= "dead"
	if text then v.status.Text = text end
	v.hp.Visible = u.hp < u.maxHp and st ~= "dead" and st ~= "warp"
	v.hpFill.Size = UDim2.new(math.max(0, u.hp / u.maxHp), 0, 1, 0)
end

return Sprites
