--!strict

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SecurityConfig = require(Shared.SecurityConfig)
local Spring = require(Shared.Spring)

type BreakerRuntime = {
	instance: Instance,
	lever: Model,
	box: BasePart,
	restPivot: CFrame,
	angleSpring: Spring.Spring<number>,
	lastDisabled: boolean,
	connections: { RBXScriptConnection },
}

local RENDER_BIND_NAME = "BlockBreachPowerBreakerFx"
-- Both breakers face +Z. With the lever pivot at the hub, a positive rotation
-- around local X moves LeverGrip down and outward in front of the box
-- (PowerBreaker: y 1.308 -> 1.074, z -30.556 -> -30.328).
local LEVER_DOWN_ANGLE = math.rad(78)
local LEVER_FREQUENCY = 13
local LEVER_DAMPING = 0.82
local SCAN_INTERVAL = 1

local SPARK_COLORS = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(170, 240, 255)),
	ColorSequenceKeypoint.new(0.45, Color3.fromRGB(80, 200, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(35, 90, 160)),
})

local PowerBreakerFxController = {}

local started = false
local rng = Random.new()
local breakers: { [Instance]: BreakerRuntime } = {}
local pendingRetries: { [Instance]: RBXScriptConnection } = {}
local tagConnections: { RBXScriptConnection } = {}

local fxFolder: Folder? = nil
local sparkPart: Part? = nil
local sparkEmitter: ParticleEmitter? = nil
local sparkLight: PointLight? = nil
local sparkFlashUntil = 0
local scanAccumulator = 0

local function ensureFxFolder(): Folder
	local folder = fxFolder
	if folder ~= nil and folder.Parent ~= nil then
		return folder
	end
	folder = Instance.new("Folder")
	folder.Name = "ClientPowerBreakerFx"
	folder.Parent = Workspace
	fxFolder = folder
	return folder
end

local function ensureSparkEmitter(): boolean
	local part = sparkPart
	local emitter = sparkEmitter
	if part ~= nil and part.Parent ~= nil and emitter ~= nil and emitter.Parent ~= nil then
		return true
	end
	local folder = ensureFxFolder()

	part = Instance.new("Part")
	part.Name = "PowerBreakerSparkEmitter"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Transparency = 1
	part.Size = Vector3.new(0.05, 0.05, 0.05)
	part.CFrame = CFrame.new(0, -1000, 0)
	part.Parent = folder

	emitter = Instance.new("ParticleEmitter")
	emitter.Name = "BreakerSparks"
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.Lifetime = NumberRange.new(0.18, 0.36)
	emitter.Speed = NumberRange.new(6, 11)
	emitter.SpreadAngle = Vector2.new(55, 55)
	emitter.Acceleration = Vector3.new(0, -22, 0)
	emitter.Drag = 2.5
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.055),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(0.55, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Color = SPARK_COLORS
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.Parent = part

	local light = Instance.new("PointLight")
	light.Name = "SparkFlash"
	light.Color = Color3.fromRGB(100, 215, 255)
	light.Brightness = 2.2
	light.Range = 4.5
	light.Shadows = false
	light.Enabled = false
	light.Parent = part

	sparkPart = part
	sparkEmitter = emitter
	sparkLight = light
	return true
end

local function emitSparks(box: BasePart): ()
	if not ensureSparkEmitter() then
		return
	end
	local part = sparkPart
	local emitter = sparkEmitter
	local light = sparkLight
	if part == nil or emitter == nil then
		return
	end
	local base = box.CFrame * CFrame.new(0, 0.16, 0.37) * CFrame.Angles(0, math.pi, 0)
	part.CFrame = base
	emitter:Emit(rng:NextInteger(14, 22))
	if light ~= nil then
		light.Enabled = true
		sparkFlashUntil = os.clock() + 0.08
	end
end

local function applyLever(runtime: BreakerRuntime): ()
	if runtime.lever.Parent == nil then
		return
	end
	local angle = runtime.angleSpring.Value
	runtime.lever:PivotTo(runtime.restPivot * CFrame.Angles(angle, 0, 0))
end

local function onDisabledChanged(runtime: BreakerRuntime, rawValue: unknown): ()
	local disabled = rawValue == true
	if disabled == runtime.lastDisabled then
		return
	end
	runtime.lastDisabled = disabled
	if disabled then
		runtime.angleSpring.Target = LEVER_DOWN_ANGLE
		runtime.angleSpring:Impulse(2.5)
		emitSparks(runtime.box)
	else
		runtime.angleSpring.Target = 0
	end
end

local function clearPendingRetry(instance: Instance): ()
	local connection = pendingRetries[instance]
	if connection ~= nil then
		pendingRetries[instance] = nil
		connection:Disconnect()
	end
end

local function unregisterBreaker(instance: Instance): ()
	clearPendingRetry(instance)
	local runtime = breakers[instance]
	if runtime == nil then
		return
	end
	breakers[instance] = nil
	for _, connection in ipairs(runtime.connections) do
		connection:Disconnect()
	end
	table.clear(runtime.connections)
end

local function registerBreaker(instance: Instance): boolean
	if breakers[instance] ~= nil then
		return true
	end
	local leverInstance = instance:FindFirstChild("BreakerLever", true)
	local boxInstance = instance:FindFirstChild("BreakerBox", true)
	if
		leverInstance == nil
		or not leverInstance:IsA("Model")
		or boxInstance == nil
		or not boxInstance:IsA("BasePart")
	then
		return false
	end
	local lever = leverInstance :: Model
	local box = boxInstance :: BasePart
	local initiallyDisabled = instance:GetAttribute(SecurityConfig.ATTRIBUTES.IS_DISABLED) == true

	local angleSpring: Spring.Spring<number> = Spring.new(
		if initiallyDisabled then LEVER_DOWN_ANGLE else 0,
		LEVER_FREQUENCY,
		LEVER_DAMPING
	)
	angleSpring.Target = if initiallyDisabled then LEVER_DOWN_ANGLE else 0

	local runtime: BreakerRuntime = {
		instance = instance,
		lever = lever,
		box = box,
		restPivot = lever:GetPivot(),
		angleSpring = angleSpring,
		lastDisabled = initiallyDisabled,
		connections = {},
	}
	breakers[instance] = runtime
	applyLever(runtime)

	table.insert(
		runtime.connections,
		instance:GetAttributeChangedSignal(SecurityConfig.ATTRIBUTES.IS_DISABLED):Connect(function()
			onDisabledChanged(runtime, instance:GetAttribute(SecurityConfig.ATTRIBUTES.IS_DISABLED))
		end)
	)
	table.insert(
		runtime.connections,
		instance.Destroying:Connect(function()
			unregisterBreaker(instance)
		end)
	)
	clearPendingRetry(instance)
	return true
end

local function registerBreakerWhenReady(instance: Instance): ()
	if breakers[instance] ~= nil then
		return
	end
	if registerBreaker(instance) then
		return
	end
	if pendingRetries[instance] ~= nil then
		return
	end
	local connection = instance.DescendantAdded:Connect(function()
		if breakers[instance] == nil then
			registerBreaker(instance)
		end
	end)
	pendingRetries[instance] = connection
	task.delay(10, function()
		if pendingRetries[instance] == connection and breakers[instance] == nil then
			clearPendingRetry(instance)
		end
	end)
end

local function onRenderStep(deltaTime: number): ()
	if not started then
		return
	end
	local dt = math.clamp(deltaTime, 0, 0.1)
	local now = os.clock()

	if sparkFlashUntil > 0 and now >= sparkFlashUntil then
		sparkFlashUntil = 0
		local light = sparkLight
		if light ~= nil and light.Parent ~= nil then
			light.Enabled = false
		end
	end

	for _, runtime in pairs(breakers) do
		runtime.angleSpring:Step(dt)
		applyLever(runtime)
	end

	scanAccumulator += dt
	if scanAccumulator >= SCAN_INTERVAL then
		scanAccumulator = 0
		for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.POWER_BREAKER)) do
			if breakers[instance] == nil and pendingRetries[instance] == nil then
				registerBreakerWhenReady(instance)
			end
		end
	end
end

function PowerBreakerFxController.start(): ()
	if started then
		return
	end
	started = true
	scanAccumulator = SCAN_INTERVAL
	table.clear(breakers)
	table.clear(tagConnections)

	table.insert(
		tagConnections,
		CollectionService:GetInstanceAddedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(registerBreakerWhenReady)
	)
	table.insert(
		tagConnections,
		CollectionService:GetInstanceRemovedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(unregisterBreaker)
	)
	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.POWER_BREAKER)) do
		registerBreakerWhenReady(instance)
	end

	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 4, onRenderStep)
end

function PowerBreakerFxController.stop(): ()
	if not started then
		return
	end
	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)

	for _, connection in ipairs(tagConnections) do
		connection:Disconnect()
	end
	table.clear(tagConnections)

	local instances: { Instance } = {}
	for instance in pairs(breakers) do
		table.insert(instances, instance)
	end
	for instance in pairs(pendingRetries) do
		table.insert(instances, instance)
	end
	for _, instance in ipairs(instances) do
		unregisterBreaker(instance)
	end
	table.clear(pendingRetries)

	if fxFolder ~= nil then
		fxFolder:Destroy()
		fxFolder = nil
	end
	sparkPart = nil
	sparkEmitter = nil
	sparkLight = nil
	sparkFlashUntil = 0
end

return PowerBreakerFxController
