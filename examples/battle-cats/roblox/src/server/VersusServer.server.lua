--[[
Cat vs Cat multiplayer server.

Players press "Find Opponent"; the first two waiting players are matched. The server runs the
real battle (authoritative: it decides who wins), stamps every button press with the frame it
happens on and sends the presses to both players, whose games replay the same battle frame by
frame (see Versus.lua). Leaving a match counts as giving up.

Messages on ReplicatedStorage.BattleCatsVersus (RemoteEvent):
  client -> server  "queue", lineup, modeKey, { ranked = bool, room = "1234" } (team modes ignore the lineup: the server
                    uses the player's team) | "cancel" | "ready" | "input", action, slot | "leave" | "status"
  server -> client  "queued", waiting | "start", info | "tick", frame, inputs | "end", result, reason, { eloDelta, elo }
                    | "status", { modeKey = waiting, ranked = waiting }, playersInServer

v10: ranked matches (Classic, your team, matched by the nearest rating; the result moves both ratings and
leaving counts as a loss) and private rooms (two players who type the same 4-digit code play each other,
in the mode the first one picked).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BC = ReplicatedStorage:WaitForChild("BattleCats")
local Config = require(BC:WaitForChild("Config"))
local Battle = require(BC:WaitForChild("Battle"))
local Versus = require(BC:WaitForChild("Versus"))
local VersusModes = require(BC:WaitForChild("VersusModes"))
local DataFolder = BC:WaitForChild("Data")
local Data = { Cats = require(DataFolder:WaitForChild("Cats")), Enemies = require(DataFolder:WaitForChild("Enemies")) }
local Gacha = DataFolder:FindFirstChild("Gacha") and require(DataFolder.Gacha) or nil
-- v8: team modes use the player's real team (their account profile), not a lineup the client sends
local Profiles = require(script.Parent:WaitForChild("BattleCatsProfiles"))
local Rng = require(BC:WaitForChild("Rng"))
local Combos = require(BC:WaitForChild("Combos"))
Battle.Combos = Battle.Combos or Combos.setup({ Data = Data, List = require(DataFolder:WaitForChild("Combos")) })
local Progression = Profiles.Progression

local remote = ReplicatedStorage:FindFirstChild(Versus.REMOTE)
if not remote then
	remote = Instance.new("RemoteEvent")
	remote.Name = Versus.REMOTE
	remote.Parent = ReplicatedStorage
end

local STEP = 1 / Config.FPS
local READY_TIMEOUT = 25        -- seconds to wait for both players to load the art
local queue = {}                -- { {player = , lineup = } }
local matchOf = {}              -- player -> match
local matches = {}

local function removeFromQueue(player)
	for i = #queue, 1, -1 do
		if queue[i].player == player then table.remove(queue, i) end
	end
end

local function send(m, ...)
	for _, p in ipairs(m.players) do
		if p.Parent then remote:FireClient(p, ...) end
	end
end

local function finish(m, result, reason)
	if m.over then return end
	m.over = true
	-- ranked: both ratings move (by the ratings they had when the match started)
	local eloInfo = {}
	if m.ranked then
		for _, p in ipairs(m.players) do
			local r = result
			if m.sides[p] == "enemy" then r = (result == "win") and "lose" or ((result == "lose") and "win" or result) end
			local other = (p == m.players[1]) and m.players[2] or m.players[1]
			local ok, d, elo = pcall(Profiles.rankedResult, p, m.elo[other] or Progression.ELO_START, r)
			if ok then eloInfo[p] = { eloDelta = d, elo = elo } end
		end
	end
	-- result is from the "cat" player's side; each player gets their own
	for _, p in ipairs(m.players) do
		local r = result
		if m.sides[p] == "enemy" then r = (result == "win") and "lose" or ((result == "lose") and "win" or result) end
		-- Cat Food and XP for playing online (win / draw / loss)
		-- (nothing for quitting, nor for matches that ended within 20 seconds)
		local reward = Progression.REWARDS.versus[r]
		local quit = (r == "lose") and (reason == "gave up" or reason == "left the game")
		local long = m.battle.frame >= 20 * Config.FPS
		if reward and p.Parent and not quit and long and not m.room then pcall(Profiles.award, p, reward) end
		if p.Parent then remote:FireClient(p, "end", r, reason, eloInfo[p]) end
		matchOf[p] = nil
	end
	for i = #matches, 1, -1 do
		if matches[i] == m then table.remove(matches, i) end
	end
end

local function startMatch(a, b)
	local seed = Rng.seed()
	-- the game mode decides the real lineups and rules (both players get the same result)
	local mm = VersusModes.build(a.mode, seed, a.lineup, b.lineup, Data, Gacha, Config)
	local battle = Versus.newBattle(Battle, Config, Data, seed, mm.cat, mm.enemy, mm.rules, mm.baseHp)
	local m = {
		players = { a.player, b.player }, sides = { [a.player] = "cat", [b.player] = "enemy" },
		battle = battle, pending = {}, batch = {}, acc = 0, ready = {}, started = false, born = os.clock(),
		inputCount = {}, inputWindow = os.clock(), ranked = a.ranked, room = a.room,
		elo = { [a.player] = a.elo, [b.player] = b.elo },
	}
	matches[#matches + 1] = m
	matchOf[a.player], matchOf[b.player] = m, m
	for _, p in ipairs(m.players) do
		local other = (p == a.player) and b.player or a.player
		remote:FireClient(p, "start", {
			seed = seed, you = m.sides[p], opponent = other.DisplayName or other.Name,
			mode = mm.key, cat = mm.cat, enemy = mm.enemy, rules = mm.rules, baseHp = mm.baseHp,
			pulls = mm.pulls, banner = mm.banner, preload = mm.preload, ranked = a.ranked or nil, room = a.room,
			elo = m.elo[other],
		})
	end
end

local function statusOf()
	local counts = { ranked = 0 }
	for _, q in ipairs(queue) do
		if q.ranked then counts.ranked = counts.ranked + 1
		elseif not q.room then counts[q.mode] = (counts[q.mode] or 0) + 1 end
	end
	return counts, #Players:GetPlayers()
end

-- the waiting player `entry` can play: same kind of queue (normal / ranked / the same room) and mode
local function canMatch(q, entry)
	if q.player == entry.player then return false end
	if entry.room or q.room then return q.room == entry.room end   -- a room: any mode (the first player's)
	if (q.ranked == true) ~= (entry.ranked == true) then return false end
	return q.mode == entry.mode
end

remote.OnServerEvent:Connect(function(player, kind, x, y, z)
	if kind == "status" then
		remote:FireClient(player, "status", statusOf())
		return
	end
	if kind == "queue" then
		if matchOf[player] then return end
		removeFromQueue(player)
		local opts = type(z) == "table" and z or {}
		local ranked = opts.ranked == true
		local room = (type(opts.room) == "string" and opts.room:match("^%d%d%d%d$")) or nil
		if ranked then room = nil end
		local modeKey = (type(y) == "string" and VersusModes.BY_KEY[y]) and y or "classic"
		if ranked then modeKey = "classic" end
		local lineup
		if VersusModes.BY_KEY[modeKey].team or ranked then   -- ranked always uses your saved team (no free picks)
			local ok, team = pcall(Profiles.teamLineup, player)
			lineup = Versus.sanitizeLineup(ok and team or {}, Data, Config)
		else
			lineup = Versus.sanitizeLineup(x, Data, Config)
		end
		local okElo, elo = pcall(Profiles.elo, player)
		local entry = { player = player, lineup = lineup, mode = modeKey, ranked = ranked, room = room,
			elo = okElo and elo or Progression.ELO_START, at = os.clock() }
		queue[#queue + 1] = entry
		-- match with the first player waiting for the same thing (ranked: the nearest rating)
		local first, bestGap = nil, math.huge
		for i = 1, #queue - 1 do
			local q = queue[i]
			if canMatch(q, entry) then
				local gap = ranked and math.abs((q.elo or 0) - entry.elo) or i
				if gap < bestGap then first, bestGap = i, gap end
				if not ranked then break end
			end
		end
		if first then
			local a = table.remove(queue, first)
			local b = table.remove(queue, #queue)
			-- (rooms play the mode the room's maker picked)
			if b.room then b.mode = a.mode end
			if room and VersusModes.BY_KEY[a.mode].team then
				local ok, team = pcall(Profiles.teamLineup, b.player)
				b.lineup = Versus.sanitizeLineup(ok and team or {}, Data, Config)
			end
			startMatch(a, b)
		else
			local waiting = 0
			for _, q in ipairs(queue) do if canMatch(q, { player = false, mode = modeKey, ranked = ranked, room = room }) or q == entry then waiting = waiting + 1 end end
			remote:FireClient(player, "queued", waiting)
		end
	elseif kind == "cancel" then
		removeFromQueue(player)
	elseif kind == "ready" then
		local m = matchOf[player]
		if m then m.ready[player] = true end
	elseif kind == "input" then
		local m = matchOf[player]
		if not m or m.over then return end
		-- simple flood guard
		local now = os.clock()
		if now - m.inputWindow > 1 then m.inputWindow = now; m.inputCount = {} end
		m.inputCount[player] = (m.inputCount[player] or 0) + 1
		if m.inputCount[player] > Versus.MAX_INPUTS_PER_SECOND then return end
		if x == "deploy" or x == "wallet" or x == "cannon" then
			m.pending[#m.pending + 1] = { s = m.sides[player], a = x, i = (x == "deploy") and math.floor(tonumber(y) or 0) or nil }
		end
	elseif kind == "leave" then
		removeFromQueue(player)
		local m = matchOf[player]
		if m then finish(m, (m.sides[player] == "cat") and "lose" or "win", "gave up") end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	removeFromQueue(player)
	local m = matchOf[player]
	if m then finish(m, (m.sides[player] == "cat") and "lose" or "win", "left the game") end
end)

RunService.Heartbeat:Connect(function(dt)
	for i = #matches, 1, -1 do
		local m = matches[i]
		if m and not m.over then
			if not m.started then
				local allReady = true
				for _, p in ipairs(m.players) do allReady = allReady and m.ready[p] == true end
				if allReady or os.clock() - m.born > READY_TIMEOUT then
					m.started = true
					send(m, "tick", 0, {})
				end
			else
				local b = m.battle
				m.acc = math.min(m.acc + dt, STEP * 10)
				while m.acc >= STEP and not b.result do
					m.acc = m.acc - STEP
					-- the presses received since the last frame happen on this frame
					for _, inp in ipairs(m.pending) do
						inp.f = b.frame
						Versus.apply(b, inp)
						m.batch[#m.batch + 1] = inp
					end
					m.pending = {}
					b:step()
					b.events = {}
					if b.frame % Versus.TICK_EVERY == 0 or b.result then
						send(m, "tick", b.frame, m.batch)
						m.batch = {}
					end
				end
				if b.result then finish(m, b.result, b.timeUp and "time up" or "base destroyed") end
			end
		end
	end
end)
