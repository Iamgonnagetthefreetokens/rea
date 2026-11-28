--[[
Battle effects: the original game's own effect animations (hit smoke, critical hit,
boss shockwave, knockback, waves, surges, status effects, death souls, the Cat Cannon
beam...) played by the same skeletal player as the units (Anim.lua).

The art and animation data come from the real files (org/battle/..., castle/001), exported
by bc_roblox_sprites.py as "f..." SpriteData entries. Nothing here is hand drawn: when an
effect's art is missing the effect is simply not shown.

  local fx = Effects.new(layer, view)
  fx:spawn("fsmoke", { x = worldX, layer = 3, dy = -75, scale = 1.2 })
  fx:update(battleFrame)       -- every render
  fx:clear()

view = { worldX = function(x) -> field X scale, groundY = function(layer) -> field Y scale,
         pX = function(p) -> X scale, pY = function(p) -> Y scale }
Positions are in the original's units: x in game units, dy / dx in screen p (negative dy = up).
]]

local SpriteAtlas = require(script.Parent.SpriteAtlas)
local Anim = require(script.Parent.Anim)

local Effects = {}
Effects.__index = Effects

-- Knockback hops: the original moves the whole unit along these curves while it is
-- knocked back (battle/a/kb_hb, kb_sw, kb_ass .maanim: frame, y offset in art px, ease, param)
Effects.HOP = {
	hb = { { 0, 0, 2, -2 }, { 7, -50, 2, 2 }, { 14, 0, 2, -2 }, { 18, -25, 2, 2 }, { 22, 0, 1, 0 } },
	sw = { { 0, 0, 2, -2 }, { 1, 0, 2, -2 }, { 15, -100, 2, 2 }, { 29, 0, 2, -2 }, { 37, -50, 2, 2 }, { 45, 0, 1, 0 } },
	kb = { { 0, 0, 2, -2 }, { 1, 0, 2, -2 }, { 6, -25, 2, 2 }, { 11, 0, 2, -2 } },
}

-- every effect key the battle may use (loaded with the battle's art)
Effects.KEYS = {
	"fsmoke", "fwsmoke", "fcrit", "fshock", "fcannon", "fcannonhit",
	"fwave", "fwave_e", "fmwave", "fmwave_e", "fvolc", "fvolc_e", "fmvolc", "fmvolc_e",
	"fdown", "fdown_e", "fup", "fup_e", "fslow", "fslow_e", "fstop", "fstop_e",
	"fcurse", "fsatk", "fimu", "fpoison", "finv", "fbarrier", "fwarp", "fzombie", "fmetal",
	"fwave_invalid", "fwave_invalid_e",
}

function Effects.new(layer, view)
	return setmetatable({ layer = layer, view = view, list = {}, frame = nil }, Effects)
end

--[[ opts:
  x, layer      world position (game units, lane 0..9); or follow = unit (tracks its x / layer)
  dx, dy        offset in screen p (dy < 0 = up)
  scale         size multiplier (1 = same scale as the units)
  anim          animation index (default 1)
  loop          keep looping (until `life` frames or :stop())
  life          frames to live (default: one play of the animation)
  phases        { {anim, frames|nil}, ... } play several animations in a row (nil = its length)
  delay         frames to wait before appearing
  z             ZIndex inside the effects layer (default 5)
  alive         function() -> bool; the effect ends when it returns false
  flip          mirror the effect left <-> right (effects of the other side in Cat vs Cat)
]]
function Effects:spawn(key, opts)
	opts = opts or {}
	local entry = SpriteAtlas.get(key)
	if not entry or not entry.model then return nil end
	local view = self.view
	local Q = Anim.Q
	local container = Instance.new("Frame")
	container.Name = key
	container.BackgroundTransparency = 1
	container.Size = UDim2.new(view.pX(Q), 0, view.pY(Q), 0)
	container.ZIndex = opts.z or 5
	container.Visible = false
	container.Parent = self.layer
	local e = {
		key = key, entry = entry, opts = opts, root = container, t = -(opts.delay or 0),
		rig = Anim.newRig(container, entry, opts.scale or 1), phase = 1,
	}
	e.rig.hflip = opts.flip and true or false
	local phases = opts.phases
	if not phases then
		local ai = opts.anim or 1
		phases = { { ai, opts.life or (not opts.loop and Anim.length(entry.model, ai) or nil) } }
	end
	e.phases = phases
	e.phaseStart = 0
	self.list[#self.list + 1] = e
	return e
end

function Effects:stop(e)
	if e then e.dead = true end
end

local function phaseLen(e, i)
	local ph = e.phases[i]
	if not ph then return 0 end
	return ph[2] or Anim.length(e.entry.model, ph[1])
end

-- advance all effects to battle frame `frame` and draw them
function Effects:update(frame)
	local dt = self.frame and (frame - self.frame) or 0
	self.frame = frame
	local view = self.view
	local sizeX, sizeY = view.pX(Anim.Q), view.pY(Anim.Q)
	local keep = {}
	for _, e in ipairs(self.list) do
		e.t = e.t + dt
		local o = e.opts
		if o.alive and not o.alive() then e.dead = true end
		-- move through the phases
		while not e.dead and e.t >= 0 do
			local len = phaseLen(e, e.phase)
			if e.phases[e.phase] and e.phases[e.phase][2] == nil and o.loop and #e.phases == 1 then break end
			if e.t - e.phaseStart < len then break end
			e.phaseStart = e.phaseStart + len
			e.phase = e.phase + 1
			if not e.phases[e.phase] then e.dead = true end
		end
		if e.dead then
			e.root:Destroy()
		else
			keep[#keep + 1] = e
			if e.t >= 0 then
				local u = o.follow
				local x = u and u.x or o.x or 0
				local layer = u and u.layer or o.layer or 0
				local px = view.worldX(x) + view.pX((o.dx or 0) * (o.flip and -1 or 1))
				local py = view.groundY(layer) + view.pY(o.dy or 0)
				e.root.Position = UDim2.new(px, 0, py, 0)
				e.root.Size = UDim2.new(sizeX, 0, sizeY, 0)
				e.root.Visible = true
				local ph = e.phases[e.phase]
				local ai = ph[1]
				local local_t = e.t - e.phaseStart
				Anim.draw(e.rig, ai, local_t, true, nil, o.fade or 0)
			end
		end
	end
	self.list = keep
end

function Effects:count()
	return #self.list
end

function Effects:clear()
	for _, e in ipairs(self.list) do e.root:Destroy() end
	self.list = {}
end

return Effects
