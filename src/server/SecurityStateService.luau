--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local SecurityConfig = require(Shared.SecurityConfig)
local Types = require(Shared.Types)

local PlayerHealthService = require(script.Parent.PlayerHealthService)
local SecurityCameraService = require(script.Parent.SecurityCameraService)
local PowerBreakerService = require(script.Parent.PowerBreakerService)

local PUBLISH_INTERVAL = 0.1
local REQUEST_COOLDOWN = 0.25

local SecurityStateService = {}

local started = false
local dirty = false
local revision = 0
local lastPublishAt = -math.huge
local lastSnapshot: Types.SecuritySnapshot = {
	revision = 0,
	cameras = {},
	breakers = {},
}

local heartbeatConnection: RBXScriptConnection? = nil
local requestConnection: RBXScriptConnection? = nil
local requestHackConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil
local tagConnections: { RBXScriptConnection } = {}
local watchedConnections: { [Instance]: { RBXScriptConnection } } = {}
local lastRequestAt: { [Player]: number } = {}
local hackCooldownUntil: { [Player]: number } = {}

local function isTracked(instance: Instance): boolean
	return CollectionService:HasTag(instance, SecurityConfig.TAGS.SECURITY_CAMERA)
		or CollectionService:HasTag(instance, SecurityConfig.TAGS.POWER_BREAKER)
end

local function markDirty(): ()
	if started then
		dirty = true
	end
end

local function unwatchInstance(instance: Instance): ()
	local connections = watchedConnections[instance]
	if connections == nil then
		return
	end

	watchedConnections[instance] = nil
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
end

local function watchInstance(instance: Instance): ()
	if not started or watchedConnections[instance] ~= nil then
		return
	end

	local connections: { RBXScriptConnection } = {}
	for _, attributeName in ipairs({
		SecurityConfig.ATTRIBUTES.BREAKER_ID,
		SecurityConfig.ATTRIBUTES.CAMERA_STATE,
		SecurityConfig.ATTRIBUTES.HACKED_UNTIL,
		SecurityConfig.ATTRIBUTES.IS_DISABLED,
	}) do
		table.insert(connections, instance:GetAttributeChangedSignal(attributeName):Connect(markDirty))
	end
	table.insert(
		connections,
		instance.Destroying:Connect(function()
			unwatchInstance(instance)
			markDirty()
		end)
	)
	watchedConnections[instance] = connections
	markDirty()
end

local function handleTagAdded(instance: Instance): ()
	watchInstance(instance)
end

local function handleTagRemoved(instance: Instance): ()
	if not isTracked(instance) then
		unwatchInstance(instance)
	end
	markDirty()
end

local function handlePlayerRemoving(player: Player): ()
	lastRequestAt[player] = nil
	hackCooldownUntil[player] = nil
end

local function buildSnapshot(): Types.SecuritySnapshot
	revision += 1
	return {
		revision = revision,
		cameras = SecurityCameraService.getSnapshots(),
		breakers = PowerBreakerService.getSnapshots(),
	}
end

local function flushDue(now: number): ()
	if not dirty or (now - lastPublishAt) < PUBLISH_INTERVAL then
		return
	end

	dirty = false
	lastPublishAt = now
	lastSnapshot = buildSnapshot()
	Remotes.publishSecurityState(lastSnapshot)
end

local function handleRequestSecurityState(player: Player): ()
	if not started then
		return
	end

	local now = os.clock()
	local previous = lastRequestAt[player]
	if previous ~= nil and (now - previous) < REQUEST_COOLDOWN then
		return
	end
	lastRequestAt[player] = now

	if dirty then
		dirty = false
		lastPublishAt = now
		lastSnapshot = buildSnapshot()
	end

	Remotes.publishSecurityStateTo(player, lastSnapshot)
end

local function handleRequestHackCamera(player: Player, requestedCameraId: any): ()
	if not started then
		return
	end
	if not PlayerHealthService.isAlive(player) or PlayerHealthService.getState(player) ~= "Active" then
		return
	end

	if
		typeof(requestedCameraId) ~= "string"
		or requestedCameraId == ""
		or #requestedCameraId > 128
	then
		return
	end

	local now = Workspace:GetServerTimeNow()
	local readyAt = hackCooldownUntil[player]
	if readyAt ~= nil and now < readyAt then
		Remotes.publishHackCooldownTo(player, readyAt)
		return
	end

	local cameraId = SecurityCameraService.tryHackCamera(
		player,
		requestedCameraId,
		SecurityConfig.HACK.MAX_RANGE
	)
	if cameraId == nil then
		return
	end

	local cooldownReadyAt = now + SecurityConfig.HACK.PLAYER_COOLDOWN
	hackCooldownUntil[player] = cooldownReadyAt
	Remotes.publishHackCooldownTo(player, cooldownReadyAt)
	markDirty()
end

function SecurityStateService.resetForRound(): ()
	table.clear(hackCooldownUntil)
	if started then
		Remotes.publishHackCooldownToAll(0)
	end
end

function SecurityStateService.start(): ()
	if started then
		return
	end

	started = true
	dirty = false
	revision = 0
	lastPublishAt = -math.huge
	lastSnapshot = buildSnapshot()

	table.insert(
		tagConnections,
		CollectionService:GetInstanceAddedSignal(SecurityConfig.TAGS.SECURITY_CAMERA):Connect(handleTagAdded)
	)
	table.insert(
		tagConnections,
		CollectionService:GetInstanceAddedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(handleTagAdded)
	)
	table.insert(
		tagConnections,
		CollectionService:GetInstanceRemovedSignal(SecurityConfig.TAGS.SECURITY_CAMERA):Connect(handleTagRemoved)
	)
	table.insert(
		tagConnections,
		CollectionService:GetInstanceRemovedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(handleTagRemoved)
	)

	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.SECURITY_CAMERA)) do
		watchInstance(instance)
	end
	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.POWER_BREAKER)) do
		watchInstance(instance)
	end

	requestConnection = Remotes.getRequestSecurityState().OnServerEvent:Connect(function(player: Player)
		handleRequestSecurityState(player)
	end)
	requestHackConnection = Remotes.getRequestHackCamera().OnServerEvent:Connect(
		function(player: Player, requestedCameraId: any)
			handleRequestHackCamera(player, requestedCameraId)
		end
	)

	playerRemovingConnection = Players.PlayerRemoving:Connect(handlePlayerRemoving)

	heartbeatConnection = RunService.Heartbeat:Connect(function()
		flushDue(os.clock())
	end)
end

function SecurityStateService.stop(): ()
	if not started then
		return
	end

	started = false
	dirty = false

	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if requestConnection ~= nil then
		requestConnection:Disconnect()
		requestConnection = nil
	end
	if requestHackConnection ~= nil then
		requestHackConnection:Disconnect()
		requestHackConnection = nil
	end
	if playerRemovingConnection ~= nil then
		playerRemovingConnection:Disconnect()
		playerRemovingConnection = nil
	end

	for _, connection in ipairs(tagConnections) do
		connection:Disconnect()
	end
	table.clear(tagConnections)

	for instance in pairs(watchedConnections) do
		unwatchInstance(instance)
	end
	table.clear(watchedConnections)
	table.clear(lastRequestAt)
	table.clear(hackCooldownUntil)
end

function SecurityStateService.refresh(): ()
	if not started then
		return
	end
	dirty = true
	lastPublishAt = -math.huge
end

function SecurityStateService.getSnapshot(): Types.SecuritySnapshot
	return lastSnapshot
end

return SecurityStateService
