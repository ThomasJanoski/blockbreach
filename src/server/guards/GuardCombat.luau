--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

local PlayerHealthService = require(script.Parent.Parent.PlayerHealthService)

type CombatPhase = "Waiting" | "Telegraph" | "Burst" | "Recover"

type CombatRuntime = {
	guardId: string,
	phase: CombatPhase,
	phaseEndsAt: number,
	shotsRemaining: number,
	nextShotAt: number,
	telegraphActive: boolean,
}

export type GuardCombatContext = {
	guardModel: Model,
	guardId: string,
	root: BasePart,
	head: BasePart,
	humanoid: Humanoid,
	state: Types.GuardState,
	visibleTarget: Player?,
	now: number,
	dt: number,
}

local GuardCombat = {}

local combatRuntimes: { [Model]: CombatRuntime } = {}
local rng = Random.new()

local function isFiniteVector(vector: Vector3): boolean
	return vector.X == vector.X
		and vector.Y == vector.Y
		and vector.Z == vector.Z
		and math.abs(vector.X) ~= math.huge
		and math.abs(vector.Y) ~= math.huge
		and math.abs(vector.Z) ~= math.huge
end

local function buildFilter(guardModel: Model): { Instance }
	local filter: { Instance } = { guardModel }
	local waypoints = Workspace:FindFirstChild("Waypoints")
	if waypoints ~= nil then
		table.insert(filter, waypoints)
	end
	return filter
end

local function getTargetPoint(target: Player): Vector3?
	local character = target.Character
	if character == nil then
		return nil
	end
	local torso = character:FindFirstChild("UpperTorso")
	if torso ~= nil and torso:IsA("BasePart") then
		return torso.Position
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root.Position + Vector3.new(0, 1.2, 0)
	end
	return nil
end

local function makeRaycastParams(guardModel: Model): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = buildFilter(guardModel)
	params.RespectCanCollide = false
	params.IgnoreWater = true
	return params
end

local function applySpread(direction: Vector3, spreadDegrees: number): Vector3
	if spreadDegrees <= 0 then
		return direction
	end
	local reference = if math.abs(direction.Y) > 0.95 then Vector3.new(0, 0, 1) else Vector3.new(0, 1, 0)
	local right = direction:Cross(reference).Unit
	local up = right:Cross(direction).Unit
	local angle = rng:NextNumber(0, math.pi * 2)
	local radius = math.tan(math.rad(spreadDegrees)) * math.sqrt(rng:NextNumber())
	local offset = right * (math.cos(angle) * radius) + up * (math.sin(angle) * radius)
	return (direction + offset).Unit
end

local function publishCancel(runtime: CombatRuntime): ()
	if not runtime.telegraphActive then
		return
	end
	runtime.telegraphActive = false
	local event: Types.GuardCombatFxEvent = {
		kind = "Cancel",
		guardId = runtime.guardId,
	}
	Remotes.publishGuardCombatFx(event)
end

local function computeTelegraphEndpoint(ctx: GuardCombatContext, target: Player): (Vector3?, Vector3?)
	local targetPoint = getTargetPoint(target)
	if targetPoint == nil then
		return nil, nil
	end
	local delta = targetPoint - ctx.head.Position
	if delta.Magnitude < 0.05 then
		return nil, nil
	end
	local direction = delta.Unit
	local origin = ctx.head.Position + direction * CombatConfig.GUARD_COMBAT.RAY_START_OFFSET
	local result = Workspace:Raycast(origin, direction * CombatConfig.GUARD_COMBAT.MAX_SHOT_RANGE, makeRaycastParams(ctx.guardModel))
	if result ~= nil then
		local character = target.Character
		if character ~= nil and result.Instance:IsDescendantOf(character) then
			return origin, targetPoint
		end
		return origin, result.Position
	end
	return origin, origin + direction * CombatConfig.GUARD_COMBAT.MAX_SHOT_RANGE
end

local function fireShot(ctx: GuardCombatContext, target: Player): ()
	local targetPoint = getTargetPoint(target)
	if targetPoint == nil then
		return
	end
	local cfg = CombatConfig.GUARD_COMBAT
	local delta = targetPoint - ctx.head.Position
	if delta.Magnitude < 0.05 then
		return
	end
	local baseDirection = delta.Unit
	local origin = ctx.head.Position + baseDirection * cfg.RAY_START_OFFSET
	local direction = applySpread(baseDirection, cfg.SPREAD_DEGREES)
	if not isFiniteVector(direction) or direction.Magnitude < 0.001 then
		return
	end
	direction = direction.Unit

	local result = Workspace:Raycast(origin, direction * cfg.MAX_SHOT_RANGE, makeRaycastParams(ctx.guardModel))
	local hitPosition = if result ~= nil then result.Position else origin + direction * cfg.MAX_SHOT_RANGE
	local hitPlayer = false
	local character = target.Character
	if result ~= nil and character ~= nil and result.Instance:IsDescendantOf(character) then
		if PlayerHealthService.isAlive(target) then
			hitPlayer = PlayerHealthService.applyDamage(target, cfg.SHOT_DAMAGE)
		end
	end

	local event: Types.GuardCombatFxEvent = {
		kind = "Shot",
		guardId = ctx.guardId,
		origin = origin,
		hitPosition = hitPosition,
		hitPlayer = hitPlayer,
	}
	Remotes.publishGuardCombatFx(event)
end

local function cancelRuntime(runtime: CombatRuntime): ()
	publishCancel(runtime)
	runtime.phase = "Waiting"
	runtime.shotsRemaining = 0
	runtime.nextShotAt = 0
	runtime.phaseEndsAt = 0
end

function GuardCombat.step(ctx: GuardCombatContext): ()
	if ctx.state ~= "Combat" then
		local existing = combatRuntimes[ctx.guardModel]
		if existing ~= nil then
			cancelRuntime(existing)
		end
		return
	end

	local runtime = combatRuntimes[ctx.guardModel]
	if runtime == nil then
		runtime = {
			guardId = ctx.guardId,
			phase = "Waiting",
			phaseEndsAt = 0,
			shotsRemaining = 0,
			nextShotAt = 0,
			telegraphActive = false,
		}
		combatRuntimes[ctx.guardModel] = runtime
	end
	runtime.guardId = ctx.guardId

	local cmd = CombatConfig.GUARD_COMBAT
	local now = ctx.now
	local targetInstance = ctx.visibleTarget
	local target: Player? = nil
	if targetInstance ~= nil and PlayerHealthService.isAlive(targetInstance) and getTargetPoint(targetInstance) ~= nil then
		target = targetInstance
	end

	if target == nil then
		cancelRuntime(runtime)
		return
	end
	local targetPlayer = target :: Player

	if runtime.phase == "Waiting" then
		local origin, endpoint = computeTelegraphEndpoint(ctx, targetPlayer)
		if origin == nil or endpoint == nil then
			return
		end
		runtime.phase = "Telegraph"
		runtime.phaseEndsAt = now + cmd.TELEGRAPH_TIME
		runtime.telegraphActive = true
		local event: Types.GuardCombatFxEvent = {
			kind = "Telegraph",
			guardId = runtime.guardId,
			origin = origin,
			target = endpoint,
			duration = cmd.TELEGRAPH_TIME,
		}
		Remotes.publishGuardCombatFx(event)
		return
	end

	if runtime.phase == "Telegraph" then
		if now < runtime.phaseEndsAt then
			return
		end
		publishCancel(runtime)
		runtime.phase = "Burst"
		runtime.shotsRemaining = cmd.BURST_SIZE
		runtime.nextShotAt = now
	end

	if runtime.phase == "Burst" then
		while runtime.shotsRemaining > 0 and now >= runtime.nextShotAt do
			fireShot(ctx, targetPlayer)
			runtime.shotsRemaining -= 1
			runtime.nextShotAt += cmd.SHOT_INTERVAL
		end
		if runtime.shotsRemaining <= 0 then
			runtime.phase = "Recover"
			runtime.phaseEndsAt = now + cmd.BURST_COOLDOWN
		end
		return
	end

	if runtime.phase == "Recover" then
		if now >= runtime.phaseEndsAt then
			runtime.phase = "Waiting"
			runtime.phaseEndsAt = 0
		end
	end
end

function GuardCombat.cancel(guardModel: Model): ()
	local runtime = combatRuntimes[guardModel]
	if runtime ~= nil then
		cancelRuntime(runtime)
	end
end

function GuardCombat.resetForRound(): ()
	for _, runtime in pairs(combatRuntimes) do
		cancelRuntime(runtime)
	end
	table.clear(combatRuntimes)
end

function GuardCombat.stop(): ()
	GuardCombat.resetForRound()
end

return GuardCombat
