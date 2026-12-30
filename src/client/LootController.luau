--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local InteractionConfig = require(Shared.InteractionConfig)
local LootConfig = require(Shared.LootConfig)
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

local LootHud = require(script.Parent.LootHud)
local SoundHelper = require(script.Parent.SoundHelper)

export type PickupCandidate = {
	lootId: string,
	lootName: string,
	lootValue: number,
	lootWeight: number,
	instance: Instance,
	affordable: boolean,
}

local SNAPSHOT_REQUEST_INTERVAL = 0.25

export type ChangedCallback = (Types.LootSnapshot) -> ()

local LootController = {}

local started = false
local hasReceivedSnapshot = false
local currentSnapshot: Types.LootSnapshot = {
	revision = 0,
	carriedWeight = 0,
	carryCapacity = LootConfig.CARRY.CAPACITY,
	carriedValue = 0,
	securedValue = 0,
	requiredValue = LootConfig.MISSION.REQUIRED_SECURED_VALUE,
	inExtractionZone = false,
	canDeposit = false,
	canExtract = false,
	carriedItems = {},
}

local hudHandle: LootHud.LootHudHandle? = nil
local snapshotConnection: RBXScriptConnection? = nil
local listeners: { ChangedCallback } = {}

local function emitChanged(): ()
	for _, callback in ipairs(listeners) do
		local ok, err = pcall(callback, currentSnapshot)
		if not ok then
			warn("[LootController] Changed listener failed: " .. tostring(err))
		end
	end
end

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function normalizeSnapshot(raw: any): Types.LootSnapshot?
	if typeof(raw) ~= "table" then
		return nil
	end
	local capacity = raw.carryCapacity
	local required = raw.requiredValue
	local carriedWeight = raw.carriedWeight
	local carriedValue = raw.carriedValue
	local securedValue = raw.securedValue
	local revision = raw.revision
	if
		typeof(capacity) ~= "number"
		or typeof(required) ~= "number"
		or typeof(carriedWeight) ~= "number"
		or typeof(carriedValue) ~= "number"
		or typeof(securedValue) ~= "number"
		or typeof(revision) ~= "number"
	then
		return nil
	end
	if
		not isFiniteNumber(capacity)
		or not isFiniteNumber(required)
		or not isFiniteNumber(carriedWeight)
		or not isFiniteNumber(carriedValue)
		or not isFiniteNumber(securedValue)
		or not isFiniteNumber(revision)
		or capacity <= 0
		or required < 0
		or carriedWeight < 0
		or carriedValue < 0
		or securedValue < 0
	then
		return nil
	end
	if
		typeof(raw.inExtractionZone) ~= "boolean"
		or typeof(raw.canDeposit) ~= "boolean"
		or typeof(raw.canExtract) ~= "boolean"
		or typeof(raw.carriedItems) ~= "table"
	then
		return nil
	end

	local carriedItems: { Types.LootItemSummary } = {}
	for _, item in ipairs(raw.carriedItems) do
		if
			typeof(item) ~= "table"
			or typeof(item.lootId) ~= "string"
			or typeof(item.lootName) ~= "string"
			or typeof(item.lootValue) ~= "number"
			or typeof(item.lootWeight) ~= "number"
			or not isFiniteNumber(item.lootValue)
			or not isFiniteNumber(item.lootWeight)
			or item.lootValue < 0
			or item.lootWeight < 0
		then
			return nil
		end
		table.insert(carriedItems, {
			lootId = item.lootId,
			lootName = item.lootName,
			lootValue = item.lootValue,
			lootWeight = item.lootWeight,
		})
	end

	return {
		revision = revision,
		carriedWeight = carriedWeight,
		carryCapacity = capacity,
		carriedValue = carriedValue,
		securedValue = securedValue,
		requiredValue = required,
		inExtractionZone = raw.inExtractionZone,
		canDeposit = raw.canDeposit,
		canExtract = raw.canExtract,
		carriedItems = carriedItems,
	}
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

local function readLootAttributes(instance: Instance): (string?, string?, number?, number?)
	local lootId = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_ID)
	local lootName = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_NAME)
	local lootValue = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_VALUE)
	local lootWeight = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_WEIGHT)
	if typeof(lootId) ~= "string" or lootId == "" or #lootId > 64 then
		return nil, nil, nil, nil
	end
	if typeof(lootName) ~= "string" or lootName == "" then
		return nil, nil, nil, nil
	end
	if typeof(lootValue) ~= "number" or not isFiniteNumber(lootValue) or lootValue <= 0 then
		return nil, nil, nil, nil
	end
	if typeof(lootWeight) ~= "number" or not isFiniteNumber(lootWeight) or lootWeight <= 0 then
		return nil, nil, nil, nil
	end
	return lootId, lootName, lootValue, lootWeight
end

local function hasLineOfSight(character: Model, origin: Vector3, part: BasePart, instance: Instance): boolean
	local delta = part.Position - origin
	local distance = delta.Magnitude
	if distance < 0.05 then
		return true
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character, instance }
	params.RespectCanCollide = true
	params.IgnoreWater = true
	local result = Workspace:Raycast(origin, delta, params)
	if result == nil then
		return true
	end
	return result.Distance >= distance - InteractionConfig.LOOT.LINE_OF_SIGHT_EPSILON
end

function LootController.getSnapshot(): Types.LootSnapshot
	return currentSnapshot
end

function LootController.getLoadRatio(): number
	local capacity = math.max(currentSnapshot.carryCapacity, 0.001)
	return math.clamp(currentSnapshot.carriedWeight / capacity, 0, 1)
end

function LootController.onChanged(callback: ChangedCallback): () -> ()
	local listener = callback
	table.insert(listeners, listener)
	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function LootController.findPickupCandidate(player: Player): PickupCandidate?
	local character = player.Character
	if character == nil then
		return nil
	end
	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	if rootInstance == nil or not rootInstance:IsA("BasePart") then
		return nil
	end
	local root = rootInstance :: BasePart
	local headInstance = character:FindFirstChild("Head")
	local origin = if headInstance ~= nil and headInstance:IsA("BasePart")
		then headInstance.Position
		else root.Position + Vector3.new(0, 1.5, 0)

	local best: PickupCandidate? = nil
	local bestDistance = InteractionConfig.LOOT.MAX_PICKUP_DISTANCE + 1

	for _, instance in ipairs(CollectionService:GetTagged(LootConfig.TAGS.LOOT_ITEM)) do
		local state = instance:GetAttribute(LootConfig.ATTRIBUTES.LOOT_STATE)
		if
			state ~= LootConfig.STATES.CARRIED
			and state ~= LootConfig.STATES.DEPOSITED
			and instance.Parent ~= nil
		then
			local lootId, lootName, lootValue, lootWeight = readLootAttributes(instance)
			local referencePart = getReferencePart(instance)
			if lootId ~= nil and lootName ~= nil and lootValue ~= nil and lootWeight ~= nil and referencePart ~= nil then
				local delta = referencePart.Position - root.Position
				local distance = delta.Magnitude
				if
					distance <= InteractionConfig.LOOT.MAX_PICKUP_DISTANCE
					and math.abs(delta.Y) <= InteractionConfig.LOOT.MAX_VERTICAL_DELTA
					and distance < bestDistance
					and hasLineOfSight(character, origin, referencePart, instance)
				then
					bestDistance = distance
					best = {
						lootId = lootId,
						lootName = lootName,
						lootValue = lootValue,
						lootWeight = lootWeight,
						instance = instance,
						affordable = currentSnapshot.carriedWeight + lootWeight <= currentSnapshot.carryCapacity + 0.0001,
					}
				end
			end
		end
	end

	return best
end

function LootController.start(): ()
	if started then
		return
	end

	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	started = true
	hasReceivedSnapshot = false
	currentSnapshot = {
		revision = 0,
		carriedWeight = 0,
		carryCapacity = LootConfig.CARRY.CAPACITY,
		carriedValue = 0,
		securedValue = 0,
		requiredValue = LootConfig.MISSION.REQUIRED_SECURED_VALUE,
		inExtractionZone = false,
		canDeposit = false,
		canExtract = false,
		carriedItems = {},
	}

	hudHandle = LootHud.create()
	local hud = hudHandle
	if hud ~= nil then
		hud.update(currentSnapshot)
		hud.setVisible(false)
	end

	snapshotConnection = Remotes.getLootStateUpdated().OnClientEvent:Connect(function(rawSnapshot: unknown)
		local normalized = normalizeSnapshot(rawSnapshot)
		if normalized == nil then
			return
		end
		hasReceivedSnapshot = true
		local previousCarriedCount = #currentSnapshot.carriedItems
		local pickedUp = #normalized.carriedItems > previousCarriedCount
			or normalized.carriedValue > currentSnapshot.carriedValue + 0.01
		currentSnapshot = normalized
		if pickedUp then
			SoundHelper.play("LootPickup", { volume = 0.6, playbackSpeed = 0.98 + math.random() * 0.04 })
		end
		local currentHud = hudHandle
		if currentHud ~= nil then
			currentHud.setVisible(true)
			currentHud.update(currentSnapshot)
		end
		emitChanged()
	end)

	Remotes.sendRequestLootState()

	task.spawn(function()
		for _ = 1, 20 do
			if not started or hasReceivedSnapshot then
				return
			end
			task.wait(SNAPSHOT_REQUEST_INTERVAL)
			if not started or hasReceivedSnapshot then
				return
			end
			Remotes.sendRequestLootState()
		end
	end)
end

function LootController.stop(): ()
	if not started then
		return
	end

	started = false
	if snapshotConnection ~= nil then
		snapshotConnection:Disconnect()
		snapshotConnection = nil
	end
	local hud = hudHandle
	hudHandle = nil
	if hud ~= nil then
		hud.destroy()
	end
	table.clear(listeners)
	hasReceivedSnapshot = false
end

return LootController
