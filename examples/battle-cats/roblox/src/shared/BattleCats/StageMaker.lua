--[[
Stage Maker (v11): your own stages, saved on your profile (up to Progression.CUSTOM_MAX).

A custom stage (what the profile stores, checked by Progression.cleanStage on the server):
  { n = name, bg = background, castle = "ec000", hp = enemy base HP, len = stage length,
    lim = most enemies on the field at once (0 = no limit),
    en = { { enemyId, strength %, first (s), every (s), count (0 = endless), boss }, ... up to 10 } }

  StageMaker.new()                 -> a starter stage
  StageMaker.toStage(c)            -> the battle stage Battle.new plays (same format as the story's)
  StageMaker.encode(c) / decode(s) -> a share code ("BCS1:...") other players can paste in
]]
local StageMaker = {}

StageMaker.HP = { 1000, 5000, 10000, 30000, 60000, 100000, 300000, 1000000, 5000000 }
StageMaker.LEN = { 2400, 3000, 3600, 4200, 5000, 6000 }
StageMaker.LIM = { 5, 10, 20, 30, 50, 0 }
StageMaker.MAG = { 50, 100, 150, 200, 300, 500, 1000, 2000, 5000, 10000 }
StageMaker.FIRST = { 0, 5, 10, 20, 30, 60, 90, 120, 180, 300 }
StageMaker.EVERY = { 2, 4, 6, 10, 15, 20, 30, 45, 60, 120 }
StageMaker.COUNT = { 1, 2, 3, 5, 10, 20, 0 }
StageMaker.MAX_ENEMIES = 10
StageMaker.PREFIX = "BCS1:"

function StageMaker.new()
	return { n = "My Stage", bg = 0, castle = "ec000", hp = 60000, len = 3600, lim = 20,
		en = { { 0, 100, 0, 6, 0, false } } }
end

function StageMaker.copy(c)
	local out = { n = c.n, bg = c.bg, castle = c.castle, hp = c.hp, len = c.len, lim = c.lim, en = {} }
	for i, e in ipairs(c.en or {}) do out.en[i] = { e[1], e[2], e[3], e[4], e[5], e[6] } end
	return out
end

-- the next value of a preset list after `v` (wraps)
function StageMaker.cycle(list, v, dir)
	dir = dir or 1
	local idx = nil
	for i, x in ipairs(list) do if x == v then idx = i end end
	if not idx then
		-- not a preset: the nearest one
		idx = 1
		for i, x in ipairs(list) do if x <= v then idx = i end end
	end
	return list[((idx - 1 + dir) % #list) + 1]
end

local FPS = 30
function StageMaker.toStage(c, Config)
	local scale = (Config and Config.STAGE_TIME_SCALE) or 2
	local function t(sec) return math.floor(sec * FPS / scale) end
	local e = {}
	for _, x in ipairs(c.en or {}) do
		local every = t(x[4])
		-- { enemy, count, first, min gap, max gap, trigger (100 = from the start), boss, strength, layers }
		e[#e + 1] = { x[1], x[5], t(x[3]), every, every, 100, x[6] and 1 or 0, x[2], 0, 9 }
	end
	return { name = c.n, width = c.len, baseHp = c.hp, maxEnemies = (c.lim and c.lim > 0) and c.lim or 99,
		bg = c.bg, castle = c.castle, xp = 0, e = e, custom = true }
end

---------------------------------------------------------------- share codes
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function b36(n)
	n = math.max(0, math.floor(n))
	if n == 0 then return "0" end
	local s = ""
	while n > 0 do
		local d = n % 36
		s = DIGITS:sub(d + 1, d + 1) .. s
		n = math.floor(n / 36)
	end
	return s
end
local function un36(s) return tonumber(s, 36) end

-- name (letters, digits, spaces) ~ bg.castle.hp.len.lim ~ id.mag.first.every.count.boss ~ ...
function StageMaker.encode(c)
	local name = (c.n or "Stage"):gsub("[^%w ]", ""):gsub(" ", "_"):sub(1, 24)
	local parts = { name, table.concat({ b36(c.bg or 0), c.castle or "ec000", b36(c.hp or 60000), b36(c.len or 3600), b36(c.lim or 20) }, ".") }
	for _, e in ipairs(c.en or {}) do
		parts[#parts + 1] = table.concat({ b36(e[1]), b36(e[2]), b36(e[3]), b36(e[4]), b36(e[5]), e[6] and "1" or "0" }, ".")
	end
	return StageMaker.PREFIX .. table.concat(parts, "~")
end

function StageMaker.decode(s)
	if type(s) ~= "string" then return nil end
	s = s:gsub("%s", "")
	if s:sub(1, #StageMaker.PREFIX) ~= StageMaker.PREFIX then return nil end
	s = s:sub(#StageMaker.PREFIX + 1)
	local parts = {}
	for p in (s .. "~"):gmatch("([^~]*)~") do parts[#parts + 1] = p end
	if #parts < 2 then return nil end
	local c = { n = parts[1]:gsub("_", " "), en = {} }
	local h = {}
	for x in parts[2]:gmatch("[^%.]+") do h[#h + 1] = x end
	if #h ~= 5 then return nil end
	c.bg, c.castle, c.hp, c.len, c.lim = un36(h[1]), h[2], un36(h[3]), un36(h[4]), un36(h[5])
	if not (c.bg and c.hp and c.len and c.lim) then return nil end
	for i = 3, math.min(#parts, 2 + StageMaker.MAX_ENEMIES) do
		local f = {}
		for x in parts[i]:gmatch("[^%.]+") do f[#f + 1] = x end
		if #f ~= 6 then return nil end
		local id, mag, first, every, count = un36(f[1]), un36(f[2]), un36(f[3]), un36(f[4]), un36(f[5])
		if not (id and mag and first and every and count) then return nil end
		c.en[#c.en + 1] = { id, mag, first, every, count, f[6] == "1" }
	end
	return c
end

return StageMaker
