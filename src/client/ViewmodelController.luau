--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)

local FirstPersonController = require(script.Parent.FirstPersonController)
local InputController = require(script.Parent.InputController)
local LootController = require(script.Parent.LootController)
local SoundHelper = require(script.Parent.SoundHelper)
local WeaponFeedbackController = require(script.Parent.WeaponFeedbackController)

local TEMPLATE_FOLDER_NAME = "Viewmodels"
local RIG_TEMPLATE_NAME = "PlaceholderViewmodel"
local RENDER_BIND_NAME = "BlockBreachViewmodel"

local BASE_FOV = 70
local ADS_FOV = 56
local ADS_SIGHT_DISTANCE = 1.2
local WALK_SPEED_REFERENCE = 16

local SPRING_FREQUENCY = 12
local SPRING_DAMPING = 1
local SWAY_FREQUENCY = 10
local SWAY_DAMPING = 0.85
local FOV_FREQUENCY = 9
local FOV_DAMPING = 1

local HIP_POSE = CFrame.new(0.34, -0.3, -1.24) * CFrame.Angles(math.rad(2), math.rad(-7), math.rad(-3))
local HOLSTERED_POSE = CFrame.new(0.55, -1.25, -1.05) * CFrame.Angles(math.rad(-35), math.rad(10), math.rad(8))
local TABLET_LOW_POSE = CFrame.new(0.46, -1.05, -1.22) * CFrame.Angles(math.rad(-28), math.rad(6), math.rad(4))

local SWAY_POSITION_GAIN = 0.18
local SWAY_ROTATION_GAIN = 1.15
local SWAY_MAX_DELTA = 0.12
local SWAY_POSITION_LIMIT = 0.035
local SWAY_ROTATION_LIMIT = 0.055

local BOB_FREQUENCY = 10
local BOB_X = 0.018
local BOB_Y = 0.014
local BOB_YAW = 0.012
local BOB_ROLL = 0.018

local LOAD_FREQUENCY = 4.5
local LOAD_DAMPING = 1
local LOAD_SWAY_GAIN = 0.45
local LOAD_SWAY_LIMIT_GAIN = 0.3
local LOAD_BOB_AMPLITUDE_GAIN = 0.55
local LOAD_BOB_FREQUENCY_DROP = 0.12
local LOAD_POSITION_OFFSET = Vector3.new(0.008, -0.03, 0.012)
local LOAD_ROTATION_OFFSET = Vector3.new(math.rad(2.4), math.rad(0.6), math.rad(1.1))
local ADS_LOAD_SCALE = 0.35

local ViewmodelController = {}

local started = false
local equipped = true
local tabletRaised = false
local rig: Model? = nil
local aimAttachment: Attachment? = nil
local aimLocalCFrame = CFrame.identity
local slideRoot: BasePart | Model? = nil
local slideRestOffset = CFrame.identity
local muzzleAttachment: Attachment? = nil
local equippedListeners: { (boolean) -> () } = {}

local positionSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SPRING_FREQUENCY, SPRING_DAMPING)
local rotationSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SPRING_FREQUENCY, SPRING_DAMPING)
local swayPositionSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SWAY_FREQUENCY, SWAY_DAMPING)
local swayRotationSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SWAY_FREQUENCY, SWAY_DAMPING)
local fovSpring: Spring.Spring<number> = Spring.new(BASE_FOV, FOV_FREQUENCY, FOV_DAMPING)
local loadSpring: Spring.Spring<number> = Spring.new(0, LOAD_FREQUENCY, LOAD_DAMPING)

local bobPhase = 0
local lastStepIndex = 0
local previousLookVector: Vector3? = nil
local toggleWeaponConnection: RBXScriptConnection? = nil

local function prepareRigParts(model: Model): ()
	for _, descendant in ipairs(model:GetDescendants()) do
		if descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
			descendant.CanQuery = false
			descendant.CanTouch = false
			descendant.CastShadow = false
			descendant.Massless = true
		end
	end
end

local function localCFrameToPositionAndEuler(cframe: CFrame): (Vector3, Vector3)
	local rx, ry, rz = cframe:ToOrientation()
	return cframe.Position, Vector3.new(rx, ry, rz)
end

local function computeAdsPose(cameraCFrame: CFrame): CFrame
	local desiredAimPosition = cameraCFrame.Position + cameraCFrame.LookVector * ADS_SIGHT_DISTANCE
	local desiredAimCFrame = cameraCFrame.Rotation + desiredAimPosition
	local rigWorldCFrame = desiredAimCFrame * aimLocalCFrame:Inverse()
	return cameraCFrame:Inverse() * rigWorldCFrame
end

local function onRenderStep(deltaTime: number): ()
	local currentRig = rig
	local currentAim = aimAttachment
	if not started or currentRig == nil or currentAim == nil then
		return
	end

	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end

	local dt = math.clamp(deltaTime, 0, 0.1)

	loadSpring.Target = LootController.getLoadRatio()
	loadSpring:Step(dt)
	local load = math.clamp(loadSpring.Value, 0, 1)

	local adsActive = equipped and not tabletRaised and InputController.isDown("Ads")
	local poseCFrame: CFrame
	if tabletRaised then
		poseCFrame = TABLET_LOW_POSE
	elseif not equipped then
		poseCFrame = HOLSTERED_POSE
	elseif adsActive then
		poseCFrame = computeAdsPose(camera.CFrame)
	else
		poseCFrame = HIP_POSE
	end

	-- Mouse sway from camera look delta (ignores roll/lean changes).
	local lookVector = camera.CFrame.LookVector
	local rightVector = camera.CFrame.RightVector
	local lookDelta = Vector3.zero
	local previousLook = previousLookVector
	if previousLook ~= nil then
		local rawDelta = lookVector - previousLook
		local yawDelta = math.clamp(rawDelta:Dot(rightVector), -SWAY_MAX_DELTA, SWAY_MAX_DELTA)
		local pitchDelta = math.clamp(rawDelta.Y, -SWAY_MAX_DELTA, SWAY_MAX_DELTA)
		lookDelta = Vector3.new(yawDelta, pitchDelta, 0)
	end
	previousLookVector = lookVector

	local swayGain = 1 + LOAD_SWAY_GAIN * load
	local swayLimit = 1 + LOAD_SWAY_LIMIT_GAIN * load
	local positionLimit = SWAY_POSITION_LIMIT * swayLimit
	local rotationLimit = SWAY_ROTATION_LIMIT * swayLimit
	local swayPositionTarget = Vector3.new(
		-lookDelta.X * SWAY_POSITION_GAIN * swayGain,
		-lookDelta.Y * SWAY_POSITION_GAIN * swayGain,
		0
	)
	local swayRotationTarget = Vector3.new(
		-lookDelta.Y * SWAY_ROTATION_GAIN * swayGain,
		lookDelta.X * SWAY_ROTATION_GAIN * swayGain,
		0
	)
	swayPositionSpring.Target = Vector3.new(
		math.clamp(swayPositionTarget.X, -positionLimit, positionLimit),
		math.clamp(swayPositionTarget.Y, -positionLimit, positionLimit),
		0
	)
	swayRotationSpring.Target = Vector3.new(
		math.clamp(swayRotationTarget.X, -rotationLimit, rotationLimit),
		math.clamp(swayRotationTarget.Y, -rotationLimit, rotationLimit),
		0
	)
	swayPositionSpring:Step(dt)
	swayRotationSpring:Step(dt)

	-- Walk bobbing.
	local player = Players.LocalPlayer
	local character = if player ~= nil then player.Character else nil
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local horizontalSpeed = 0
	local isGrounded = false
	if root ~= nil and root:IsA("BasePart") then
		local velocity = root.AssemblyLinearVelocity
		horizontalSpeed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	end
	if humanoid ~= nil and humanoid.Health > 0 and humanoid.FloorMaterial ~= Enum.Material.Air then
		isGrounded = true
	end

	local speedRatio = math.clamp(horizontalSpeed / WALK_SPEED_REFERENCE, 0, 1.4)
	local bobFrequency = BOB_FREQUENCY * (1 - LOAD_BOB_FREQUENCY_DROP * load)
	if isGrounded and speedRatio > 0.05 then
		bobPhase += dt * bobFrequency * math.min(speedRatio, 1)
	else
		speedRatio = 0
	end

	if isGrounded and speedRatio > 0.05 then
		local stepIndex = math.floor(bobPhase / math.pi)
		if stepIndex ~= lastStepIndex then
			lastStepIndex = stepIndex
			SoundHelper.play("Footstep", {
				volume = 0.48,
				playbackSpeed = 0.94 + math.min(speedRatio, 1.3) * 0.1,
			})
		end
	end

	local bobWeight = speedRatio * (1 + LOAD_BOB_AMPLITUDE_GAIN * load)
	if adsActive then
		bobWeight *= 0.15
	elseif tabletRaised or not equipped then
		bobWeight = 0
	end

	local bobOffset = Vector3.new(
		math.cos(bobPhase * 0.5) * BOB_X * bobWeight,
		math.sin(bobPhase) * BOB_Y * bobWeight,
		0
	)
	local bobRotation = Vector3.new(
		math.sin(bobPhase) * BOB_ROLL * bobWeight,
		math.cos(bobPhase * 0.5) * BOB_YAW * bobWeight,
		math.sin(bobPhase * 0.5) * BOB_ROLL * 0.5 * bobWeight
	)

	-- Lean/crouch secondary motion.
	local leanAlpha = FirstPersonController.getLeanAlpha()
	local crouchAlpha = FirstPersonController.getCrouchAlpha()
	local leanOffset = Vector3.new(0.035 * leanAlpha, -0.03 * crouchAlpha, 0)
	local leanRotation = Vector3.new(0, 0, math.rad(-2.5) * leanAlpha)

	local posePosition, poseRotation = localCFrameToPositionAndEuler(poseCFrame)
	local swayScale = if adsActive then 0.2 else 1
	local poseLoad = if tabletRaised or not equipped
		then 0
		elseif adsActive then load * ADS_LOAD_SCALE
		else load
	local targetPosition = posePosition
		+ swayPositionSpring.Value * swayScale
		+ bobOffset
		+ leanOffset
		+ LOAD_POSITION_OFFSET * poseLoad
	local targetRotation = poseRotation
		+ swayRotationSpring.Value * swayScale
		+ bobRotation
		+ leanRotation
		+ LOAD_ROTATION_OFFSET * poseLoad

	positionSpring.Target = targetPosition
	rotationSpring.Target = targetRotation
	positionSpring:Step(dt)
	rotationSpring:Step(dt)

	local poseCFrame = CFrame.new(positionSpring.Value)
		* CFrame.Angles(rotationSpring.Value.X, rotationSpring.Value.Y, rotationSpring.Value.Z)
	local localCFrame = poseCFrame * WeaponFeedbackController.getViewmodelRecoilCFrame()
	local finalRigCFrame = camera.CFrame * localCFrame
	currentRig:PivotTo(finalRigCFrame)

	local slide = slideRoot
	if slide ~= nil and slide.Parent ~= nil then
		local slideCFrame = finalRigCFrame
			* slideRestOffset
			* CFrame.new(0, 0, WeaponFeedbackController.getSlideOffset())
		if slide:IsA("BasePart") then
			slide.CFrame = slideCFrame
		else
			slide:PivotTo(slideCFrame)
		end
	end
	local muzzle = muzzleAttachment
	if muzzle ~= nil then
		WeaponFeedbackController.setMuzzleCFrame(muzzle.WorldCFrame)
	end

	fovSpring.Target = if adsActive then ADS_FOV else BASE_FOV
	fovSpring:Step(dt)
	camera.FieldOfView = math.clamp(fovSpring.Value + WeaponFeedbackController.getFovKickOffset(), 1, 120)
end

function ViewmodelController.start(): ()
	if started then
		return
	end

	local viewmodelsFolder = ReplicatedStorage:WaitForChild(TEMPLATE_FOLDER_NAME)
	local template = viewmodelsFolder:WaitForChild(RIG_TEMPLATE_NAME)
	if not template:IsA("Model") then
		error("[ViewmodelController] PlaceholderViewmodel must be a Model.")
	end

	local clone = template:Clone() :: Model
	clone.Name = "PlayerViewmodel"
	prepareRigParts(clone)

	local root = clone:FindFirstChild("RigRoot")
	if root ~= nil and root:IsA("BasePart") then
		clone.PrimaryPart = root
	end

	local attachment = clone:FindFirstChild("AimPoint", true)
	if attachment == nil or not attachment:IsA("Attachment") then
		clone:Destroy()
		error("[ViewmodelController] PlaceholderViewmodel is missing the AimPoint Attachment.")
	end
	local typedAttachment = attachment :: Attachment

	local initialPivot = clone:GetPivot()
	aimLocalCFrame = initialPivot:Inverse() * typedAttachment.WorldCFrame

	local slideInstance = clone:FindFirstChild("Slide", true)
	local muzzleInstance = clone:FindFirstChild("Muzzle", true)
	if
		slideInstance ~= nil
		and (slideInstance:IsA("BasePart") or slideInstance:IsA("Model"))
		and muzzleInstance ~= nil
		and muzzleInstance:IsA("Attachment")
	then
		local resolvedSlide = slideInstance :: BasePart | Model
		local slideWorldCFrame = if resolvedSlide:IsA("BasePart")
			then resolvedSlide.CFrame
			else (resolvedSlide :: Model):GetPivot()
		slideRoot = resolvedSlide
		slideRestOffset = initialPivot:Inverse() * slideWorldCFrame
		muzzleAttachment = muzzleInstance
		WeaponFeedbackController.bindViewmodel(clone, resolvedSlide, slideRestOffset, muzzleInstance)
	else
		warn("[ViewmodelController] PlaceholderCarbine is missing Slide or Muzzle.")
	end

	local camera = Workspace.CurrentCamera
	if camera == nil then
		camera = Workspace:WaitForChild("Camera") :: Camera
	end
	clone.Parent = camera

	positionSpring:SnapTo(HIP_POSE.Position)
	local hipRx, hipRy, hipRz = HIP_POSE:ToOrientation()
	rotationSpring:SnapTo(Vector3.new(hipRx, hipRy, hipRz))
	swayPositionSpring:SnapTo(Vector3.zero)
	swayRotationSpring:SnapTo(Vector3.zero)
	fovSpring:SnapTo(BASE_FOV)
	loadSpring:SnapTo(LootController.getLoadRatio())
	previousLookVector = camera.CFrame.LookVector
	bobPhase = 0
	lastStepIndex = 0
	equipped = true
	tabletRaised = false

	rig = clone
	aimAttachment = typedAttachment
	started = true

	WeaponFeedbackController.reset()
	toggleWeaponConnection = InputController.getAction("ToggleWeapon").Pressed:Connect(function()
		if tabletRaised then
			return
		end
		ViewmodelController.setEquipped(not equipped)
	end)

	RunService:BindToRenderStep(
		RENDER_BIND_NAME,
		Enum.RenderPriority.Camera.Value + 3,
		onRenderStep
	)
end

function ViewmodelController.setTabletRaised(raised: boolean): ()
	tabletRaised = raised
end

function ViewmodelController.setEquipped(newEquipped: boolean): ()
	if equipped == newEquipped then
		return
	end
	equipped = newEquipped
	for _, listener in ipairs(equippedListeners) do
		local ok, err = pcall(listener, equipped)
		if not ok then
			warn("[ViewmodelController] Equipped listener failed: " .. tostring(err))
		end
	end
end

function ViewmodelController.onEquippedChanged(callback: (boolean) -> ()): () -> ()
	local listener = callback
	table.insert(equippedListeners, listener)
	return function()
		local index = table.find(equippedListeners, listener)
		if index ~= nil then
			table.remove(equippedListeners, index)
		end
	end
end

function ViewmodelController.isEquipped(): boolean
	return equipped
end

function ViewmodelController.isAdsActive(): boolean
	return equipped and not tabletRaised and InputController.isDown("Ads")
end

function ViewmodelController.stop(): ()
	if not started then
		return
	end

	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)

	if toggleWeaponConnection ~= nil then
		toggleWeaponConnection:Disconnect()
		toggleWeaponConnection = nil
	end

	local currentRig = rig
	rig = nil
	aimAttachment = nil
	slideRoot = nil
	slideRestOffset = CFrame.identity
	muzzleAttachment = nil
	previousLookVector = nil
	lastStepIndex = 0
	table.clear(equippedListeners)
	loadSpring:SnapTo(0)
	WeaponFeedbackController.unbindViewmodel()
	if currentRig ~= nil then
		currentRig:Destroy()
	end

	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		camera.FieldOfView = BASE_FOV
	end

	equipped = true
	tabletRaised = false
end

return ViewmodelController
