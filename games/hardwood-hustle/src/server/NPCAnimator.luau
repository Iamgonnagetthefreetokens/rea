--!nonstrict
-- Minimal locomotion animator for CPU rigs (the stock Animate script is a
-- LocalScript and never runs for server-owned NPCs). Uses Roblox's own
-- default R15 animation assets.

local NPCAnimator = {}

local IDS = {
	Idle = "rbxassetid://507766388",
	Walk = "rbxassetid://507777826",
	Run = "rbxassetid://507767714",
	Jump = "rbxassetid://507765000",
	Fall = "rbxassetid://507767968",
}

function NPCAnimator.attach(humanoid: Humanoid)
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	assert(animator)

	local tracks: { [string]: AnimationTrack } = {}
	for name, id in IDS do
		local anim = Instance.new("Animation")
		anim.AnimationId = id
		local ok, track = pcall(function()
			return animator:LoadAnimation(anim)
		end)
		if ok and track then
			track.Priority = if name == "Jump" or name == "Fall"
				then Enum.AnimationPriority.Movement
				else Enum.AnimationPriority.Core
			tracks[name] = track
		end
	end

	local current: AnimationTrack? = nil
	local function play(name: string, speed: number?)
		local track = tracks[name]
		if not track then
			return
		end
		if current ~= track then
			if current then
				current:Stop(0.15)
			end
			track:Play(0.15)
			current = track
		end
		track:AdjustSpeed(speed or 1)
	end

	humanoid.Running:Connect(function(speed: number)
		if speed > 18 then
			play("Run", speed / 20)
		elseif speed > 0.5 then
			play("Walk", speed / 14)
		else
			play("Idle")
		end
	end)
	humanoid.Jumping:Connect(function(active: boolean)
		if active then
			play("Jump")
		end
	end)
	humanoid.FreeFalling:Connect(function(active: boolean)
		if active then
			play("Fall")
		end
	end)
	play("Idle")
end

return NPCAnimator
