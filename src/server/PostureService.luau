--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LootConfig = require(Shared.LootConfig)
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

local LootService = require(script.Parent.LootService)

type PostureRecord = {
	requestedPosture: Types.MovementPosture,
	effectivePosture: Types.MovementPosture,
	character: Model?,
	humanoid: Humanoid?,
	root: BasePart?,
	lastAppliedAt: number,
	windowStart: number,
	changesInWindow: number,
	jumpingConnection: RBXScriptConnection?,
	stamina: number,
	exhausted: boolean,
	lastStaminaAt: number,
	lastJumpAt: number,
	lastPublishedStamina: number,
	lastPublishedExhausted: boolean,
	lastPublishedAt: number,
}

local VALID_POSTURES: { [string]: Types.MovementPosture } = {
	Crouch = "Crouch",
	Walk = "Walk",
	Sprint = "Sprint",
}

local POSTURE_CONFIG = StealthConfig.POSTURE
local CROUCH_CONFIG = POSTURE_CONFIG.CROUCH
local JUMP_CONFIG = StealthConfig.JUMP
local STAMINA_CONFIG = StealthConfig.STAMINA
local ATTRIBUTES = StealthConfig.ATTRIBUTES

local PostureService = {}

local records: { [Player]: PostureRecord } = {}
local started = false
local postureChangedConnection: RBXScriptConnection? = nil
local heartbeatConnection: RBXScriptConnection? = nil
local playerAddedConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil
local characterConnections: { [Player]: RBXScriptConnection } = {}
local loadChangedDisconnect: (() -> ())? = nil
local reconcileAccumulator = 0
local staminaAccumulator = 0

local function getRecord(player: Player): PostureRecord
	local record = records[player]
	if record == nil then
		record = {
			requestedPosture = StealthConfig.POSTURES.WALK,
			effectivePosture = StealthConfig.POSTURES.WALK,
			character = nil,
			humanoid = nil,
			root = nil,
			lastAppliedAt = -math.huge,
			windowStart = -math.huge,
			changesInWindow = 0,
			jumpingConnection = nil,
			stamina = STAMINA_CONFIG.MAX,
			exhausted = false,
			lastStaminaAt = -math.huge,
			lastJumpAt = -math.huge,
			lastPublishedStamina = STAMINA_CONFIG.MAX,
			lastPublishedExhausted = false,
			lastPublishedAt = -math.huge,
		}
		records[player] = record
	end
	return record
end

local function getBaseSpeedForPosture(posture: Types.MovementPosture): number
	local speeds = POSTURE_CONFIG.SPEEDS
	if posture == StealthConfig.POSTURES.CROUCH then
		return speeds.Crouch
	elseif posture == StealthConfig.POSTURES.SPRINT then
		return speeds.Sprint
	end
	return speeds.Walk
end

local function getSpeedFactorForWeight(player: Player): number
	local weight = LootService.getCarriedWeight(player)
	local ratio = math.clamp(weight / LootConfig.CARRY.CAPACITY, 0, 1)
	return 1 - ratio * LootConfig.CARRY.MAX_SPEED_PENALTY
end

-- Checks whether the player has enough headroom above the current crouched
-- root to stand back up. Uses collidable geometry only (Duct_Ceiling, walls,
-- low props), excluding the character itself.
local function isClearAbove(character: Model, root: BasePart, probeLength: number): boolean
	if root.Parent == nil then
		return true
	end
	local origin = root.Position + Vector3.new(0, root.Size.Y * 0.5, 0)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.RespectCanCollide = true
	params.IgnoreWater = true

	local result = Workspace:Raycast(origin, Vector3.new(0, probeLength, 0), params)
	return result == nil
end

-- Remaining upward lift needed to stand, plus a safety margin. When the
-- server has already resolved Crouch it assumes the client R15 is lowered.
local function hasStandingClearance(record: PostureRecord, character: Model, root: BasePart): boolean
	local probeLength = CROUCH_CONFIG.STANDING_CLEARANCE_MARGIN
	if record.effectivePosture == StealthConfig.POSTURES.CROUCH then
		probeLength += CROUCH_CONFIG.HIP_HEIGHT_REDUCTION
	end
	return isClearAbove(character, root, probeLength)
end

local function hasJumpClearance(character: Model, root: BasePart): boolean
	local probeLength = JUMP_CONFIG.HEIGHT + CROUCH_CONFIG.STANDING_CLEARANCE_MARGIN
	return isClearAbove(character, root, probeLength)
end

local function resolveEffectiveState(
	player: Player,
	record: PostureRecord,
	character: Model,
	root: BasePart?
): (Types.MovementPosture, number)
	local weight = LootService.getCarriedWeight(player)
	local effective = record.requestedPosture

	if effective == StealthConfig.POSTURES.SPRINT then
		if weight > LootConfig.CARRY.SPRINT_WEIGHT_LIMIT or record.exhausted then
			effective = StealthConfig.POSTURES.WALK
		end
	end

	-- Never stand up (or remain standing) under a low ceiling such as the
	-- VentDuct. This also auto-crouches a player who walks into the duct
	-- upright, even if the client did not request Crouch.
	if effective ~= StealthConfig.POSTURES.CROUCH then
		if root == nil or not hasStandingClearance(record, character, root) then
			effective = StealthConfig.POSTURES.CROUCH
		end
	end

	local speed = getBaseSpeedForPosture(effective) * getSpeedFactorForWeight(player)
	return effective, speed
end

local function applyPosture(
	record: PostureRecord,
	player: Player,
	character: Model,
	humanoid: Humanoid,
	root: BasePart?
): ()
	local effective, speed = resolveEffectiveState(player, record, character, root)
	record.effectivePosture = effective
	humanoid.WalkSpeed = speed
	character:SetAttribute(ATTRIBUTES.MOVEMENT_POSTURE, effective)
end

local function publishStamina(player: Player, record: PostureRecord, force: boolean, now: number): ()
	local character = record.character
	if character == nil or character.Parent == nil then
		return
	end

	local step = STAMINA_CONFIG.PUBLISH_VALUE_STEP
	local rounded = math.floor(record.stamina / step + 0.5) * step
	local exhaustedChanged = record.exhausted ~= record.lastPublishedExhausted
	local valueChanged = math.abs(rounded - record.lastPublishedStamina) >= step * 0.5
	local intervalElapsed = (now - record.lastPublishedAt) >= 0.5

	if not force and not exhaustedChanged and not valueChanged and not intervalElapsed then
		return
	end

	record.lastPublishedStamina = rounded
	record.lastPublishedExhausted = record.exhausted
	record.lastPublishedAt = now
	character:SetAttribute(ATTRIBUTES.STAMINA, rounded)
	character:SetAttribute(ATTRIBUTES.STAMINA_EXHAUSTED, record.exhausted)
end

local function handleJump(player: Player, record: PostureRecord, humanoid: Humanoid): ()
	local now = os.clock()
	if record.character ~= player.Character or humanoid.Health <= 0 then
		return
	end
	if (now - record.lastJumpAt) < JUMP_CONFIG.COOLDOWN then
		return
	end
	local currentCharacter = record.character
	local currentRoot = record.root
	if currentCharacter == nil or currentRoot == nil or not hasJumpClearance(currentCharacter, currentRoot) then
		return
	end
	record.lastJumpAt = now

	if record.exhausted then
		return
	end

	record.stamina = math.max(0, record.stamina - STAMINA_CONFIG.JUMP_COST)
	record.lastStaminaAt = now
	if record.stamina <= 0 then
		record.exhausted = true
	end
	publishStamina(player, record, true, now)

	if record.exhausted then
		local character = record.character
		local root = record.root
		if character ~= nil then
			applyPosture(record, player, character, humanoid, root)
		end
	end
end

local function resolveCharacter(record: PostureRecord, player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil or not character:IsA("Model") then
		record.character = nil
		record.humanoid = nil
		record.root = nil
		return nil, nil, nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		record.character = nil
		record.humanoid = nil
		record.root = nil
		return character, nil, nil
	end

	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	local root = if rootInstance ~= nil and rootInstance:IsA("BasePart") then rootInstance else nil

	if record.character ~= character or record.humanoid ~= humanoid then
		if record.jumpingConnection ~= nil then
			record.jumpingConnection:Disconnect()
			record.jumpingConnection = nil
		end

		record.character = character
		record.humanoid = humanoid
		record.root = root
		record.requestedPosture = StealthConfig.POSTURES.WALK
		record.effectivePosture = StealthConfig.POSTURES.WALK
		record.lastAppliedAt = -math.huge
		record.windowStart = -math.huge
		record.changesInWindow = 0
		record.stamina = STAMINA_CONFIG.MAX
		record.exhausted = false
		record.lastStaminaAt = -math.huge
		record.lastJumpAt = -math.huge
		record.lastPublishedStamina = STAMINA_CONFIG.MAX
		record.lastPublishedExhausted = false
		record.lastPublishedAt = -math.huge

		-- Apply the dry jump tuning on every character.
		humanoid.UseJumpPower = false
		humanoid.JumpHeight = JUMP_CONFIG.HEIGHT

		character:SetAttribute(ATTRIBUTES.MOVEMENT_POSTURE, record.effectivePosture)
		character:SetAttribute(ATTRIBUTES.STAMINA, STAMINA_CONFIG.MAX)
		character:SetAttribute(ATTRIBUTES.STAMINA_EXHAUSTED, false)

		record.jumpingConnection = humanoid.Jumping:Connect(function(active: boolean)
			if active == true then
				handleJump(player, record, humanoid)
			end
		end)
	else
		record.root = root
	end

	return character, humanoid, root
end

local function refreshForPlayer(player: Player): ()
	local record = records[player]
	if record == nil then
		return
	end
	local character, humanoid, root = resolveCharacter(record, player)
	if character == nil or humanoid == nil or humanoid.Health <= 0 then
		return
	end
	applyPosture(record, player, character, humanoid, root)
end

local function resetForCharacter(player: Player): ()
	local record = records[player]
	if record == nil then
		return
	end

	if record.jumpingConnection ~= nil then
		record.jumpingConnection:Disconnect()
		record.jumpingConnection = nil
	end

	record.requestedPosture = StealthConfig.POSTURES.WALK
	record.effectivePosture = StealthConfig.POSTURES.WALK
	record.character = nil
	record.humanoid = nil
	record.root = nil
	record.lastAppliedAt = -math.huge
	record.windowStart = -math.huge
	record.changesInWindow = 0
	record.stamina = STAMINA_CONFIG.MAX
	record.exhausted = false
	record.lastStaminaAt = -math.huge
	record.lastJumpAt = -math.huge
	record.lastPublishedStamina = STAMINA_CONFIG.MAX
	record.lastPublishedExhausted = false
	record.lastPublishedAt = -math.huge

	if player.Character ~= nil then
		player.Character:SetAttribute(ATTRIBUTES.MOVEMENT_POSTURE, record.effectivePosture)
		player.Character:SetAttribute(ATTRIBUTES.STAMINA, STAMINA_CONFIG.MAX)
		player.Character:SetAttribute(ATTRIBUTES.STAMINA_EXHAUSTED, false)
	end
end

local function handleCharacterSpawn(player: Player): ()
	resetForCharacter(player)
	local record = records[player]
	if record == nil then
		return
	end
	local character, humanoid, root = resolveCharacter(record, player)
	if character ~= nil and humanoid ~= nil and humanoid.Health > 0 then
		applyPosture(record, player, character, humanoid, root)
	end
end

local function detachPlayer(player: Player): ()
	local record = records[player]
	if record ~= nil and record.jumpingConnection ~= nil then
		record.jumpingConnection:Disconnect()
		record.jumpingConnection = nil
	end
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
		handleCharacterSpawn(player)
	end)

	if player.Character ~= nil then
		handleCharacterSpawn(player)
	end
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
	local character, humanoid, root = resolveCharacter(record, player)
	if character == nil or humanoid == nil or humanoid.Health <= 0 then
		return
	end

	local now = os.clock()

	if (now - record.lastAppliedAt) < POSTURE_CONFIG.SERVER_MIN_CHANGE_INTERVAL then
		return
	end

	if (now - record.windowStart) >= 1 then
		record.windowStart = now
		record.changesInWindow = 0
	end
	if record.changesInWindow >= POSTURE_CONFIG.SERVER_MAX_CHANGES_PER_SECOND then
		return
	end

	-- Do not accept Sprint requests while exhausted; resolve to Walk.
	record.changesInWindow += 1
	record.lastAppliedAt = now
	record.requestedPosture = posture
	applyPosture(record, player, character, humanoid, root)
end

local function reconcileAll(): ()
	for _, player in ipairs(Players:GetPlayers()) do
		local record = records[player]
		if record == nil then
			attachPlayer(player)
			record = getRecord(player)
		end

		local character, humanoid, root = resolveCharacter(record, player)
		if character ~= nil and humanoid ~= nil and humanoid.Health > 0 then
			local targetPosture, targetSpeed = resolveEffectiveState(player, record, character, root)
			record.effectivePosture = targetPosture
			if math.abs(humanoid.WalkSpeed - targetSpeed) > 0.05 then
				humanoid.WalkSpeed = targetSpeed
			end
			if character:GetAttribute(ATTRIBUTES.MOVEMENT_POSTURE) ~= targetPosture then
				character:SetAttribute(ATTRIBUTES.MOVEMENT_POSTURE, targetPosture)
			end
		end
	end
end

local function updateStamina(deltaTime: number): ()
	local now = os.clock()
	for _, player in ipairs(Players:GetPlayers()) do
		local record = records[player]
		if record ~= nil then
			local character, humanoid, root = resolveCharacter(record, player)
			if character ~= nil and humanoid ~= nil and root ~= nil and humanoid.Health > 0 then
				local rootVelocity = root.AssemblyLinearVelocity
				local horizontalSpeed = Vector3.new(rootVelocity.X, 0, rootVelocity.Z).Magnitude
				local isSprinting = record.effectivePosture == StealthConfig.POSTURES.SPRINT
					and record.requestedPosture == StealthConfig.POSTURES.SPRINT
					and not record.exhausted
					and horizontalSpeed >= STAMINA_CONFIG.MIN_SPRINT_SPEED
					and humanoid.MoveDirection.Magnitude > 0.05

				if isSprinting then
					local weightRatio = LootService.getWeightRatio(player)
					local drainRate = STAMINA_CONFIG.SPRINT_DRAIN_PER_SECOND
						* (1 + weightRatio * STAMINA_CONFIG.SPRINT_WEIGHT_DRAIN_BONUS)
					local newStamina = math.max(0, record.stamina - drainRate * deltaTime)
					if newStamina ~= record.stamina then
						record.stamina = newStamina
						record.lastStaminaAt = now
					end
					if record.stamina <= 0 and not record.exhausted then
						record.exhausted = true
						applyPosture(record, player, character, humanoid, root)
					end
				elseif (now - record.lastStaminaAt) >= STAMINA_CONFIG.REGEN_DELAY
					and record.stamina < STAMINA_CONFIG.MAX
				then
					record.stamina = math.min(STAMINA_CONFIG.MAX, record.stamina + STAMINA_CONFIG.REGEN_PER_SECOND * deltaTime)
					if record.exhausted and record.stamina >= STAMINA_CONFIG.EXHAUST_RECOVERY_THRESHOLD then
						record.exhausted = false
						applyPosture(record, player, character, humanoid, root)
					end
				end

				publishStamina(player, record, false, now)
			end
		end
	end
end

function PostureService.getPosture(player: Player): Types.MovementPosture
	local record = records[player]
	if record == nil then
		return StealthConfig.POSTURES.WALK
	end
	return record.effectivePosture
end

function PostureService.getStamina(player: Player): number
	local record = records[player]
	if record == nil then
		return STAMINA_CONFIG.MAX
	end
	return record.stamina
end

function PostureService.getWeightSpeedFactor(player: Player): number
	return getSpeedFactorForWeight(player)
end

function PostureService.refreshForPlayer(player: Player): ()
	refreshForPlayer(player)
end

function PostureService.start(): ()
	if started then
		return
	end

	started = true
	reconcileAccumulator = 0
	staminaAccumulator = 0

	-- Dry, tactical jump arc shared by every client.
	Workspace.Gravity = JUMP_CONFIG.GRAVITY

	postureChangedConnection = Remotes.getPostureChanged().OnServerEvent:Connect(handlePostureChanged)
	playerAddedConnection = Players.PlayerAdded:Connect(attachPlayer)
	playerRemovingConnection = Players.PlayerRemoving:Connect(detachPlayer)
	loadChangedDisconnect = LootService.onLoadChanged(refreshForPlayer)

	for _, player in ipairs(Players:GetPlayers()) do
		attachPlayer(player)
	end

	heartbeatConnection = RunService.Heartbeat:Connect(function(deltaTime: number)
		reconcileAccumulator += deltaTime
		if reconcileAccumulator >= POSTURE_CONFIG.RECONCILE_INTERVAL then
			reconcileAccumulator = 0
			reconcileAll()
		end

		staminaAccumulator += deltaTime
		if staminaAccumulator >= STAMINA_CONFIG.UPDATE_INTERVAL then
			local step = staminaAccumulator
			staminaAccumulator = 0
			updateStamina(step)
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
	if loadChangedDisconnect ~= nil then
		loadChangedDisconnect()
		loadChangedDisconnect = nil
	end

	for _, record in pairs(records) do
		if record.jumpingConnection ~= nil then
			record.jumpingConnection:Disconnect()
			record.jumpingConnection = nil
		end
	end
	for player, connection in pairs(characterConnections) do
		connection:Disconnect()
		characterConnections[player] = nil
	end
	table.clear(records)
end

return PostureService
