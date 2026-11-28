-- Unit visuals.
--   1. the real skeletal model from SpriteAtlas, animated part by part (Anim.lua) like the original
--   2. a hand-drawn placeholder built from GUI frames (white cat / trait-coloured enemy)
--
-- Every unit is a container Frame, Anim.Q x Anim.Q "p" (battle screen units) in size, whose
-- top-left corner sits on the unit's position point: its FRONT edge, on the ground. That is
-- the original game's convention (attack range is measured from the front).
local UI = require(script.Parent.UI)
local SpriteAtlas = require(script.Parent.SpriteAtlas)
local Anim = require(script.Parent.Anim)
local Effects = require(script.Parent.Effects)
local make = UI.make

local Sprites = {}

local WHITE = Color3.new(1, 1, 1)
local STATUS_TINT = {
	frozen = Color3.fromRGB(140, 200, 255),
	slowed = Color3.fromRGB(200, 170, 255),
	weakened = Color3.fromRGB(170, 170, 170),
	cursed = Color3.fromRGB(150, 110, 170),
	hit = Color3.fromRGB(255, 190, 190),
}

-- animation index per battle state (1 walk, 2 idle, 3 attack, 4 knockback)
local STATE_ANIM = { move = 1, idle = 2, attack = 3, kb = 4, dead = 4, revive = 4, burrow = 1, warp = 4 }

function Sprites.key(unit)
	if unit.catId then return "c" .. unit.catId .. "_" .. unit.form end
	return "e" .. unit.enemyId
end

-- which way the unit faces on screen (+1 right, -1 left); view.mirror = the field is shown mirrored
local function screenDir(unit, view)
	local d = unit.dir or ((unit.side == "cat") and -1 or 1)
	if view and view.mirror then d = -d end
	return d
end

local function eyes(parent, color)
	for _, x in ipairs({ 0.32, 0.68 }) do
		make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(x, 0, 0.42, 0),
			Size = UDim2.new(0.11, 0, 0.13, 0), BackgroundColor3 = color, BorderSizePixel = 0, Parent = parent,
		}, { UI.corner(1) })
	end
end

-- placeholder body: 60 p square behind the front point (cats face left, enemies face right)
local function placeholder(unit, container, Config, view)
	local isCat = unit.catId ~= nil
	local s = 0.6 * (Config.UNIT_SCALE or 1)
	local body = make("Frame", {
		Name = "Body", Position = UDim2.new((screenDir(unit, view) < 0) and 0 or -s, 0, -s, 0), Size = UDim2.new(s, 0, s, 0),
		BorderSizePixel = 0, BackgroundTransparency = 0, Parent = container,
	}, { UI.corner(0.4), make("UIStroke", { Thickness = 2, Color = UI.Colors.ink }) })
	if isCat then
		body.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		for _, x in ipairs({ 0.18, 0.82 }) do
			make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(x, 0, 0.02, 0), ZIndex = 0,
				Size = UDim2.new(0.24, 0, 0.26, 0), Rotation = 45, BackgroundColor3 = Color3.fromRGB(255, 255, 255),
				BorderSizePixel = 0, Parent = body,
			}, { make("UIStroke", { Thickness = 2, Color = UI.Colors.ink }) })
		end
		eyes(body, UI.Colors.ink)
		UI.label({ Text = "ω", Position = UDim2.new(0.3, 0, 0.5, 0), Size = UDim2.new(0.4, 0, 0.3, 0), Parent = body })
	else
		local traitName = type(unit.traits) == "table" and unit.traits[1] or unit.traits
		body.BackgroundColor3 = Config.TRAIT_COLORS[traitName] or Config.TRAIT_COLORS.traitless
		eyes(body, Color3.fromRGB(255, 255, 255))
	end
	return body
end

-- view = { sx = function(p) -> world X scale, sy = function(p) -> world Y scale }
function Sprites.create(unit, parent, Config, view)
	local Q = Anim.Q
	local container = make("Frame", {
		Name = "Unit" .. unit.id, BackgroundTransparency = 1,
		Size = UDim2.new(view.sx(Q), 0, view.sy(Q), 0), Parent = parent,
	})
	local key = Sprites.key(unit)
	local entry = SpriteAtlas.get(key)
	local v = { root = container, unit = unit, flash = 0, anim = nil, t = 0, lastFrame = nil, sdir = screenDir(unit, view), key = key }
	if entry and entry.model then
		Sprites.attach(v, entry, Config)
	else
		v.body = placeholder(unit, container, Config, view)
		v.baseColor = v.body.BackgroundColor3
		-- v10: the art wasn't ready yet: fetch it now; Sprites.update swaps it in when it arrives
		SpriteAtlas.request(key)
	end
	return v
end

-- put the real, animated art on a unit (replacing its placeholder)
function Sprites.attach(v, entry, Config)
	if v.body then v.body:Destroy(); v.body = nil end
	v.rig = Anim.newRig(v.root, entry, Config.UNIT_SCALE or 1)
	-- the art faces the way its own side walks (cats left, enemies right); flip it when this
	-- unit walks the other way on screen (Cat vs Cat)
	local native = v.unit.catId and -1 or 1
	v.rig.hflip = v.sdir ~= native
	v.entry = entry
	v.root.Visible = true
	SpriteAtlas.hold(v.key)
end

-- the unit left the field: its art may be dropped from the cache again
function Sprites.release(v)
	if v and v.rig and not v.released then v.released = true; SpriteAtlas.release(v.key) end
end

local function tintFor(v, u)
	if v.flash > 0 then return STATUS_TINT.hit end
	if u.frozen and u.frozen > 0 then return STATUS_TINT.frozen end
	if u.cursed and u.cursed > 0 then return STATUS_TINT.cursed end
	if u.slowed and u.slowed > 0 then return STATUS_TINT.slowed end
	if u.weakened and u.weakened > 0 then return STATUS_TINT.weakened end
	return WHITE
end

-- Per-render update. frame = battle frame. Returns the vertical hop (p) for knockback / death.
function Sprites.update(v, u, frame, Config)
	local st = u.state
	local ai = STATE_ANIM[st] or 1
	-- per-unit animation clock: restarts when the animation changes, stops while frozen
	local dt = v.lastFrame and (frame - v.lastFrame) or 0
	v.lastFrame = frame
	if ai ~= v.anim then
		v.anim = ai
		v.t = 0
	elseif not (u.frozen and u.frozen > 0) then
		if u.slowed and u.slowed > 0 then v.t = v.t + dt / 3 else v.t = v.t + dt end
	end
	if v.flash > 0 then v.flash = v.flash - 1 end

	local hop, fade = 0, 0
	if st == "kb" then
		-- the original's knockback hop curves (battle/a/kb_*.maanim), in art px -> p
		local curve = Effects.HOP[u.kbType or "hb"] or Effects.HOP.hb
		local elapsed = (u.kbDur or Config.KB_FRAMES) - math.max(0, u.t)
		hop = -Anim.curve(curve, elapsed) * Anim.ART
	elseif st == "dead" then
		-- the original shows only the soul once a unit is dead
		local p = 1 - u.t / Config.DEATH_FRAMES
		fade = v.hideDead and 1 or p
	elseif st == "burrow" then fade = 0.85
	elseif st == "warp" then fade = 1
	elseif st == "revive" then fade = 0.5 end

	-- a placeholder checks twice a second whether its real art has arrived
	if v.body and frame % 15 == 0 then
		local entry = SpriteAtlas.get(v.key)
		if entry and entry.model then Sprites.attach(v, entry, Config) end
	end
	local color = tintFor(v, u)
	if v.rig then
		if st == "attack" then
			Anim.draw(v.rig, 3, u.t, false, color, fade)
		else
			Anim.draw(v.rig, ai, v.t, true, color, fade)
		end
	else
		local body = v.body
		local bob = 0
		if st == "move" then bob = math.abs(math.sin(frame * 0.35 + u.id)) * 0.04 end
		local s = 0.6 * (Config.UNIT_SCALE or 1)
		body.Position = UDim2.new((v.sdir or u.dir) < 0 and 0 or -s, 0, -s - bob, 0)
		body.Rotation = (st == "attack") and ((v.sdir or u.dir) * 10 * math.sin(math.pi * math.min(1, u.t / math.max(1, u.animEnd)))) or 0
		body.BackgroundColor3 = (color ~= WHITE) and color or v.baseColor
		body.BackgroundTransparency = fade
		v.root.Visible = fade < 1
	end
	return hop
end

-- A static image (castle, icon, background tile) from a plain atlas entry
function Sprites.image(label, entry)
	SpriteAtlas.apply(label, entry)
	SpriteAtlas.setCell(label, entry.meta, 0)
end

return Sprites
