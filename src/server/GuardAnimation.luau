--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StealthConfig = require(Shared.StealthConfig)

export type GuardAnimation = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	animator: Animator,
	idleTrack: AnimationTrack,
	walkTrack: AnimationTrack,
	runTrack: AnimationTrack,
	idleWeight: number,
	walkWeight: number,
	runWeight: number,
	walkSpeedScale: number,
	runSpeedScale: number,
	replicateAccumulator: number,
	active: boolean,
	neutralized: boolean,
}

local MIN_TRACK_WEIGHT = 0.001

local GuardAnimation = {}

local function findFolderAnimation(model: Model, childName: string): Animation?
	local folder = model:FindFirstChild(StealthConfig.ANIMATION.IDLE_FOLDER_NAME)
	if folder == nil then
		return nil
	end
	local child = folder:FindFirstChild(childName)
	if child ~= nil and child:IsA("Animation") then
		return child
	end
	return nil
end

local function findLegacyAnimation(model: Model, folderName: string, childName: string): Animation?
	local animate = model:FindFirstChild("Animate")
	if animate == nil then
		return nil
	end
	local group = animate:FindFirstChild(folderName)
	if group == nil then
		return nil
	end
	local child = group:FindFirstChild(childName)
	if child ~= nil and child:IsA("Animation") then
		return child
	end
	return nil
end

local function resolveAnimations(model: Model): (Animation?, Animation?, Animation?)
	local cfg = StealthConfig.ANIMATION
	local idle = findFolderAnimation(model, cfg.IDLE_NAME) or findLegacyAnimation(model, "idle", "Animation1")
	local walk = findFolderAnimation(model, cfg.WALK_NAME) or findLegacyAnimation(model, "walk", "WalkAnim")
	local run = findFolderAnimation(model, cfg.RUN_NAME) or findLegacyAnimation(model, "run", "RunAnim")
	return idle, walk, run
end

local function applyReplicatedAnimationState(anim: GuardAnimation): ()
	anim.idleTrack:AdjustWeight(math.max(anim.idleWeight, MIN_TRACK_WEIGHT), 0)
	anim.walkTrack:AdjustWeight(math.max(anim.walkWeight, MIN_TRACK_WEIGHT), 0)
	anim.runTrack:AdjustWeight(math.max(anim.runWeight, MIN_TRACK_WEIGHT), 0)
end

local function playCleanIdle(anim: GuardAnimation): ()
	anim.idleWeight = 1
	anim.walkWeight = 0
	anim.runWeight = 0
	anim.walkSpeedScale = 1
	anim.runSpeedScale = 1
	anim.replicateAccumulator = 0
	anim.active = true
	anim.neutralized = false

	anim.idleTrack:Play(0.05, 1, 1)
	anim.idleTrack.TimePosition = 0
	anim.walkTrack:Play(0.05, 1, 1)
	anim.walkTrack.TimePosition = 0
	anim.runTrack:Play(0.05, 1, 1)
	anim.runTrack.TimePosition = 0
	applyReplicatedAnimationState(anim)
end

function GuardAnimation.new(model: Model, humanoid: Humanoid): GuardAnimation?
	local rootInstance = model:FindFirstChild("HumanoidRootPart")
	if rootInstance == nil or not rootInstance:IsA("BasePart") then
		return nil
	end
	local idle, walk, run = resolveAnimations(model)
	if idle == nil or walk == nil or run == nil then
		return nil
	end

	local animator = humanoid:FindFirstChildOfClass("Animator")
	if animator == nil then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end

	local loadSuccess, idleTrack, walkTrack, runTrack = pcall(function()
		local loadedIdle = animator:LoadAnimation(idle)
		local loadedWalk = animator:LoadAnimation(walk)
		local loadedRun = animator:LoadAnimation(run)
		return loadedIdle, loadedWalk, loadedRun
	end)

	if not loadSuccess or idleTrack == nil or walkTrack == nil or runTrack == nil then
		return nil
	end

	local typedIdle = idleTrack :: AnimationTrack
	local typedWalk = walkTrack :: AnimationTrack
	local typedRun = runTrack :: AnimationTrack
	typedIdle.Looped = true
	typedWalk.Looped = true
	typedRun.Looped = true
	typedIdle.Priority = Enum.AnimationPriority.Core
	typedWalk.Priority = Enum.AnimationPriority.Movement
	typedRun.Priority = Enum.AnimationPriority.Movement

	local anim: GuardAnimation = {
		model = model,
		humanoid = humanoid,
		root = rootInstance :: BasePart,
		animator = animator,
		idleTrack = typedIdle,
		walkTrack = typedWalk,
		runTrack = typedRun,
		idleWeight = 1,
		walkWeight = 0,
		runWeight = 0,
		walkSpeedScale = 1,
		runSpeedScale = 1,
		replicateAccumulator = 0,
		active = true,
		neutralized = false,
	}

	playCleanIdle(anim)
	return anim
end

function GuardAnimation.update(anim: GuardAnimation?, deltaTime: number): ()
	if anim == nil or not anim.active or anim.neutralized then
		return
	end

	local dt = math.clamp(deltaTime, 0, 0.1)
	if dt <= 0 then
		return
	end

	local cfg = StealthConfig.ANIMATION
	local velocity = anim.root.AssemblyLinearVelocity
	local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude

	local moveAlpha = math.clamp((speed - cfg.MOVE_START_SPEED) / cfg.MOVE_BLEND_RANGE, 0, 1)
	local runAlpha = math.clamp((speed - cfg.RUN_START_SPEED) / cfg.RUN_BLEND_RANGE, 0, 1)
	local targetIdle = 1 - moveAlpha
	local targetWalk = moveAlpha * (1 - runAlpha)
	local targetRun = moveAlpha * runAlpha

	local blEnd = 1 - math.exp(-cfg.WEIGHT_SMOOTH_RATE * dt)
	anim.idleWeight += (targetIdle - anim.idleWeight) * blEnd
	anim.walkWeight += (targetWalk - anim.walkWeight) * blEnd
	anim.runWeight += (targetRun - anim.runWeight) * blEnd

	local targetWalkSpeed = math.clamp(speed / cfg.WALK_SPEED_REFERENCE, 0.7, 1.35)
	local targetRunSpeed = math.clamp(speed / cfg.RUN_SPEED_REFERENCE, 0.75, 1.3)
	anim.walkSpeedScale += (targetWalkSpeed - anim.walkSpeedScale) * blEnd
	anim.runSpeedScale += (targetRunSpeed - anim.runSpeedScale) * blEnd

	anim.replicateAccumulator += dt
	if anim.replicateAccumulator >= cfg.REPLICATE_INTERVAL then
		anim.replicateAccumulator = 0
		applyReplicatedAnimationState(anim)
	end
end

function GuardAnimation.stop(anim: GuardAnimation?): ()
	if anim == nil then
		return
	end
	anim.active = false
	anim.neutralized = true
	anim.idleWeight = 0
	anim.walkWeight = 0
	anim.runWeight = 0
	anim.replicateAccumulator = 0
	anim.idleTrack:Stop(0.15)
	anim.walkTrack:Stop(0.15)
	anim.runTrack:Stop(0.15)
end

function GuardAnimation.reset(anim: GuardAnimation?): ()
	if anim == nil then
		return
	end
	anim.idleTrack:Stop(0)
	anim.walkTrack:Stop(0)
	anim.runTrack:Stop(0)
	anim.idleTrack.TimePosition = 0
	anim.walkTrack.TimePosition = 0
	anim.runTrack.TimePosition = 0
	anim.idleWeight = 0
	anim.walkWeight = 0
	anim.runWeight = 0
	anim.walkSpeedScale = 1
	anim.runSpeedScale = 1
	anim.replicateAccumulator = 0
	playCleanIdle(anim)
end

function GuardAnimation.destroy(anim: GuardAnimation?): ()
	if anim == nil then
		return
	end
	anim.active = false
	anim.neutralized = true
	anim.idleTrack:Stop(0)
	anim.walkTrack:Stop(0)
	anim.runTrack:Stop(0)
end

return GuardAnimation
