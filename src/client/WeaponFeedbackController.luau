--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)

local RENDER_BIND_NAME = "BlockBreachWeaponFeedback"

local CAMERA_FREQUENCY = 16
local CAMERA_DAMPING = 0.82
local VIEW_POSITION_FREQUENCY = 15
local VIEW_POSITION_DAMPING = 0.88
local VIEW_ROTATION_FREQUENCY = 15
local VIEW_ROTATION_DAMPING = 0.88
local SLIDE_FREQUENCY = 30
local SLIDE_DAMPING = 0.95

local CAMERA_PITCH_IMPULSE = 6.0
local CAMERA_YAW_IMPULSE = 1.8
local VIEW_POSITION_KICK = Vector3.new(0.9, 0.8, 9.0)
local VIEW_ROTATION_KICK = Vector3.new(4.0, 2.0, 1.4)
local ADS_RECOIL_SCALE = 0.62

local SLIDE_TRAVEL = 0.075
local SLIDE_HOLD_TIME = 0.04
local MUZZLE_FLASH_TIME = 0.045
local TRACER_LIFETIME = 0.07

type ViewmodelBinding = {
	rig: Model,
	slide: BasePart,
	slideRestOffset: CFrame,
	muzzle: Attachment,
}

local WeaponFeedbackController = {}

local started = false
local binding: ViewmodelBinding? = nil
local flashPart: Part? = nil
local flashUntil = 0
local flashRoll = 0
local slideHoldUntil = 0
local muzzleWorldCFrame: CFrame? = nil

local cameraPitchSpring = Spring.new(0, CAMERA_FREQUENCY, CAMERA_DAMPING)
local cameraYawSpring = Spring.new(0, CAMERA_FREQUENCY, CAMERA_DAMPING)
local viewPositionSpring = Spring.new(Vector3.zero, VIEW_POSITION_FREQUENCY, VIEW_POSITION_DAMPING)
local viewRotationSpring = Spring.new(Vector3.zero, VIEW_ROTATION_FREQUENCY, VIEW_ROTATION_DAMPING)
local slideSpring = Spring.new(0, SLIDE_FREQUENCY, SLIDE_DAMPING)

local rng = Random.new()
local activeTracers: { [Part]: boolean } = {}

local function ensureFlashPart(): ()
	if flashPart ~= nil and flashPart.Parent ~= nil then
		return
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end

	local part = Instance.new("Part")
	part.Name = "WeaponMuzzleFlash"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.Neon
	part.Color = Color3.fromRGB(255, 196, 0)
	part.Size = Vector3.new(0.085, 0.085, 0.16)
	part.Transparency = 1
	part.Parent = camera
	flashPart = part
end

local function clearTracers(): ()
	for part in pairs(activeTracers) do
		if part.Parent ~= nil then
			part:Destroy()
		end
	end
	table.clear(activeTracers)
end

local function onRenderStep(deltaTime: number): ()
	if not started then
		return
	end
	local dt = math.clamp(deltaTime, 0, 0.1)
	local now = os.clock()

	slideSpring.Target = if now <= slideHoldUntil then SLIDE_TRAVEL else 0

	cameraPitchSpring:Step(dt)
	cameraYawSpring:Step(dt)
	viewPositionSpring:Step(dt)
	viewRotationSpring:Step(dt)
	slideSpring:Step(dt)

	local flash = flashPart
	if flash ~= nil and flash.Parent ~= nil then
		local currentBinding = binding
		local muzzleCFrame = muzzleWorldCFrame
		if muzzleCFrame == nil and currentBinding ~= nil then
			muzzleCFrame = currentBinding.muzzle.WorldCFrame
		end
		if now < flashUntil and muzzleCFrame ~= nil then
			flash.Transparency = 0
			flash.CFrame = muzzleCFrame * CFrame.new(0, 0, -0.055) * CFrame.Angles(0, 0, flashRoll)
		else
			flash.Transparency = 1
		end
	end
end

function WeaponFeedbackController.start(): ()
	if started then
		return
	end
	started = true
	ensureFlashPart()
	cameraPitchSpring:SnapTo(0)
	cameraYawSpring:SnapTo(0)
	viewPositionSpring:SnapTo(Vector3.zero)
	viewRotationSpring:SnapTo(Vector3.zero)
	slideSpring:SnapTo(0)

	RunService:BindToRenderStep(
		RENDER_BIND_NAME,
		Enum.RenderPriority.Camera.Value - 1,
		onRenderStep
	)
end

function WeaponFeedbackController.bindViewmodel(
	rig: Model,
	slide: BasePart,
	slideRestOffset: CFrame,
	muzzle: Attachment
): ()
	binding = {
		rig = rig,
		slide = slide,
		slideRestOffset = slideRestOffset,
		muzzle = muzzle,
	}
	muzzleWorldCFrame = muzzle.WorldCFrame
end

function WeaponFeedbackController.unbindViewmodel(): ()
	binding = nil
	muzzleWorldCFrame = nil
end

function WeaponFeedbackController.setMuzzleCFrame(cframe: CFrame): ()
	muzzleWorldCFrame = cframe
end

function WeaponFeedbackController.getMuzzlePosition(): Vector3?
	local currentBinding = binding
	if currentBinding ~= nil then
		return currentBinding.muzzle.WorldCFrame.Position
	end
	return nil
end

function WeaponFeedbackController.playShot(adsActive: boolean): ()
	if not started then
		return
	end
	ensureFlashPart()

	local scale = if adsActive then ADS_RECOIL_SCALE else 1
	local now = os.clock()

	cameraPitchSpring:Impulse(CAMERA_PITCH_IMPULSE * scale)
	cameraYawSpring:Impulse(rng:NextNumber(-CAMERA_YAW_IMPULSE, CAMERA_YAW_IMPULSE) * scale)
	viewPositionSpring:Impulse(
		Vector3.new(
			rng:NextNumber(-VIEW_POSITION_KICK.X, VIEW_POSITION_KICK.X) * scale,
			VIEW_POSITION_KICK.Y * scale,
			VIEW_POSITION_KICK.Z * scale
		)
	)
	viewRotationSpring:Impulse(
		Vector3.new(
			VIEW_ROTATION_KICK.X * scale,
			rng:NextNumber(-VIEW_ROTATION_KICK.Y, VIEW_ROTATION_KICK.Y) * scale,
			rng:NextNumber(-VIEW_ROTATION_KICK.Z, VIEW_ROTATION_KICK.Z) * scale
		)
	)

	slideHoldUntil = now + SLIDE_HOLD_TIME
	slideSpring.Target = SLIDE_TRAVEL

	flashUntil = now + MUZZLE_FLASH_TIME
	flashRoll = rng:NextNumber(0, math.pi * 2)
end

function WeaponFeedbackController.playTracer(from: Vector3, to: Vector3): ()
	if not started then
		return
	end
	local delta = to - from
	local distance = delta.Magnitude
	if distance < 0.5 then
		return
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end

	local part = Instance.new("Part")
	part.Name = "WeaponTracer"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.Neon
	part.Color = Color3.fromRGB(255, 220, 150)
	part.Transparency = 0.4
	part.Size = Vector3.new(0.035, 0.035, distance)
	part.CFrame = CFrame.lookAt(from:Lerp(to, 0.5), to)
	part.Parent = camera
	activeTracers[part] = true

	task.delay(TRACER_LIFETIME, function()
		activeTracers[part] = nil
		if part.Parent ~= nil then
			part:Destroy()
		end
	end)
end

function WeaponFeedbackController.getCameraOffset(): Vector3
	return Vector3.new(cameraPitchSpring.Value, cameraYawSpring.Value, 0)
end

function WeaponFeedbackController.getViewmodelPositionOffset(): Vector3
	return viewPositionSpring.Value
end

function WeaponFeedbackController.getViewmodelRotationOffset(): Vector3
	return viewRotationSpring.Value
end

function WeaponFeedbackController.getSlideOffset(): number
	return math.clamp(slideSpring.Value, 0, SLIDE_TRAVEL * 1.15)
end

function WeaponFeedbackController.reset(): ()
	cameraPitchSpring:SnapTo(0)
	cameraYawSpring:SnapTo(0)
	viewPositionSpring:SnapTo(Vector3.zero)
	viewRotationSpring:SnapTo(Vector3.zero)
	slideSpring:SnapTo(0)
	slideHoldUntil = 0
	flashUntil = 0
	if flashPart ~= nil and flashPart.Parent ~= nil then
		flashPart.Transparency = 1
	end
	clearTracers()
end

function WeaponFeedbackController.stop(): ()
	if not started then
		return
	end
	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)

	if flashPart ~= nil then
		flashPart:Destroy()
		flashPart = nil
	end
	clearTracers()
	binding = nil
	muzzleWorldCFrame = nil
end

return WeaponFeedbackController
