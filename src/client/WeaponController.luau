--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

local InputController = require(script.Parent.InputController)
local MissionController = require(script.Parent.MissionController)
local SoundHelper = require(script.Parent.SoundHelper)
local TabletController = require(script.Parent.TabletController)
local ViewmodelController = require(script.Parent.ViewmodelController)
local WeaponEffectsController = require(script.Parent.WeaponEffectsController)
local WeaponFeedbackController = require(script.Parent.WeaponFeedbackController)
local WeaponHud = require(script.Parent.WeaponHud)

local WEAPON_CONFIG = CombatConfig.WEAPON
local LOCAL_FIRE_INTERVAL = WEAPON_CONFIG.FIRE_INTERVAL + WEAPON_CONFIG.CLIENT_FIRE_INTERVAL_MARGIN
local LOCAL_RELOAD_COOLDOWN = 0.25
local PENDING_SHOT_TTL = 2.0
local MAX_PENDING_SHOTS = 24

type PendingShot = {
	position: Vector3,
	at: number,
}

local WeaponController = {}

local started = false
local localPlayer: Player? = nil
local serverState: Types.WeaponState = {
	ammoInMagazine = WEAPON_CONFIG.MAGAZINE_SIZE,
	ammoReserve = WEAPON_CONFIG.RESERVE_AMMO,
	magazineSize = WEAPON_CONFIG.MAGAZINE_SIZE,
	isReloading = false,
	reloadRemaining = 0,
	weaponActive = false,
	roundId = 0,
	lastAcceptedShotId = 0,
}
local stateReceivedAt = 0
local nextShotId = 0
local localNextFireAt = 0
local lastReloadSentAt = -math.huge
local lastActiveSent: boolean? = nil
local lastCharacter: Model? = nil
local hudHandle: WeaponHud.WeaponHudHandle? = nil
local pendingShotMuzzles: { [number]: PendingShot } = {}

local weaponStateConnection: RBXScriptConnection? = nil
local weaponShotConnection: RBXScriptConnection? = nil
local reloadActionConnection: RBXScriptConnection? = nil
local fireActionConnection: RBXScriptConnection? = nil
local heartbeatConnection: RBXScriptConnection? = nil
local characterAddedConnection: RBXScriptConnection? = nil

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function isFiniteVector3(value: Vector3): boolean
	return isFiniteNumber(value.X) and isFiniteNumber(value.Y) and isFiniteNumber(value.Z)
end

local function readWeaponState(value: unknown): Types.WeaponState?
	if typeof(value) ~= "table" then
		return nil
	end
	local data = value :: any
	if
		typeof(data.ammoInMagazine) ~= "number"
		or typeof(data.ammoReserve) ~= "number"
		or typeof(data.magazineSize) ~= "number"
		or typeof(data.isReloading) ~= "boolean"
		or typeof(data.reloadRemaining) ~= "number"
		or typeof(data.weaponActive) ~= "boolean"
		or typeof(data.roundId) ~= "number"
		or typeof(data.lastAcceptedShotId) ~= "number"
	then
		return nil
	end
	if
		not isFiniteNumber(data.ammoInMagazine)
		or not isFiniteNumber(data.ammoReserve)
		or not isFiniteNumber(data.magazineSize)
		or not isFiniteNumber(data.reloadRemaining)
		or not isFiniteNumber(data.roundId)
		or not isFiniteNumber(data.lastAcceptedShotId)
	then
		return nil
	end

	return {
		ammoInMagazine = math.max(0, math.floor(data.ammoInMagazine)),
		ammoReserve = math.max(0, math.floor(data.ammoReserve)),
		magazineSize = math.max(1, math.floor(data.magazineSize)),
		isReloading = data.isReloading,
		reloadRemaining = math.max(0, data.reloadRemaining),
		weaponActive = data.weaponActive,
		roundId = math.max(0, math.floor(data.roundId)),
		lastAcceptedShotId = math.max(0, math.floor(data.lastAcceptedShotId)),
	}
end

local function getLocalHumanoid(player: Player): Humanoid?
	local character = player.Character
	if character == nil then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return if humanoid ~= nil then humanoid else nil
end

local function shouldWeaponBeActive(player: Player): boolean
	if MissionController.isEnded() then
		return false
	end
	if not ViewmodelController.isEquipped() or TabletController.isRaised() then
		return false
	end
	local humanoid = getLocalHumanoid(player)
	return humanoid ~= nil and humanoid.Health > 0
end

local function getDisplayedAmmo(): number
	local pendingShots = math.max(0, nextShotId - serverState.lastAcceptedShotId)
	return math.clamp(serverState.ammoInMagazine - pendingShots, 0, serverState.magazineSize)
end

local function getDisplayState(): Types.WeaponState
	local now = os.clock()
	return {
		ammoInMagazine = getDisplayedAmmo(),
		ammoReserve = serverState.ammoReserve,
		magazineSize = serverState.magazineSize,
		isReloading = serverState.isReloading,
		reloadRemaining = if serverState.isReloading
			then math.max(0, serverState.reloadRemaining - (now - stateReceivedAt))
			else 0,
		weaponActive = serverState.weaponActive,
		roundId = serverState.roundId,
		lastAcceptedShotId = serverState.lastAcceptedShotId,
	}
end

local function prunePendingShots(now: number): ()
	local oldestId: number? = nil
	local oldestAt = math.huge
	local count = 0
	for shotId, entry in pairs(pendingShotMuzzles) do
		if (now - entry.at) > PENDING_SHOT_TTL then
			pendingShotMuzzles[shotId] = nil
		else
			count += 1
			if entry.at < oldestAt then
				oldestAt = entry.at
				oldestId = shotId
			end
		end
	end
	if count > MAX_PENDING_SHOTS and oldestId ~= nil then
		pendingShotMuzzles[oldestId] = nil
	end
end

local function tryFire(): ()
	local player = localPlayer
	if not started or player == nil or MissionController.isEnded() then
		return
	end
	if not shouldWeaponBeActive(player) then
		return
	end
	if serverState.isReloading then
		return
	end
	local now = os.clock()
	if now < localNextFireAt then
		return
	end
	if getDisplayedAmmo() <= 0 then
		return
	end

	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end

	nextShotId += 1
	local shotId = nextShotId
	local aimOrigin = camera.CFrame.Position
	local aimDirection = camera.CFrame.LookVector
	Remotes.sendFireWeapon(aimOrigin, aimDirection, shotId)
	localNextFireAt = now + LOCAL_FIRE_INTERVAL
	local adsActive = ViewmodelController.isAdsActive()
	WeaponFeedbackController.playShot(adsActive)
	local muzzleCFrame = WeaponFeedbackController.getMuzzleCFrame()
	if muzzleCFrame ~= nil then
		pendingShotMuzzles[shotId] = {
			position = muzzleCFrame.Position,
			at = now,
		}
		prunePendingShots(now)
	end
end

local function tryReload(): ()
	local player = localPlayer
	if not started or player == nil or MissionController.isEnded() then
		return
	end
	if not shouldWeaponBeActive(player) then
		return
	end
	if serverState.isReloading then
		return
	end
	if serverState.ammoReserve <= 0 then
		return
	end
	if getDisplayedAmmo() >= serverState.magazineSize then
		return
	end

	local now = os.clock()
	if (now - lastReloadSentAt) < LOCAL_RELOAD_COOLDOWN then
		return
	end
	lastReloadSentAt = now
	Remotes.sendReloadWeapon()
end

local function handleWeaponState(value: unknown): ()
	local incoming = readWeaponState(value)
	if incoming == nil then
		return
	end

	if incoming.roundId < serverState.roundId then
		return
	end
	local now = os.clock()
	if incoming.roundId > serverState.roundId then
		nextShotId = 0
		localNextFireAt = 0
		lastReloadSentAt = -math.huge
		ViewmodelController.resetProceduralState()
	end

	local wasReloading = serverState.isReloading
	serverState = incoming
	stateReceivedAt = now
	if incoming.isReloading and not wasReloading then
		SoundHelper.play("WeaponReload", { volume = 0.65 })
		ViewmodelController.notifyReloadStarted(incoming.reloadRemaining)
	elseif not incoming.isReloading and wasReloading then
		ViewmodelController.notifyReloadFinished()
	end
end

local function handleWeaponShot(value: unknown): ()
	if typeof(value) ~= "table" then
		return
	end
	local data = value :: any
	local player = localPlayer
	if player == nil or data.shooter ~= player then
		return
	end
	if typeof(data.origin) ~= "Vector3" or typeof(data.hitPosition) ~= "Vector3" then
		return
	end

	local shotId = if typeof(data.shotId) == "number" then data.shotId else nil
	local pending = if shotId ~= nil then pendingShotMuzzles[shotId] else nil
	local from: Vector3? = if pending ~= nil then pending.position else WeaponFeedbackController.getMuzzlePosition()
	if from == nil then
		from = data.origin
	end
	if shotId ~= nil then
		pendingShotMuzzles[shotId] = nil
	end

	WeaponEffectsController.playTracer(from :: Vector3, data.hitPosition)

	local rawNormal = data.hitNormal
	local hitGuard = data.hitGuard == true
	if typeof(rawNormal) == "Vector3" and isFiniteVector3(rawNormal) and rawNormal.Magnitude > 0.001 then
		local hitNormal = rawNormal.Unit
		WeaponEffectsController.playImpact(data.hitPosition, hitNormal, hitGuard)
		SoundHelper.playAt("WeaponImpact", data.hitPosition, {
			volume = 0.55,
			playbackSpeed = if hitGuard then 1.08 else 1,
		})
	end
	if hitGuard then
		WeaponFeedbackController.notifyGuardHit(data.neutralized == true)
	end
end

local function resetForCharacter(): ()
	nextShotId = 0
	localNextFireAt = 0
	lastReloadSentAt = -math.huge
	lastActiveSent = nil
	lastCharacter = nil
	table.clear(pendingShotMuzzles)
	WeaponEffectsController.reset()
	ViewmodelController.resetProceduralState()
end

local function onHeartbeat(): ()
	if not started then
		return
	end
	local player = localPlayer
	if player == nil then
		return
	end

	local now = os.clock()
	local character = player.Character
	if character ~= lastCharacter then
		lastCharacter = character
		nextShotId = 0
		localNextFireAt = 0
		lastActiveSent = nil
		table.clear(pendingShotMuzzles)
		WeaponEffectsController.reset()
		ViewmodelController.resetProceduralState()
	end

	if MissionController.isEnded() then
		ViewmodelController.cancelInspect()
	end

	local shouldBeActive = shouldWeaponBeActive(player)
	-- Do not mirror the transient Failed/Completed state into the server. Firing is already
	-- blocked by authoritative health and mission state, and a stale "false" racing the
	-- respawn would leave the fresh weapon inactive until the player toggled it.
	if not MissionController.isEnded() and lastActiveSent ~= shouldBeActive then
		lastActiveSent = shouldBeActive
		Remotes.sendSetWeaponActive(shouldBeActive)
	end

	local hud = hudHandle
	if hud ~= nil then
		hud.setVisible(shouldBeActive)
		if shouldBeActive then
			hud.update(getDisplayState(), getDisplayState().reloadRemaining)
		end
	end

	if WEAPON_CONFIG.FIRE_MODE == "Auto" and InputController.isDown("Fire") then
		tryFire()
	end
end

function WeaponController.start(): ()
	if started then
		return
	end

	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	localPlayer = player
	started = true

	serverState = {
		ammoInMagazine = WEAPON_CONFIG.MAGAZINE_SIZE,
		ammoReserve = WEAPON_CONFIG.RESERVE_AMMO,
		magazineSize = WEAPON_CONFIG.MAGAZINE_SIZE,
		isReloading = false,
		reloadRemaining = 0,
		weaponActive = false,
		roundId = 0,
		lastAcceptedShotId = 0,
	}
	stateReceivedAt = os.clock()
	nextShotId = 0
	localNextFireAt = 0
	lastReloadSentAt = -math.huge
	lastActiveSent = nil
	lastCharacter = nil

	hudHandle = WeaponHud.create()
	WeaponFeedbackController.reset()

	weaponStateConnection = Remotes.getWeaponStateUpdated().OnClientEvent:Connect(handleWeaponState)
	weaponShotConnection = Remotes.getWeaponShot().OnClientEvent:Connect(handleWeaponShot)
	reloadActionConnection = InputController.getAction("Reload").Pressed:Connect(tryReload)
	if WEAPON_CONFIG.FIRE_MODE == "Semi" then
		fireActionConnection = InputController.getAction("Fire").Pressed:Connect(tryFire)
	end
	characterAddedConnection = player.CharacterAdded:Connect(resetForCharacter)
	heartbeatConnection = RunService.Heartbeat:Connect(onHeartbeat)
end

function WeaponController.stop(): ()
	if not started then
		return
	end

	started = false

	if weaponStateConnection ~= nil then
		weaponStateConnection:Disconnect()
		weaponStateConnection = nil
	end
	if weaponShotConnection ~= nil then
		weaponShotConnection:Disconnect()
		weaponShotConnection = nil
	end
	if reloadActionConnection ~= nil then
		reloadActionConnection:Disconnect()
		reloadActionConnection = nil
	end
	if fireActionConnection ~= nil then
		fireActionConnection:Disconnect()
		fireActionConnection = nil
	end
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if characterAddedConnection ~= nil then
		characterAddedConnection:Disconnect()
		characterAddedConnection = nil
	end
	if hudHandle ~= nil then
		hudHandle.destroy()
		hudHandle = nil
	end
	table.clear(pendingShotMuzzles)
	localPlayer = nil
end

return WeaponController
