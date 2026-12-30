--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LootConfig = require(Shared.LootConfig)
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

local LootService = require(script.Parent.LootService)
local PostureService = require(script.Parent.PostureService)

type NoiseListener = {
	callback: (Types.NoiseEvent) -> (),
}

type NoiseRecord = {
	character: Model?,
	lastPosition: Vector3?,
	accumulatedDistance: number,
	lastEmitAt: number,
}

local NoiseService = {}

local records: { [Player]: NoiseRecord } = {}
local listeners: { NoiseListener } = {}
local started = false
local heartbeatConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil

local function getRecord(player: Player): NoiseRecord
	local record = records[player]
	if record == nil then
		record = {
			character = nil,
			lastPosition = nil,
			accumulatedDistance = 0,
			lastEmitAt = -math.huge,
		}
		records[player] = record
	end
	return record
end

local function resolveNoiseLevel(
	declaredPosture: Types.MovementPosture,
	measuredSpeed: number,
	speedFactor: number
): Types.MovementPosture
	local postureConfig = StealthConfig.POSTURE
	local tolerance = postureConfig.SPEED_TOLERANCE
	local crouchLimit = postureConfig.SPEEDS.Crouch * speedFactor + tolerance
	local walkLimit = postureConfig.SPEEDS.Walk * speedFactor + tolerance
	local sprintLimit = postureConfig.SPEEDS.Sprint * speedFactor + tolerance

	if declaredPosture == StealthConfig.POSTURES.SPRINT then
		return StealthConfig.POSTURES.SPRINT
	end

	if declaredPosture == StealthConfig.POSTURES.CROUCH then
		if measuredSpeed <= crouchLimit then
			return StealthConfig.POSTURES.CROUCH
		elseif measuredSpeed <= walkLimit then
			return StealthConfig.POSTURES.WALK
		end
		return StealthConfig.POSTURES.SPRINT
	end

	if measuredSpeed > sprintLimit then
		return StealthConfig.POSTURES.SPRINT
	end
	return StealthConfig.POSTURES.WALK
end

local function dispatchNoise(noiseEvent: Types.NoiseEvent): ()
	for _, listener in ipairs(listeners) do
		local ok, err = pcall(listener.callback, noiseEvent)
		if not ok then
			warn("[NoiseService] Noise listener failed: " .. tostring(err))
		end
	end
end

local function emitNoise(
	player: Player,
	level: Types.MovementPosture,
	position: Vector3,
	now: number,
	kind: Types.NoiseKind,
	weightRatio: number
): ()
	local levelConfig = StealthConfig.NOISE.LEVELS[level]
	local weightMultiplier = 1 + math.clamp(weightRatio, 0, 1) * (LootConfig.CARRY.MAX_NOISE_MULTIPLIER - 1)
	local radius = levelConfig.radius * weightMultiplier
	local loudness = levelConfig.loudness * weightMultiplier
	local noiseEvent: Types.NoiseEvent = {
		kind = kind,
		source = player,
		level = level,
		position = position,
		radius = radius,
		loudness = loudness,
		emittedAt = now,
	}

	if StealthConfig.DEBUG_NOISE then
		print(
			string.format(
				"[NoiseService] %s emitted %s noise at (%.1f, %.1f, %.1f) radius=%d",
				player.Name,
				level,
				position.X,
				position.Y,
				position.Z,
				levelConfig.radius
			)
		)
	end

	dispatchNoise(noiseEvent)
end

function NoiseService.emitGunshot(player: Player, position: Vector3): ()
	local gunshotConfig = StealthConfig.NOISE.GUNSHOT
	local now = os.clock()
	local noiseEvent: Types.NoiseEvent = {
		kind = "Gunshot",
		source = player,
		level = "Gunshot",
		position = position,
		radius = gunshotConfig.radius,
		loudness = gunshotConfig.loudness,
		emittedAt = now,
	}

	if StealthConfig.DEBUG_NOISE then
		print(
			string.format(
				"[NoiseService] %s emitted Gunshot noise at (%.1f, %.1f, %.1f) radius=%d",
				player.Name,
				position.X,
				position.Y,
				position.Z,
				gunshotConfig.radius
			)
		)
	end

	dispatchNoise(noiseEvent)
end

local function step(deltaTime: number): ()
	if deltaTime <= 0 or deltaTime > 0.5 then
		return
	end

	local now = os.clock()
	local noiseConfig = StealthConfig.NOISE

	for _, player in ipairs(Players:GetPlayers()) do
		local record = getRecord(player)
		local character = player.Character
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil

		if
			character == nil
			or humanoid == nil
			or humanoid.Health <= 0
			or root == nil
			or not root:IsA("BasePart")
		then
			record.character = nil
			record.lastPosition = nil
			record.accumulatedDistance = 0
			continue
		end

		if record.character ~= character then
			record.character = character
			record.lastPosition = root.Position
			record.accumulatedDistance = 0
			record.lastEmitAt = -math.huge
			continue
		end

		local lastPosition = record.lastPosition
		record.lastPosition = root.Position
		if lastPosition == nil then
			continue
		end

		local displacement = root.Position - lastPosition
		local flatDisplacement = Vector3.new(displacement.X, 0, displacement.Z)
		local stepDistance = flatDisplacement.Magnitude
		local measuredSpeed = stepDistance / deltaTime
		local grounded = humanoid.FloorMaterial ~= Enum.Material.Air
		local isMoving = grounded and stepDistance > 0.001 and measuredSpeed >= noiseConfig.MIN_SPEED

		if not isMoving then
			record.accumulatedDistance = 0
			continue
		end

		if stepDistance > noiseConfig.TELEPORT_DISTANCE then
			record.accumulatedDistance = 0
			if stepDistance <= noiseConfig.LOUD_TELEPORT_MAX_DISTANCE then
				record.lastEmitAt = now
				emitNoise(
					player,
					StealthConfig.POSTURES.SPRINT,
					root.Position,
					now,
					"Movement",
					LootService.getWeightRatio(player)
				)
			end
			continue
		end

		local declaredPosture = PostureService.getPosture(player)
		local speedFactor = PostureService.getWeightSpeedFactor(player)
		local effectiveLevel = resolveNoiseLevel(declaredPosture, measuredSpeed, speedFactor)
		local levelConfig = noiseConfig.LEVELS[effectiveLevel]

		record.accumulatedDistance += stepDistance

		if
			record.accumulatedDistance >= levelConfig.stride
			and (now - record.lastEmitAt) >= math.max(levelConfig.minInterval, noiseConfig.MIN_EMIT_INTERVAL)
		then
			record.accumulatedDistance = 0
			record.lastEmitAt = now
			emitNoise(player, effectiveLevel, root.Position, now, "Movement", LootService.getWeightRatio(player))
		end
	end
end

function NoiseService.onNoise(callback: (Types.NoiseEvent) -> ()): () -> ()
	local listener: NoiseListener = { callback = callback }
	table.insert(listeners, listener)

	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function NoiseService.resetForRound(): ()
	table.clear(records)
end

function NoiseService.start(): ()
	if started then
		return
	end

	started = true
	heartbeatConnection = RunService.Heartbeat:Connect(step)
	playerRemovingConnection = Players.PlayerRemoving:Connect(function(player: Player)
		records[player] = nil
	end)
end

function NoiseService.stop(): ()
	if not started then
		return
	end

	started = false

	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if playerRemovingConnection ~= nil then
		playerRemovingConnection:Disconnect()
		playerRemovingConnection = nil
	end

	table.clear(records)
	table.clear(listeners)
end

return NoiseService
