--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local InteractionConfig = require(Shared.InteractionConfig)
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)

local GuardService = require(script.Parent.GuardService)
local InteractionGate = require(script.Parent.InteractionGate)
local PlayerHealthService = require(script.Parent.PlayerHealthService)

type TakedownBucket = {
	tokens: number,
	updatedAt: number,
}

type TakedownRecord = {
	lastTakedownAt: number,
	bucket: TakedownBucket,
}

local TakedownService = {}

local records: { [Player]: TakedownRecord } = {}
local started = false
local requestConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil

local CONFIG = CombatConfig.TAKEDOWN
local TAKEDOWN_COOLDOWN = InteractionConfig.TAKEDOWN.COOLDOWN

local function getRecord(player: Player): TakedownRecord
	local record = records[player]
	if record == nil then
		record = {
			lastTakedownAt = -math.huge,
			bucket = {
				tokens = CONFIG.REQUEST_BUCKET_CAPACITY,
				updatedAt = os.clock(),
			},
		}
		records[player] = record
	end
	return record
end

local function consumeBucket(bucket: TakedownBucket, now: number): boolean
	local elapsed = math.max(0, now - bucket.updatedAt)
	bucket.tokens = math.min(
		CONFIG.REQUEST_BUCKET_CAPACITY,
		bucket.tokens + elapsed * CONFIG.REQUEST_BUCKET_REFILL
	)
	bucket.updatedAt = now
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

local function flatUnit(vector: Vector3): Vector3?
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < 0.001 then
		return nil
	end
	return flat.Unit
end

local function flatDistance(a: Vector3, b: Vector3): number
	local delta = b - a
	return Vector3.new(delta.X, 0, delta.Z).Magnitude
end

local function hasClearLineOfSight(playerCharacter: Model, guardModel: Model, from: Vector3, to: Vector3): boolean
	local delta = to - from
	local distance = delta.Magnitude
	if distance < 0.05 then
		return true
	end

	local filter: { Instance } = { playerCharacter, guardModel }
	local waypoints = Workspace:FindFirstChild("Waypoints")
	if waypoints ~= nil then
		table.insert(filter, waypoints)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = filter
	params.RespectCanCollide = false
	params.IgnoreWater = true

	local result = Workspace:Raycast(from, delta, params)
	if result == nil then
		return true
	end
	return result.Distance >= distance - CONFIG.LINE_OF_SIGHT_EPSILON
end

local function handleRequestTakedown(player: Player, guardId: unknown): ()
	if typeof(guardId) ~= "string" or guardId == "" or #guardId > 64 then
		return
	end

	if not InteractionGate.tryBegin(player, "Takedown") then
		return
	end

	local record = getRecord(player)
	local now = os.clock()
	if not consumeBucket(record.bucket, now) then
		return
	end

	if not PlayerHealthService.isAlive(player) then
		return
	end
	local character = player.Character
	if character == nil then
		return
	end
	local playerRootInstance = character:FindFirstChild("HumanoidRootPart")
	if playerRootInstance == nil or not playerRootInstance:IsA("BasePart") then
		return
	end
	local playerRoot = playerRootInstance :: BasePart

	local guard = GuardService.getGuardState(guardId)
	if guard == nil or guard.isNeutralized or guard.health <= 0 then
		return
	end
	if guard.state ~= "Patrol" and guard.state ~= "Suspicious" then
		return
	end
	if guard.root.Parent == nil then
		return
	end

	local distance = flatDistance(playerRoot.Position, guard.root.Position)
	if distance > CONFIG.MAX_DISTANCE then
		return
	end
	if math.abs(playerRoot.Position.Y - guard.root.Position.Y) > CONFIG.MAX_VERTICAL_DELTA then
		return
	end

	local guardForward = flatUnit(guard.root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	local toPlayer = flatUnit(playerRoot.Position - guard.root.Position)
	if toPlayer == nil then
		return
	end
	local rearThreshold = -math.cos(math.rad(CONFIG.REAR_HALF_ANGLE_DEGREES))
	if toPlayer:Dot(guardForward) > rearThreshold then
		return
	end

	if (now - record.lastTakedownAt) < TAKEDOWN_COOLDOWN then
		return
	end

	if
		not hasClearLineOfSight(
			character,
			guard.model,
			playerRoot.Position + Vector3.new(0, 1.2, 0),
			guard.root.Position + Vector3.new(0, 1.2, 0)
		)
	then
		return
	end

	if GuardService.neutralizeGuardById(guardId, player) then
		record.lastTakedownAt = now
		if StealthConfig.DEBUG_GUARD then
			print(string.format("[TakedownService] %s silently neutralized guard '%s'.", player.Name, guardId))
		end
	end
end

function TakedownService.resetForRound(): ()
	for _, record in pairs(records) do
		record.lastTakedownAt = -math.huge
		record.bucket.tokens = CONFIG.REQUEST_BUCKET_CAPACITY
		record.bucket.updatedAt = os.clock()
	end
end

function TakedownService.start(): ()
	if started then
		return
	end

	started = true
	requestConnection = Remotes.getRequestTakedown().OnServerEvent:Connect(function(player: Player, guardId: unknown)
		handleRequestTakedown(player, guardId)
	end)
	playerRemovingConnection = Players.PlayerRemoving:Connect(function(player: Player)
		records[player] = nil
	end)
end

function TakedownService.stop(): ()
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

return TakedownService
