--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

export type GuardRig = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	head: BasePart?,
	neckJoint: Instance?,
	waistJoint: Instance?,
	neckBaseC0: CFrame?,
	waistBaseC0: CFrame?,
	neckBaseTransform: CFrame?,
	waistBaseTransform: CFrame?,
	currentYaw: number,
	currentPitch: number,
	facingAttachment: Attachment?,
	facingConstraint: AlignOrientation?,
}

local GuardRig = {}

local function flatUnit(vector: Vector3): Vector3?
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < 0.001 then
		return nil
	end
	return flat.Unit
end

local function cacheJoint(joint: Instance?): (CFrame?, CFrame?)
	if joint == nil then
		return nil, nil
	end
	if joint:IsA("Motor6D") then
		return joint.C0, nil
	elseif joint:IsA("AnimationConstraint") then
		return nil, joint.Transform
	end
	return nil, nil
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

	local neckJoint = model:FindFirstChild("Neck", true)
	if neckJoint ~= nil and not neckJoint:IsA("Motor6D") and not neckJoint:IsA("AnimationConstraint") then
		neckJoint = nil
	end
	local waistJoint = model:FindFirstChild("Waist", true)
	if waistJoint ~= nil and not waistJoint:IsA("Motor6D") and not waistJoint:IsA("AnimationConstraint") then
		waistJoint = nil
	end

	local neckBaseC0, neckBaseTransform = cacheJoint(neckJoint)
	local waistBaseC0, waistBaseTransform = cacheJoint(waistJoint)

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

	return {
		model = model,
		humanoid = humanoid,
		root = root,
		head = head,
		neckJoint = neckJoint,
		waistJoint = waistJoint,
		neckBaseC0 = neckBaseC0,
		waistBaseC0 = waistBaseC0,
		neckBaseTransform = neckBaseTransform,
		waistBaseTransform = waistBaseTransform,
		currentYaw = 0,
		currentPitch = 0,
		facingAttachment = attachment,
		facingConstraint = align,
	}
end

local function applyJointRotation(
	joint: Instance?,
	baseC0: CFrame?,
	baseTransform: CFrame?,
	rotation: CFrame
): ()
	if joint == nil or joint.Parent == nil then
		return
	end
	if joint:IsA("Motor6D") and baseC0 ~= nil then
		joint.C0 = rotation * baseC0
	elseif joint:IsA("AnimationConstraint") and baseTransform ~= nil then
		joint.Transform = rotation * baseTransform
	end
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

	applyJointRotation(
		rig.neckJoint,
		rig.neckBaseC0,
		rig.neckBaseTransform,
		CFrame.Angles(neckPitch, neckYaw, 0)
	)
	applyJointRotation(
		rig.waistJoint,
		rig.waistBaseC0,
		rig.waistBaseTransform,
		CFrame.Angles(waistPitch, waistYaw, 0)
	)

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
	applyJointRotation(rig.neckJoint, rig.neckBaseC0, nil, CFrame.identity)
	applyJointRotation(rig.waistJoint, rig.waistBaseC0, nil, CFrame.identity)

	if rig.neckJoint ~= nil and rig.neckJoint:IsA("AnimationConstraint") and rig.neckBaseTransform ~= nil then
		rig.neckJoint.Transform = rig.neckBaseTransform
	end
	if rig.waistJoint ~= nil and rig.waistJoint:IsA("AnimationConstraint") and rig.waistBaseTransform ~= nil then
		rig.waistJoint.Transform = rig.waistBaseTransform
	end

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
