--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

type PostureRecord = {
	posture: Types.MovementPosture,
	character: Model?,
	lastAppliedAt: number,
	windowStart: number,
	changesInWindow: number,
}

local VALID_POSTURES: { [string]: Types.MovementPosture } = {
	Crouch = "Crouch",
	Walk = "Walk",
	Sprint = "Sprint",
}

local PostureService = {}

local records: { [Player]: PostureRecord } = {}
local started = false
local postureChangedConnection: RBXScriptConnection? = nil
local heartbeatConnection: RBXScriptConnection? = nil
local playerAddedConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil
local characterConnections: { [Player]: RBXScriptConnection } = {}
local reconcileAccumulator = 0

local function getRecord(player: Player): PostureRecord
	local record = records[player]
	if record == nil then
		record = {
			posture = StealthConfig.POSTURES.WALK,
			character = nil,
			lastAppliedAt = -math.huge,
			windowStart = -math.huge,
			changesInWindow = 0,
		}
		records[player] = record
	end
	return record
end

local function getSpeedForPosture(posture: Types.MovementPosture): number
	local speeds = StealthConfig.POSTURE.SPEEDS
	if posture == StealthConfig.POSTURES.CROUCH then
		return speeds.Crouch
	elseif posture == StealthConfig.POSTURES.SPRINT then
		return speeds.Sprint
	end
	return speeds.Walk
end

local function resolveCharacter(record: PostureRecord, player: Player): (Model?, Humanoid?)
	local character = player.Character
	if character == nil or not character:IsA("Model") then
		record.character = nil
		return nil, nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		record.character = nil
		return character, nil
	end

	if record.character ~= character then
		record.character = character
		record.posture = StealthConfig.POSTURES.WALK
		character:SetAttribute(StealthConfig.ATTRIBUTES.MOVEMENT_POSTURE, record.posture)
	end

	return character, humanoid
end

local function applyPosture(record: PostureRecord, character: Model, humanoid: Humanoid): ()
	humanoid.WalkSpeed = getSpeedForPosture(record.posture)
	character:SetAttribute(StealthConfig.ATTRIBUTES.MOVEMENT_POSTURE, record.posture)
end

local function resetForCharacter(player: Player): ()
	local record = records[player]
	if record == nil then
		return
	end

	record.posture = StealthConfig.POSTURES.WALK
	record.lastAppliedAt = -math.huge
	record.windowStart = -math.huge
	record.changesInWindow = 0

	if player.Character ~= nil then
		player.Character:SetAttribute(StealthConfig.ATTRIBUTES.MOVEMENT_POSTURE, record.posture)
	end
end

local function detachPlayer(player: Player): ()
	records[player] = nil
	local connection = characterConnections[player]
	if connection ~= nil then
		connection:Disconnect()
		characterConnections[player] = nil
	end
end

local function attachPlayer(player: Player): ()
	if records[player] == nil then
		getRecord(player)
	end

	local existing = characterConnections[player]
	if existing ~= nil then
		existing:Disconnect()
	end
	characterConnections[player] = player.CharacterAdded:Connect(function()
		resetForCharacter(player)
	end)
end

local function handlePostureChanged(player: Player, requestedPosture: unknown): ()
	if typeof(requestedPosture) ~= "string" then
		return
	end

	local posture = VALID_POSTURES[requestedPosture]
	if posture == nil then
		return
	end

	local record = getRecord(player)
	local character, humanoid = resolveCharacter(record, player)
	if character == nil or humanoid == nil or humanoid.Health <= 0 then
		return
	end

	local now = os.clock()
	local postureConfig = StealthConfig.POSTURE

	if (now - record.lastAppliedAt) < postureConfig.SERVER_MIN_CHANGE_INTERVAL then
		return
	end

	if (now - record.windowStart) >= 1 then
		record.windowStart = now
		record.changesInWindow = 0
	end
	if record.changesInWindow >= postureConfig.SERVER_MAX_CHANGES_PER_SECOND then
		return
	end

	record.changesInWindow += 1
	record.lastAppliedAt = now
	record.posture = posture
	applyPosture(record, character, humanoid)
end

local function reconcileAll(): ()
	for _, player in ipairs(Players:GetPlayers()) do
		local record = records[player]
		if record == nil then
			attachPlayer(player)
			record = getRecord(player)
		end

		local character, humanoid = resolveCharacter(record, player)
		if character ~= nil and humanoid ~= nil and humanoid.Health > 0 then
			local targetSpeed = getSpeedForPosture(record.posture)
			if math.abs(humanoid.WalkSpeed - targetSpeed) > 0.05 then
				humanoid.WalkSpeed = targetSpeed
			end
			if character:GetAttribute(StealthConfig.ATTRIBUTES.MOVEMENT_POSTURE) ~= record.posture then
				character:SetAttribute(StealthConfig.ATTRIBUTES.MOVEMENT_POSTURE, record.posture)
			end
		end
	end
end

function PostureService.getPosture(player: Player): Types.MovementPosture
	local record = records[player]
	if record == nil then
		return StealthConfig.POSTURES.WALK
	end
	return record.posture
end

function PostureService.start(): ()
	if started then
		return
	end

	started = true
	reconcileAccumulator = 0

	postureChangedConnection = Remotes.getPostureChanged().OnServerEvent:Connect(handlePostureChanged)
	playerAddedConnection = Players.PlayerAdded:Connect(attachPlayer)
	playerRemovingConnection = Players.PlayerRemoving:Connect(detachPlayer)

	for _, player in ipairs(Players:GetPlayers()) do
		attachPlayer(player)
	end

	heartbeatConnection = RunService.Heartbeat:Connect(function(deltaTime: number)
		reconcileAccumulator += deltaTime
		if reconcileAccumulator >= StealthConfig.POSTURE.RECONCILE_INTERVAL then
			reconcileAccumulator = 0
			reconcileAll()
		end
	end)
end

function PostureService.stop(): ()
	if not started then
		return
	end

	started = false

	if postureChangedConnection ~= nil then
		postureChangedConnection:Disconnect()
		postureChangedConnection = nil
	end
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

	for player, connection in pairs(characterConnections) do
		connection:Disconnect()
		characterConnections[player] = nil
	end
	table.clear(records)
end

return PostureService
