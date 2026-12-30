--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local InteractionConfig = require(Shared.InteractionConfig)
local LootConfig = require(Shared.LootConfig)
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

local InteractionGate = require(script.Parent.InteractionGate)
local PlayerHealthService = require(script.Parent.PlayerHealthService)

type PartVisual = {
	transparency: number,
	canQuery: boolean,
	canTouch: boolean,
}

type LootRuntime = {
	instance: Instance,
	referencePart: BasePart,
	lootId: string,
	lootName: string,
	lootValue: number,
	lootWeight: number,
	spawnPivot: CFrame,
	relativeCFrames: { [BasePart]: CFrame },
	originalVisuals: { [BasePart]: PartVisual },
	baseOffsetY: number,
	dropRadius: number,
	state: Types.LootItemState,
	carrier: Player?,
	connections: { RBXScriptConnection },
}

type PlayerRecord = {
	carried: { LootRuntime },
	carriedWeight: number,
	carriedValue: number,
	securedValue: number,
	inExtractionZone: boolean,
	revision: number,
	lastDropAt: number,
	lastDepositAt: number,
}

type LoadListener = {
	callback: (Player) -> (),
}

local ZONE_CHECK_INTERVAL = 0.1
local ZONE_MEMBERSHIP_EPSILON = 0.05

local LootService = {}

local itemsByInstance: { [Instance]: LootRuntime } = {}
local itemsByLootId: { [string]: LootRuntime } = {}
local zones: { [Instance]: BasePart } = {}
local records: { [Player]: PlayerRecord } = {}
local lastStateRequestAt: { [Player]: number } = {}
local loadListeners: { LoadListener } = {}
local characterConnections: { [Player]: RBXScriptConnection } = {}

local started = false
local heartbeatConnection: RBXScriptConnection? = nil
local playerAddedConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil
local lootTagAddedConnection: RBXScriptConnection? = nil
local lootTagRemovedConnection: RBXScriptConnection? = nil
local zoneTagAddedConnection: RBXScriptConnection? = nil
local zoneTagRemovedConnection: RBXScriptConnection? = nil
local requestConnections: { RBXScriptConnection } = {}
local zoneAccumulator = 0

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function getRecord(player: Player): PlayerRecord
	local record = records[player]
	if record == nil then
		record = {
			carried = {},
			carriedWeight = 0,
			carriedValue = 0,
			securedValue = 0,
			inExtractionZone = false,
			revision = 0,
			lastDropAt = -math.huge,
			lastDepositAt = -math.huge,
		}
		records[player] = record
	end
	return record
end

local function notifyLoadChanged(player: Player): ()
	for _, listener in ipairs(loadListeners) do
		local ok, err = pcall(listener.callback, player)
		if not ok then
			warn("[LootService] Load listener failed: " .. tostring(err))
		end
	end
end

local function recomputeTotals(record: PlayerRecord): ()
	local weight = 0
	local value = 0
	for _, runtime in ipairs(record.carried) do
		weight += runtime.lootWeight
		value += runtime.lootValue
	end
	record.carriedWeight = weight
	record.carriedValue = value
end

local function getReferencePart(instance: Instance): BasePart?
	if instance:IsA("BasePart") then
		return instance
	end
	local primary = if instance:IsA("Model") then instance.PrimaryPart else nil
	if primary ~= nil then
		return primary
	end
	for _, descendant in ipairs(instance:GetDescendants()) do
		if descendant:IsA("BasePart") then
			return descendant
		end
	end
	return nil
end

local function resolveZonePart(instance: Instance): BasePart?
	return getReferencePart(instance)
end

local function isInsideZonePart(zonePart: BasePart, position: Vector3): boolean
	local localPoint = zonePart.CFrame:PointToObjectSpace(position)
	local half = zonePart.Size * 0.5
	return math.abs(localPoint.X) <= half.X + ZONE_MEMBERSHIP_EPSILON
		and math.abs(localPoint.Y) <= half.Y + ZONE_MEMBERSHIP_EPSILON
		and math.abs(localPoint.Z) <= half.Z + ZONE_MEMBERSHIP_EPSILON
end

local function isPointInAnyZone(position: Vector3): boolean
	for _, zonePart in pairs(zones) do
		if isInsideZonePart(zonePart, position) then
			return true
		end
	end
	return false
end

local function getPlayerRoot(player: Player): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function isPlayerInExtractionZone(player: Player): boolean
	local root = getPlayerRoot(player)
	if root == nil then
		return false
	end
	return isPointInAnyZone(root.Position)
end

local function refreshZoneMembership(record: PlayerRecord, player: Player): boolean
	local inside = isPlayerInExtractionZone(player)
	record.inExtractionZone = inside
	return inside
end

local function buildSnapshot(player: Player): Types.LootSnapshot
	local record = getRecord(player)
	refreshZoneMembership(record, player)

	local carriedItems: { Types.LootItemSummary } = {}
	for _, runtime in ipairs(record.carried) do
		table.insert(carriedItems, {
			lootId = runtime.lootId,
			lootName = runtime.lootName,
			lootValue = runtime.lootValue,
			lootWeight = runtime.lootWeight,
		})
	end

	local requiredValue = LootConfig.MISSION.REQUIRED_SECURED_VALUE
	local canExtract = record.securedValue >= requiredValue
	return {
		revision = record.revision,
		carriedWeight = record.carriedWeight,
		carryCapacity = LootConfig.CARRY.CAPACITY,
		carriedValue = record.carriedValue,
		securedValue = record.securedValue,
		requiredValue = requiredValue,
		inExtractionZone = record.inExtractionZone,
		canDeposit = record.inExtractionZone and #record.carried > 0,
		canExtract = canExtract,
		carriedItems = carriedItems,
	}
end

local function publishSnapshot(player: Player): ()
	if player.Parent == nil then
		return
	end
	local record = getRecord(player)
	record.revision += 1
	Remotes.publishLootState(player, buildSnapshot(player))
end

local function setRuntimeVisible(runtime: LootRuntime, visible: boolean): ()
	for part, visual in pairs(runtime.originalVisuals) do
		if part.Parent ~= nil then
			if visible then
				part.Transparency = visual.transparency
				part.CanQuery = visual.canQuery
				part.CanTouch = visual.canTouch
			else
				part.Transparency = 1
				part.CanQuery = false
				part.CanTouch = false
			end
		end
	end
end

local function moveRuntime(runtime: LootRuntime, pivotCFrame: CFrame): ()
	local instance = runtime.instance
	if instance:IsA("Model") then
		instance:PivotTo(pivotCFrame)
	elseif instance:IsA("BasePart") then
		instance.CFrame = pivotCFrame
	else
		for part, relativeCFrame in pairs(runtime.relativeCFrames) do
			if part.Parent ~= nil then
				part.CFrame = pivotCFrame * relativeCFrame
			end
		end
	end
end

local function setRuntimeState(runtime: LootRuntime, state: Types.LootItemState, carrier: Player?): ()
	runtime.state = state
	runtime.carrier = carrier
	runtime.instance:SetAttribute(LootConfig.ATTRIBUTES.LOOT_STATE, state)
	setRuntimeVisible(runtime, state == LootConfig.STATES.AVAILABLE or state == LootConfig.STATES.DROPPED)
end

local unregisterLootItem: (Instance) -> ()

local function registerLootItem(instance: Instance): ()
	if itemsByInstance[instance] ~= nil then
		return
	end

	local lootIdValue = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_ID)
	local lootNameValue = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_NAME)
	local lootValueValue = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_VALUE)
	local lootWeightValue = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_WEIGHT)

	if typeof(lootIdValue) ~= "string" or lootIdValue == "" or #lootIdValue > 64 then
		warn("[LootService] Missing or invalid LootId in " .. instance:GetFullName())
		return
	end
	if itemsByLootId[lootIdValue] ~= nil then
		warn(string.format("[LootService] Duplicate LootId '%s' in %s", lootIdValue, instance:GetFullName()))
		return
	end

	-- LootConfig.LOOT_CATALOG is the canonical source of name/value/weight.
	-- Mirror it back to the instance attributes so client HUD/readers stay in
	-- sync with the single tuning table.
	local catalogDefinition = LootConfig.getDefinition(lootIdValue)
	if catalogDefinition ~= nil then
		lootNameValue = catalogDefinition.displayName
		lootValueValue = catalogDefinition.value
		lootWeightValue = catalogDefinition.weight
		instance:SetAttribute(LootConfig.ATTRIBUTES.LOOT_NAME, lootNameValue)
		instance:SetAttribute(LootConfig.ATTRIBUTES.LOOT_VALUE, lootValueValue)
		instance:SetAttribute(LootConfig.ATTRIBUTES.LOOT_WEIGHT, lootWeightValue)
	end

	if typeof(lootNameValue) ~= "string" or lootNameValue == "" then
		warn("[LootService] Missing or invalid LootName in " .. instance:GetFullName())
		return
	end
	if typeof(lootValueValue) ~= "number" or not isFiniteNumber(lootValueValue) or lootValueValue <= 0 then
		warn("[LootService] Missing or invalid LootValue in " .. instance:GetFullName())
		return
	end
	if
		typeof(lootWeightValue) ~= "number"
		or not isFiniteNumber(lootWeightValue)
		or lootWeightValue <= 0
		or lootWeightValue > LootConfig.CARRY.CAPACITY
	then
		warn("[LootService] Missing or invalid LootWeight in " .. instance:GetFullName())
		return
	end

	local referencePart = getReferencePart(instance)
	if referencePart == nil then
		warn("[LootService] LootItem has no BasePart: " .. instance:GetFullName())
		return
	end

	local spawnPivot = if instance:IsA("Model") or instance:IsA("BasePart")
		then instance:GetPivot()
		else referencePart.CFrame
	local inverseSpawnPivot = spawnPivot:Inverse()
	local relativeCFrames: { [BasePart]: CFrame } = {}
	local originalVisuals: { [BasePart]: PartVisual } = {}

	for _, descendant in ipairs(instance:GetDescendants()) do
		if descendant:IsA("BasePart") then
			local part = descendant :: BasePart
			relativeCFrames[part] = inverseSpawnPivot * part.CFrame
			originalVisuals[part] = {
				transparency = part.Transparency,
				canQuery = part.CanQuery,
				canTouch = part.CanTouch,
			}
		end
	end

	if instance:IsA("BasePart") and relativeCFrames[instance] == nil then
		relativeCFrames[instance] = CFrame.identity
		originalVisuals[instance] = {
			transparency = instance.Transparency,
			canQuery = instance.CanQuery,
			canTouch = instance.CanTouch,
		}
	end

	local baseOffsetY = referencePart.Size.Y * 0.5
	local dropRadius = math.sqrt(
		(referencePart.Size.X * 0.5) ^ 2 + (referencePart.Size.Z * 0.5) ^ 2
	)
	local boundingBoxOk, bboxCFrame, bboxSize = pcall(function()
		return instance:GetBoundingBox()
	end)
	if boundingBoxOk and bboxCFrame ~= nil and bboxSize ~= nil then
		baseOffsetY = spawnPivot.Position.Y - (bboxCFrame.Position.Y - bboxSize.Y * 0.5)
		dropRadius = math.sqrt((bboxSize.X * 0.5) ^ 2 + (bboxSize.Z * 0.5) ^ 2)
	end

	local runtime: LootRuntime = {
		instance = instance,
		referencePart = referencePart,
		lootId = lootIdValue,
		lootName = lootNameValue,
		lootValue = lootValueValue,
		lootWeight = lootWeightValue,
		spawnPivot = spawnPivot,
		relativeCFrames = relativeCFrames,
		originalVisuals = originalVisuals,
		baseOffsetY = baseOffsetY,
		dropRadius = dropRadius,
		state = LootConfig.STATES.AVAILABLE,
		carrier = nil,
		connections = {},
	}

	itemsByInstance[instance] = runtime
	itemsByLootId[runtime.lootId] = runtime

	table.insert(
		runtime.connections,
		instance.Destroying:Connect(function()
			unregisterLootItem(instance)
		end)
	)

	instance:SetAttribute(LootConfig.ATTRIBUTES.LOOT_STATE, LootConfig.STATES.AVAILABLE)
	setRuntimeVisible(runtime, true)
end

unregisterLootItem = function(instance: Instance): ()
	local runtime = itemsByInstance[instance]
	if runtime == nil then
		return
	end
	itemsByInstance[instance] = nil
	if itemsByLootId[runtime.lootId] == runtime then
		itemsByLootId[runtime.lootId] = nil
	end
	for _, connection in ipairs(runtime.connections) do
		connection:Disconnect()
	end
	table.clear(runtime.connections)

	for player, record in pairs(records) do
		local index = table.find(record.carried, runtime)
		if index ~= nil then
			table.remove(record.carried, index)
			recomputeTotals(record)
			notifyLoadChanged(player)
			publishSnapshot(player)
		end
	end
end

local function registerZone(instance: Instance): ()
	if zones[instance] ~= nil then
		return
	end
	local zonePart = resolveZonePart(instance)
	if zonePart == nil then
		warn("[LootService] ExtractionZone has no BasePart: " .. instance:GetFullName())
		return
	end
	zones[instance] = zonePart
end

local function unregisterZone(instance: Instance): ()
	zones[instance] = nil
end

local function getCharacterRootAndHead(player: Player): (Model?, BasePart?, Vector3?)
	local character = player.Character
	if character == nil or not character:IsA("Model") then
		return nil, nil, nil
	end
	local root = getPlayerRoot(player)
	if root == nil then
		return character, nil, nil
	end
	local headInstance = character:FindFirstChild("Head")
	local origin = if headInstance ~= nil and headInstance:IsA("BasePart")
		then headInstance.Position
		else root.Position + Vector3.new(0, 1.5, 0)
	return character, root, origin
end

local function hasLineOfSight(character: Model, origin: Vector3, runtime: LootRuntime): boolean
	local target = runtime.referencePart.Position
	local delta = target - origin
	local distance = delta.Magnitude
	if distance < 0.05 then
		return true
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character, runtime.instance }
	params.RespectCanCollide = true
	params.IgnoreWater = true

	local result = Workspace:Raycast(origin, delta, params)
	if result == nil then
		return true
	end
	return result.Distance >= distance - InteractionConfig.LOOT.LINE_OF_SIGHT_EPSILON
end

local function validatePickup(player: Player, runtime: LootRuntime): boolean
	if not PlayerHealthService.isAlive(player) then
		return false
	end
	local character, root, origin = getCharacterRootAndHead(player)
	if character == nil or root == nil or origin == nil then
		return false
	end
	if (root.Position - runtime.referencePart.Position).Magnitude > InteractionConfig.LOOT.MAX_PICKUP_DISTANCE then
		return false
	end
	if math.abs(root.Position.Y - runtime.referencePart.Position.Y) > InteractionConfig.LOOT.MAX_VERTICAL_DELTA then
		return false
	end
	return hasLineOfSight(character, origin, runtime)
end

local function handlePickup(player: Player, lootId: unknown): ()
	if typeof(lootId) ~= "string" or lootId == "" or #lootId > 64 then
		return
	end
	if not InteractionGate.tryBegin(player, "PickupLoot") then
		return
	end
	if not PlayerHealthService.isAlive(player) then
		return
	end

	local runtime = itemsByLootId[lootId]
	if runtime == nil or runtime.instance.Parent == nil then
		return
	end
	if runtime.state ~= LootConfig.STATES.AVAILABLE and runtime.state ~= LootConfig.STATES.DROPPED then
		return
	end
	if runtime.carrier ~= nil then
		return
	end

	local record = getRecord(player)
	if table.find(record.carried, runtime) ~= nil then
		return
	end
	if record.carriedWeight + runtime.lootWeight > LootConfig.CARRY.CAPACITY + 0.0001 then
		return
	end
	if not validatePickup(player, runtime) then
		return
	end

	setRuntimeState(runtime, LootConfig.STATES.CARRIED, player)
	table.insert(record.carried, runtime)
	recomputeTotals(record)
	notifyLoadChanged(player)
	publishSnapshot(player)
end

local function computeDropCFrame(runtime: LootRuntime, character: Model, root: BasePart): CFrame?
	local flatLook = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	if flatLook.Magnitude < 0.001 then
		flatLook = Vector3.new(0, 0, -1)
	else
		flatLook = flatLook.Unit
	end

	local filter: { Instance } = { character, runtime.instance }
	local waypoints = Workspace:FindFirstChild("Waypoints")
	if waypoints ~= nil then
		table.insert(filter, waypoints)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = filter
	params.RespectCanCollide = true
	params.IgnoreWater = true

	local origin = root.Position
	local itemRadius = runtime.dropRadius + 0.05
	local minApproachDot = 0.25
	-- Probe past the drop point and correct for the hit normal so even an angled wall
	-- keeps the whole item footprint outside the wall.
	local dropConfig = InteractionConfig.LOOT
	local probeDistance = dropConfig.DROP_DISTANCE + itemRadius / minApproachDot
	local horizontalHit = Workspace:Raycast(origin, flatLook * probeDistance, params)
	local forwardDistance = dropConfig.DROP_DISTANCE
	if horizontalHit ~= nil then
		local flatNormal = Vector3.new(horizontalHit.Normal.X, 0, horizontalHit.Normal.Z)
		local approachDot = minApproachDot
		if flatNormal.Magnitude > 0.01 then
			approachDot = math.max(minApproachDot, math.abs(flatLook:Dot(flatNormal.Unit)))
		end
		local clearance = itemRadius / approachDot
		forwardDistance = math.min(dropConfig.DROP_DISTANCE, horizontalHit.Distance - clearance)
		if forwardDistance < 0.35 then
			return nil
		end
	end

	local flatPoint = origin + flatLook * forwardDistance
	local floorProbeHeight = dropConfig.DROP_FLOOR_PROBE_HEIGHT
	local floorStart = Vector3.new(flatPoint.X, origin.Y + floorProbeHeight, flatPoint.Z)
	local floorHit = Workspace:Raycast(floorStart, Vector3.new(0, -(floorProbeHeight + 20), 0), params)
	if floorHit == nil then
		return nil
	end

	local _, spawnYaw, _ = runtime.spawnPivot:ToOrientation()
	local supportY = floorHit.Position.Y + runtime.baseOffsetY + dropConfig.DROP_FLOOR_CLEARANCE
	return CFrame.new(flatPoint.X, supportY, flatPoint.Z) * CFrame.Angles(0, spawnYaw, 0)
end

local function handleDrop(player: Player): ()
	if not InteractionGate.tryBegin(player, "DropLoot") then
		return
	end
	if not PlayerHealthService.isAlive(player) then
		return
	end

	local record = getRecord(player)
	local now = os.clock()
	if (now - record.lastDropAt) < InteractionConfig.LOOT.DROP_COOLDOWN then
		return
	end
	local count = #record.carried
	if count == 0 then
		return
	end

	local runtime = record.carried[count]
	local character = player.Character
	if character == nil then
		return
	end
	local root = getPlayerRoot(player)
	if root == nil then
		return
	end

	local dropCFrame = computeDropCFrame(runtime, character, root)
	if dropCFrame == nil then
		return
	end

	record.lastDropAt = now
	table.remove(record.carried, count)
	moveRuntime(runtime, dropCFrame)
	setRuntimeState(runtime, LootConfig.STATES.DROPPED, nil)
	recomputeTotals(record)
	notifyLoadChanged(player)
	publishSnapshot(player)
end

local function handleDeposit(player: Player): ()
	if not InteractionGate.tryBegin(player, "DepositLoot") then
		return
	end
	if not PlayerHealthService.isAlive(player) then
		return
	end

	local record = getRecord(player)
	local now = os.clock()
	if (now - record.lastDepositAt) < InteractionConfig.LOOT.DEPOSIT_COOLDOWN then
		return
	end
	if #record.carried == 0 then
		return
	end
	if not isPlayerInExtractionZone(player) then
		refreshZoneMembership(record, player)
		return
	end
	record.lastDepositAt = now

	local depositedValue = 0
	for _, runtime in ipairs(record.carried) do
		depositedValue += runtime.lootValue
		setRuntimeState(runtime, LootConfig.STATES.DEPOSITED, nil)
	end
	table.clear(record.carried)
	record.securedValue += depositedValue
	recomputeTotals(record)
	record.inExtractionZone = true
	notifyLoadChanged(player)
	publishSnapshot(player)
end

local function releasePlayerItems(player: Player, record: PlayerRecord, resetSecured: boolean): ()
	for _, runtime in ipairs(record.carried) do
		if runtime.carrier == player then
			moveRuntime(runtime, runtime.spawnPivot)
			setRuntimeState(runtime, LootConfig.STATES.AVAILABLE, nil)
		end
	end
	table.clear(record.carried)
	recomputeTotals(record)
	if resetSecured then
		record.securedValue = 0
	end
	record.lastDropAt = -math.huge
	record.lastDepositAt = -math.huge
end

local function handleCharacterAdded(player: Player): ()
	local record = getRecord(player)
	releasePlayerItems(player, record, true)
	refreshZoneMembership(record, player)
	notifyLoadChanged(player)
	publishSnapshot(player)
end

local function attachPlayer(player: Player): ()
	local record = records[player]
	if record == nil then
		record = getRecord(player)
	end

	local existing = characterConnections[player]
	if existing ~= nil then
		existing:Disconnect()
		characterConnections[player] = nil
	end
	characterConnections[player] = player.CharacterAdded:Connect(function()
		handleCharacterAdded(player)
	end)

	refreshZoneMembership(record, player)
	notifyLoadChanged(player)
	publishSnapshot(player)
end

local function detachPlayer(player: Player): ()
	local record = records[player]
	if record ~= nil then
		releasePlayerItems(player, record, false)
		records[player] = nil
	end
	local connection = characterConnections[player]
	if connection ~= nil then
		connection:Disconnect()
		characterConnections[player] = nil
	end
	lastStateRequestAt[player] = nil
	InteractionGate.detachPlayer(player)
end

local function updateZoneMembership(): ()
	for _, player in ipairs(Players:GetPlayers()) do
		local record = records[player]
		if record ~= nil then
			local wasInside = record.inExtractionZone
			local isInside = refreshZoneMembership(record, player)
			if wasInside ~= isInside then
				publishSnapshot(player)
			end
		end
	end
end

local function handleRequestLootState(player: Player): ()
	local now = os.clock()
	local previous = lastStateRequestAt[player]
	if previous ~= nil and (now - previous) < 0.2 then
		return
	end
	lastStateRequestAt[player] = now
	refreshZoneMembership(getRecord(player), player)
	publishSnapshot(player)
end

function LootService.getCarriedWeight(player: Player): number
	local record = records[player]
	if record == nil then
		return 0
	end
	return record.carriedWeight
end

function LootService.getCarryCapacity(): number
	return LootConfig.CARRY.CAPACITY
end

function LootService.getWeightRatio(player: Player): number
	local record = records[player]
	if record == nil then
		return 0
	end
	return math.clamp(record.carriedWeight / LootConfig.CARRY.CAPACITY, 0, 1)
end

function LootService.isInExtractionZone(player: Player): boolean
	return isPlayerInExtractionZone(player)
end

function LootService.hasCarriedItems(player: Player): boolean
	local record = records[player]
	return record ~= nil and #record.carried > 0
end

function LootService.canExtract(player: Player): boolean
	local record = records[player]
	if record == nil then
		return false
	end
	return record.securedValue >= LootConfig.MISSION.REQUIRED_SECURED_VALUE
end

function LootService.finalizeExtraction(player: Player): number?
	local record = records[player]
	if record == nil then
		return nil
	end
	if not isPlayerInExtractionZone(player) then
		record.inExtractionZone = false
		return nil
	end
	if record.securedValue < LootConfig.MISSION.REQUIRED_SECURED_VALUE then
		return nil
	end

	local carriedValue = record.carriedValue
	for _, runtime in ipairs(record.carried) do
		setRuntimeState(runtime, LootConfig.STATES.DEPOSITED, nil)
	end
	table.clear(record.carried)
	record.securedValue += carriedValue
	recomputeTotals(record)
	record.inExtractionZone = true
	notifyLoadChanged(player)
	publishSnapshot(player)
	return record.securedValue
end

function LootService.resetForRound(): ()
	for _, runtime in pairs(itemsByInstance) do
		moveRuntime(runtime, runtime.spawnPivot)
		setRuntimeState(runtime, LootConfig.STATES.AVAILABLE, nil)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		local record = getRecord(player)
		table.clear(record.carried)
		record.carriedWeight = 0
		record.carriedValue = 0
		record.securedValue = 0
		record.lastDropAt = -math.huge
		record.lastDepositAt = -math.huge
		refreshZoneMembership(record, player)
		notifyLoadChanged(player)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		publishSnapshot(player)
	end
end

function LootService.onLoadChanged(callback: (Player) -> ()): () -> ()
	local listener: LoadListener = { callback = callback }
	table.insert(loadListeners, listener)
	return function()
		local index = table.find(loadListeners, listener)
		if index ~= nil then
			table.remove(loadListeners, index)
		end
	end
end

function LootService.getLootItemCount(): number
	local count = 0
	for _ in pairs(itemsByInstance) do
		count += 1
	end
	return count
end

function LootService.getExtractionZoneCount(): number
	local count = 0
	for _ in pairs(zones) do
		count += 1
	end
	return count
end

function LootService.start(): ()
	if started then
		return
	end

	started = true
	zoneAccumulator = 0

	lootTagAddedConnection = CollectionService:GetInstanceAddedSignal(LootConfig.TAGS.LOOT_ITEM):Connect(registerLootItem)
	lootTagRemovedConnection = CollectionService:GetInstanceRemovedSignal(LootConfig.TAGS.LOOT_ITEM):Connect(unregisterLootItem)
	zoneTagAddedConnection = CollectionService:GetInstanceAddedSignal(LootConfig.TAGS.EXTRACTION_ZONE):Connect(registerZone)
	zoneTagRemovedConnection = CollectionService:GetInstanceRemovedSignal(LootConfig.TAGS.EXTRACTION_ZONE):Connect(unregisterZone)

	for _, instance in ipairs(CollectionService:GetTagged(LootConfig.TAGS.LOOT_ITEM)) do
		registerLootItem(instance)
	end
	for _, instance in ipairs(CollectionService:GetTagged(LootConfig.TAGS.EXTRACTION_ZONE)) do
		registerZone(instance)
	end

	table.insert(
		requestConnections,
		Remotes.getRequestPickupLoot().OnServerEvent:Connect(function(player: Player, lootId: unknown)
			handlePickup(player, lootId)
		end)
	)
	table.insert(
		requestConnections,
		Remotes.getRequestDropLoot().OnServerEvent:Connect(function(player: Player)
			handleDrop(player)
		end)
	)
	table.insert(
		requestConnections,
		Remotes.getRequestDepositLoot().OnServerEvent:Connect(function(player: Player)
			handleDeposit(player)
		end)
	)
	table.insert(
		requestConnections,
		Remotes.getRequestLootState().OnServerEvent:Connect(function(player: Player)
			handleRequestLootState(player)
		end)
	)

	playerAddedConnection = Players.PlayerAdded:Connect(attachPlayer)
	playerRemovingConnection = Players.PlayerRemoving:Connect(detachPlayer)
	for _, player in ipairs(Players:GetPlayers()) do
		attachPlayer(player)
	end

	heartbeatConnection = RunService.Heartbeat:Connect(function(deltaTime: number)
		zoneAccumulator += deltaTime
		if zoneAccumulator >= ZONE_CHECK_INTERVAL then
			zoneAccumulator = 0
			updateZoneMembership()
		end
	end)

	print(
		string.format(
			"[LootService] Registered %d loot item(s) and %d extraction zone(s).",
			LootService.getLootItemCount(),
			LootService.getExtractionZoneCount()
		)
	)
end

function LootService.stop(): ()
	if not started then
		return
	end

	started = false
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if playerAddedConnection ~= nil then
		playerAddedConnection:Disconnect()
		playerAddedConnection = nil
	end
	if playerRemovingConnection ~= nil then
		playerRemovingConnection:Disconnect()
		playerRemovingConnection = nil
	end
	if lootTagAddedConnection ~= nil then
		lootTagAddedConnection:Disconnect()
		lootTagAddedConnection = nil
	end
	if lootTagRemovedConnection ~= nil then
		lootTagRemovedConnection:Disconnect()
		lootTagRemovedConnection = nil
	end
	if zoneTagAddedConnection ~= nil then
		zoneTagAddedConnection:Disconnect()
		zoneTagAddedConnection = nil
	end
	if zoneTagRemovedConnection ~= nil then
		zoneTagRemovedConnection:Disconnect()
		zoneTagRemovedConnection = nil
	end
	for _, connection in ipairs(requestConnections) do
		connection:Disconnect()
	end
	table.clear(requestConnections)

	for player, connection in pairs(characterConnections) do
		connection:Disconnect()
		characterConnections[player] = nil
	end

	local trackedItems: { Instance } = {}
	for instance in pairs(itemsByInstance) do
		table.insert(trackedItems, instance)
	end
	for _, instance in ipairs(trackedItems) do
		unregisterLootItem(instance)
	end
	table.clear(zones)
	table.clear(records)
	table.clear(lastStateRequestAt)
	table.clear(loadListeners)
end

return LootService
