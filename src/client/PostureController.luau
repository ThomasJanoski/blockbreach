--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

local InputController = require(script.Parent.InputController)

local PostureController = {}

local started = false
local localPlayer: Player? = nil
local currentPosture: Types.MovementPosture = "Walk"
local lastSentPosture: Types.MovementPosture? = nil
local pendingPosture: Types.MovementPosture? = nil
local lastSentAt = -math.huge
local heartbeatConnection: RBXScriptConnection? = nil
local characterAddedConnection: RBXScriptConnection? = nil

local function hasLiveCharacter(player: Player): boolean
	local character = player.Character
	if character == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function onHeartbeat(): ()
	local now = os.clock()

	if pendingPosture ~= nil then
		local sendInterval = StealthConfig.POSTURE.CLIENT_SEND_INTERVAL
		local player = localPlayer
		if player ~= nil and (now - lastSentAt) >= sendInterval and hasLiveCharacter(player) then
			local posture = pendingPosture :: Types.MovementPosture
			pendingPosture = nil
			lastSentPosture = posture
			lastSentAt = now
			Remotes.sendPostureChanged(posture)
		end
	end
end

local function refreshDesiredPosture(): ()
	local crouchHeld = InputController.isDown("Crouch")
	local sprintHeld = InputController.isDown("Sprint")
	local desired: Types.MovementPosture
	if crouchHeld then
		desired = StealthConfig.POSTURES.CROUCH
	elseif sprintHeld then
		desired = StealthConfig.POSTURES.SPRINT
	else
		desired = StealthConfig.POSTURES.WALK
	end

	currentPosture = desired
	if desired ~= lastSentPosture then
		pendingPosture = desired
	end
end

local function resetForCharacter(): ()
	currentPosture = StealthConfig.POSTURES.WALK
	lastSentPosture = nil
	pendingPosture = StealthConfig.POSTURES.WALK
	lastSentAt = -math.huge
end

function PostureController.getPredictedPosture(): Types.MovementPosture
	return currentPosture
end

function PostureController.start(): ()
	if started then
		return
	end

	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	localPlayer = player
	started = true
	currentPosture = StealthConfig.POSTURES.WALK
	lastSentPosture = nil
	pendingPosture = nil
	lastSentAt = -math.huge

	characterAddedConnection = player.CharacterAdded:Connect(resetForCharacter)
	heartbeatConnection = RunService.Heartbeat:Connect(function()
		refreshDesiredPosture()
		onHeartbeat()
	end)
end

function PostureController.stop(): ()
	if not started then
		return
	end

	started = false

	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if characterAddedConnection ~= nil then
		characterAddedConnection:Disconnect()
		characterAddedConnection = nil
	end

	localPlayer = nil
	currentPosture = StealthConfig.POSTURES.WALK
	lastSentPosture = nil
	pendingPosture = nil
	lastSentAt = -math.huge
end

return PostureController
