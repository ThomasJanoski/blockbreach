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

type CameraRecords = { [Player]: PlayerRecord }

local SuspicionService = {}

local cameraRecords: { [string]: CameraRecords } = {}
local lastSentLevels: { [Player]: number } = {}
local lastSentStates: { [Player]: Types.SuspicionState } = {}
local playerRemovingConnection: RBXScriptConnection? = nil
local started = false

local function getRecord(cameraId: string, player: Player): PlayerRecord
	local records = cameraRecords[cameraId]
	if records == nil then
		records = {}
		cameraRecords[cameraId] = records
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

local function handlePlayerRemoving(player: Player)
	for _, records in pairs(cameraRecords) do
		records[player] = nil
	end
	lastSentLevels[player] = nil
	lastSentStates[player] = nil
end

function SuspicionService.reportCameraVisibility(
	cameraId: string,
	visiblePlayers: { [Player]: boolean },
	now: number,
	deltaTime: number
): Types.CameraState
	local records = cameraRecords[cameraId]
	if records == nil then
		records = {}
		cameraRecords[cameraId] = records
	end

	local fillRate = 100 / SecurityConfig.SUSPICION_FILL_TIME

	for player, isVisible in pairs(visiblePlayers) do
		if isVisible and player.Parent ~= nil then
			local record = getRecord(cameraId, player)
			record.value = math.min(100, record.value + fillRate * deltaTime)
			record.lastSeenAt = now

			if record.value >= 100 then
				record.alertedUntil = math.max(record.alertedUntil, now + SecurityConfig.ALERT_HOLD_TIME)
			end
		end
	end

	for player, record in pairs(records) do
		if visiblePlayers[player] ~= true then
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

	local state: Types.CameraState = SecurityConfig.CAMERA_STATES.IDLE
	for _, record in pairs(records) do
		if record.value >= 99.999 then
			return SecurityConfig.CAMERA_STATES.ALERTED
		elseif record.value > 0 then
			state = SecurityConfig.CAMERA_STATES.SUSPICIOUS
		end
	end

	return state
end

function SuspicionService.clearCamera(cameraId: string): ()
	cameraRecords[cameraId] = nil
end

function SuspicionService.flush(): ()
	for _, player in ipairs(Players:GetPlayers()) do
		local maxValue = 0

		for _, records in pairs(cameraRecords) do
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

	table.clear(cameraRecords)
	table.clear(lastSentLevels)
	table.clear(lastSentStates)
end

return SuspicionService
