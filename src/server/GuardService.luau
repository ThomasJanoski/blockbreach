--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local GuardAnimation = require(script.Parent.GuardAnimation)
local GuardBrain = require(script.Parent.guards.GuardBrain)
local GuardCombat = require(script.Parent.guards.GuardCombat)
local GuardDetection = require(script.Parent.GuardDetection)
local GuardMovement = require(script.Parent.GuardMovement)
local GuardRig = require(script.Parent.GuardRig)
local NoiseService = require(script.Parent.NoiseService)
local SuspicionService = require(script.Parent.SuspicionService)

type AlertedListener = {
	callback: (string, Vector3) -> (),
}

type StateChangedListener = {
	callback: (string, Types.GuardState) -> (),
}

export type GuardPublicState = {
	model: Model,
	guardId: string,
	root: BasePart,
	state: Types.GuardState,
	health: number,
	isNeutralized: boolean,
}

type GuardRuntime = {
	model: Model,
	guardId: string,
	sourceId: string,
	humanoid: Humanoid,
	root: BasePart,
	head: BasePart?,
	rig: GuardRig.GuardRig,
	animation: GuardAnimation.GuardAnimation?,
	movement: GuardMovement.GuardMovement,
	brain: Types.GuardAgent,
	waypoints: { Vector3 },
	connections: { RBXScriptConnection },
	heardNoises: { Types.NoiseEvent },
	lastState: Types.GuardState,
	lastIntent: Types.GuardIntent,
	lastMoveTarget: Vector3?,
	stateBillboard: BillboardGui?,
	stateLabel: TextLabel?,
	stateStroke: UIStroke?,
	spawnCFrame: CFrame,
	health: number,
	maxHealth: number,
	isNeutralized: boolean,
	visiblePlayer: Player?,
	isStrafing: boolean,
}

local GuardService = {}

local guards: { [Model]: GuardRuntime } = {}
local activeGuardIds: { [string]: Model } = {}
local alertedListeners: { AlertedListener } = {}
local stateChangedListeners: { StateChangedListener } = {}
local started = false
local detectionAccumulator = 0
local tagAddedConnection: RBXScriptConnection? = nil
local tagRemovedConnection: RBXScriptConnection? = nil
local heartbeatConnection: RBXScriptConnection? = nil
local noiseDisconnect: (() -> ())? = nil

local function idleIntent(): Types.GuardIntent
	return {
		moveTarget = nil,
		walkSpeed = 0,
		lookTarget = nil,
		bodyFaceTarget = nil,
	}
end

local function flatUnit(vector: Vector3): Vector3?
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < 0.001 then
		return nil
	end
	return flat.Unit
end

local function flatDistance(a: Vector3, b: Vector3): number
	local delta = b - a
	return Vector3.new(delta.X, 0, delta.Z).Magnitude
end

local function getGuardId(model: Model): string?
	local value = model:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_ID)
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local function loadWaypoints(guardId: string): { Vector3 }
	local waypointsFolder = Workspace:FindFirstChild("Waypoints")
	if waypointsFolder == nil or not waypointsFolder:IsA("Folder") then
		return {}
	end
	local groupFolder = waypointsFolder:FindFirstChild(guardId)
	if groupFolder == nil or not groupFolder:IsA("Folder") then
		return {}
	end

	type Entry = { index: number, order: number, position: Vector3 }
	local entries: { Entry } = {}
	local order = 0
	for _, child in ipairs(groupFolder:GetChildren()) do
		if child:IsA("BasePart") then
			child.CanQuery = false
			order += 1
			local indexAttribute = child:GetAttribute(StealthConfig.ATTRIBUTES.WAYPOINT_INDEX)
			local index = if typeof(indexAttribute) == "number" then indexAttribute else order
			table.insert(entries, {
				index = index,
				order = order,
				position = child.Position,
			})
		end
	end

	table.sort(entries, function(a: Entry, b: Entry)
		if a.index == b.index then
			return a.order < b.order
		end
		return a.index < b.index
	end)

	local waypoints: { Vector3 } = {}
	for _, entry in ipairs(entries) do
		table.insert(waypoints, entry.position)
	end
	return waypoints
end

local function resolveStateVisual(state: Types.GuardState): (string, Color3, boolean)
	local cfg = StealthConfig.BILLBOARD
	if state == "Suspicious" then
		return cfg.ICONS.Suspicious, UiTheme.COLORS.Suspicious, cfg.VISIBLE_STATES.Suspicious == true
	elseif state == "Alerted" then
		return cfg.ICONS.Alerted, UiTheme.COLORS.Danger, cfg.VISIBLE_STATES.Alerted == true
	elseif state == "Combat" then
		return cfg.ICONS.Combat, UiTheme.COLORS.Danger, cfg.VISIBLE_STATES.Combat == true
	end
	return "", UiTheme.COLORS.TextSecondary, false
end

local function createStateBillboard(host: BasePart): (BillboardGui, TextLabel, UIStroke)
	local cfg = StealthConfig.BILLBOARD
	local billboard = Instance.new("BillboardGui")
	billboard.Name = cfg.NAME
	billboard.Size = UDim2.fromOffset(cfg.SIZE_X, cfg.SIZE_Y)
	billboard.StudsOffset = Vector3.new(0, cfg.STUDS_OFFSET_Y, 0)
	billboard.MaxDistance = cfg.MAX_DISTANCE
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.Adornee = host
	billboard.Enabled = false
	billboard.Parent = host

	local badge = Instance.new("Frame")
	badge.Name = "Badge"
	badge.Size = UDim2.fromScale(1, 1)
	badge.BackgroundColor3 = UiTheme.COLORS.Background
	badge.BackgroundTransparency = 0.18
	badge.BorderSizePixel = 0
	badge.Parent = billboard

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = badge

	local stroke = Instance.new("UIStroke")
	stroke.Name = "BadgeStroke"
	stroke.Color = UiTheme.COLORS.Suspicious
	stroke.Thickness = 1.5
	stroke.Transparency = 0.05
	stroke.Parent = badge

	local label = Instance.new("TextLabel")
	label.Name = cfg.LABEL_NAME
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = UiTheme.FONT
	label.Text = ""
	label.TextColor3 = UiTheme.COLORS.Suspicious
	label.TextScaled = true
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.ZIndex = 2
	label.Parent = badge

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = 22
	constraint.MinTextSize = 12
	constraint.Parent = label

	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = badge

	return billboard, label, stroke
end

local function setupStateVisual(host: BasePart): (BillboardGui?, TextLabel?, UIStroke?)
	local existing = host:FindFirstChild(StealthConfig.BILLBOARD.NAME)
	if existing ~= nil then
		existing:Destroy()
	end
	local billboard, label, stroke = createStateBillboard(host)
	return billboard, label, stroke
end

local function applyStateVisual(runtime: GuardRuntime, state: Types.GuardState): ()
	local text, color, visible = resolveStateVisual(state)
	local billboard = runtime.stateBillboard
	if billboard ~= nil and billboard.Parent ~= nil then
		billboard.Enabled = visible
	end
	local label = runtime.stateLabel
	if label ~= nil and label.Parent ~= nil then
		label.Text = if visible then text else ""
		label.TextColor3 = color
	end
	local stroke = runtime.stateStroke
	if stroke ~= nil and stroke.Parent ~= nil then
		stroke.Color = color
	end
end

local function notifyAlerted(guardId: string, position: Vector3): ()
	for _, listener in ipairs(alertedListeners) do
		local ok, err = pcall(listener.callback, guardId, position)
		if not ok then
			warn("[GuardService] Alert listener failed: " .. tostring(err))
		end
	end
end

local function notifyStateChanged(guardId: string, state: Types.GuardState): ()
	for _, listener in ipairs(stateChangedListeners) do
		local ok, err = pcall(listener.callback, guardId, state)
		if not ok then
			warn("[GuardService] State listener failed: " .. tostring(err))
		end
	end
end

local function unregisterGuard(instance: Instance): ()
	if not instance:IsA("Model") then
		return
	end

	local runtime = guards[instance]
	if runtime == nil then
		return
	end

	guards[instance] = nil
	if activeGuardIds[runtime.guardId] == instance then
		activeGuardIds[runtime.guardId] = nil
	end

	GuardCombat.cancel(runtime.model)
	SuspicionService.clearSource(runtime.sourceId)

	for _, connection in ipairs(runtime.connections) do
		connection:Disconnect()
	end
	table.clear(runtime.connections)

	GuardMovement.destroy(runtime.movement)
	GuardAnimation.destroy(runtime.animation)
	GuardRig.destroy(runtime.rig)

	if started then
		SuspicionService.flush()
	end
end

local function registerGuard(instance: Instance): ()
	if not instance:IsA("Model") then
		warn("[GuardService] The Guard tag must be placed on a Model: " .. instance:GetFullName())
		return
	end

	local model = instance
	if guards[model] ~= nil then
		return
	end

	local guardId = getGuardId(model)
	if guardId == nil then
		warn("[GuardService] Missing GuardId attribute in " .. model:GetFullName())
		return
	end

	local existingModel = activeGuardIds[guardId]
	if existingModel ~= nil and existingModel ~= model then
		warn(string.format("[GuardService] Duplicate GuardId '%s' in %s", guardId, model:GetFullName()))
		return
	end

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local rootInstance = model:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or rootInstance == nil or not rootInstance:IsA("BasePart") then
		warn("[GuardService] Guard is missing Humanoid or HumanoidRootPart: " .. model:GetFullName())
		return
	end
	local root = rootInstance :: BasePart

	local rig = GuardRig.new(model)
	if rig == nil then
		warn("[GuardService] Failed to initialize GuardRig for " .. model:GetFullName())
		return
	end

	local animation = GuardAnimation.new(model, humanoid)
	if animation == nil then
		warn("[GuardService] Failed to initialize GuardAnimation for " .. model:GetFullName())
	end

	local waypoints = loadWaypoints(guardId)
	if #waypoints == 0 then
		warn(
			string.format(
				"[GuardService] Guard '%s' has no waypoints in Workspace.Waypoints.%s",
				guardId,
				guardId
			)
		)
	end

	local maxHealth = math.max(1, humanoid.MaxHealth)
	humanoid.BreakJointsOnDeath = false
	humanoid.Health = maxHealth

	local stateBillboard, stateLabel, stateStroke = setupStateVisual(rig.head or root)
	local runtime: GuardRuntime = {
		model = model,
		guardId = guardId,
		sourceId = "Guard:" .. guardId,
		humanoid = humanoid,
		root = root,
		head = rig.head,
		rig = rig,
		animation = animation,
		movement = GuardMovement.new(humanoid, root),
		brain = GuardBrain.new(),
		waypoints = waypoints,
		connections = {},
		heardNoises = {},
		lastState = "Patrol",
		lastIntent = idleIntent(),
		lastMoveTarget = nil,
		stateBillboard = stateBillboard,
		stateLabel = stateLabel,
		stateStroke = stateStroke,
		spawnCFrame = model:GetPivot(),
		health = maxHealth,
		maxHealth = maxHealth,
		isNeutralized = false,
		visiblePlayer = nil,
		isStrafing = false,
	}

	guards[model] = runtime
	activeGuardIds[guardId] = model
	GuardRig.setFlashlightEnabled(rig, true)

	model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_STATE, "Patrol")
	model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_HEALTH, maxHealth)
	model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_MAX_HEALTH, maxHealth)
	model:SetAttribute(StealthConfig.ATTRIBUTES.IS_NEUTRALIZED, false)
	applyStateVisual(runtime, "Patrol")

	table.insert(
		runtime.connections,
		model.Destroying:Connect(function()
			unregisterGuard(model)
		end)
	)

	if StealthConfig.DEBUG_GUARD then
		print(
			string.format(
				"[GuardService] Registered %s (GuardId=%s) with %d waypoint(s).",
				model:GetFullName(),
				guardId,
				#waypoints
			)
		)
	end
end

local function handleNoise(noiseEvent: Types.NoiseEvent): ()
	for _, runtime in pairs(guards) do
		if runtime.root.Parent ~= nil and not runtime.isNeutralized and runtime.health > 0 then
			local distance = (runtime.root.Position - noiseEvent.position).Magnitude
			if distance <= noiseEvent.radius then
				table.insert(runtime.heardNoises, noiseEvent)
				if #runtime.heardNoises > 8 then
					table.remove(runtime.heardNoises, 1)
				end
			end
		end
	end
end

local function pickVisibleTarget(
	visible: { [Player]: Types.GuardVisibility }
): (Player?, Types.GuardVisibility?)
	local bestPlayer: Player? = nil
	local bestInfo: Types.GuardVisibility? = nil

	for player, info in pairs(visible) do
		if
			bestInfo == nil
			or info.weight > bestInfo.weight
			or (info.weight == bestInfo.weight and info.distance < bestInfo.distance)
		then
			bestPlayer = player
			bestInfo = info
		end
	end

	return bestPlayer, bestInfo
end

local function getTargetPositions(player: Player?): (Vector3?, Vector3?)
	if player == nil then
		return nil, nil
	end

	local character = player.Character
	if character == nil then
		return nil, nil
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	local rootPosition = if root ~= nil and root:IsA("BasePart") then root.Position else nil

	local lookPart = character:FindFirstChild("Head")
	if lookPart == nil or not lookPart:IsA("BasePart") then
		local torso = character:FindFirstChild("UpperTorso")
		lookPart = if torso ~= nil and torso:IsA("BasePart") then torso else root
	end
	local lookPosition = if lookPart ~= nil and lookPart:IsA("BasePart") then lookPart.Position else rootPosition

	return rootPosition, lookPosition
end

local VISION_SETTINGS: Types.GuardVisionSettings = {
	shortRange = StealthConfig.VISION.SHORT_RANGE,
	shortFieldOfView = StealthConfig.VISION.SHORT_FIELD_OF_VIEW,
	shortWeight = StealthConfig.VISION.SHORT_WEIGHT,
	longRange = StealthConfig.VISION.LONG_RANGE,
	longFieldOfView = StealthConfig.VISION.LONG_FIELD_OF_VIEW,
	longWeight = StealthConfig.VISION.LONG_WEIGHT,
	rayStartOffset = StealthConfig.VISION.RAY_START_OFFSET,
	rayEpsilon = StealthConfig.VISION.RAY_EPSILON,
}

local function updateGuardDetection(runtime: GuardRuntime, now: number, detectionDelta: number, players: { Player }): ()
	if runtime.root.Parent == nil or runtime.isNeutralized or runtime.health <= 0 then
		runtime.visiblePlayer = nil
		return
	end

	local bodyLook = runtime.root.CFrame.LookVector
	local bodyForward = flatUnit(bodyLook) or Vector3.new(0, 0, -1)
	local visionForwardRaw = CFrame.Angles(0, GuardRig.getTotalYawOffset(runtime.rig), 0) * bodyForward
	local visionForward = flatUnit(visionForwardRaw) or bodyForward

	local view: GuardDetection.DetectionView = {
		guardModel = runtime.model,
		head = runtime.head or runtime.root,
		forward = visionForward,
		settings = VISION_SETTINGS,
	}

	local visible = GuardDetection.findVisiblePlayers(view, players)
	local weights: { [Player]: number } = {}
	for player, info in pairs(visible) do
		weights[player] = info.weight
	end

	local report = SuspicionService.reportSourceVisibility(runtime.sourceId, weights, now, detectionDelta)
	local targetPlayer, targetInfo = pickVisibleTarget(visible)
	runtime.visiblePlayer = if targetPlayer ~= nil and targetInfo ~= nil then targetPlayer else nil
	local suspicionValue = 0
	if targetPlayer ~= nil and report[targetPlayer] ~= nil then
		suspicionValue = report[targetPlayer].value
	end

	local targetPosition, lookPosition = getTargetPositions(targetPlayer)
	local guardConfig = StealthConfig.GUARD
	local combatEligible = guardConfig.COMBAT_ENABLED
		and targetPlayer ~= nil
		and targetInfo ~= nil
		and targetInfo.distance <= guardConfig.COMBAT_ENGAGE_DISTANCE

	local ctx: Types.GuardContext = {
		now = now,
		dt = detectionDelta,
		guardPosition = runtime.root.Position,
		bodyForward = bodyForward,
		waypoints = runtime.waypoints,
		visibleTarget = targetPlayer,
		visibleTargetPosition = targetPosition,
		visibleLookPosition = lookPosition,
		visibleDistance = if targetInfo ~= nil then targetInfo.distance else math.huge,
		suspicionValue = suspicionValue,
		noises = runtime.heardNoises,
		combatEligible = combatEligible,
		guardConfig = guardConfig,
	}

	local newState, intent = GuardBrain.update(runtime.brain, ctx)
	runtime.lastIntent = intent
	runtime.heardNoises = {}

	if newState ~= runtime.lastState then
		runtime.lastState = newState
		runtime.model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_STATE, newState)
		applyStateVisual(runtime, newState)
		GuardRig.setFlashlightEnabled(runtime.rig, newState ~= "Neutralized")

		if StealthConfig.DEBUG_GUARD then
			print(
				string.format(
					"[GuardService] %s state -> %s at (%.1f, %.1f, %.1f)",
					runtime.guardId,
					newState,
					runtime.root.Position.X,
					runtime.root.Position.Y,
					runtime.root.Position.Z
				)
			)
		end

		notifyStateChanged(runtime.guardId, newState)
		if newState == "Alerted" then
			notifyAlerted(runtime.guardId, runtime.brain.lastSeenPosition or runtime.root.Position)
		end
	end
end

local function applyGuardIntent(runtime: GuardRuntime, deltaTime: number): ()
	if runtime.root.Parent == nil or runtime.isNeutralized or runtime.health <= 0 then
		return
	end

	local intent = runtime.lastIntent
	if math.abs(runtime.humanoid.WalkSpeed - intent.walkSpeed) > 0.05 then
		runtime.humanoid.WalkSpeed = intent.walkSpeed
	end

	local strafe = intent.strafeDirection
	if strafe ~= nil and strafe.Magnitude > 0.001 and intent.walkSpeed > 0.01 then
		if not runtime.isStrafing or runtime.lastMoveTarget ~= nil then
			GuardMovement.setDestination(runtime.movement, nil)
			runtime.lastMoveTarget = nil
		end
		runtime.isStrafing = true
		runtime.humanoid:Move(strafe.Unit, false)
		GuardMovement.update(runtime.movement, deltaTime)
		GuardRig.update(runtime.rig, deltaTime, intent)
		return
	end

	if runtime.isStrafing then
		runtime.isStrafing = false
		GuardMovement.setDestination(runtime.movement, nil)
		runtime.lastMoveTarget = nil
		runtime.humanoid:Move(Vector3.zero, false)
	end

	local moveTarget = intent.moveTarget
	if moveTarget ~= nil then
		local currentTarget = runtime.lastMoveTarget
		if currentTarget == nil or flatDistance(currentTarget, moveTarget) > 0.75 then
			GuardMovement.setDestination(runtime.movement, moveTarget)
			runtime.lastMoveTarget = moveTarget
		end
	elseif runtime.lastMoveTarget ~= nil then
		GuardMovement.setDestination(runtime.movement, nil)
		runtime.lastMoveTarget = nil
	end

	GuardMovement.update(runtime.movement, deltaTime)
	GuardRig.update(runtime.rig, deltaTime, intent)
end

local function step(deltaTime: number): ()
	local dt = math.clamp(deltaTime, 0, 0.25)
	detectionAccumulator += dt

	local shouldDetect = detectionAccumulator >= StealthConfig.GUARD.DETECTION_INTERVAL
	local detectionDelta = 0
	if shouldDetect then
		detectionDelta = detectionAccumulator
		detectionAccumulator = 0
	end

	if shouldDetect then
		local now = os.clock()
		local players = Players:GetPlayers()
		for _, runtime in pairs(guards) do
			updateGuardDetection(runtime, now, detectionDelta, players)
		end
	end

	for _, runtime in pairs(guards) do
		applyGuardIntent(runtime, dt)
		GuardAnimation.update(runtime.animation, dt)
	end

	local now = os.clock()
	for _, runtime in pairs(guards) do
		if runtime.root.Parent ~= nil and not runtime.isNeutralized then
			GuardCombat.step({
				guardModel = runtime.model,
				guardId = runtime.guardId,
				root = runtime.root,
				head = runtime.head or runtime.root,
				humanoid = runtime.humanoid,
				state = runtime.lastState,
				visibleTarget = runtime.visiblePlayer,
				now = now,
				dt = dt,
			})
		end
	end

	if shouldDetect then
		SuspicionService.flush()
	end
end

local function neutralizeGuard(runtime: GuardRuntime, reason: string): boolean
	if runtime.isNeutralized then
		return false
	end

	runtime.isNeutralized = true
	runtime.health = 0
	runtime.visiblePlayer = nil
	runtime.heardNoises = {}
	runtime.lastIntent = idleIntent()

	GuardCombat.cancel(runtime.model)
	GuardMovement.destroy(runtime.movement)
	GuardAnimation.stop(runtime.animation)
	GuardRig.destroy(runtime.rig)
	runtime.isStrafing = false
	runtime.lastMoveTarget = nil

	local humanoid = runtime.humanoid
	humanoid.WalkSpeed = 0
	humanoid.AutoRotate = false
	if humanoid.Health <= 0 then
		humanoid.Health = 1
	end
	humanoid.PlatformStand = true

	runtime.lastState = "Neutralized"
	runtime.model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_STATE, "Neutralized")
	runtime.model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_HEALTH, 0)
	runtime.model:SetAttribute(StealthConfig.ATTRIBUTES.IS_NEUTRALIZED, true)
	applyStateVisual(runtime, "Neutralized")

	SuspicionService.clearSource(runtime.sourceId)
	SuspicionService.flush()

	if StealthConfig.DEBUG_GUARD then
		print(string.format("[GuardService] %s neutralized (%s).", runtime.guardId, reason))
	end

	return true
end

local function resetGuard(runtime: GuardRuntime): ()
	GuardCombat.cancel(runtime.model)
	GuardMovement.destroy(runtime.movement)
	GuardRig.destroy(runtime.rig)

	local model = runtime.model
	local humanoid = runtime.humanoid
	local root = runtime.root

	model:PivotTo(runtime.spawnCFrame)
	root.Anchored = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero

	humanoid.PlatformStand = false
	humanoid.AutoRotate = true
	humanoid.WalkSpeed = 0
	humanoid.Health = math.max(1, runtime.maxHealth)

	GuardAnimation.reset(runtime.animation)
	if runtime.animation == nil then
		runtime.animation = GuardAnimation.new(model, humanoid)
		if runtime.animation ~= nil then
			GuardAnimation.reset(runtime.animation)
		end
	end

	local rig = GuardRig.new(model)
	if rig ~= nil then
		runtime.rig = rig
		runtime.head = rig.head
		GuardRig.setFlashlightEnabled(rig, true)
	else
		warn(string.format("[GuardService] Failed to rebuild GuardRig for %s.", model:GetFullName()))
	end

	runtime.movement = GuardMovement.new(humanoid, root)
	runtime.brain = GuardBrain.new()
	runtime.heardNoises = {}
	runtime.lastState = "Patrol"
	runtime.lastIntent = idleIntent()
	runtime.lastMoveTarget = nil
	runtime.isStrafing = false
	runtime.visiblePlayer = nil
	runtime.health = runtime.maxHealth
	runtime.isNeutralized = false

	model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_STATE, "Patrol")
	model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_HEALTH, runtime.maxHealth)
	model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_MAX_HEALTH, runtime.maxHealth)
	model:SetAttribute(StealthConfig.ATTRIBUTES.IS_NEUTRALIZED, false)
	applyStateVisual(runtime, "Patrol")

	SuspicionService.clearSource(runtime.sourceId)
	humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
end

function GuardService.getGuardState(guardId: string): GuardPublicState?
	local model = activeGuardIds[guardId]
	if model == nil then
		return nil
	end
	local runtime = guards[model]
	if runtime == nil then
		return nil
	end
	return {
		model = runtime.model,
		guardId = runtime.guardId,
		root = runtime.root,
		state = runtime.lastState,
		health = runtime.health,
		isNeutralized = runtime.isNeutralized,
	}
end

function GuardService.applyShotDamage(guardId: string, amount: number, _sourcePlayer: Player?): (boolean, boolean)
	local model = activeGuardIds[guardId]
	if model == nil then
		return false, false
	end
	local runtime = guards[model]
	if runtime == nil or runtime.isNeutralized or runtime.health <= 0 then
		return false, false
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return false, false
	end

	runtime.health = math.max(0, runtime.health - amount)
	runtime.model:SetAttribute(StealthConfig.ATTRIBUTES.GUARD_HEALTH, runtime.health)

	if runtime.health <= 0 then
		runtime.humanoid.Health = 1
		local neutralized = neutralizeGuard(runtime, "Shot")
		return true, neutralized
	end

	runtime.humanoid.Health = runtime.health
	return true, false
end

function GuardService.neutralizeGuardById(guardId: string, sourcePlayer: Player?): boolean
	local model = activeGuardIds[guardId]
	if model == nil then
		return false
	end
	local runtime = guards[model]
	if runtime == nil or runtime.isNeutralized or runtime.health <= 0 then
		return false
	end
	local reason = if sourcePlayer ~= nil then "Takedown" else "Script"
	return neutralizeGuard(runtime, reason)
end

function GuardService.resetAll(): ()
	GuardCombat.resetForRound()
	for _, runtime in pairs(guards) do
		resetGuard(runtime)
	end
	SuspicionService.flush()
end

function GuardService.onGuardAlerted(callback: (string, Vector3) -> ()): () -> ()
	local listener: AlertedListener = { callback = callback }
	table.insert(alertedListeners, listener)

	return function()
		local index = table.find(alertedListeners, listener)
		if index ~= nil then
			table.remove(alertedListeners, index)
		end
	end
end

function GuardService.onGuardStateChanged(callback: (string, Types.GuardState) -> ()): () -> ()
	local listener: StateChangedListener = { callback = callback }
	table.insert(stateChangedListeners, listener)

	return function()
		local index = table.find(stateChangedListeners, listener)
		if index ~= nil then
			table.remove(stateChangedListeners, index)
		end
	end
end

function GuardService.getGuardCount(): number
	local count = 0
	for _ in pairs(guards) do
		count += 1
	end
	return count
end

function GuardService.start(): ()
	if started then
		return
	end

	started = true
	detectionAccumulator = 0

	tagAddedConnection = CollectionService:GetInstanceAddedSignal(StealthConfig.TAGS.GUARD):Connect(registerGuard)
	tagRemovedConnection = CollectionService:GetInstanceRemovedSignal(StealthConfig.TAGS.GUARD):Connect(unregisterGuard)

	for _, instance in ipairs(CollectionService:GetTagged(StealthConfig.TAGS.GUARD)) do
		registerGuard(instance)
	end

	noiseDisconnect = NoiseService.onNoise(handleNoise)
	heartbeatConnection = RunService.Heartbeat:Connect(step)

	local totalWaypoints = 0
	for _, runtime in pairs(guards) do
		totalWaypoints += #runtime.waypoints
	end
	print(
		string.format(
			"[GuardService] Registered %d guard(s) with %d total waypoint(s).",
			GuardService.getGuardCount(),
			totalWaypoints
		)
	)
end

function GuardService.stop(): ()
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
	if noiseDisconnect ~= nil then
		noiseDisconnect()
		noiseDisconnect = nil
	end

	local trackedModels: { Model } = {}
	for model in pairs(guards) do
		table.insert(trackedModels, model)
	end
	for _, model in ipairs(trackedModels) do
		unregisterGuard(model)
	end

	table.clear(alertedListeners)
	table.clear(stateChangedListeners)
	table.clear(activeGuardIds)
end

return GuardService
