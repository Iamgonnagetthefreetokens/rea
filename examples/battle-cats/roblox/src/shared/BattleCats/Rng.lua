--[[
Random numbers (v11). Pure Lua, works the same in Roblox (Luau) and in the tests (Lua 5.1).

  local r = Rng.new(seed)     -- deterministic: the same seed gives the same numbers everywhere
  r(a, b)                     -- an integer in [a, b] (like math.random(a, b))
  local f = Rng.fresh()       -- a fresh, unpredictable generator (Roblox's Random.new() when there is one)
  Rng.seed()                  -- a new random 31-bit seed
  Rng.derive(seed, salt)      -- a well mixed seed for a sub-stream ("cat side", "enemy side", ...)

Why: before v11 every seeded stream was a bare Park-Miller generator started at seeds like
seed * 11 + 1 and seed * 13 + 2. Its first outputs for nearby seeds are strongly related, so the
first rolls of a match (which banner, the first capsules) were far less random than they looked.
This generator is L'Ecuyer's combined LCG (period ~2.3e18) whose state is first scrambled from the
seed, and its first outputs are thrown away. All maths stays below 2^53, so it is exact with doubles.
]]
local Rng = {}

local M1, A1, Q1, R1 = 2147483563, 40014, 53668, 12211
local M2, A2, Q2, R2 = 2147483399, 40692, 52774, 3791

-- integer hash of any number into [1, m - 1] (a few rounds of multiply / fold)
local function mix(x, salt)
	x = math.floor(math.abs(tonumber(x) or 0)) % 4294967296
	salt = math.floor(math.abs(tonumber(salt) or 0)) % 4294967296
	local h = (x + salt * 2654435761 + 12345) % 4294967296
	for _ = 1, 4 do
		-- (h * 69069 + 1) mod 2^32 with an extra fold of the high part
		local hi = math.floor(h / 65536)
		local lo = h % 65536
		h = ((lo * 69069) + (hi * 69069 % 65536) * 65536 + 1) % 4294967296
		h = (h + math.floor(h / 8192) * 7) % 4294967296
	end
	return h
end

function Rng.derive(seed, salt)
	return mix(seed, salt) % 2147483646 + 1
end

local function step(s, m, a, q, r)
	local k = math.floor(s / q)
	s = a * (s - k * q) - k * r
	if s < 0 then s = s + m end
	return s
end

function Rng.new(seed)
	local s1 = mix(seed, 1) % (M1 - 1) + 1
	local s2 = mix(seed, 2) % (M2 - 1) + 1
	local function nextInt()
		s1 = step(s1, M1, A1, Q1, R1)
		s2 = step(s2, M2, A2, Q2, R2)
		local z = s1 - s2
		if z < 1 then z = z + (M1 - 1) end
		return z            -- 1 .. M1 - 1
	end
	for _ = 1, 8 do nextInt() end
	return function(a, b)
		if a == nil then return (nextInt() - 1) / (M1 - 1) end
		if b == nil then a, b = 1, a end
		a, b = math.floor(a), math.floor(b)
		if b <= a then return a end
		local n = b - a + 1
		-- two draws give ~62 bits; scale (not modulo) so every value is equally likely
		local u = ((nextInt() - 1) * (M1 - 1) + (nextInt() - 1)) / ((M1 - 1) * (M1 - 1))
		local v = a + math.floor(u * n)
		if v > b then v = b end
		return v
	end
end

local counter = 0
function Rng.seed()
	counter = counter + 1
	local ok, R = pcall(function() return Random end)
	if ok and R and R.new then
		local r = R.new()
		return r:NextInteger(1, 2147483646)
	end
	local t = (os and os.time and os.time()) or 0
	local c = (os and os.clock and math.floor(os.clock() * 1e6)) or 0
	return Rng.derive(math.random(1, 2147483646) + t + c, counter)
end

-- a fresh generator for things that should simply be random (capsules, rewards)
function Rng.fresh()
	local ok, R = pcall(function() return Random end)
	if ok and R and R.new then
		local r = R.new()
		return function(a, b)
			if a == nil then return r:NextNumber() end
			if b == nil then a, b = 1, a end
			a, b = math.floor(a), math.floor(b)
			if b <= a then return a end
			return r:NextInteger(a, b)
		end
	end
	return Rng.new(Rng.seed())
end

-- shuffle a list in place with a generator
function Rng.shuffle(list, r)
	for i = #list, 2, -1 do
		local j = r(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

return Rng
