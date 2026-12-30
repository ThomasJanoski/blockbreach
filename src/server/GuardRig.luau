--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

export type GuardRig = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	head: BasePart?,
	animator: Animator?,
	neckJoint: Instance?,
	waistJoint: Instance?,
	flashlight: SpotLight?,
	currentYaw: number,
	currentPitch: number,
	neckOffset: CFrame,
	waistOffset: CFrame,
	appliedNeckOffset: CFrame,
	appliedWaistOffset: CFrame,
	offsetApplied: boolean,
	facingAttachment: Attachment?,
	facingConstraint: AlignOrientation?,
	preAnimationConnection: RBXScriptConnection?,
	preSimulationConnection: RBXScriptConnection?,
}

local GuardRig = {}

local function flatUnit(vector: Vector3): Vector3?
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < 0.001 then
		return nil
	end
	return flat.Unit
end

local function isSupportedJoint(joint: Instance?): boolean
	return joint ~= nil and (joint:IsA("AnimationConstraint") or joint:IsA("Motor6D"))
end

local function ensureFlashlight(head: BasePart?): SpotLight?
	if head == nil then
		return nil
	end
	local existing = head:FindFirstChild("GuardFlashlight", true)
	if existing ~= nil and existing:IsA("SpotLight") then
		return existing
	end
	local attachment = head:FindFirstChild("FlashlightAttachment")
	if attachment == nil or not attachment:IsA("Attachment") then
		if attachment ~= nil then
			attachment:Destroy()
		end
		local newAttachment = Instance.new("Attachment")
		newAttachment.Name = "FlashlightAttachment"
		newAttachment.CFrame = CFrame.new(0, 0.05, -0.7) * CFrame.Angles(math.rad(-5), 0, 0)
		newAttachment.Parent = head
		attachment = newAttachment
	end
	local light = Instance.new("SpotLight")
	light.Name = "GuardFlashlight"
	light.Face = Enum.NormalId.Front
	light.Angle = 58
	light.Range = 20
	light.Brightness = 1.4
	light.Color = Color3.fromRGB(255, 238, 210)
	light.Shadows = true
	light.Enabled = true
	light.Parent = attachment
	return light
end

local function applyOffset(joint: Instance?, offset: CFrame): CFrame
	if joint == nil or joint.Parent == nil then
		return CFrame.identity
	end
	if joint:IsA("AnimationConstraint") then
		joint.Transform = offset * joint.Transform
		return offset
	elseif joint:IsA("Motor6D") then
		joint.Transform = offset * joint.Transform
		return offset
	end
	return CFrame.identity
end

local function removeAppliedOffset(joint: Instance?, appliedOffset: CFrame): ()
	if joint == nil or joint.Parent == nil then
		return
	end
	if joint:IsA("AnimationConstraint") then
		joint.Transform = appliedOffset:Inverse() * joint.Transform
	elseif joint:IsA("Motor6D") then
		joint.Transform = appliedOffset:Inverse() * joint.Transform
	end
end

local function onPreSimulation(rig: GuardRig): ()
	local animator = rig.animator
	if animator ~= nil and animator.EvaluationThrottled then
		rig.offsetApplied = false
		rig.appliedNeckOffset = CFrame.identity
		rig.appliedWaistOffset = CFrame.identity
		return
	end

	local appliedAny = false
	local neckApplied = applyOffset(rig.neckJoint, rig.neckOffset)
	if neckApplied ~= CFrame.identity or (rig.neckJoint ~= nil and rig.neckJoint.Parent ~= nil and isSupportedJoint(rig.neckJoint)) then
		appliedAny = true
	end
	local waistApplied = applyOffset(rig.waistJoint, rig.waistOffset)
	if waistApplied ~= CFrame.identity or (rig.waistJoint ~= nil and rig.waistJoint.Parent ~= nil and isSupportedJoint(rig.waistJoint)) then
		appliedAny = true
	end

	rig.appliedNeckOffset = neckApplied
	rig.appliedWaistOffset = waistApplied
	rig.offsetApplied = appliedAny
end

function GuardRig.new(model: Model): GuardRig?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local rootInstance = model:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or rootInstance == nil or not rootInstance:IsA("BasePart") then
		return nil
	end
	local root = rootInstance :: BasePart

	local headInstance = model:FindFirstChild("Head")
	local head = if headInstance ~= nil and headInstance:IsA("BasePart") then headInstance else nil
	local animator = humanoid:FindFirstChildOfClass("Animator")

	local neckJoint = model:FindFirstChild("Neck", true)
	if not isSupportedJoint(neckJoint) then
		neckJoint = nil
	end
	local waistJoint = model:FindFirstChild("Waist", true)
	if not isSupportedJoint(waistJoint) then
		waistJoint = nil
	end

	local attachment = Instance.new("Attachment")
	attachment.Name = "GuardFacingAttachment"
	attachment.Parent = root

	local align = Instance.new("AlignOrientation")
	align.Name = "GuardFacingConstraint"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.PrimaryAxisOnly = false
	align.RigidityEnabled = false
	align.Responsiveness = StealthConfig.GUARD.BODY_ROTATION_RESPONSIVENESS
	align.MaxTorque = math.huge
	align.Enabled = false
	align.Parent = root

	humanoid.AutoRotate = true

	local rig: GuardRig = {
		model = model,
		humanoid = humanoid,
		root = root,
		head = head,
		animator = animator,
		neckJoint = neckJoint,
		waistJoint = waistJoint,
		flashlight = ensureFlashlight(head),
		currentYaw = 0,
		currentPitch = 0,
		neckOffset = CFrame.identity,
		waistOffset = CFrame.identity,
		appliedNeckOffset = CFrame.identity,
		appliedWaistOffset = CFrame.identity,
		offsetApplied = false,
		facingAttachment = attachment,
		facingConstraint = align,
		preAnimationConnection = nil,
		preSimulationConnection = nil,
	}

	rig.preAnimationConnection = RunService.PreAnimation:Connect(function()
		rig.offsetApplied = false
		rig.appliedNeckOffset = CFrame.identity
		rig.appliedWaistOffset = CFrame.identity
	end)
	rig.preSimulationConnection = RunService.PreSimulation:Connect(function()
		onPreSimulation(rig)
	end)

	return rig
end

function GuardRig.setFlashlightEnabled(rig: GuardRig, enabled: boolean): ()
	local light = rig.flashlight
	if light == nil or light.Parent == nil then
		return
	end
	light.Enabled = enabled
end

function GuardRig.getTotalYawOffset(rig: GuardRig): number
	return rig.currentYaw
end

function GuardRig.update(rig: GuardRig, deltaTime: number, intent: Types.GuardIntent): ()
	local dt = math.clamp(deltaTime, 0, 0.1)
	local cfg = StealthConfig.GUARD
	local root = rig.root
	local rootCFrame = root.CFrame

	local totalYawLimit = math.rad(cfg.HEAD_LOOK_YAW_LIMIT + cfg.WAIST_LOOK_YAW_LIMIT)
	local totalPitchLimit = math.rad(cfg.HEAD_LOOK_PITCH_LIMIT)

	local targetYaw = 0
	local targetPitch = 0
	local lookTarget = intent.lookTarget
	if lookTarget ~= nil then
		local localTarget = rootCFrame:PointToObjectSpace(lookTarget)
		local flatMagnitude = math.sqrt(localTarget.X * localTarget.X + localTarget.Z * localTarget.Z)
		if flatMagnitude > 0.05 then
			targetYaw = math.atan2(-localTarget.X, -localTarget.Z)
		end
		local distance = localTarget.Magnitude
		if distance > 0.05 then
			targetPitch = math.asin(math.clamp(localTarget.Y / distance, -1, 1))
		end
	end

	targetYaw = math.clamp(targetYaw, -totalYawLimit, totalYawLimit)
	targetPitch = math.clamp(targetPitch, -totalPitchLimit, totalPitchLimit)

	local alpha = 1 - math.exp(-cfg.LOOK_SMOOTHING_RATE * dt)
	rig.currentYaw += (targetYaw - rig.currentYaw) * alpha
	rig.currentPitch += (targetPitch - rig.currentPitch) * alpha

	local totalYaw = math.clamp(rig.currentYaw, -totalYawLimit, totalYawLimit)
	local totalPitch = math.clamp(rig.currentPitch, -totalPitchLimit, totalPitchLimit)

	local waistYawLimit = math.rad(cfg.WAIST_LOOK_YAW_LIMIT)
	local headYawLimit = math.rad(cfg.HEAD_LOOK_YAW_LIMIT)

	local waistYaw = math.clamp(totalYaw * cfg.WAIST_YAW_SHARE, -waistYawLimit, waistYawLimit)
	local neckYaw = math.clamp(totalYaw - waistYaw, -headYawLimit, headYawLimit)
	local waistPitch = totalPitch * cfg.WAIST_PITCH_SHARE
	local neckPitch = totalPitch - waistPitch

	rig.neckOffset = CFrame.Angles(neckPitch, neckYaw, 0)
	rig.waistOffset = CFrame.Angles(waistPitch, waistYaw, 0)

	local isWalking = intent.moveTarget ~= nil and intent.walkSpeed > 0.01
	local keepFacingTarget = intent.strafeDirection ~= nil and intent.walkSpeed > 0.01
	local align = rig.facingConstraint

	if isWalking and not keepFacingTarget then
		if not rig.humanoid.AutoRotate then
			rig.humanoid.AutoRotate = true
		end
		if align ~= nil and align.Enabled then
			align.Enabled = false
		end
		return
	end

	if rig.humanoid.AutoRotate then
		rig.humanoid.AutoRotate = false
	end

	if align ~= nil then
		if not align.Enabled then
			align.Enabled = true
		end

		local faceDirection: Vector3? = nil
		if intent.bodyFaceTarget ~= nil then
			faceDirection = flatUnit(intent.bodyFaceTarget - root.Position)
		end
		if faceDirection == nil then
			faceDirection = flatUnit(rootCFrame.LookVector)
		end
		if faceDirection == nil then
			faceDirection = Vector3.new(0, 0, -1)
		end
		align.CFrame = CFrame.lookAt(Vector3.zero, faceDirection)
	end
end

function GuardRig.destroy(rig: GuardRig): ()
	if rig.preAnimationConnection ~= nil then
		rig.preAnimationConnection:Disconnect()
		rig.preAnimationConnection = nil
	end
	if rig.preSimulationConnection ~= nil then
		rig.preSimulationConnection:Disconnect()
		rig.preSimulationConnection = nil
	end

	if rig.offsetApplied then
		removeAppliedOffset(rig.neckJoint, rig.appliedNeckOffset)
		removeAppliedOffset(rig.waistJoint, rig.appliedWaistOffset)
	end
	rig.neckOffset = CFrame.identity
	rig.waistOffset = CFrame.identity
	rig.appliedNeckOffset = CFrame.identity
	rig.appliedWaistOffset = CFrame.identity
	rig.offsetApplied = false
	rig.neckJoint = nil
	rig.waistJoint = nil
	if rig.flashlight ~= nil and rig.flashlight.Parent ~= nil then
		rig.flashlight.Enabled = false
	end
	rig.flashlight = nil

	if rig.humanoid.Parent ~= nil then
		rig.humanoid.AutoRotate = true
	end

	if rig.facingConstraint ~= nil then
		rig.facingConstraint:Destroy()
		rig.facingConstraint = nil
	end
	if rig.facingAttachment ~= nil then
		rig.facingAttachment:Destroy()
		rig.facingAttachment = nil
	end
end

return GuardRig
