--!nonstrict
-- Hardwood Hustle server bootstrap: builds the arena, fills both rosters
-- with CPU players, swaps humans in as they join, and runs the game loop.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Remotes = require(script.Remotes)
local Court = require(script.Court)
local Athletes = require(script.Athletes)
local Ball = require(script.Ball)
local Match = require(script.Match)
local Actions = require(script.Actions)
local AI = require(script.AI)

Court.build()
Ball.init()
Athletes.init()
Match.init()

Athletes.onRemoved(function(athlete)
	if Ball.holder == athlete then
		Ball.loose(Ball.position(), Vector3.new(0, 4, 0))
	end
	athlete.shootStartedAt = nil
end)

local function onPlayerAdded(player: Player)
	local stats = Instance.new("Folder")
	stats.Name = "leaderstats"
	local pts = Instance.new("IntValue")
	pts.Name = "PTS"
	pts.Parent = stats
	stats.Parent = player
	Athletes.assignPlayer(player)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
Players.PlayerRemoving:Connect(function(player)
	Athletes.releasePlayer(player)
end)

-- Input from clients. Everything is validated; the server decides outcomes.
local VALID = { Primary = true, Secondary = true, Sprint = true }
local budget: { [Player]: { tokens: number, at: number } } = {}

local function allow(player: Player): boolean
	local now = os.clock()
	local b = budget[player]
	if not b then
		b = { tokens = 20, at = now }
		budget[player] = b
	end
	b.tokens = math.min(20, b.tokens + (now - b.at) * 20)
	b.at = now
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

Players.PlayerRemoving:Connect(function(player)
	budget[player] = nil
end)

Remotes.Action.OnServerEvent:Connect(function(player, action, pressed, aim)
	if type(action) ~= "string" or not VALID[action] or type(pressed) ~= "boolean" then
		return
	end
	if not allow(player) then
		return
	end
	local athlete = Athletes.byPlayer(player)
	if not athlete or not Athletes.active(athlete) then
		return
	end
	if typeof(aim) ~= "Vector3" or aim.Magnitude ~= aim.Magnitude or aim.Magnitude > 2 then
		aim = nil
	end
	if action == "Primary" then
		Actions.primary(athlete, pressed)
	elseif action == "Secondary" then
		if pressed then
			Actions.secondary(athlete, aim)
		end
	elseif action == "Sprint" then
		Actions.setSprint(athlete, pressed)
	end
end)

RunService.Heartbeat:Connect(function(dt)
	local now = os.clock()
	Actions.step(now)
	Ball.step(dt, now)
	Match.step(dt, now)
	AI.step(now)
	Athletes.updateSpeeds(Ball.holder, now)
end)
