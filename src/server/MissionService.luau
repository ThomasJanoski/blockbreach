--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local LootConfig = require(Shared.LootConfig)
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

local GuardService = require(script.Parent.GuardService)
local InteractionGate = require(script.Parent.InteractionGate)
local LootService = require(script.Parent.LootService)
local NoiseService = require(script.Parent.NoiseService)
local PlayerHealthService = require(script.Parent.PlayerHealthService)
local PowerBreakerService = require(script.Parent.PowerBreakerService)
local SecurityCameraService = require(script.Parent.SecurityCameraService)
local SecurityStateService = require(script.Parent.SecurityStateService)
local SuspicionService = require(script.Parent.SuspicionService)
local TakedownService = require(script.Parent.TakedownService)
local WeaponService = require(script.Parent.WeaponService)

type MissionRecord = {
	inProgress: boolean,
	lastRequestAt: number,
	startedAt: number,
}

local MissionService = {}

local records: { [Player]: MissionRecord } = {}
local characterConnections: { [Player]: RBXScriptConnection } = {}
local started = false
local stealthCompromised = false
local compromisedSource = ""

local requestConnection: RBXScriptConnection? = nil
local extractConnection: RBXScriptConnection? = nil
local playerAddedConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil
local guardStateDisconnect: (() -> ())? = nil
local cameraStateDisconnect: (() -> ())? = nil

local function getRecord(player: Player): MissionRecord
	local record = records[player]
	if record == nil then
		record = {
			inProgress = false,
			lastRequestAt = -math.huge,
			startedAt = os.clock(),
		}
		records[player] = record
	end
	return record
end

local function latchCompromised(source: string): ()
	if stealthCompromised then
		return
	end
	stealthCompromised = true
	compromisedSource = source
	Remotes.publishStealthStatusToAll(true)
	print(string.format("[MissionService] Full stealth revoked by %s.", source))
end

local function handleGuardStateChanged(guardId: string, state: Types.GuardState): ()
	if state == "Alerted" or state == "Combat" then
		latchCompromised("guard " .. guardId .. " (" .. state .. ")")
	end
end

local function handleCameraStateChanged(cameraId: string, state: Types.CameraState): ()
	if state == "Alerted" then
		latchCompromised("camera " .. cameraId)
	end
end

local function handleCharacterAdded(player: Player): ()
	local record = getRecord(player)
	record.startedAt = os.clock()
end

local function attachPlayer(player: Player): ()
	local record = getRecord(player)
	if player.Character ~= nil then
		record.startedAt = os.clock()
	end
	Remotes.publishStealthStatusTo(player, stealthCompromised)

	local existing = characterConnections[player]
	if existing ~= nil then
		existing:Disconnect()
		characterConnections[player] = nil
	end
	characterConnections[player] = player.CharacterAdded:Connect(function()
		handleCharacterAdded(player)
	end)
end

local function detachPlayer(player: Player): ()
	records[player] = nil
	local connection = characterConnections[player]
	if connection ~= nil then
		connection:Disconnect()
		characterConnections[player] = nil
	end
end

local function resetRoomForRound(): ()
	PowerBreakerService.resetForRound()
	SecurityCameraService.resetForRound()
	GuardService.resetAll()
	NoiseService.resetForRound()
	WeaponService.resetForRound()
	TakedownService.resetForRound()
	LootService.resetForRound()
	SuspicionService.resetAll()
	InteractionGate.resetForRound()
	SecurityStateService.resetForRound()
	stealthCompromised = false
	compromisedSource = ""
	Remotes.publishStealthStatusToAll(false)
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
	local state = PlayerHealthService.getState(player)
	if state ~= "Failed" and state ~= "Completed" then
		return
	end
	local endedAt = PlayerHealthService.getEndedAt(player)
	if (now - endedAt) < CombatConfig.PLAYER.RESTART_COOLDOWN then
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

local function handleRequestExtract(player: Player): ()
	if not InteractionGate.tryBegin(player, "ExtractLoot") then
		return
	end
	if not PlayerHealthService.isAlive(player) then
		return
	end
	if not LootService.isInExtractionZone(player) then
		return
	end
	if not LootService.canExtract(player) then
		return
	end

	local record = getRecord(player)
	local now = os.clock()
	local lootTotal = LootService.finalizeExtraction(player)
	if lootTotal == nil then
		return
	end

	local fullStealth = not stealthCompromised
	local bonusRate = if fullStealth then LootConfig.MISSION.FULL_STEALTH_BONUS_RATE else 0
	local bonus = math.floor(lootTotal * bonusRate + 0.5)
	local result: Types.MissionResult = {
		lootTotal = lootTotal,
		elapsedTime = math.max(0, now - record.startedAt),
		fullStealth = fullStealth,
		stealthBonusRate = bonusRate,
		stealthBonus = bonus,
		totalPayout = lootTotal + bonus,
		goalValue = LootConfig.MISSION.REQUIRED_SECURED_VALUE,
	}

	if not PlayerHealthService.completeMission(player, result) then
		warn(string.format("[MissionService] Could not complete mission for %s after extraction.", player.Name))
		return
	end

	print(
		string.format(
			"[MissionService] %s extracted: loot=$%d bonus=$%d payout=$%d stealth=%s elapsed=%.1fs",
			player.Name,
			result.lootTotal,
			result.stealthBonus,
			result.totalPayout,
			if result.fullStealth then "FULL_STEALTH" else "LOUD",
			result.elapsedTime
		)
	)
	if not fullStealth then
		print("[MissionService] Loud trigger: " .. compromisedSource)
	end
end

function MissionService.isStealthCompromised(): boolean
	return stealthCompromised
end

function MissionService.start(): ()
	if started then
		return
	end

	started = true
	stealthCompromised = false
	compromisedSource = ""

	requestConnection = Remotes.getRequestRestart().OnServerEvent:Connect(function(player: Player)
		handleRequestRestart(player)
	end)
	extractConnection = Remotes.getRequestExtract().OnServerEvent:Connect(function(player: Player)
		handleRequestExtract(player)
	end)
	playerAddedConnection = Players.PlayerAdded:Connect(attachPlayer)
	playerRemovingConnection = Players.PlayerRemoving:Connect(detachPlayer)
	guardStateDisconnect = GuardService.onGuardStateChanged(handleGuardStateChanged)
	cameraStateDisconnect = SecurityCameraService.onCameraStateChanged(handleCameraStateChanged)

	for _, player in ipairs(Players:GetPlayers()) do
		attachPlayer(player)
	end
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
	if extractConnection ~= nil then
		extractConnection:Disconnect()
		extractConnection = nil
	end
	if playerAddedConnection ~= nil then
		playerAddedConnection:Disconnect()
		playerAddedConnection = nil
	end
	if playerRemovingConnection ~= nil then
		playerRemovingConnection:Disconnect()
		playerRemovingConnection = nil
	end
	if guardStateDisconnect ~= nil then
		guardStateDisconnect()
		guardStateDisconnect = nil
	end
	if cameraStateDisconnect ~= nil then
		cameraStateDisconnect()
		cameraStateDisconnect = nil
	end

	for player, connection in pairs(characterConnections) do
		connection:Disconnect()
		characterConnections[player] = nil
	end
	table.clear(records)
end

return MissionService
