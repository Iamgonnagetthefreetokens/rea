--[[
Client-side sprite atlases.

Every unit/enemy/castle has one atlas image holding a few frames of its real
animations (walk x4, idle, attack x4, knockback). The pixels ship inside the
game (server SpriteData modules) as zstd-compressed, palette-indexed data in
base64. Here we fetch them, decode them with EncodingService and paint them
onto an EditableImage, so the original art appears with no uploads at all.

If an atlas was uploaded as a normal image instead, put its id in
Assets.Atlases[key] = "rbxassetid://..." and that image is used directly.

Atlas payload: u16 width, u16 height (little endian), u8 N, (N + 1) x RGBA
palette (entry 0 = transparent), then width * height u8 palette indices.

Keys: "c<catId>_<form>" (form 1-based), "e<enemyId>", "k<castle>" ("kcat" = cat base).
Entry returned by get(): { meta = layout, content = Content | nil, image = "rbxassetid" | nil }
  meta = { cw, ch, cols, w, h, ax, ay, mw, mh, walk = {...}, idle, attack = {...}, kb, walkLen, atkLen }
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SpriteAtlas = {}

local MAX_CACHED = 64
local BATCH = 6

local cache = {}       -- key -> entry
local order = {}       -- LRU of keys
local missing = {}     -- key -> true (server has no art for it)
local assetsTable = nil

SpriteAtlas.status = "unknown"   -- "ok" | "no-server" | "no-editable" | error text
SpriteAtlas.decoded = 0

function SpriteAtlas.setAssets(assets)
	assetsTable = assets
end

local function touch(key)
	for i, k in ipairs(order) do
		if k == key then table.remove(order, i); break end
	end
	order[#order + 1] = key
	while #order > MAX_CACHED do
		local old = table.remove(order, 1)
		local e = cache[old]
		cache[old] = nil
		if e and e.editable then pcall(function() e.editable:Destroy() end) end
	end
end

-- Decode an atlas payload into (width, height, RGBA buffer)
function SpriteAtlas.decode(b64)
	local EncodingService = game:GetService("EncodingService")
	local comp = EncodingService:Base64Decode(buffer.fromstring(b64))
	local raw = EncodingService:DecompressBuffer(comp, Enum.CompressionAlgorithm.Zstd)
	local w = buffer.readu16(raw, 0)
	local h = buffer.readu16(raw, 2)
	local n = buffer.readu8(raw, 4)
	local pal = {}
	for i = 0, n do
		pal[i] = buffer.readu32(raw, 5 + i * 4)
	end
	local off = 5 + (n + 1) * 4
	local count = w * h
	local px = buffer.create(count * 4)
	local readu8, writeu32 = buffer.readu8, buffer.writeu32
	for i = 0, count - 1 do
		local c = readu8(raw, off + i)
		if c ~= 0 then writeu32(px, i * 4, pal[c]) end
	end
	return w, h, px
end

local function paint(meta, b64)
	local AssetService = game:GetService("AssetService")
	local w, h, px = SpriteAtlas.decode(b64)
	local size = Vector2.new(w, h)
	local img = AssetService:CreateEditableImage({ Size = size })
	img:WritePixelsBuffer(Vector2.zero, size, px)
	return img, Content.fromObject(img)
end

local function remote()
	-- the server creates this when it starts; give it a few seconds
	return ReplicatedStorage:FindFirstChild("BattleCatsSprites") or ReplicatedStorage:WaitForChild("BattleCatsSprites", 8)
end

-- Returns the cached entry or nil
function SpriteAtlas.get(key)
	local e = cache[key]
	if e then touch(key) end
	return e
end

-- Fetch + decode the given keys (yields). progress(done, total) is optional.
function SpriteAtlas.load(keys, progress)
	local need = {}
	for _, key in ipairs(keys) do
		if not cache[key] and not missing[key] then need[#need + 1] = key end
	end
	local total, done = #need, 0
	if progress then progress(0, total) end
	if total == 0 then return end
	local rf = remote()
	if not rf then
		SpriteAtlas.status = "no-server"
		return
	end
	for i = 1, total, BATCH do
		local batch = {}
		for j = i, math.min(total, i + BATCH - 1) do batch[#batch + 1] = need[j] end
		local ok, result = pcall(function() return rf:InvokeServer(batch) end)
		if not ok then
			SpriteAtlas.status = tostring(result)
			return
		end
		for _, key in ipairs(batch) do
			local entry = result[key]
			if not entry then
				missing[key] = true
			else
				local uploaded = assetsTable and assetsTable.Atlases and assetsTable.Atlases[key]
				if uploaded then
					cache[key] = { meta = entry.m, image = uploaded }
					touch(key)
				else
					local okPaint, img, content = pcall(paint, entry.m, entry.d)
					if okPaint then
						cache[key] = { meta = entry.m, content = content, editable = img }
						SpriteAtlas.decoded = SpriteAtlas.decoded + 1
						SpriteAtlas.status = "ok"
						touch(key)
					else
						-- EditableImage disabled (published game without the setting) or out of memory
						SpriteAtlas.status = "no-editable: " .. tostring(img)
						missing[key] = true
					end
				end
			end
			done = done + 1
			if progress then progress(done, total) end
		end
	end
end

-- Point an ImageLabel at an atlas (sets ImageContent or Image)
function SpriteAtlas.apply(label, entry)
	if entry.content then
		label.ImageContent = entry.content
	else
		label.Image = entry.image
	end
	label.ImageRectSize = Vector2.new(entry.meta.cw, entry.meta.ch)
end

-- Show cell `index` (0-based) of the atlas on the label
function SpriteAtlas.setCell(label, meta, index)
	local col = index % meta.cols
	local row = math.floor(index / meta.cols)
	label.ImageRectOffset = Vector2.new(col * meta.cw, row * meta.ch)
end

-- Which cell to show for a battle unit right now
function SpriteAtlas.cellFor(meta, u, frame)
	local s = u.state
	if s == "attack" then
		local n = #meta.attack
		local p = math.min(0.999, math.max(0, u.t / math.max(1, u.animEnd or 1)))
		return meta.attack[math.floor(p * n) + 1]
	elseif s == "move" then
		local n = #meta.walk
		local len = math.max(4, meta.walkLen or 16)
		return meta.walk[math.floor((frame + u.id * 3) * n / len) % n + 1]
	elseif s == "kb" or s == "dead" then
		return meta.kb
	end
	return meta.idle
end

return SpriteAtlas
