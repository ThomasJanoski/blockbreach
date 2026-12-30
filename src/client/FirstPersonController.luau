--!strict

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Spring = require(Shared.Spring)
local StealthConfig = require(Shared.StealthConfig)

local DamageFeedbackController = require(script.Parent.DamageFeedbackController)
local InputController = require(script.Parent.InputController)
local JumpFeelController = require(script.Parent.JumpFeelController)
local PostureController = require(script.Parent.PostureController)
local WeaponFeedbackController = require(script.Parent.WeaponFeedbackController)

local CROUCH_TOTAL_DEPTH = math.abs(StealthConfig.POSTURE.CROUCH_CAMERA_OFFSET_Y)
local LEAN_ROLL_RADIANS = math.rad(7)
local LEAN_SIDE_OFFSET = 0.5
local SPRING_FREQUENCY = 10
local SPRING_DAMPING = 1
local RENDER_BIND_NAME = "BlockBreachFirstPersonCamera"

local FirstPersonController = {}

local started = false
local localPlayer: Player? = nil
local crouchSpring: Spring.Spring<number> = Spring.new(0, SPRING_FREQUENCY, SPRING_DAMPING)
local leanSpring: Spring.Spring<number> = Spring.new(0, SPRING_FREQUENCY, SPRING_DAMPING)
local characterAddedConnection: RBXScriptConnection? = nil

local function applyCharacter(_character: Model): ()
	crouchSpring:SnapTo(0)
	leanSpring:SnapTo(0)
end

local function onRenderStep(deltaTime: number): ()
	local dt = math.clamp(deltaTime, 0, 0.1)

	local crouchActive = PostureController.isPhysicallyCrouched()
	local leanRight = InputController.isDown("LeanRight")
	local leanLeft = InputController.isDown("LeanLeft")

	local leanTarget = (if leanRight then 1 else 0) - (if leanLeft then 1 else 0)
	crouchSpring.Target = if crouchActive then 1 else 0
	leanSpring.Target = leanTarget
	crouchSpring:Step(dt)
	leanSpring:Step(dt)
	JumpFeelController.step(dt)

	local crouchAlpha = math.clamp(crouchSpring.Value, 0, 1)
	local leanAlpha = math.clamp(leanSpring.Value, -1, 1)

	-- The R15 already drops physically via HipHeight. Only apply the remaining
	-- eye-height difference here so the camera never double-dips.
	local physicalDrop = PostureController.getPhysicalCrouchDrop()
	local residualDepth = math.max(0, CROUCH_TOTAL_DEPTH - physicalDrop)

	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		local crouchOffset = -residualDepth * crouchAlpha
		local sideOffset = LEAN_SIDE_OFFSET * leanAlpha
		local rollAngle = -LEAN_ROLL_RADIANS * leanAlpha
		local recoil = WeaponFeedbackController.getCameraOffset()
		local flinch = DamageFeedbackController.getCameraFlinchOffset()
		camera.CFrame = camera.CFrame
			* CFrame.new(sideOffset, crouchOffset, 0)
			* CFrame.Angles(0, 0, rollAngle)
			* CFrame.Angles(recoil.X, recoil.Y, 0)
			* CFrame.Angles(flinch.X, flinch.Y, flinch.Z)
			* JumpFeelController.getCameraOffsetCFrame()
	end
end

local function disablePlayerList(): ()
	task.spawn(function()
		for _ = 1, 20 do
			if not started then
				return
			end
			local success = pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
			end)
			if success then
				return
			end
			task.wait(0.1)
		end
	end)
end

function FirstPersonController.start(): ()
	if started then
		return
	end

	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	localPlayer = player
	started = true

	player.CameraMode = Enum.CameraMode.LockFirstPerson
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		camera.CameraType = Enum.CameraType.Custom
	end
	disablePlayerList()

	local character = player.Character
	if character ~= nil then
		applyCharacter(character)
	end

	characterAddedConnection = player.CharacterAdded:Connect(applyCharacter)
	RunService:BindToRenderStep(
		RENDER_BIND_NAME,
		Enum.RenderPriority.Camera.Value + 1,
		onRenderStep
	)
end

function FirstPersonController.getCrouchAlpha(): number
	return math.clamp(crouchSpring.Value, 0, 1)
end

function FirstPersonController.getLeanAlpha(): number
	return math.clamp(leanSpring.Value, -1, 1)
end

function FirstPersonController.stop(): ()
	if not started then
		return
	end

	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)

	if characterAddedConnection ~= nil then
		characterAddedConnection:Disconnect()
		characterAddedConnection = nil
	end

	local player = localPlayer
	if player ~= nil then
		player.CameraMode = Enum.CameraMode.Classic
	end
	localPlayer = nil
end

return FirstPersonController
