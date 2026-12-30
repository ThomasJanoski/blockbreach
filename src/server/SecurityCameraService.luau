--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SecurityConfig = require(Shared.SecurityConfig)
local Types = require(Shared.Types)

local CameraDetection = require(script.Parent.CameraDetection)
local SuspicionService = require(script.Parent.SuspicionService)

type StateChangedListener = {
	callback: (string, Types.CameraState) -> (),
}

type CameraRuntime = {
	model: Model,
	head: Model,
	lens: BasePart,
	led: BasePart,
	cameraId: string,
	breakerId: string?,
	settings: Types.CameraSettings,
	basePivot: CFrame,
	isPowered: boolean,
	state: Types.CameraState,
	elapsed: number,
	hackedUntil: number?,
	hackStartedAt: number?,
	connections: { RBXScriptConnection },
}

local SecurityCameraService = {}

local cameras: { [Model]: CameraRuntime } = {}
local stateChangedListeners: { StateChangedListener } = {}
local started = false
local detectionAccumulator = 0
local isBreakerPowerAvailable: (string) -> boolean = function(_breakerId: string): boolean
	return true
end

local tagAddedConnection: RBXScriptConnection? = nil
local tagRemovedConnection: RBXScriptConnection? = nil
local heartbeatConnection: RBXScriptConnection? = nil

local function getBreakerId(instance: Instance): string?
	local value = instance:GetAttribute(SecurityConfig.ATTRIBUTES.BREAKER_ID)
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local function readNumberAttribute(
	instance: Instance,
	attributeName: string,
	defaultValue: number,
	minValue: number,
	maxValue: number?
): number
	local value = instance:GetAttribute(attributeName)
	if typeof(value) ~= "number" then
		return defaultValue
	end

	local result = math.max(minValue, value)
	if maxValue ~= nil then
		result = math.min(maxValue, result)
	end

	return result
end

local function readCameraSettings(model: Model): Types.CameraSettings
	return {
		sweepAngle = readNumberAttribute(
			model,
			SecurityConfig.ATTRIBUTES.SWEEP_ANGLE,
			SecurityConfig.DEFAULT_SWEEP_ANGLE,
			SecurityConfig.MIN_SWEEP_ANGLE,
			SecurityConfig.MAX_SWEEP_ANGLE
		),
		sweepPeriod = readNumberAttribute(
			model,
			SecurityConfig.ATTRIBUTES.SWEEP_PERIOD,
			SecurityConfig.DEFAULT_SWEEP_PERIOD,
			SecurityConfig.MIN_SWEEP_PERIOD,
			nil
		),
		viewDistance = readNumberAttribute(
			model,
			SecurityConfig.ATTRIBUTES.VIEW_DISTANCE,
			SecurityConfig.DEFAULT_VIEW_DISTANCE,
			SecurityConfig.MIN_VIEW_DISTANCE,
			nil
		),
		fieldOfView = readNumberAttribute(
			model,
			SecurityConfig.ATTRIBUTES.FIELD_OF_VIEW,
			SecurityConfig.DEFAULT_FIELD_OF_VIEW,
			SecurityConfig.MIN_FIELD_OF_VIEW,
			SecurityConfig.MAX_FIELD_OF_VIEW
		),
	}
end

local function applyLedVisual(led: BasePart, state: Types.CameraState): ()
	local visual = SecurityConfig.LED_VISUALS[state] :: Types.LedVisual

	for _, child in ipairs(led:GetChildren()) do
		if child:IsA("SurfaceAppearance") or child:IsA("Texture") or child:IsA("Decal") then
			child:Destroy()
		end
	end

	if led:IsA("MeshPart") and led.TextureID ~= "" then
		led.TextureID = ""
	end

	led.Material = visual.material
	led.Color = visual.color
	led.Transparency = visual.transparency
end

local function notifyStateChanged(cameraId: string, state: Types.CameraState): ()
	for _, listener in ipairs(stateChangedListeners) do
		local ok, err = pcall(listener.callback, cameraId, state)
		if not ok then
			warn("[SecurityCameraService] State listener failed: " .. tostring(err))
		end
	end
end

local function setCameraState(runtime: CameraRuntime, newState: Types.CameraState): ()
	if runtime.state == newState then
		return
	end

	runtime.state = newState
	runtime.model:SetAttribute(SecurityConfig.ATTRIBUTES.CAMERA_STATE, newState)
	applyLedVisual(runtime.led, newState)
	notifyStateChanged(runtime.cameraId, newState)
end

local function clearHackState(runtime: CameraRuntime): ()
	runtime.hackedUntil = nil
	runtime.hackStartedAt = nil
	runtime.model:SetAttribute(SecurityConfig.ATTRIBUTES.HACKED_UNTIL, nil)
end

local function disableCameraRuntime(runtime: CameraRuntime): ()
	if not runtime.isPowered then
		return
	end

	runtime.isPowered = false
	clearHackState(runtime)
	setCameraState(runtime, SecurityConfig.CAMERA_STATES.DISABLED)
	SuspicionService.clearCamera(runtime.cameraId)
end

local function unregisterCamera(instance: Instance): ()
	local model = instance :: Model
	local runtime = cameras[model]
	if runtime == nil then
		return
	end

	cameras[model] = nil
	SuspicionService.clearCamera(runtime.cameraId)

	for _, connection in ipairs(runtime.connections) do
		connection:Disconnect()
	end
	table.clear(runtime.connections)

	if started then
		SuspicionService.flush()
	end
end

local function registerCamera(instance: Instance): ()
	if not instance:IsA("Model") then
		warn("[SecurityCameraService] The SecurityCamera tag must be placed on a Model: " .. instance:GetFullName())
		return
	end

	if cameras[instance] ~= nil then
		return
	end

	local headInstance = instance:FindFirstChild("CameraHead")
	if headInstance == nil or not headInstance:IsA("Model") then
		warn("[SecurityCameraService] Missing CameraHead Model in " .. instance:GetFullName())
		return
	end
	local head = headInstance :: Model

	local lensInstance = head:FindFirstChild("CameraLens")
	if lensInstance == nil or not lensInstance:IsA("BasePart") then
		warn("[SecurityCameraService] Missing CameraLens BasePart in " .. instance:GetFullName())
		return
	end
	local lens = lensInstance :: BasePart

	local ledInstance = head:FindFirstChild("StatusLed")
	if ledInstance == nil or not ledInstance:IsA("BasePart") then
		warn("[SecurityCameraService] Missing StatusLed BasePart in " .. instance:GetFullName())
		return
	end
	local led = ledInstance :: BasePart

	local breakerId = getBreakerId(instance)
	local isPowered = true
	if breakerId ~= nil and not isBreakerPowerAvailable(breakerId) then
		isPowered = false
	end

	local initialState: Types.CameraState = if isPowered
		then SecurityConfig.CAMERA_STATES.IDLE
		else SecurityConfig.CAMERA_STATES.DISABLED

	local runtime: CameraRuntime = {
		model = instance,
		head = head,
		lens = lens,
		led = led,
		cameraId = instance:GetFullName(),
		breakerId = breakerId,
		settings = readCameraSettings(instance),
		basePivot = head:GetPivot(),
		isPowered = isPowered,
		state = initialState,
		elapsed = 0,
		hackedUntil = nil,
		hackStartedAt = nil,
		connections = {},
	}

	cameras[instance] = runtime
	instance:SetAttribute(SecurityConfig.ATTRIBUTES.CAMERA_STATE, initialState)
	applyLedVisual(led, initialState)

	table.insert(
		runtime.connections,
		instance.Destroying:Connect(function()
			unregisterCamera(instance)
		end)
	)

	if not isPowered then
		SuspicionService.clearCamera(runtime.cameraId)
	end
end

local function step(deltaTime: number): ()
	local dt = math.clamp(deltaTime, 0, 0.25)
	detectionAccumulator += dt

	local shouldDetect = detectionAccumulator >= SecurityConfig.DETECTION_INTERVAL
	local detectionDelta = 0
	if shouldDetect then
		detectionDelta = detectionAccumulator
		detectionAccumulator = 0
	end

	local now = os.clock()
	local serverNow = Workspace:GetServerTimeNow()
	local players = if shouldDetect then Players:GetPlayers() else nil

	for _, runtime in pairs(cameras) do
		if runtime.isPowered then
			if runtime.state == SecurityConfig.CAMERA_STATES.HACKED then
				local hackedUntil = runtime.hackedUntil
				if hackedUntil == nil or serverNow >= hackedUntil then
					clearHackState(runtime)
					setCameraState(runtime, SecurityConfig.CAMERA_STATES.IDLE)
				else
					local hackStartedAt = runtime.hackStartedAt or (hackedUntil - SecurityConfig.HACK.CAMERA_DURATION)
					local blinkIndex = math.floor(
						math.max(0, serverNow - hackStartedAt) / SecurityConfig.HACK.LED_BLINK_INTERVAL
					)
					runtime.led.Transparency = if blinkIndex % 2 == 0 then 0 else 0.8
				end
			else
				runtime.elapsed += dt

				local phase = (math.pi * 2 * runtime.elapsed) / runtime.settings.sweepPeriod
				local yaw = math.rad(runtime.settings.sweepAngle) * math.sin(phase)
				local targetPivot = runtime.basePivot * CFrame.Angles(0, yaw, 0)
				runtime.head:PivotTo(targetPivot)

				if shouldDetect and players ~= nil then
					local view: CameraDetection.DetectionView = {
						model = runtime.model,
						head = runtime.head,
						lens = runtime.lens,
						pivot = targetPivot,
						settings = runtime.settings,
					}

					local visiblePlayers = CameraDetection.findVisiblePlayers(view, players)
					local newState = SuspicionService.reportCameraVisibility(
						runtime.cameraId,
						visiblePlayers,
						now,
						detectionDelta
					)
					setCameraState(runtime, newState)
				end
			end
		end
	end

	if shouldDetect then
		SuspicionService.flush()
	end
end

function SecurityCameraService.disableCamerasByBreakerId(breakerId: string): number
	if breakerId == "" then
		return 0
	end

	local disabledCount = 0
	for _, runtime in pairs(cameras) do
		if runtime.isPowered and runtime.breakerId == breakerId then
			disableCameraRuntime(runtime)
			disabledCount += 1
		end
	end

	if disabledCount > 0 then
		SuspicionService.flush()
	end

	return disabledCount
end

function SecurityCameraService.resetForRound(): ()
	for _, runtime in pairs(cameras) do
		runtime.isPowered = true
		runtime.elapsed = 0
		clearHackState(runtime)
		runtime.head:PivotTo(runtime.basePivot)
		setCameraState(runtime, SecurityConfig.CAMERA_STATES.IDLE)
		applyLedVisual(runtime.led, SecurityConfig.CAMERA_STATES.IDLE)
		SuspicionService.clearCamera(runtime.cameraId)
	end
	SuspicionService.flush()
end

function SecurityCameraService.tryHackCamera(
	player: Player,
	requestedCameraId: string,
	maxRange: number
): string?
	if requestedCameraId == "" then
		return nil
	end

	local character = player.Character
	if character == nil or not character:IsA("Model") then
		return nil
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return nil
	end

	local origin = root.Position
	local target: CameraRuntime? = nil
	for _, runtime in pairs(cameras) do
		if runtime.cameraId == requestedCameraId then
			target = runtime
			break
		end
	end

	if target == nil then
		return nil
	end

	local isAvailable = target.isPowered
		and target.state ~= SecurityConfig.CAMERA_STATES.DISABLED
		and target.state ~= SecurityConfig.CAMERA_STATES.HACKED
		and target.hackedUntil == nil
	if not isAvailable then
		return nil
	end

	local distance = (origin - target.head:GetPivot().Position).Magnitude
	if distance > maxRange then
		return nil
	end

	local now = Workspace:GetServerTimeNow()
	target.hackedUntil = now + SecurityConfig.HACK.CAMERA_DURATION
	target.hackStartedAt = now
	target.model:SetAttribute(SecurityConfig.ATTRIBUTES.HACKED_UNTIL, target.hackedUntil)
	SuspicionService.clearCamera(target.cameraId)
	SuspicionService.flush()
	setCameraState(target, SecurityConfig.CAMERA_STATES.HACKED)
	return target.cameraId
end

function SecurityCameraService.getSnapshots(): { Types.SecurityCameraSnapshot }
	local snapshots: { Types.SecurityCameraSnapshot } = {}

	for _, runtime in pairs(cameras) do
		table.insert(snapshots, {
			cameraId = runtime.cameraId,
			label = runtime.model.Name,
			breakerId = runtime.breakerId,
			state = runtime.state,
			isPowered = runtime.isPowered,
			hackedUntil = if runtime.state == SecurityConfig.CAMERA_STATES.HACKED
				then runtime.hackedUntil
				else nil,
		})
	end

	table.sort(snapshots, function(a, b)
		if a.label == b.label then
			return a.cameraId < b.cameraId
		end
		return a.label < b.label
	end)

	return snapshots
end

function SecurityCameraService.onCameraStateChanged(callback: (string, Types.CameraState) -> ()): () -> ()
	local listener: StateChangedListener = { callback = callback }
	table.insert(stateChangedListeners, listener)

	return function()
		local index = table.find(stateChangedListeners, listener)
		if index ~= nil then
			table.remove(stateChangedListeners, index)
		end
	end
end

function SecurityCameraService.start(powerAvailabilityCheck: ((string) -> boolean)?): ()
	if started then
		return
	end

	started = true
	detectionAccumulator = 0

	if powerAvailabilityCheck ~= nil then
		isBreakerPowerAvailable = powerAvailabilityCheck
	end

	tagAddedConnection = CollectionService:GetInstanceAddedSignal(SecurityConfig.TAGS.SECURITY_CAMERA):Connect(registerCamera)
	tagRemovedConnection = CollectionService:GetInstanceRemovedSignal(SecurityConfig.TAGS.SECURITY_CAMERA):Connect(unregisterCamera)

	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.SECURITY_CAMERA)) do
		registerCamera(instance)
	end

	heartbeatConnection = RunService.Heartbeat:Connect(step)
end

function SecurityCameraService.stop(): ()
	if not started then
		return
	end

	started = false

	if tagAddedConnection ~= nil then
		tagAddedConnection:Disconnect()
		tagAddedConnection = nil
	end
	if tagRemovedConnection ~= nil then
		tagRemovedConnection:Disconnect()
		tagRemovedConnection = nil
	end
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end

	local trackedModels: { Model } = {}
	for model in pairs(cameras) do
		table.insert(trackedModels, model)
	end
	for _, model in ipairs(trackedModels) do
		unregisterCamera(model)
	end
	table.clear(stateChangedListeners)
end

return SecurityCameraService
