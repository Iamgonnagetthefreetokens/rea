--[[
Cat vs Cat multiplayer server.

Players press "Find Opponent"; the first two waiting players are matched. The server runs the
real battle (authoritative: it decides who wins), stamps every button press with the frame it
happens on and sends the presses to both players, whose games replay the same battle frame by
frame (see Versus.lua). Leaving a match counts as giving up.

Messages on ReplicatedStorage.BattleCatsVersus (RemoteEvent):
  client -> server  "queue", lineup | "cancel" | "ready" | "input", action, slot | "leave"
  server -> client  "queued", waiting | "start", info | "tick", frame, inputs | "end", result, reason
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BC = ReplicatedStorage:WaitForChild("BattleCats")
local Config = require(BC:WaitForChild("Config"))
local Battle = require(BC:WaitForChild("Battle"))
local Versus = require(BC:WaitForChild("Versus"))
local DataFolder = BC:WaitForChild("Data")
local Data = { Cats = require(DataFolder:WaitForChild("Cats")), Enemies = require(DataFolder:WaitForChild("Enemies")) }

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
	-- result is from the "cat" player's side; each player gets their own
	for _, p in ipairs(m.players) do
		local r = result
		if m.sides[p] == "enemy" then r = (result == "win") and "lose" or ((result == "lose") and "win" or result) end
		if p.Parent then remote:FireClient(p, "end", r, reason) end
		matchOf[p] = nil
	end
	for i = #matches, 1, -1 do
		if matches[i] == m then table.remove(matches, i) end
	end
end

local function startMatch(a, b)
	local seed = math.random(1, 2147483646)
	local battle = Versus.newBattle(Battle, Config, Data, seed, a.lineup, b.lineup)
	local m = {
		players = { a.player, b.player }, sides = { [a.player] = "cat", [b.player] = "enemy" },
		battle = battle, pending = {}, batch = {}, acc = 0, ready = {}, started = false, born = os.clock(),
		inputCount = {}, inputWindow = os.clock(),
	}
	matches[#matches + 1] = m
	matchOf[a.player], matchOf[b.player] = m, m
	for _, p in ipairs(m.players) do
		local other = (p == a.player) and b.player or a.player
		remote:FireClient(p, "start", {
			seed = seed, you = m.sides[p], opponent = other.DisplayName or other.Name,
			cat = a.lineup, enemy = b.lineup,
		})
	end
end

remote.OnServerEvent:Connect(function(player, kind, x, y)
	if kind == "queue" then
		if matchOf[player] then return end
		removeFromQueue(player)
		local lineup = Versus.sanitizeLineup(x, Data, Config)
		queue[#queue + 1] = { player = player, lineup = lineup }
		if #queue >= 2 then
			local a, b = table.remove(queue, 1), table.remove(queue, 1)
			startMatch(a, b)
		else
			remote:FireClient(player, "queued", #queue)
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
