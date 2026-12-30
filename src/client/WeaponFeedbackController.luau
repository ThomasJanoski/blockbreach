--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)

local SoundHelper = require(script.Parent.SoundHelper)

local RENDER_BIND_NAME = "BlockBreachWeaponFeedback"

local CAMERA_FREQUENCY = 18
local CAMERA_DAMPING = 0.74
local VIEW_POSITION_FREQUENCY = 17
local VIEW_POSITION_DAMPING = 0.68
local VIEW_ROTATION_FREQUENCY = 16
local VIEW_ROTATION_DAMPING = 0.70
local SLIDE_FREQUENCY = 30
local SLIDE_DAMPING = 0.95
local FOV_FREQUENCY = 20
local FOV_DAMPING = 0.65

local CAMERA_PITCH_IMPULSE = 4.6
local CAMERA_YAW_IMPULSE = 1.4
local VIEW_POSITION_KICK_X = 0.9
local VIEW_POSITION_KICK_Y = 0.7
local VIEW_POSITION_KICK_Z = 10.0
local VIEW_PITCH_KICK = 6.0
local VIEW_YAW_KICK = 2.2
local VIEW_ROLL_KICK = 1.5
local ADS_RECOIL_SCALE = 0.62
local FOV_KICK_HIP = 95
local FOV_KICK_ADS = 42

local SLIDE_TRAVEL = 0.075
local SLIDE_HOLD_TIME = 0.04

export type ShotListener = (adsActive: boolean) -> ()
export type GuardHitListener = (neutralized: boolean) -> ()

type ViewmodelBinding = {
	rig: Model,
	slide: BasePart | Model,
	slideRestOffset: CFrame,
	muzzle: Attachment,
}

local WeaponFeedbackController = {}

local started = false
local binding: ViewmodelBinding? = nil
local flashSlideHoldUntil = 0
local muzzleWorldCFrame: CFrame? = nil
local shotListeners: { ShotListener } = {}
local guardHitListeners: { GuardHitListener } = {}

local cameraPitchSpring = Spring.new(0, CAMERA_FREQUENCY, CAMERA_DAMPING)
local cameraYawSpring = Spring.new(0, CAMERA_FREQUENCY, CAMERA_DAMPING)
local recoilPositionSpring = Spring.new(Vector3.zero, VIEW_POSITION_FREQUENCY, VIEW_POSITION_DAMPING)
local recoilRotationSpring = Spring.new(Vector3.zero, VIEW_ROTATION_FREQUENCY, VIEW_ROTATION_DAMPING)
local slideSpring = Spring.new(0, SLIDE_FREQUENCY, SLIDE_DAMPING)
local fovKickSpring = Spring.new(0, FOV_FREQUENCY, FOV_DAMPING)

local rng = Random.new()

local function onRenderStep(deltaTime: number): ()
	if not started then
		return
	end
	local dt = math.clamp(deltaTime, 0, 0.1)
	local now = os.clock()

	slideSpring.Target = if now <= flashSlideHoldUntil then SLIDE_TRAVEL else 0

	cameraPitchSpring:Step(dt)
	cameraYawSpring:Step(dt)
	recoilPositionSpring:Step(dt)
	recoilRotationSpring:Step(dt)
	slideSpring:Step(dt)
	fovKickSpring:Step(dt)
end

function WeaponFeedbackController.start(): ()
	if started then
		return
	end
	started = true
	WeaponFeedbackController.reset()

	RunService:BindToRenderStep(
		RENDER_BIND_NAME,
		Enum.RenderPriority.Camera.Value - 1,
		onRenderStep
	)
end

function WeaponFeedbackController.bindViewmodel(
	rig: Model,
	slide: BasePart | Model,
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

function WeaponFeedbackController.getMuzzleCFrame(): CFrame?
	local currentBinding = binding
	if currentBinding ~= nil then
		return currentBinding.muzzle.WorldCFrame
	end
	return muzzleWorldCFrame
end

function WeaponFeedbackController.getMuzzlePosition(): Vector3?
	local currentBinding = binding
	if currentBinding ~= nil then
		return currentBinding.muzzle.WorldCFrame.Position
	end
	return nil
end

function WeaponFeedbackController.onShotFired(callback: ShotListener): () -> ()
	local listener = callback
	table.insert(shotListeners, listener)
	return function()
		local index = table.find(shotListeners, listener)
		if index ~= nil then
			table.remove(shotListeners, index)
		end
	end
end

function WeaponFeedbackController.onGuardHit(callback: GuardHitListener): () -> ()
	local listener = callback
	table.insert(guardHitListeners, listener)
	return function()
		local index = table.find(guardHitListeners, listener)
		if index ~= nil then
			table.remove(guardHitListeners, index)
		end
	end
end

function WeaponFeedbackController.notifyGuardHit(neutralized: boolean): ()
	for _, listener in ipairs(guardHitListeners) do
		local ok, err = pcall(listener, neutralized)
		if not ok then
			warn("[WeaponFeedbackController] Guard hit listener failed: " .. tostring(err))
		end
	end
end

function WeaponFeedbackController.playShot(adsActive: boolean): ()
	if not started then
		return
	end

	local scale = if adsActive then ADS_RECOIL_SCALE else 1
	local now = os.clock()

	cameraPitchSpring:Impulse(CAMERA_PITCH_IMPULSE * scale)
	cameraYawSpring:Impulse(rng:NextNumber(-CAMERA_YAW_IMPULSE, CAMERA_YAW_IMPULSE) * scale)

	recoilPositionSpring:Impulse(
		Vector3.new(
			rng:NextNumber(-VIEW_POSITION_KICK_X, VIEW_POSITION_KICK_X) * scale,
			rng:NextNumber(0.25, VIEW_POSITION_KICK_Y) * scale,
			VIEW_POSITION_KICK_Z * scale
		)
	)
	recoilRotationSpring:Impulse(
		Vector3.new(
			VIEW_PITCH_KICK * scale,
			rng:NextNumber(-VIEW_YAW_KICK, VIEW_YAW_KICK) * scale,
			rng:NextNumber(-VIEW_ROLL_KICK, VIEW_ROLL_KICK) * scale
		)
	)

	flashSlideHoldUntil = now + SLIDE_HOLD_TIME
	slideSpring.Target = SLIDE_TRAVEL
	fovKickSpring:Impulse(if adsActive then FOV_KICK_ADS else FOV_KICK_HIP)

	SoundHelper.play("WeaponShot", {
		volume = 0.72,
		playbackSpeed = rng:NextNumber(0.97, 1.03),
	})

	for _, listener in ipairs(shotListeners) do
		local ok, err = pcall(listener, adsActive)
		if not ok then
			warn("[WeaponFeedbackController] Shot listener failed: " .. tostring(err))
		end
	end
end

function WeaponFeedbackController.getCameraOffset(): Vector3
	return Vector3.new(cameraPitchSpring.Value, cameraYawSpring.Value, 0)
end

function WeaponFeedbackController.getViewmodelRecoilCFrame(): CFrame
	local position = recoilPositionSpring.Value
	local rotation = recoilRotationSpring.Value
	return CFrame.new(position) * CFrame.Angles(rotation.X, rotation.Y, rotation.Z)
end

function WeaponFeedbackController.getFovKickOffset(): number
	return fovKickSpring.Value
end

function WeaponFeedbackController.getSlideOffset(): number
	return math.clamp(slideSpring.Value, 0, SLIDE_TRAVEL * 1.15)
end

function WeaponFeedbackController.reset(): ()
	cameraPitchSpring:SnapTo(0)
	cameraYawSpring:SnapTo(0)
	recoilPositionSpring:SnapTo(Vector3.zero)
	recoilRotationSpring:SnapTo(Vector3.zero)
	slideSpring:SnapTo(0)
	fovKickSpring:SnapTo(0)
	flashSlideHoldUntil = 0
end

function WeaponFeedbackController.stop(): ()
	if not started then
		return
	end
	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)
	WeaponFeedbackController.reset()
	table.clear(shotListeners)
	table.clear(guardHitListeners)
	binding = nil
	muzzleWorldCFrame = nil
end

return WeaponFeedbackController
