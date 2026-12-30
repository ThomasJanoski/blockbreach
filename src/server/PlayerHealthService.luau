--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

type PlayerHealthRecord = {
	character: Model?,
	humanoid: Humanoid?,
	health: number,
	state: Types.MissionState,
	endedAt: number,
	healthConnection: RBXScriptConnection?,
	diedConnection: RBXScriptConnection?,
	characterAddedConnection: RBXScriptConnection?,
	applyingDamage: boolean,
	reconciling: boolean,
}

local PlayerHealthService = {}

local records: { [Player]: PlayerHealthRecord } = {}
local started = false
local heartbeatConnection: RBXScriptConnection? = nil
local playerAddedConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil
local reconcileAccumulator = 0

local function getRecord(player: Player): PlayerHealthRecord
	local record = records[player]
	if record == nil then
		record = {
			character = nil,
			humanoid = nil,
			health = CombatConfig.PLAYER.MAX_HEALTH,
			state = "Active",
			endedAt = 0,
			healthConnection = nil,
			diedConnection = nil,
			characterAddedConnection = nil,
			applyingDamage = false,
			reconciling = false,
		}
		records[player] = record
	end
	return record
end

local function disconnectHealth(record: PlayerHealthRecord): ()
	if record.healthConnection ~= nil then
		record.healthConnection:Disconnect()
		record.healthConnection = nil
	end
	if record.diedConnection ~= nil then
		record.diedConnection:Disconnect()
		record.diedConnection = nil
	end
end

local function onHealthChanged(player: Player, humanoid: Humanoid, newHealth: number): ()
	local record = records[player]
	if record == nil or record.humanoid ~= humanoid then
		return
	end
	if record.applyingDamage or record.reconciling or record.state ~= "Active" then
		return
	end
	if math.abs(newHealth - record.health) > 0.05 then
		record.reconciling = true
		humanoid.Health = record.health
		record.reconciling = false
	end
end

local function publishState(player: Player, state: Types.MissionState, result: Types.MissionResult?): ()
	Remotes.publishMissionState(player, state, result)
end

local function failPlayer(player: Player, record: PlayerHealthRecord): ()
	if record.state == "Failed" then
		return
	end

	record.state = "Failed"
	record.endedAt = os.clock()
	record.health = 0

	local humanoid = record.humanoid
	if humanoid ~= nil and humanoid.Parent ~= nil then
		record.applyingDamage = true
		humanoid.Health = 0
		record.applyingDamage = false
	end

	publishState(player, "Failed")
end

local function setupCharacter(player: Player, character: Model): ()
	local record = records[player]
	if record == nil then
		return
	end

	disconnectHealth(record)

	local humanoidInstance = character:FindFirstChildOfClass("Humanoid")
	if humanoidInstance == nil then
		record.character = nil
		record.humanoid = nil
		return
	end
	local humanoid = humanoidInstance :: Humanoid

	-- The default Health LocalScript regenerates and lets the client write Health.
	-- Remove it so damage only changes through this service.
	local defaultHealthScript = character:FindFirstChild("Health")
	if defaultHealthScript ~= nil and defaultHealthScript:IsA("LocalScript") then
		defaultHealthScript:Destroy()
	end

	record.character = character
	record.humanoid = humanoid
	record.health = CombatConfig.PLAYER.MAX_HEALTH
	record.state = "Active"
	record.endedAt = 0
	record.applyingDamage = false

	record.reconciling = true
	humanoid.MaxHealth = CombatConfig.PLAYER.MAX_HEALTH
	humanoid.Health = CombatConfig.PLAYER.MAX_HEALTH
	record.reconciling = false

	record.healthConnection = humanoid.HealthChanged:Connect(function(newHealth: number)
		onHealthChanged(player, humanoid, newHealth)
	end)
	record.diedConnection = humanoid.Died:Connect(function()
		local current = records[player]
		if current == nil or current.humanoid ~= humanoid or current.state ~= "Active" then
			return
		end
		failPlayer(player, current)
	end)

	publishState(player, "Active")
end

local function attachPlayer(player: Player): ()
	local record = getRecord(player)
	if record.characterAddedConnection ~= nil then
		record.characterAddedConnection:Disconnect()
		record.characterAddedConnection = nil
	end

	record.characterAddedConnection = player.CharacterAdded:Connect(function(character: Model)
		setupCharacter(player, character)
	end)

	local character = player.Character
	if character ~= nil then
		setupCharacter(player, character)
	else
		task.spawn(function()
			if player.Parent == nil or player.Character ~= nil then
				return
			end
			local success, err = pcall(function()
				player:LoadCharacter()
			end)
			if not success then
				warn("[PlayerHealthService] Failed to load initial character: " .. tostring(err))
			end
		end)
	end
end

local function detachPlayer(player: Player): ()
	local record = records[player]
	if record == nil then
		return
	end

	disconnectHealth(record)
	if record.characterAddedConnection ~= nil then
		record.characterAddedConnection:Disconnect()
		record.characterAddedConnection = nil
	end
	records[player] = nil
end

local function reconcileAll(): ()
	for player, record in pairs(records) do
		if record.state == "Active" and record.humanoid ~= nil and record.humanoid.Parent ~= nil then
			if math.abs(record.humanoid.Health - record.health) > 0.05 then
				record.reconciling = true
				record.humanoid.Health = record.health
				record.reconciling = false
			end
		end
	end
end

function PlayerHealthService.applyDamage(player: Player, amount: number): boolean
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return false
	end

	local record = records[player]
	if record == nil or record.state ~= "Active" or record.character == nil or record.humanoid == nil then
		return false
	end

	local humanoid = record.humanoid
	if humanoid.Parent == nil or player.Character ~= record.character then
		return false
	end

	record.health = math.max(0, record.health - amount)
	record.applyingDamage = true
	humanoid.Health = record.health
	record.applyingDamage = false

	if record.health <= 0 then
		failPlayer(player, record)
	end

	return true
end

function PlayerHealthService.getState(player: Player): Types.MissionState
	local record = records[player]
	if record == nil then
		return "Failed"
	end
	return record.state
end

function PlayerHealthService.getHealth(player: Player): number
	local record = records[player]
	if record == nil then
		return 0
	end
	return record.health
end

function PlayerHealthService.completeMission(player: Player, result: Types.MissionResult): boolean
	local record = records[player]
	if record == nil or record.state ~= "Active" then
		return false
	end
	if record.health <= 0 or record.character ~= player.Character then
		return false
	end

	record.state = "Completed"
	record.endedAt = os.clock()
	publishState(player, "Completed", result)
	return true
end

function PlayerHealthService.getEndedAt(player: Player): number
	local record = records[player]
	if record == nil then
		return 0
	end
	return record.endedAt
end

function PlayerHealthService.isAlive(player: Player): boolean
	local record = records[player]
	if record == nil then
		return false
	end
	return record.state == "Active" and record.health > 0 and record.character == player.Character
end

function PlayerHealthService.start(): ()
	if started then
		return
	end

	started = true
	reconcileAccumulator = 0
	-- Death must stay on Mission Failed until the player presses RESTART.
	Players.CharacterAutoLoads = false
	playerAddedConnection = Players.PlayerAdded:Connect(attachPlayer)
	playerRemovingConnection = Players.PlayerRemoving:Connect(detachPlayer)

	for _, player in ipairs(Players:GetPlayers()) do
		attachPlayer(player)
	end

	heartbeatConnection = RunService.Heartbeat:Connect(function(deltaTime: number)
		reconcileAccumulator += deltaTime
		if reconcileAccumulator >= CombatConfig.PLAYER.HEALTH_RECONCILE_INTERVAL then
			reconcileAccumulator = 0
			reconcileAll()
		end
	end)
end

function PlayerHealthService.stop(): ()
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

	local trackedPlayers: { Player } = {}
	for player in pairs(records) do
		table.insert(trackedPlayers, player)
	end
	for _, player in ipairs(trackedPlayers) do
		detachPlayer(player)
	end
	Players.CharacterAutoLoads = true
end

return PlayerHealthService
