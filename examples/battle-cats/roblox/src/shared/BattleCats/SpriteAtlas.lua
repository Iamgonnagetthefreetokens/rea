--[[
Client-side sprite atlases.

Every unit/enemy/castle has one atlas image holding a few frames of its real
animations (walk x4, idle, attack x4, knockback). The pixels ship inside the
game (server SpriteData modules) as zstd-compressed, palette-indexed data in
base64. Here we fetch them, decode them with EncodingService and paint them
onto an EditableImage, so the original art appears with no uploads at all.

If an atlas was uploaded as a normal image instead, put its id in
Assets.Atlases[key] = "rbxassetid://..." and that image is used directly.

Text encoding: base85 (strings starting with "~", see bc_roblox_sprites.b85) or base64.
Atlas payload: u16 width, u16 height (little endian), u8 N, (N + 1) x RGBA
palette (entry 0 = transparent), then width * height u8 palette indices.

Keys: "c<catId>_<form>" (form 1-based), "e<enemyId>" = skeletal models (see Anim.lua);
"k<castle>" ("kcat" = cat base), "b<bg>", "i<catId>_<form>" (deploy icon) = plain images.
Entry returned by get(): { meta = layout | nil, model = Anim model | nil, content = Content | nil,
  image = "rbxassetid" | nil, w, h = sheet size, mirror = "x" | "y" | nil }
  meta = { cw, ch, cols, w, h, ax, ay, mw, mh, walk = {...}, idle, attack = {...}, kb, walkLen, atkLen }
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Anim = require(script.Parent.Anim)

local SpriteAtlas = {}

SpriteAtlas.MAX_CACHED = 160   -- a battle uses ~90 entries (units, icons, castles, effects, interface)
local BATCH = 6

local cache = {}       -- key -> entry
local order = {}       -- LRU of keys
local missing = {}     -- key -> true (server has no art for it)
local failedAt = {}    -- key -> os.clock() of a failed decode (out of image memory): retried after a while
local pending = {}     -- key -> true while a background request is running
-- v10: art that is on screen is never thrown out of the cache (that left blank units):
local held = {}        -- key -> how many units on the field use it (Sprites.create / Sprites.release)
local pinned = {}      -- key -> true: the current battle's own art (castles, icons, interface)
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
	SpriteAtlas.trim(SpriteAtlas.MAX_CACHED)
end

local function evict(i)
	local old = table.remove(order, i)
	local e = cache[old]
	cache[old] = nil
	if e and e.editable then pcall(function() e.editable:Destroy() end) end
	if e and e.flipEditable then pcall(function() e.flipEditable:Destroy() end) end
end

-- drop the oldest entries until at most `limit` are cached, skipping art that is in use
function SpriteAtlas.trim(limit)
	local i = 1
	-- (the newest 24 are never dropped: a unit waiting for its art must get to see it)
	while #order > limit and i <= #order - 24 do
		local k = order[i]
		if (held[k] or 0) > 0 or pinned[k] then i = i + 1 else evict(i) end
	end
end

function SpriteAtlas.hold(key) if key then held[key] = (held[key] or 0) + 1 end end
function SpriteAtlas.release(key)
	if key and held[key] then held[key] = held[key] - 1; if held[key] <= 0 then held[key] = nil end end
end
function SpriteAtlas.pin(keys) for _, k in ipairs(keys or {}) do pinned[k] = true end end
-- a new battle / screen: nothing on screen any more
function SpriteAtlas.newScene() held, pinned = {}, {} end
function SpriteAtlas.isMissing(key) return missing[key] == true end
function SpriteAtlas.forget(key)   -- (tests) as if this art had never been loaded
	for i, k in ipairs(order) do if k == key then evict(i); break end end
	missing[key], failedAt[key] = nil, nil
end

-- start loading art in the background (no waiting); a unit drawn as a placeholder picks it up when it arrives
function SpriteAtlas.request(keys)
	if type(keys) == "string" then keys = { keys } end
	local need = {}
	for _, k in ipairs(keys) do
		if not cache[k] and not missing[k] and not pending[k] then need[#need + 1] = k end
	end
	if #need == 0 then return end
	for _, k in ipairs(need) do pending[k] = true end
	task.spawn(function()
		pcall(SpriteAtlas.load, need)
		for _, k in ipairs(need) do pending[k] = nil end
	end)
end

-- base85 alphabet: ASCII 33..126 without  "  \  ]  (first 85 of them)
local B85 = {}
do
	local v = 0
	for c = 33, 126 do
		if c ~= 34 and c ~= 92 and c ~= 93 and v < 85 then B85[c] = v; v = v + 1 end
	end
end

-- Embedded text -> buffer of the compressed bytes
function SpriteAtlas.unpack(s)
	if string.byte(s, 1) ~= 126 then
		return game:GetService("EncodingService"):Base64Decode(buffer.fromstring(s))
	end
	local n = #s - 1
	local full = math.floor(n / 5)
	local rem = n - full * 5
	local out = buffer.create(full * 4 + ((rem > 0) and (rem - 1) or 0))
	local byte, writeu32, writeu8 = string.byte, buffer.writeu32, buffer.writeu8
	local p = 2
	for g = 0, full - 1 do
		local a, b, c, d, e = byte(s, p, p + 4)
		writeu32(out, g * 4, B85[a] + 85 * (B85[b] + 85 * (B85[c] + 85 * (B85[d] + 85 * B85[e]))))
		p = p + 5
	end
	if rem > 0 then
		local v, m = 0, 1
		for i = 0, rem - 1 do
			v = v + B85[byte(s, p + i)] * m
			m = m * 85
		end
		for i = 0, rem - 2 do
			writeu8(out, full * 4 + i, v % 256)
			v = math.floor(v / 256)
		end
	end
	return out
end

-- Decode an atlas payload. mirror = nil | "x" (mirrored copy to the right) | "y" (mirrored copy below)
-- | "f" (only the mirrored image)
-- Returns (width, height, RGBA buffer of the full output image, outW, outH)
function SpriteAtlas.decode(b64, mirror)
	local EncodingService = game:GetService("EncodingService")
	local raw = EncodingService:DecompressBuffer(SpriteAtlas.unpack(b64), Enum.CompressionAlgorithm.Zstd)
	local w = buffer.readu16(raw, 0)
	local h = buffer.readu16(raw, 2)
	local n = buffer.readu8(raw, 4)
	local pal = {}
	for i = 0, n do
		pal[i] = buffer.readu32(raw, 5 + i * 4)
	end
	local off = 5 + (n + 1) * 4
	local W, H = w, h
	if mirror == "x" then W = 2 * w elseif mirror == "y" then H = 2 * h end
	local px = buffer.create(W * H * 4)
	local readu8, writeu32 = buffer.readu8, buffer.writeu32
	for y = 0, h - 1 do
		local src = off + y * w
		local dst = y * W
		for x = 0, w - 1 do
			local c = readu8(raw, src + x)
			if c ~= 0 then
				local v = pal[c]
				if mirror == "f" then
					writeu32(px, (dst + w - 1 - x) * 4, v)
				else
					writeu32(px, (dst + x) * 4, v)
				end
				if mirror == "x" then
					writeu32(px, (dst + W - 1 - x) * 4, v)
				elseif mirror == "y" then
					writeu32(px, ((y + h) * W + w - 1 - x) * 4, v)
				end
			end
		end
	end
	return w, h, px, W, H
end

local function paint(b64, mirror)
	local AssetService = game:GetService("AssetService")
	local w, h, px, W, H = SpriteAtlas.decode(b64, mirror)
	local size = Vector2.new(W, H)
	local img = AssetService:CreateEditableImage({ Size = size })
	if not img then error("EditableImage memory budget exceeded") end
	img:WritePixelsBuffer(Vector2.zero, size, px)
	return img, Content.fromObject(img), w, h
end

-- Where the mirrored copy of a model sheet goes (EditableImage is limited to 1024 x 1024)
function SpriteAtlas.mirrorFor(entry)
	local m = entry.model
	local w, h = m.sw or 1024, m.sh or 1024
	if 2 * w <= 1024 then return "x" end
	if 2 * h <= 1024 then return "y" end
	return nil
end

-- Binary model numbers (bc_roblox_sprites.model_binary): zigzag varints in 5 streams
local function decodeBinaryModel(raw)
	local readu8 = buffer.readu8
	local pos = 1
	local function varintAt(p)
		local v, mul = 0, 1
		while true do
			local b = readu8(raw, p)
			p = p + 1
			if b < 128 then v = v + b * mul; break end
			v = v + (b - 128) * mul
			mul = mul * 128
		end
		if v % 2 == 1 then return -(v + 1) / 2, p end
		return v / 2, p
	end
	local lens = {}
	for i = 1, 5 do lens[i], pos = varintAt(pos) end
	local cur = { pos }
	for i = 2, 5 do cur[i] = cur[i - 1] + lens[i - 1] end
	local function nextOf(s)
		local v
		v, cur[s] = varintAt(cur[s])
		return v
	end
	local function main() return nextOf(1) end
	local nsec = main()
	local secs = {}
	-- cuts, column by column (delta-coded)
	local n, cs = main(), main()
	local c = {}
	local rows = n / cs
	for col = 1, cs do
		local prev = 0
		for r = 0, rows - 1 do
			prev = prev + main()
			c[r * cs + col] = prev
		end
	end
	secs[1] = c
	-- parts, 13 columns
	n = main()
	local pp = {}
	rows = n / 13
	for col = 1, 13 do
		for r = 0, rows - 1 do pp[r * 13 + col] = main() end
	end
	secs[2] = pp
	for k = 3, 5 do
		n = main()
		local t = {}
		for i = 1, n do t[i] = main() end
		secs[k] = t
	end
	for k = 6, nsec do
		n = main()
		local a = {}
		if n > 0 then
			a[1] = main()
			while #a < n do
				local ln = main()
				a[#a + 1] = ln
				local hdr = {}
				for i = 1, 7 do hdr[i] = main(); a[#a + 1] = hdr[i] end
				local pf, pv = 0, 0
				for _ = 1, hdr[7] do
					pf = pf + nextOf(2)
					pv = pv + nextOf(3)
					a[#a + 1] = pf
					a[#a + 1] = pv
					a[#a + 1] = nextOf(4)
					a[#a + 1] = nextOf(5)
				end
			end
		end
		secs[k] = a
	end
	return secs
end

-- Unpack a model's animation data (md = zstd + base85 of the binary numbers, or of the older
-- text form: ";"-separated sections of ","-separated numbers)
function SpriteAtlas.decodeModel(md)
	local EncodingService = game:GetService("EncodingService")
	local raw = EncodingService:DecompressBuffer(SpriteAtlas.unpack(md), Enum.CompressionAlgorithm.Zstd)
	if buffer.len(raw) > 0 and buffer.readu8(raw, 0) == 0xB1 then
		local secs = decodeBinaryModel(raw)
		local cf = secs[4]
		local model = { c = secs[1], p = secs[2], i = secs[3], cf = (#cf > 0) and cf or false,
			sw = secs[5][1], sh = secs[5][2], cs = secs[5][3] or 6, a = {} }
		for k = 6, #secs do model.a[#model.a + 1] = secs[k] end
		return model
	end
	local text = buffer.tostring(raw)
	local secs = {}
	for sec in string.gmatch(text .. ";", "([^;]*);") do
		local t = {}
		for n in string.gmatch(sec, "[^,]+") do t[#t + 1] = tonumber(n) end
		secs[#secs + 1] = t
	end
	local cf = secs[4]
	local model = { c = secs[1], p = secs[2], i = secs[3], cf = (#cf > 0) and cf or false,
		sw = secs[5][1], sh = secs[5][2], cs = secs[5][3] or 6, a = {} }
	for k = 6, #secs do model.a[#model.a + 1] = secs[k] end
	return model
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
	local now = os.clock()
	for _, key in ipairs(keys) do
		if not cache[key] and not missing[key] and not (failedAt[key] and now - failedAt[key] < 8) then need[#need + 1] = key end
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
				if entry.md and not entry.model then
					local okModel, model = pcall(SpriteAtlas.decodeModel, entry.md)
					if okModel then entry.model = model else warn("[BattleCats] bad model data for " .. key .. ": " .. tostring(model)) end
				end
				local uploaded = assetsTable and assetsTable.Atlases and assetsTable.Atlases[key]
				if uploaded and not entry.model then
					cache[key] = { meta = entry.m, image = uploaded }
					touch(key)
				else
					-- skeletal models keep a mirrored copy of the sheet for flipped parts when it fits
					local function tryPaint()
						return pcall(function()
							return paint(entry.d, entry.model and SpriteAtlas.mirrorFor(entry) or nil)
						end)
					end
					local okPaint, img, content, w, h = tryPaint()
					if not okPaint and #order > 20 then
						-- probably out of image memory: free art nobody is looking at, then try once more
						SpriteAtlas.trim(math.floor(#order / 2))
						okPaint, img, content, w, h = tryPaint()
					end
					if okPaint then
						local e = { meta = entry.m, content = content, editable = img, w = w, h = h }
						if entry.model then
							e.model = Anim.prepare(entry.model)
							e.mirror = SpriteAtlas.mirrorFor(entry)
							if not e.mirror then
								-- sheet too big for a side-by-side copy: a second, mirrored image for flipped parts
								local okFlip, fimg, fcontent = pcall(paint, entry.d, "f")
								if okFlip then e.flipEditable, e.flipContent = fimg, fcontent end
							end
						end
						cache[key] = e
						SpriteAtlas.decoded = SpriteAtlas.decoded + 1
						SpriteAtlas.status = "ok"
						touch(key)
					else
						-- EditableImage disabled (published game without the setting) or out of memory:
						-- try again later instead of giving up on this art for good
						SpriteAtlas.status = "no-editable: " .. tostring(img)
						if #order > 20 then failedAt[key] = os.clock() else missing[key] = true end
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
