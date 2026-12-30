--!strict

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Spring = require(Shared.Spring)

local InputController = require(script.Parent.InputController)

local CROUCH_DEPTH = 1.9
local CROUCH_SPEED_MULTIPLIER = 0.5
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
local currentHumanoid: Humanoid? = nil
local baseWalkSpeed = 16
local characterAddedConnection: RBXScriptConnection? = nil

local function applyCharacter(character: Model): ()
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		currentHumanoid = humanoid
		baseWalkSpeed = if humanoid.WalkSpeed > 0 then humanoid.WalkSpeed else 16
	end
	crouchSpring:SnapTo(0)
	leanSpring:SnapTo(0)
end

local function updateCharacterReference(): ()
	local player = localPlayer
	if player == nil then
		return
	end

	local character = player.Character
	if character == nil then
		currentHumanoid = nil
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil and humanoid ~= currentHumanoid then
		currentHumanoid = humanoid
		baseWalkSpeed = if humanoid.WalkSpeed > 0 then humanoid.WalkSpeed else 16
	end
end

local function onRenderStep(deltaTime: number): ()
	local dt = math.clamp(deltaTime, 0, 0.1)

	local crouchHeld = InputController.isDown("Crouch")
	local leanRight = InputController.isDown("LeanRight")
	local leanLeft = InputController.isDown("LeanLeft")

	local leanTarget = (if leanRight then 1 else 0) - (if leanLeft then 1 else 0)
	crouchSpring.Target = if crouchHeld then 1 else 0
	leanSpring.Target = leanTarget
	crouchSpring:Step(dt)
	leanSpring:Step(dt)

	local crouchAlpha = math.clamp(crouchSpring.Value, 0, 1)
	local leanAlpha = math.clamp(leanSpring.Value, -1, 1)

	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		local crouchOffset = -CROUCH_DEPTH * crouchAlpha
		local sideOffset = LEAN_SIDE_OFFSET * leanAlpha
		local rollAngle = -LEAN_ROLL_RADIANS * leanAlpha
		camera.CFrame = camera.CFrame
			* CFrame.new(sideOffset, crouchOffset, 0)
			* CFrame.Angles(0, 0, rollAngle)
	end

	updateCharacterReference()
	local humanoid = currentHumanoid
	if humanoid ~= nil and humanoid.Health > 0 and humanoid.Parent ~= nil then
		local targetSpeed = baseWalkSpeed * (1 - CROUCH_SPEED_MULTIPLIER * crouchAlpha)
		if math.abs(humanoid.WalkSpeed - targetSpeed) > 0.02 then
			humanoid.WalkSpeed = targetSpeed
		end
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

	local humanoid = currentHumanoid
	if humanoid ~= nil and humanoid.Parent ~= nil and humanoid.Health > 0 then
		humanoid.WalkSpeed = baseWalkSpeed
	end
	currentHumanoid = nil

	local player = localPlayer
	if player ~= nil then
		player.CameraMode = Enum.CameraMode.Classic
	end
	localPlayer = nil
end

return FirstPersonController
