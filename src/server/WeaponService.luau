--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

local GuardService = require(script.Parent.GuardService)
local NoiseService = require(script.Parent.NoiseService)
local PlayerHealthService = require(script.Parent.PlayerHealthService)
local PostureService = require(script.Parent.PostureService)

type FireBucket = {
	tokens: number,
	updatedAt: number,
}

type WeaponRecord = {
	player: Player,
	character: Model?,
	humanoid: Humanoid?,
	ammoInMagazine: number,
	ammoReserve: number,
	isReloading: boolean,
	reloadEndsAt: number,
	nextFireAt: number,
	lastShotId: number,
	roundId: number,
	weaponActive: boolean,
	lastActiveAt: number,
	lastReloadRequestAt: number,
	fireBucket: FireBucket,
	characterAddedConnection: RBXScriptConnection?,
}

local WeaponService = {}

local records: { [Player]: WeaponRecord } = {}
local started = false
local heartbeatConnection: RBXScriptConnection? = nil
local playerAddedConnection: RBXScriptConnection? = nil
local playerRemovingConnection: RBXScriptConnection? = nil
local setActiveConnection: RBXScriptConnection? = nil
local fireConnection: RBXScriptConnection? = nil
local reloadConnection: RBXScriptConnection? = nil

local WEAPON_CONFIG = CombatConfig.WEAPON

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function isFiniteVector3(value: Vector3): boolean
	return isFiniteNumber(value.X) and isFiniteNumber(value.Y) and isFiniteNumber(value.Z)
end

local function getRecord(player: Player): WeaponRecord
	local record = records[player]
	if record == nil then
		record = {
			player = player,
			character = nil,
			humanoid = nil,
			ammoInMagazine = WEAPON_CONFIG.MAGAZINE_SIZE,
			ammoReserve = WEAPON_CONFIG.RESERVE_AMMO,
			isReloading = false,
			reloadEndsAt = 0,
			nextFireAt = 0,
			lastShotId = 0,
			roundId = 0,
			weaponActive = true,
			lastActiveAt = -math.huge,
			lastReloadRequestAt = -math.huge,
			fireBucket = {
				tokens = WEAPON_CONFIG.REQUEST_BUCKET_CAPACITY,
				updatedAt = os.clock(),
			},
			characterAddedConnection = nil,
		}
		records[player] = record
	end
	return record
end

local function refillBucket(bucket: FireBucket, now: number): ()
	local elapsed = math.max(0, now - bucket.updatedAt)
	bucket.tokens = math.min(
		WEAPON_CONFIG.REQUEST_BUCKET_CAPACITY,
		bucket.tokens + elapsed * WEAPON_CONFIG.REQUEST_BUCKET_REFILL
	)
	bucket.updatedAt = now
end

local function consumeBucket(bucket: FireBucket, now: number): boolean
	refillBucket(bucket, now)
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

local function publishState(record: WeaponRecord, now: number): ()
	local state: Types.WeaponState = {
		ammoInMagazine = record.ammoInMagazine,
		ammoReserve = record.ammoReserve,
		magazineSize = WEAPON_CONFIG.MAGAZINE_SIZE,
		isReloading = record.isReloading,
		reloadRemaining = if record.isReloading then math.max(0, record.reloadEndsAt - now) else 0,
		weaponActive = record.weaponActive,
		roundId = record.roundId,
		lastAcceptedShotId = record.lastShotId,
	}
	Remotes.publishWeaponState(record.player, state)
end

local function finalizeReloadIfDue(record: WeaponRecord, now: number): boolean
	if not record.isReloading or now < record.reloadEndsAt then
		return false
	end

	local needed = WEAPON_CONFIG.MAGAZINE_SIZE - record.ammoInMagazine
	local transfer = math.min(math.max(0, needed), record.ammoReserve)
	record.ammoInMagazine += transfer
	record.ammoReserve -= transfer
	record.isReloading = false
	record.reloadEndsAt = 0
	return true
end

local function resetRecordForCharacter(record: WeaponRecord, character: Model): ()
	record.character = character
	local humanoidInstance = character:FindFirstChildOfClass("Humanoid")
	record.humanoid = if humanoidInstance ~= nil then humanoidInstance else nil
	record.ammoInMagazine = WEAPON_CONFIG.MAGAZINE_SIZE
	record.ammoReserve = WEAPON_CONFIG.RESERVE_AMMO
	record.isReloading = false
	record.reloadEndsAt = 0
	record.nextFireAt = 0
	record.lastShotId = 0
	record.roundId += 1
	record.weaponActive = true
	record.lastActiveAt = -math.huge
	record.lastReloadRequestAt = -math.huge
	record.fireBucket.tokens = WEAPON_CONFIG.REQUEST_BUCKET_CAPACITY
	record.fireBucket.updatedAt = os.clock()
	publishState(record, os.clock())
end

local function attachPlayer(player: Player): ()
	local record = getRecord(player)
	if record.characterAddedConnection ~= nil then
		record.characterAddedConnection:Disconnect()
		record.characterAddedConnection = nil
	end

	record.characterAddedConnection = player.CharacterAdded:Connect(function(character: Model)
		resetRecordForCharacter(record, character)
	end)

	local character = player.Character
	if character ~= nil then
		resetRecordForCharacter(record, character)
	end
end

local function detachPlayer(player: Player): ()
	local record = records[player]
	if record == nil then
		return
	end
	if record.characterAddedConnection ~= nil then
		record.characterAddedConnection:Disconnect()
		record.characterAddedConnection = nil
	end
	records[player] = nil
end

local function getServerEyeOrigin(player: Player, character: Model, root: BasePart): Vector3
	local headInstance = character:FindFirstChild("Head")
	local origin = if headInstance ~= nil and headInstance:IsA("BasePart") then headInstance.Position else root.Position + Vector3.new(0, 1.5, 0)
	if PostureService.getPosture(player) == StealthConfig.POSTURES.CROUCH then
		origin += Vector3.new(0, StealthConfig.POSTURE.CROUCH_CAMERA_OFFSET_Y, 0)
	end
	return origin
end

local function findGuardIdFromHit(instance: Instance): string?
	local current: Instance? = instance
	while current ~= nil and current ~= Workspace do
		if current:IsA("Model") and CollectionService:HasTag(current, StealthConfig.TAGS.GUARD) then
			local value = current:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_ID)
			if typeof(value) == "string" and value ~= "" then
				return value
			end
		end
		current = current.Parent
	end
	return nil
end

local function makeShotRaycastParams(character: Model): RaycastParams
	local filter: { Instance } = { character }
	local waypoints = Workspace:FindFirstChild("Waypoints")
	if waypoints ~= nil then
		table.insert(filter, waypoints)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = filter
	params.RespectCanCollide = false
	params.IgnoreWater = true
	return params
end

local function handleSetWeaponActive(player: Player, active: unknown): ()
	if typeof(active) ~= "boolean" then
		return
	end
	local record = records[player]
	if record == nil then
		return
	end

	local now = os.clock()
	if (now - record.lastActiveAt) < WEAPON_CONFIG.ACTIVE_MIN_INTERVAL then
		return
	end
	record.lastActiveAt = now

	local resolvedActive = active and PlayerHealthService.isAlive(player)
	if record.weaponActive == resolvedActive then
		return
	end
	record.weaponActive = resolvedActive
	publishState(record, now)
end

local function handleReload(player: Player): ()
	local record = records[player]
	if record == nil then
		return
	end

	local now = os.clock()
	if (now - record.lastReloadRequestAt) < WEAPON_CONFIG.RELOAD_MIN_INTERVAL then
		return
	end
	record.lastReloadRequestAt = now

	if finalizeReloadIfDue(record, now) then
		publishState(record, now)
	end

	if not PlayerHealthService.isAlive(player) then
		return
	end
	if not record.weaponActive or record.isReloading then
		return
	end
	if record.ammoInMagazine >= WEAPON_CONFIG.MAGAZINE_SIZE or record.ammoReserve <= 0 then
		return
	end

	record.isReloading = true
	record.reloadEndsAt = now + WEAPON_CONFIG.RELOAD_TIME
	publishState(record, now)
end

local function handleFire(player: Player, aimOrigin: unknown, aimDirection: unknown, shotId: unknown): ()
	if typeof(aimOrigin) ~= "Vector3" or typeof(aimDirection) ~= "Vector3" then
		return
	end
	if typeof(shotId) ~= "number" or not isFiniteNumber(shotId) or shotId < 1 or shotId ~= math.floor(shotId) then
		return
	end
	if not isFiniteVector3(aimOrigin) or not isFiniteVector3(aimDirection) then
		return
	end

	local record = records[player]
	if record == nil then
		return
	end

	local now = os.clock()
	if not consumeBucket(record.fireBucket, now) then
		return
	end

	if finalizeReloadIfDue(record, now) then
		publishState(record, now)
	end

	if not PlayerHealthService.isAlive(player) then
		return
	end

	local character = player.Character
	if character == nil or record.character ~= character or record.humanoid == nil then
		return
	end
	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	if rootInstance == nil or not rootInstance:IsA("BasePart") then
		return
	end
	local root = rootInstance :: BasePart

	if not record.weaponActive or record.isReloading then
		return
	end
	if record.ammoInMagazine <= 0 then
		return
	end
	if shotId <= record.lastShotId then
		return
	end
	if (now + WEAPON_CONFIG.SERVER_COOLDOWN_TOLERANCE) < record.nextFireAt then
		return
	end

	local directionMagnitude = aimDirection.Magnitude
	if not isFiniteNumber(directionMagnitude) or directionMagnitude < 0.5 or directionMagnitude > 1.5 then
		return
	end
	local direction = aimDirection.Unit
	if not isFiniteVector3(direction) then
		return
	end

	local serverEyeOrigin = getServerEyeOrigin(player, character, root)
	if (aimOrigin - serverEyeOrigin).Magnitude > WEAPON_CONFIG.MAX_AIM_ORIGIN_ERROR then
		return
	end

	local rayOrigin = serverEyeOrigin + direction * WEAPON_CONFIG.RAY_START_OFFSET
	local result = Workspace:Raycast(rayOrigin, direction * WEAPON_CONFIG.MAX_RANGE, makeShotRaycastParams(character))
	local hitPosition = if result ~= nil then result.Position else rayOrigin + direction * WEAPON_CONFIG.MAX_RANGE
	local hitNormal: Vector3? = if result ~= nil then result.Normal else nil

	local hitGuard = false
	local neutralized = false
	local hitGuardId: string? = nil
	if result ~= nil then
		local guardId = findGuardIdFromHit(result.Instance)
		if guardId ~= nil then
			local applied, wasNeutralized = GuardService.applyShotDamage(guardId, WEAPON_CONFIG.DAMAGE, player)
			if applied then
				hitGuard = true
				hitGuardId = guardId
				neutralized = wasNeutralized
			end
		end
	end

	record.ammoInMagazine -= 1
	record.lastShotId = shotId
	local scheduledAt = math.max(now, record.nextFireAt)
	record.nextFireAt = scheduledAt + WEAPON_CONFIG.FIRE_INTERVAL

	NoiseService.emitGunshot(player, root.Position)

	local shotEvent: Types.WeaponShotEvent = {
		shooter = player,
		shotId = shotId,
		guardId = hitGuardId,
		origin = rayOrigin,
		hitPosition = hitPosition,
		hitNormal = hitNormal,
		hitGuard = hitGuard,
		neutralized = neutralized,
	}
	Remotes.publishWeaponShot(shotEvent)
	publishState(record, now)
end

local function step(deltaTime: number): ()
	if deltaTime <= 0 or deltaTime > 0.5 then
		return
	end
	local now = os.clock()

	for _, record in pairs(records) do
		if record.isReloading and not PlayerHealthService.isAlive(record.player) then
			record.isReloading = false
			record.reloadEndsAt = 0
			publishState(record, now)
		elseif finalizeReloadIfDue(record, now) then
			publishState(record, now)
		end
	end
end

function WeaponService.resetForRound(): ()
	local now = os.clock()
	for _, record in pairs(records) do
		record.ammoInMagazine = WEAPON_CONFIG.MAGAZINE_SIZE
		record.ammoReserve = WEAPON_CONFIG.RESERVE_AMMO
		record.isReloading = false
		record.reloadEndsAt = 0
		record.nextFireAt = 0
		record.lastShotId = 0
		record.weaponActive = true
		record.lastActiveAt = -math.huge
		record.lastReloadRequestAt = -math.huge
		record.fireBucket.tokens = WEAPON_CONFIG.REQUEST_BUCKET_CAPACITY
		record.fireBucket.updatedAt = now
		publishState(record, now)
	end
end

function WeaponService.start(): ()
	if started then
		return
	end

	started = true
	playerAddedConnection = Players.PlayerAdded:Connect(attachPlayer)
	playerRemovingConnection = Players.PlayerRemoving:Connect(detachPlayer)

	setActiveConnection = Remotes.getSetWeaponActive().OnServerEvent:Connect(function(player: Player, active: unknown)
		handleSetWeaponActive(player, active)
	end)
	fireConnection = Remotes.getFireWeapon().OnServerEvent:Connect(function(
		player: Player,
		aimOrigin: unknown,
		aimDirection: unknown,
		shotId: unknown
	)
		handleFire(player, aimOrigin, aimDirection, shotId)
	end)
	reloadConnection = Remotes.getReloadWeapon().OnServerEvent:Connect(function(player: Player)
		handleReload(player)
	end)

	for _, player in ipairs(Players:GetPlayers()) do
		attachPlayer(player)
	end

	heartbeatConnection = RunService.Heartbeat:Connect(step)
end

function WeaponService.stop(): ()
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
	if setActiveConnection ~= nil then
		setActiveConnection:Disconnect()
		setActiveConnection = nil
	end
	if fireConnection ~= nil then
		fireConnection:Disconnect()
		fireConnection = nil
	end
	if reloadConnection ~= nil then
		reloadConnection:Disconnect()
		reloadConnection = nil
	end

	local trackedPlayers: { Player } = {}
	for player in pairs(records) do
		table.insert(trackedPlayers, player)
	end
	for _, player in ipairs(trackedPlayers) do
		detachPlayer(player)
	end
end

return WeaponService
