--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Remotes = require(Shared.Remotes)

local GuardService = require(script.Parent.GuardService)
local NoiseService = require(script.Parent.NoiseService)
local PlayerHealthService = require(script.Parent.PlayerHealthService)
local PowerBreakerService = require(script.Parent.PowerBreakerService)
local SecurityCameraService = require(script.Parent.SecurityCameraService)
local SecurityStateService = require(script.Parent.SecurityStateService)
local SuspicionService = require(script.Parent.SuspicionService)
local TakedownService = require(script.Parent.TakedownService)
local WeaponService = require(script.Parent.WeaponService)

type RestartRecord = {
	inProgress: boolean,
	lastRequestAt: number,
}

local MissionService = {}

local records: { [Player]: RestartRecord } = {}
local started = false
local requestConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil

local function getRecord(player: Player): RestartRecord
	local record = records[player]
	if record == nil then
		record = {
			inProgress = false,
			lastRequestAt = -math.huge,
		}
		records[player] = record
	end
	return record
end

local function resetRoomForRound(): ()
	PowerBreakerService.resetForRound()
	SecurityCameraService.resetForRound()
	GuardService.resetAll()
	NoiseService.resetForRound()
	WeaponService.resetForRound()
	TakedownService.resetForRound()
	SuspicionService.resetAll()
	SecurityStateService.refresh()
end

local function handleRequestRestart(player: Player): ()
	local record = getRecord(player)
	local now = os.clock()

	if (now - record.lastRequestAt) < CombatConfig.PLAYER.RESTART_REQUEST_INTERVAL then
		return
	end
	record.lastRequestAt = now

	if record.inProgress then
		return
	end
	if PlayerHealthService.getState(player) ~= "Failed" then
		return
	end
	local failedAt = PlayerHealthService.getFailedAt(player)
	if (now - failedAt) < CombatConfig.PLAYER.RESTART_COOLDOWN then
		return
	end

	record.inProgress = true
	task.spawn(function()
		local resetSuccess, resetError = pcall(resetRoomForRound)
		if not resetSuccess then
			warn("[MissionService] Failed to reset room: " .. tostring(resetError))
			record.inProgress = false
			return
		end

		local loadSuccess, loadError = pcall(function()
			player:LoadCharacter()
		end)
		if not loadSuccess then
			warn("[MissionService] Failed to restart character: " .. tostring(loadError))
			record.inProgress = false
			return
		end

		record.inProgress = false
	end)
end

function MissionService.start(): ()
	if started then
		return
	end

	started = true
	requestConnection = Remotes.getRequestRestart().OnServerEvent:Connect(function(player: Player)
		handleRequestRestart(player)
	end)
	playerRemovingConnection = Players.PlayerRemoving:Connect(function(player: Player)
		records[player] = nil
	end)
end

function MissionService.stop(): ()
	if not started then
		return
	end

	started = false
	if requestConnection ~= nil then
		requestConnection:Disconnect()
		requestConnection = nil
	end
	if playerRemovingConnection ~= nil then
		playerRemovingConnection:Disconnect()
		playerRemovingConnection = nil
	end
	table.clear(records)
end

return MissionService
