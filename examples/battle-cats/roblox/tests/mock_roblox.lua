-- Minimal Roblox API mock: enough to run the GUI client headlessly in Lua 5.1
-- and catch runtime errors (nil indexing, bad property names on our side, etc.).
local M = {}
math.clamp = math.clamp or function(x, a, b) if x < a then return a elseif x > b then return b end return x end

local function enumProxy(path)
	return setmetatable({ __enum = path }, {
		__index = function(t, k) local v = enumProxy(path .. "." .. k); rawset(t, k, v); return v end,
		__tostring = function() return path end,
	})
end
Enum = enumProxy("Enum")
Enum.RenderPriority.Camera.Value = 200

local function signal()
	local s = { handlers = {} }
	function s:Connect(fn)
		local h = { fn = fn, connected = true }
		table.insert(self.handlers, h)
		return { Disconnect = function() h.connected = false end }
	end
	function s:Fire(...)
		for _, h in ipairs(self.handlers) do if h.connected then h.fn(...) end end
	end
	return s
end
M.signal = signal

local function vtype(kind, fields) fields.__kind = kind; return fields end
UDim = { new = function(s, o) return vtype("UDim", { Scale = s, Offset = o }) end }
UDim2 = { new = function(xs, xo, ys, yo)
	assert(type(xs) == "number" and type(xo) == "number" and type(ys) == "number" and type(yo) == "number", "UDim2.new needs 4 numbers")
	return vtype("UDim2", { X = UDim.new(xs, xo), Y = UDim.new(ys, yo) })
end }
Vector2 = { new = function(x, y) return vtype("Vector2", { X = x or 0, Y = y or 0 }) end }
Vector2.zero = Vector2.new(0, 0)

-- Luau `buffer` library on plain Lua tables (0-based bytes)
buffer = {}
function buffer.create(n) local b = { __len = n }; return b end
function buffer.len(b) return b.__len end
function buffer.readu8(b, o) assert(o >= 0 and o < b.__len, "buffer read out of range"); return b[o] or 0 end
function buffer.writeu8(b, o, v) assert(o >= 0 and o < b.__len, "buffer write out of range"); b[o] = v % 256 end
function buffer.readu16(b, o) return buffer.readu8(b, o) + 256 * buffer.readu8(b, o + 1) end
function buffer.readu32(b, o)
	return buffer.readu8(b, o) + 256 * buffer.readu8(b, o + 1) + 65536 * buffer.readu8(b, o + 2) + 16777216 * buffer.readu8(b, o + 3)
end
function buffer.writeu32(b, o, v)
	for i = 0, 3 do buffer.writeu8(b, o + i, math.floor(v / 256 ^ i) % 256) end
end
function buffer.fromstring(s)
	local b = buffer.create(#s)
	for i = 1, #s do b[i - 1] = string.byte(s, i) end
	return b
end
function buffer.tostring(b)
	local t = {}
	for i = 0, b.__len - 1 do t[#t + 1] = string.char(b[i] or 0) end
	return table.concat(t)
end
function buffer.tohex(b)
	local t = {}
	for i = 0, b.__len - 1 do t[#t + 1] = string.format("%02x", b[i] or 0) end
	return table.concat(t)
end
function buffer.fromhex(h)
	local b = buffer.create(#h / 2)
	for i = 0, b.__len - 1 do b[i] = tonumber(string.sub(h, 2 * i + 1, 2 * i + 2), 16) end
	return b
end

-- Content datatype
Content = { fromObject = function(o) return vtype("Content", { Object = o }) end }
M.editables = {}
warn = function(...) M.warnings = (M.warnings or 0) + 1; M.lastWarning = table.concat({ ... }, " ") end
Vector3 = { new = function(x, y, z) return vtype("Vector3", { X = x, Y = y, Z = z }) end }
Color3 = {
	new = function(r, g, b) return vtype("Color3", { R = r, G = g, B = b }) end,
	fromRGB = function(r, g, b)
		assert(r and g and b, "fromRGB needs 3 numbers")
		return vtype("Color3", { R = r / 255, G = g / 255, B = b / 255 })
	end,
}
ColorSequence = { new = function(a, b) return vtype("ColorSequence", { a, b }) end }
CFrame = {
	new = function(x, y, z) return setmetatable(vtype("CFrame", { Position = Vector3.new(x, y, z) }), M.cfmeta) end,
	lookAt = function(a, b) return setmetatable(vtype("CFrame", { Position = a }), M.cfmeta) end,
}
M.cfmeta = { __mul = function(a, b) return a end }

local GUI_CLASSES = { Frame = true, TextLabel = true, TextButton = true, TextBox = true, ImageLabel = true, ImageButton = true, ScrollingFrame = true }
M.instances = 0
M.alive = 0

local Inst = {}
local function isA(self, cls)
	if cls == "GuiObject" then return GUI_CLASSES[self.ClassName] == true end
	if cls == "Instance" then return true end
	return self.ClassName == cls
end

function M.newInstance(className)
	local self = { __props = { ClassName = className, Name = className }, __children = {}, __parent = nil }
	M.instances = M.instances + 1
	M.alive = M.alive + 1
	self.__props.Activated = signal()
	self.__props.MouseButton1Click = signal()
	self.__props.MouseEnter = signal()
	self.__props.MouseLeave = signal()
	self.__props.MouseButton1Down = signal()
	self.__props.MouseButton1Up = signal()
	self.__props.__attrs = {}
	self.__props.SetAttribute = function(s, k, v) rawget(s, "__props").__attrs[k] = v end
	self.__props.GetAttribute = function(s, k) return rawget(s, "__props").__attrs[k] end
	self.__props.__changed = {}
	if className == "TextBox" then self.__props.Text = "" end
	if className == "RemoteEvent" then
		-- delivered through the task queue (asynchronous, like the network)
		self.__props.OnServerEvent = signal()
		self.__props.OnClientEvent = signal()
		self.__props.FireServer = function(s, ...)
			local args = { ... }
			task.defer(function() s.OnServerEvent:Fire(M.Players.LocalPlayer, unpack(args)) end)
		end
		self.__props.FireClient = function(s, player, ...)
			local args = { ... }
			if player == M.Players.LocalPlayer then
				task.defer(function() s.OnClientEvent:Fire(unpack(args)) end)
			elseif rawget(player, "__inbox") then
				table.insert(rawget(player, "__inbox"), args)
			end
		end
	end
	self.__props.AbsoluteSize = Vector2.new(1000, 600)
	self.__props.AbsolutePosition = Vector2.new(0, 0)
	local d = { Rotation = 0, ZIndex = 1, LayoutOrder = 0, Visible = true, BackgroundTransparency = 0,
		BackgroundColor3 = Color3.new(0.6, 0.6, 0.6), Position = UDim2.new(0, 0, 0, 0), Size = UDim2.new(0, 0, 0, 0) }
	if GUI_CLASSES[className] then for k, v in pairs(d) do self.__props[k] = v end end
	return setmetatable(self, Inst)
end

Inst.__index = function(self, k)
	local p = rawget(self, "__props")
	if k == "Parent" then return rawget(self, "__parent") end
	if p[k] ~= nil then return p[k] end
	if k == "IsA" then return isA end
	if k == "GetChildren" then return function(s) local t = {}; for _, c in ipairs(s.__children) do t[#t + 1] = c end; return t end end
	if k == "FindFirstChild" then return function(s, n) for _, c in ipairs(s.__children) do if c.Name == n then return c end end end end
	if k == "WaitForChild" then return function(s, n, timeout)
		for _, c in ipairs(s.__children) do if c.Name == n then return c end end
		if timeout then return nil end
		error("WaitForChild would hang: " .. tostring(n) .. " in " .. s.Name)
	end end
	if k == "Destroy" then return function(s)
		if rawget(s, "__destroyed") then return end
		rawset(s, "__destroyed", true)
		rawset(s, "__pixels", nil)   -- a destroyed EditableImage frees its pixels (as in Roblox)
		M.alive = M.alive - 1
		for _, c in ipairs(s:GetChildren()) do c:Destroy() end
		s.Parent = nil
	end end
	if k == "GetPropertyChangedSignal" then return function(s, prop)
		local ch = p.__changed
		ch[prop] = ch[prop] or signal()
		return ch[prop]
	end end
	if k == "CFrame" then return CFrame.new(0, 0, 0) end
	if k == "InvokeServer" and p.ClassName == "RemoteFunction" then
		return function(s, ...) return p.OnServerInvoke(M.Players.LocalPlayer, ...) end
	end
	if k == "Position" and (p.ClassName == "Part") then return Vector3.new(0, 0, 0) end
	for _, c in ipairs(rawget(self, "__children")) do if c.Name == k then return c end end
	error("mock: unknown member '" .. tostring(k) .. "' of " .. p.ClassName, 2)
end

Inst.__newindex = function(self, k, v)
	if rawget(self, "__destroyed") and k ~= "Parent" then error("set " .. k .. " on destroyed " .. self.ClassName, 2) end
	if k == "Parent" then
		local old = rawget(self, "__parent")
		if old then
			for i, c in ipairs(old.__children) do if c == self then table.remove(old.__children, i); break end end
		end
		if v ~= nil then
			if rawget(v, "__destroyed") then error("parent to destroyed instance", 2) end
			table.insert(v.__children, self)
		end
		rawset(self, "__parent", v)
		return
	end
	if k == "Text" and type(v) ~= "string" then error("Text must be a string, got " .. type(v), 2) end
	if (k == "Size" or k == "Position") and type(v) == "table" and v.__kind ~= "UDim2" and v.__kind ~= "Vector3" then
		error(k .. " must be UDim2", 2)
	end
	local p = rawget(self, "__props")
	local old = p[k]
	p[k] = v
	if p.__changed[k] and old ~= v then p.__changed[k]:Fire() end
end

Instance = { new = function(cls, parent)
	local i = M.newInstance(cls)
	if parent then i.Parent = parent end
	return i
end }

-- Services
local services = {}
local function service(name)
	if not services[name] then
		local s = M.newInstance(name)
		s.Name = name
		services[name] = s
	end
	return services[name]
end
M.service = service

local Players = service("Players")
local lp = M.newInstance("Player")
lp.Name = "Tester"
rawget(lp, "__props").DisplayName = "Tester"
rawget(lp, "__props").UserId = 1001
local pg = M.newInstance("PlayerGui")
pg.Name = "PlayerGui"
pg.Parent = lp
rawget(Players, "__props").LocalPlayer = lp
lp.Parent = Players

local RunService = service("RunService")
rawget(RunService, "__props").RenderStepped = signal()
rawget(RunService, "__props").Heartbeat = signal()
rawget(Players, "__props").PlayerRemoving = signal()
rawget(Players, "__props").GetPlayers = function(self)
	local t = {}
	for _, c in ipairs(rawget(self, "__children")) do if rawget(c, "__props").ClassName == "Player" then t[#t + 1] = c end end
	return t
end
rawget(RunService, "__props").BindToRenderStep = function() end
-- tweens finish at once (layout tests only care about where things end up)
TweenInfo = { new = function(...) return { ... } end }
rawget(service("TweenService"), "__props").Create = function(_, inst, info, props)
	local tw = { Completed = signal() }
	function tw:Play() for k, v in pairs(props) do inst[k] = v end; self.Completed:Fire(Enum.PlaybackState.Completed) end
	function tw:Cancel() end
	return tw
end
M.tweens = 0
local UIS = service("UserInputService")
rawget(UIS, "__props").InputBegan = signal()
rawget(UIS, "__props").InputChanged = signal()
rawget(UIS, "__props").InputEnded = signal()
rawget(service("StarterGui"), "__props").SetCoreGuiEnabled = function() end

workspace = M.newInstance("Workspace")
rawget(workspace, "__props").CurrentCamera = M.newInstance("Camera")
game = { GetService = function(_, n) return service(n) end }

-- EncodingService: base64 + zstd are done by the host (Python) via hex strings
local enc = service("EncodingService")
rawget(enc, "__props").Base64Decode = function(_, b) return buffer.fromhex(M.host.b64decode(buffer.tohex(b))) end
rawget(enc, "__props").DecompressBuffer = function(_, b, algo)
	assert(tostring(algo) == "Enum.CompressionAlgorithm.Zstd", "unexpected algorithm " .. tostring(algo))
	return buffer.fromhex(M.host.zstd(buffer.tohex(b)))
end
-- AssetService:CreateEditableImage
rawget(service("AssetService"), "__props").CreateEditableImage = function(_, opts)
	if M.disableEditable then error("EditableImage APIs are not enabled") end
	local img = M.newInstance("EditableImage")
	rawget(img, "__props").Size = opts.Size
	rawget(img, "__props").WritePixelsBuffer = function(s, pos, size, buf)
		assert(size.X * size.Y * 4 == buffer.len(buf), "pixel buffer size mismatch")
		rawset(s, "__pixels", buf)
	end
	M.editables[#M.editables + 1] = img
	return img
end

-- task scheduler
M.queue = {}
task = {
	defer = function(fn, ...) table.insert(M.queue, { t = 0, fn = fn, args = { ... } }) end,
	delay = function(t, fn, ...) table.insert(M.queue, { t = t, fn = fn, args = { ... } }) end,
	wait = function() return 0 end,
	spawn = function(fn, ...) fn(...) end,
}
function M.runTasks(dt)
	local q = M.queue
	M.queue = {}
	for _, j in ipairs(q) do
		j.t = j.t - (dt or 0)
		if j.t <= 0 then j.fn(unpack(j.args)) else table.insert(M.queue, j) end
	end
end

-- Find GUI objects by text (buttons) for simulated clicks
function M.findAll(root, pred, out)
	out = out or {}
	for _, c in ipairs(root.__children) do
		if pred(c) then out[#out + 1] = c end
		M.findAll(c, pred, out)
	end
	return out
end
function M.textOf(inst)
	local p = rawget(inst, "__props")
	if p.Text and p.Text ~= "" then return p.Text end
	local parts = {}
	for _, c in ipairs(inst.__children) do
		local cp = rawget(c, "__props")
		if cp.ClassName == "TextLabel" and cp.Text and cp.Text ~= "" then parts[#parts + 1] = cp.Text end
	end
	return table.concat(parts, " | ")
end
function M.buttons(root, text)
	return M.findAll(root, function(c)
		return c.ClassName == "TextButton" and (text == nil or string.find(M.textOf(c), text, 1, true) ~= nil)
	end)
end
function M.click(btn)
	if btn == nil then error(debug.traceback("M.click: no such button"), 2) end
	btn.Activated:Fire()
end

M.Players = Players
M.PlayerGui = pg
M.RunService = RunService
M.UIS = UIS
return M
