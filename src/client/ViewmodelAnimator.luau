--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)

local RELOAD_TILT_POSITION = Vector3.new(0.02, -0.055, 0.035)
local RELOAD_TILT_ROTATION = Vector3.new(math.rad(-17), math.rad(-8), math.rad(12))
local MAGAZINE_EXIT_POSITION = Vector3.new(0, -0.15, 0.015)
local MAGAZINE_EXIT_ROTATION = Vector3.new(math.rad(-8), 0, math.rad(14))
local MAGAZINE_SEAT_IMPULSE = 0.95
local MAGAZINE_SEAT_FREQUENCY = 22
local MAGAZINE_SEAT_DAMPING = 0.55
local RELOAD_SLIDE_TRAVEL = 0.082

local INSPECT_POSITION = Vector3.new(-0.025, 0.045, 0.035)
local INSPECT_ROTATION = Vector3.new(math.rad(6), math.rad(52), math.rad(-32))
local INSPECT_HOLD_END = 1.24
local INSPECT_HARD_END = 1.6
local INSPECT_FREQUENCY = 12
local INSPECT_DAMPING = 0.92

-- Slightly slower than before so drawing the carbine reads as deliberate.
local EQUIP_FREQUENCY = 4.1
local EQUIP_DAMPING = 0.58
local EQUIP_ROTATION_SNAP = Vector3.new(math.rad(-18), math.rad(20), math.rad(-26))
local EQUIP_ROTATION_IMPULSE = Vector3.new(math.rad(-40), math.rad(55), math.rad(-70))
local EQUIP_POSITION_SNAP = Vector3.new(0, -0.012, 0.06)
local EQUIP_POSITION_IMPULSE = Vector3.new(0, 0, 0.4)
local EQUIP_HOLD_TIME = 0.38
local HOLSTER_ROTATION_SNAP = Vector3.new(math.rad(8), math.rad(-6), math.rad(13))

local ViewmodelAnimator = {}

local reloadActive = false
local reloadElapsed = 0
local reloadDuration = 2
local reloadSeatTriggered = false

local inspectShowing = false
local inspectElapsed = 0
local equipShowing = false
local equipElapsed = 0

local magSeatSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, MAGAZINE_SEAT_FREQUENCY, MAGAZINE_SEAT_DAMPING)
local inspectWeightSpring: Spring.Spring<number> = Spring.new(0, INSPECT_FREQUENCY, INSPECT_DAMPING)
local equipSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, EQUIP_FREQUENCY, EQUIP_DAMPING)
local equipPositionSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, EQUIP_FREQUENCY, EQUIP_DAMPING)

local function smoothStep(value: number): number
	local t = math.clamp(value, 0, 1)
	return t * t * (3 - 2 * t)
end

local function easeOutCubic(value: number): number
	local t = 1 - math.clamp(value, 0, 1)
	return 1 - t * t * t
end

local function ramp(value: number, startAt: number, endAt: number): number
	if endAt <= startAt then
		return if value >= endAt then 1 else 0
	end
	return math.clamp((value - startAt) / (endAt - startAt), 0, 1)
end

local function reloadTiltWeight(): number
	if not reloadActive or reloadDuration <= 0 then
		return 0
	end
	local t = math.clamp(reloadElapsed / reloadDuration, 0, 1)
	local enter = smoothStep(ramp(t, 0, 0.16))
	local exit = smoothStep(ramp(t, 0.8, 1))
	return enter * (1 - exit)
end

local function magazineOutWeight(): number
	if not reloadActive or reloadDuration <= 0 then
		return 0
	end
	local t = math.clamp(reloadElapsed / reloadDuration, 0, 1)
	if t < 0.18 then
		return 0
	elseif t < 0.5 then
		return easeOutCubic(ramp(t, 0.18, 0.5))
	elseif t < 0.58 then
		return 1
	elseif t < 0.8 then
		return 1 - smoothStep(ramp(t, 0.58, 0.8))
	end
	return 0
end

local function reloadSlideWeight(): number
	if not reloadActive or reloadDuration <= 0 then
		return 0
	end
	local t = math.clamp(reloadElapsed / reloadDuration, 0, 1)
	if t < 0.82 then
		return 0
	elseif t < 0.9 then
		return smoothStep(ramp(t, 0.82, 0.9))
	elseif t < 0.94 then
		return 1
	elseif t < 0.99 then
		return 1 - smoothStep(ramp(t, 0.94, 0.99))
	end
	return 0
end

function ViewmodelAnimator.start(): ()
	ViewmodelAnimator.reset()
end

function ViewmodelAnimator.reset(): ()
	reloadActive = false
	reloadElapsed = 0
	reloadDuration = 2
	reloadSeatTriggered = false
	inspectShowing = false
	inspectElapsed = 0
	equipShowing = false
	equipElapsed = 0
	magSeatSpring:SnapTo(Vector3.zero)
	inspectWeightSpring:SnapTo(0)
	equipSpring:SnapTo(Vector3.zero)
	equipPositionSpring:SnapTo(Vector3.zero)
end

function ViewmodelAnimator.stop(): ()
	ViewmodelAnimator.reset()
end

function ViewmodelAnimator.notifyReloadStarted(remaining: number): ()
	reloadActive = true
	reloadElapsed = 0
	reloadDuration = math.clamp(if remaining > 0 then remaining else 2, 0.4, 2.5)
	reloadSeatTriggered = false
	magSeatSpring:SnapTo(Vector3.zero)
	ViewmodelAnimator.cancelInspect()
end

function ViewmodelAnimator.notifyReloadFinished(): ()
	if not reloadActive or reloadDuration <= 0 then
		return
	end
	local t = reloadElapsed / reloadDuration
	if t < 0.72 then
		ViewmodelAnimator.cancelReload()
	end
end

function ViewmodelAnimator.cancelReload(): ()
	reloadActive = false
	reloadElapsed = 0
	reloadSeatTriggered = false
	magSeatSpring:SnapTo(Vector3.zero)
end

function ViewmodelAnimator.triggerEquip(): ()
	equipShowing = true
	equipElapsed = 0
	equipSpring:SnapTo(EQUIP_ROTATION_SNAP)
	equipSpring:Impulse(EQUIP_ROTATION_IMPULSE)
	equipPositionSpring:SnapTo(EQUIP_POSITION_SNAP)
	equipPositionSpring:Impulse(EQUIP_POSITION_IMPULSE)
end

function ViewmodelAnimator.triggerHolster(): ()
	equipShowing = false
	equipElapsed = 0
	equipSpring:SnapTo(HOLSTER_ROTATION_SNAP)
	equipPositionSpring:SnapTo(Vector3.zero)
end

function ViewmodelAnimator.startInspect(): ()
	inspectShowing = true
	inspectElapsed = 0
end

function ViewmodelAnimator.cancelInspect(): ()
	inspectShowing = false
end

function ViewmodelAnimator.isInspecting(): boolean
	return inspectShowing or math.abs(inspectWeightSpring.Value) > 0.02
end

function ViewmodelAnimator.isReloading(): boolean
	return reloadActive
end

function ViewmodelAnimator.step(deltaTime: number): ()
	local dt = math.clamp(deltaTime, 0, 0.1)

	if reloadActive then
		reloadElapsed += dt
		local t = reloadElapsed / math.max(reloadDuration, 0.001)
		if not reloadSeatTriggered and t >= 0.78 then
			reloadSeatTriggered = true
			magSeatSpring:Impulse(Vector3.new(0, MAGAZINE_SEAT_IMPULSE, 0))
		end
		if t >= 1.08 then
			reloadActive = false
			magSeatSpring:SnapTo(Vector3.zero)
		end
	end
	magSeatSpring.Target = Vector3.zero
	magSeatSpring:Step(dt)

	if inspectShowing then
		inspectElapsed += dt
		if inspectElapsed >= INSPECT_HOLD_END then
			inspectShowing = false
		end
	end
	inspectWeightSpring.Target = if inspectShowing then 1 else 0
	inspectWeightSpring:Step(dt)
	if not inspectShowing and inspectElapsed >= INSPECT_HARD_END and math.abs(inspectWeightSpring.Value) < 0.01 then
		inspectWeightSpring:SnapTo(0)
		inspectElapsed = 0
	end

	if equipShowing then
		equipElapsed += dt
		if equipElapsed >= EQUIP_HOLD_TIME then
			equipShowing = false
		end
	end
	equipSpring.Target = if equipShowing then EQUIP_ROTATION_SNAP else Vector3.zero
	equipSpring:Step(dt)
	equipPositionSpring.Target = if equipShowing then EQUIP_POSITION_SNAP else Vector3.zero
	equipPositionSpring:Step(dt)
end

function ViewmodelAnimator.getPoseOffsetCFrame(): CFrame
	local result = CFrame.identity

	local tiltWeight = reloadTiltWeight()
	if tiltWeight > 0 then
		local pos = RELOAD_TILT_POSITION * tiltWeight
		local rot = RELOAD_TILT_ROTATION * tiltWeight
		result = result * CFrame.new(pos) * CFrame.Angles(rot.X, rot.Y, rot.Z)
	end

	local inspectWeight = inspectWeightSpring.Value
	if math.abs(inspectWeight) > 0.0005 then
		local wobble = math.sin(inspectElapsed * 3.2) * math.rad(3) * inspectWeight
		local pos = INSPECT_POSITION * inspectWeight
		local rot = INSPECT_ROTATION * inspectWeight
		result = result
			* CFrame.new(pos)
			* CFrame.Angles(rot.X, rot.Y + wobble * 0.4, rot.Z + wobble)
	end

	local equipPosition = equipPositionSpring.Value
	if equipPosition.Magnitude > 0.0005 then
		result = result * CFrame.new(equipPosition)
	end
	local equip = equipSpring.Value
	if equip.Magnitude > 0.0005 then
		result = result * CFrame.Angles(equip.X, equip.Y, equip.Z)
	end

	return result
end

function ViewmodelAnimator.getMagazineOffsetCFrame(): CFrame
	local outWeight = magazineOutWeight()
	if outWeight <= 0.0001 then
		return CFrame.identity
	end
	local seat = magSeatSpring.Value
	local rot = MAGAZINE_EXIT_ROTATION * outWeight
	return CFrame.new(MAGAZINE_EXIT_POSITION * outWeight)
		* CFrame.Angles(rot.X, rot.Y, rot.Z)
		* CFrame.new(seat)
end

function ViewmodelAnimator.getSlideOffset(): number
	return RELOAD_SLIDE_TRAVEL * reloadSlideWeight()
end

return ViewmodelAnimator
