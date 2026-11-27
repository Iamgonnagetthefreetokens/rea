--!nonstrict
-- Creates the replication surface clients depend on:
--   ReplicatedStorage.HoopsRemotes.Action   (client -> server input)
--   ReplicatedStorage.HoopsRemotes.Feedback (server -> client shot/defense results)
--   ReplicatedStorage.HoopsState            (attributes: score, clocks, banner)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = {}

local folder = Instance.new("Folder")
folder.Name = "HoopsRemotes"

local action = Instance.new("RemoteEvent")
action.Name = "Action"
action.Parent = folder

local feedback = Instance.new("RemoteEvent")
feedback.Name = "Feedback"
feedback.Parent = folder

local state = Instance.new("Configuration")
state.Name = "HoopsState"

folder.Parent = ReplicatedStorage
state.Parent = ReplicatedStorage

Remotes.Action = action
Remotes.Feedback = feedback
Remotes.State = state

function Remotes.feedback(player: Player?, payload: { [string]: any })
	if player and player.Parent then
		feedback:FireClient(player, payload)
	end
end

return Remotes
