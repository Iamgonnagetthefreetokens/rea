--!nonstrict
-- Side-on "broadcast" camera: a flattened, sideline view that tracks the
-- ball, giving the classic 2D arcade-basketball read of the floor.
-- Press C (or the CAM button) to toggle back to the default Roblox camera.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Hoops"):WaitForChild("Config"))

local BroadcastCamera = {}

local enabled = true
local focusX = 0
local HEIGHT = 30
local DISTANCE = 58
local FOV = 36

function BroadcastCamera.toggle()
	enabled = not enabled
	local camera = workspace.CurrentCamera
	if enabled then
		camera.CameraType = Enum.CameraType.Scriptable
	else
		camera.CameraType = Enum.CameraType.Custom
		camera.FieldOfView = 70
		local character = Players.LocalPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			camera.CameraSubject = humanoid
		end
	end
end

function BroadcastCamera.start()
	local player = Players.LocalPlayer
	RunService:BindToRenderStep("HardwoodBroadcastCam", Enum.RenderPriority.Camera.Value + 1, function(dt)
		if not enabled then
			return
		end
		local camera = workspace.CurrentCamera
		camera.CameraType = Enum.CameraType.Scriptable
		camera.FieldOfView = FOV

		local ball = workspace:FindFirstChild("Ball")
		local target = if ball then ball.Position.X else 0
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root then
			target = target * 0.7 + root.Position.X * 0.3
		end
		local limit = Config.Court.Length / 2 - 16
		target = math.clamp(target, -limit, limit)
		focusX += (target - focusX) * math.min(1, dt * 3.5)

		local look = Vector3.new(focusX, 1.5, -2)
		local eye = Vector3.new(focusX, HEIGHT, Config.Court.Width / 2 + DISTANCE)
		camera.CFrame = CFrame.lookAt(eye, look)
	end)
end

return BroadcastCamera
