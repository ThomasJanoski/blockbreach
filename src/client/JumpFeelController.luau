--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)
local StealthConfig = require(Shared.StealthConfig)

local ATTRIBUTES = StealthConfig.ATTRIBUTES
local JUMP_CONFIG = StealthConfig.JUMP
local CROUCH_CONFIG = StealthConfig.POSTURE.CROUCH
local CEILING_JUMP_PROBE = JUMP_CONFIG.HEIGHT + CROUCH_CONFIG.STANDING_CLEARANCE_MARGIN

local CAMERA_LANDING_FREQUENCY = 9
local CAMERA_LANDING_DAMPING = 0.66
local VIEWMODEL_LANDING_FREQUENCY = 11
local VIEWMODEL_LANDING_DAMPING = 0.72

local MIN_LANDING_SPEED = 16
local MAX_LANDING_SPEED = 55
local CAMERA_DIP_IMPULSE = 4.5
local CAMERA_PITCH_IMPULSE = 0.28
local VIEWMODEL_POSITION_IMPULSE = 3.6
local VIEWMODEL_ROTATION_IMPULSE = 1.15

local JumpFeelController = {}

local started = false
local localPlayer: Player? = nil
local character: Model? = nil
local humanoid: Humanoid? = nil
local rootPart: BasePart? = nil
local characterConnections: { RBXScriptConnection } = {}
local heartbeatConnection: RBXScriptConnection? = nil
local characterAddedConnection: RBXScriptConnection? = nil

local wasGrounded = true
local peakFallSpeed = 0
local jumpDisabled = false
local cooldownUntil = 0
local lastJumpAt = -math.huge

local ceilingRayParams = RaycastParams.new()
ceilingRayParams.FilterType = Enum.RaycastFilterType.Exclude
ceilingRayParams.RespectCanCollide = true
ceilingRayParams.IgnoreWater = true

local cameraYSpring: Spring.Spring<number> = Spring.new(0, CAMERA_LANDING_FREQUENCY, CAMERA_LANDING_DAMPING)
local cameraPitchSpring: Spring.Spring<number> = Spring.new(0, CAMERA_LANDING_FREQUENCY, CAMERA_LANDING_DAMPING)
local viewmodelPositionSpring: Spring.Spring<Vector3> = Spring.new(
	Vector3.zero,
	VIEWMODEL_LANDING_FREQUENCY,
	VIEWMODEL_LANDING_DAMPING
)
local viewmodelRotationSpring: Spring.Spring<Vector3> = Spring.new(
	Vector3.zero,
	VIEWMODEL_LANDING_FREQUENCY,
	VIEWMODEL_LANDING_DAMPING
)

local function clearCharacterConnections(): ()
	for _, connection in ipairs(characterConnections) do
		connection:Disconnect()
	end
	table.clear(characterConnections)
end

local function setJumpEnabled(enabled: boolean): ()
	local currentHumanoid = humanoid
	local shouldBeDisabled = not enabled
	if jumpDisabled == shouldBeDisabled then
		return
	end
	jumpDisabled = shouldBeDisabled
	if currentHumanoid == nil or currentHumanoid.Parent == nil then
		return
	end
	pcall(function()
		currentHumanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, enabled)
	end)
end

local function resetSprings(): ()
	cameraYSpring:SnapTo(0)
	cameraPitchSpring:SnapTo(0)
	viewmodelPositionSpring:SnapTo(Vector3.zero)
	viewmodelRotationSpring:SnapTo(Vector3.zero)
end

local function triggerLanding(fallSpeed: number): ()
	if fallSpeed < MIN_LANDING_SPEED then
		return
	end
	local strength = math.clamp((fallSpeed - MIN_LANDING_SPEED) / (MAX_LANDING_SPEED - MIN_LANDING_SPEED), 0, 1)
	cameraYSpring:Impulse(-CAMERA_DIP_IMPULSE * strength)
	cameraPitchSpring:Impulse(-CAMERA_PITCH_IMPULSE * strength)
	viewmodelPositionSpring:Impulse(Vector3.new(0, -VIEWMODEL_POSITION_IMPULSE * strength, 0))
	viewmodelRotationSpring:Impulse(Vector3.new(-VIEWMODEL_ROTATION_IMPULSE * strength, 0, 0))
end

-- Blocks jumping under a low ceiling such as Duct_Ceiling.
local function hasLowCeiling(currentCharacter: Model, root: BasePart): boolean
	local origin = root.Position + Vector3.new(0, root.Size.Y * 0.5, 0)
	ceilingRayParams.FilterDescendantsInstances = { currentCharacter }
	local result = Workspace:Raycast(origin, Vector3.new(0, CEILING_JUMP_PROBE, 0), ceilingRayParams)
	return result ~= nil
end

local function onHumanoidJumping(active: boolean): ()
	if active ~= true then
		return
	end
	local now = os.clock()
	if (now - lastJumpAt) < JUMP_CONFIG.COOLDOWN then
		return
	end
	lastJumpAt = now
	cooldownUntil = now + JUMP_CONFIG.COOLDOWN
	-- Immediately block chained jumps during the cooldown window.
	setJumpEnabled(false)
end

local function bindCharacter(newCharacter: Model): ()
	clearCharacterConnections()
	character = newCharacter
	humanoid = newCharacter:FindFirstChildOfClass("Humanoid")
	local rootInstance = newCharacter:FindFirstChild("HumanoidRootPart")
	rootPart = if rootInstance ~= nil and rootInstance:IsA("BasePart") then rootInstance else nil

	wasGrounded = true
	peakFallSpeed = 0
	cooldownUntil = 0
	lastJumpAt = -math.huge
	jumpDisabled = false
	resetSprings()

	if humanoid ~= nil then
		table.insert(
			characterConnections,
			humanoid.Jumping:Connect(function(active: boolean)
				onHumanoidJumping(active)
			end)
		)
	end
end

local function unbindCharacter(): ()
	local currentHumanoid = humanoid
	if currentHumanoid ~= nil and currentHumanoid.Parent ~= nil then
		pcall(function()
			currentHumanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
		end)
	end
	clearCharacterConnections()
	character = nil
	humanoid = nil
	rootPart = nil
	jumpDisabled = false
	wasGrounded = true
	peakFallSpeed = 0
end

local function onHeartbeat(): ()
	if not started then
		return
	end
	local currentCharacter = character
	local currentHumanoid = humanoid
	local root = rootPart
	if currentCharacter == nil or currentHumanoid == nil or root == nil or currentHumanoid.Health <= 0 then
		return
	end

	local now = os.clock()
	local exhausted = currentCharacter:GetAttribute(ATTRIBUTES.STAMINA_EXHAUSTED) == true
	local lowCeiling = hasLowCeiling(currentCharacter, root)
	local canJump = not exhausted and not lowCeiling and now >= cooldownUntil
	if canJump and jumpDisabled then
		setJumpEnabled(true)
	elseif not canJump and not jumpDisabled then
		setJumpEnabled(false)
	end

	local grounded = currentHumanoid.FloorMaterial ~= Enum.Material.Air
	local verticalSpeed = root.AssemblyLinearVelocity.Y

	if not grounded then
		peakFallSpeed = math.max(peakFallSpeed, -verticalSpeed)
	elseif not wasGrounded then
		triggerLanding(peakFallSpeed)
		peakFallSpeed = 0
	end

	if wasGrounded and not grounded then
		peakFallSpeed = math.max(0, -verticalSpeed)
	end
	wasGrounded = grounded
end

function JumpFeelController.step(deltaTime: number): ()
	local dt = math.clamp(deltaTime, 0, 0.1)

	cameraYSpring.Target = 0
	cameraPitchSpring.Target = 0
	viewmodelPositionSpring.Target = Vector3.zero
	viewmodelRotationSpring.Target = Vector3.zero

	cameraYSpring:Step(dt)
	cameraPitchSpring:Step(dt)
	viewmodelPositionSpring:Step(dt)
	viewmodelRotationSpring:Step(dt)
end

function JumpFeelController.getCameraOffsetCFrame(): CFrame
	return CFrame.new(0, cameraYSpring.Value, 0) * CFrame.Angles(cameraPitchSpring.Value, 0, 0)
end

function JumpFeelController.getViewmodelOffsetCFrame(): CFrame
	local rotation = viewmodelRotationSpring.Value
	return CFrame.new(viewmodelPositionSpring.Value) * CFrame.Angles(rotation.X, rotation.Y, rotation.Z)
end

function JumpFeelController.start(): ()
	if started then
		return
	end
	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	localPlayer = player
	started = true
	resetSprings()

	characterAddedConnection = player.CharacterAdded:Connect(function(newCharacter: Model)
		bindCharacter(newCharacter)
	end)
	if player.Character ~= nil then
		bindCharacter(player.Character)
	end

	heartbeatConnection = RunService.Heartbeat:Connect(onHeartbeat)
end

function JumpFeelController.stop(): ()
	if not started then
		return
	end
	started = false

	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if characterAddedConnection ~= nil then
		characterAddedConnection:Disconnect()
		characterAddedConnection = nil
	end

	unbindCharacter()
	resetSprings()
	localPlayer = nil
end

return JumpFeelController
