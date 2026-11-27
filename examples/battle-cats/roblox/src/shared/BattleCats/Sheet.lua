--[[
The original game's interface pictures (buttons, digit fonts, frames...), shown straight
from their sheets: every sheet ships with the game's own cut table (imgcut), so a picture
is "cut number N of sheet K" exactly as the original addresses it.

  Sheet.image(entry, cut, props)        -> ImageLabel showing that cut
  Sheet.set(label, entry, cut)          -- point an existing ImageLabel at another cut
  Sheet.size(entry, cut)                -> original pixel width, height of the cut
  Sheet.text(parent, entry, chars, props) -> object with :set(string): a row of digit pictures
      chars = { ["0"] = cutOf0, ["1"] = ..., ["/"] = ..., ... } (or a number: cut of "0", digits in order)
      props.align = "left" | "right" | "center"; the row fills the parent's height
]]
local SpriteAtlas = require(script.Parent.SpriteAtlas)

local Sheet = {}

local applied = setmetatable({}, { __mode = "k" })   -- label -> entry it shows

local function cutRect(entry, cut)
	local c = entry and entry.meta and entry.meta.cuts
	if not c then return nil end
	local i = cut * 4
	local x, y, w, h = c[i + 1], c[i + 2], c[i + 3], c[i + 4]
	if not x then return nil end
	return x, y, w, h
end

function Sheet.has(entry, cut)
	return cutRect(entry, cut) ~= nil
end

function Sheet.size(entry, cut)
	local _, _, w, h = cutRect(entry, cut)
	if not w then return 1, 1 end
	local s = entry.meta.s or 1
	return w / s, h / s
end

function Sheet.aspect(entry, cut)
	local w, h = Sheet.size(entry, cut)
	return w / math.max(1, h)
end

function Sheet.set(label, entry, cut)
	local x, y, w, h = cutRect(entry, cut)
	if not x then
		label.Visible = false
		return
	end
	-- only assign the picture when it changes (re-assigning can make it flicker)
	if applied[label] ~= entry then
		applied[label] = entry
		if entry.content then label.ImageContent = entry.content
		elseif entry.image then label.Image = entry.image end
	end
	label.ImageRectOffset = Vector2.new(x, y)
	label.ImageRectSize = Vector2.new(w, h)
end

function Sheet.image(entry, cut, props)
	local l = Instance.new("ImageLabel")
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.ScaleType = Enum.ScaleType.Stretch
	local parent
	for k, v in pairs(props or {}) do
		if k == "Parent" then parent = v else l[k] = v end
	end
	Sheet.set(l, entry, cut)
	if parent then l.Parent = parent end
	return l
end

-- a picture-font string
function Sheet.text(parent, entry, chars, props)
	props = props or {}
	if type(chars) == "number" then
		local base = chars
		chars = {}
		for d = 0, 9 do chars[tostring(d)] = base + d end
	end
	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Size = props.Size or UDim2.new(1, 0, 1, 0)
	holder.Position = props.Position or UDim2.new(0, 0, 0, 0)
	holder.AnchorPoint = props.AnchorPoint or Vector2.new(0, 0)
	holder.ZIndex = props.ZIndex or 1
	holder.Name = props.Name or "SheetText"
	holder.Parent = parent
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.Padding = UDim.new(0, 0)
	local align = props.align or "left"
	layout.HorizontalAlignment = (align == "right" and Enum.HorizontalAlignment.Right)
		or (align == "center" and Enum.HorizontalAlignment.Center) or Enum.HorizontalAlignment.Left
	layout.Parent = holder
	local obj = { holder = holder, labels = {}, text = nil }
	-- reference height: the tallest glyph fills the holder
	local refH = 1
	for _, cut in pairs(chars) do
		local _, h = Sheet.size(entry, cut)
		if h > refH then refH = h end
	end
	function obj:set(text, color)
		text = tostring(text)
		if text == self.text and color == self.color then return end
		self.text, self.color = text, color
		local n = 0
		for ch in string.gmatch(text, ".") do
			local cut = chars[ch]
			if cut then
				n = n + 1
				local l = self.labels[n]
				if not l then
					l = Sheet.image(entry, cut, { SizeConstraint = Enum.SizeConstraint.RelativeYY, ZIndex = holder.ZIndex, Parent = holder })
					self.labels[n] = l
				end
				Sheet.set(l, entry, cut)
				local w, h = Sheet.size(entry, cut)
				-- RelativeYY: both scales measure the holder's height, so the glyph keeps its shape
				l.Size = UDim2.new(w / refH, 0, h / refH, 0)
				l.LayoutOrder = n
				l.ImageColor3 = color or Color3.new(1, 1, 1)
				l.Visible = true
			end
		end
		for i = n + 1, #self.labels do self.labels[i].Visible = false end
	end
	function obj:destroy() holder:Destroy() end
	return obj
end

-- convenience: the loaded entry for a sheet key (nil when the art is not available)
function Sheet.get(key)
	local e = SpriteAtlas.get(key)
	if e and e.meta and e.meta.cuts then return e end
	return nil
end

return Sheet
