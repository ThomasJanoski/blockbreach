--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local SecurityConfig = require(Shared.SecurityConfig)
local Types = require(Shared.Types)

type PlayerRecord = {
	value: number,
	lastSeenAt: number,
	alertedUntil: number,
}

type SourceRecords = { [Player]: PlayerRecord }
type WeightMap = { [Player]: number }

local CAMERA_SOURCE_PREFIX = "Camera:"

local SuspicionService = {}

local sourceRecords: { [string]: SourceRecords } = {}
local lastSentLevels: { [Player]: number } = {}
local lastSentStates: { [Player]: Types.SuspicionState } = {}
local playerRemovingConnection: RBXScriptConnection? = nil
local started = false

local function getRecord(sourceId: string, player: Player): PlayerRecord
	local records = sourceRecords[sourceId]
	if records == nil then
		records = {}
		sourceRecords[sourceId] = records
	end

	local record = records[player]
	if record == nil then
		record = {
			value = 0,
			lastSeenAt = -math.huge,
			alertedUntil = 0,
		}
		records[player] = record
	end

	return record
end

local function classifyValue(value: number): Types.SuspicionState
	if value >= 99.999 then
		return SecurityConfig.SUSPICION_STATES.ALERTED
	elseif value > 0 then
		return SecurityConfig.SUSPICION_STATES.SUSPICIOUS
	end
	return SecurityConfig.SUSPICION_STATES.HIDDEN
end

local function handlePlayerRemoving(player: Player)
	for _, records in pairs(sourceRecords) do
		records[player] = nil
	end
	lastSentLevels[player] = nil
	lastSentStates[player] = nil
end

function SuspicionService.reportSourceVisibility(
	sourceId: string,
	weights: WeightMap,
	now: number,
	deltaTime: number
): { [Player]: Types.SuspicionSourceEntry }
	local records = sourceRecords[sourceId]
	if records == nil then
		records = {}
		sourceRecords[sourceId] = records
	end

	local fillRate = 100 / SecurityConfig.SUSPICION_FILL_TIME

	for player, weight in pairs(weights) do
		if typeof(weight) == "number" and weight > 0 and player.Parent ~= nil then
			local record = getRecord(sourceId, player)
			record.value = math.min(100, record.value + fillRate * weight * deltaTime)
			record.lastSeenAt = now

			if record.value >= 100 then
				record.alertedUntil = math.max(record.alertedUntil, now + SecurityConfig.ALERT_HOLD_TIME)
			end
		end
	end

	for player, record in pairs(records) do
		local weight = weights[player]
		if weight == nil or weight <= 0 then
			local canDecay = now >= record.alertedUntil
				and (now - record.lastSeenAt) >= SecurityConfig.SUSPICION_DECAY_DELAY

			if canDecay then
				record.value = math.max(0, record.value - SecurityConfig.SUSPICION_DECAY_RATE * deltaTime)
			end

			if record.value <= 0 then
				records[player] = nil
			end
		end
	end

	local report: { [Player]: Types.SuspicionSourceEntry } = {}
	for player, record in pairs(records) do
		report[player] = {
			value = record.value,
			state = classifyValue(record.value),
		}
	end

	return report
end

function SuspicionService.clearSource(sourceId: string): ()
	sourceRecords[sourceId] = nil
end

function SuspicionService.reportCameraVisibility(
	cameraId: string,
	visiblePlayers: { [Player]: boolean },
	now: number,
	deltaTime: number
): Types.CameraState
	local weights: WeightMap = {}
	for player, isVisible in pairs(visiblePlayers) do
		if isVisible then
			weights[player] = 1
		end
	end

	local report = SuspicionService.reportSourceVisibility(
		CAMERA_SOURCE_PREFIX .. cameraId,
		weights,
		now,
		deltaTime
	)

	local state: Types.CameraState = SecurityConfig.CAMERA_STATES.IDLE
	for _, entry in pairs(report) do
		if entry.state == SecurityConfig.SUSPICION_STATES.ALERTED then
			return SecurityConfig.CAMERA_STATES.ALERTED
		elseif entry.value > 0 then
			state = SecurityConfig.CAMERA_STATES.SUSPICIOUS
		end
	end

	return state
end

function SuspicionService.clearCamera(cameraId: string): ()
	SuspicionService.clearSource(CAMERA_SOURCE_PREFIX .. cameraId)
end

function SuspicionService.flush(): ()
	for _, player in ipairs(Players:GetPlayers()) do
		local maxValue = 0

		for _, records in pairs(sourceRecords) do
			local record = records[player]
			if record ~= nil and record.value > maxValue then
				maxValue = record.value
			end
		end

		local level = math.floor(math.clamp(maxValue, 0, 100) + 0.0001)
		local state: Types.SuspicionState

		if maxValue >= 99.999 then
			level = 100
			state = SecurityConfig.SUSPICION_STATES.ALERTED
		elseif maxValue > 0 then
			state = SecurityConfig.SUSPICION_STATES.SUSPICIOUS
		else
			state = SecurityConfig.SUSPICION_STATES.HIDDEN
		end

		local previousLevel = lastSentLevels[player]
		local previousState = lastSentStates[player]

		if previousLevel == nil or previousState == nil or previousLevel ~= level or previousState ~= state then
			lastSentLevels[player] = level
			lastSentStates[player] = state
			Remotes.publishSuspicion(player, level, state)
		end
	end
end

function SuspicionService.resetAll(): ()
	table.clear(sourceRecords)
	table.clear(lastSentLevels)
	table.clear(lastSentStates)
	if started then
		SuspicionService.flush()
	end
end

function SuspicionService.start(): ()
	if started then
		return
	end

	started = true
	playerRemovingConnection = Players.PlayerRemoving:Connect(handlePlayerRemoving)
end

function SuspicionService.stop(): ()
	if not started then
		return
	end

	started = false

	if playerRemovingConnection ~= nil then
		playerRemovingConnection:Disconnect()
		playerRemovingConnection = nil
	end

	table.clear(sourceRecords)
	table.clear(lastSentLevels)
	table.clear(lastSentStates)
end

return SuspicionService
