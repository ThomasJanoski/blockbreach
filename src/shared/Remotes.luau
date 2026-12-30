--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Types = require(script.Parent.Types)

local REMOTES_FOLDER_NAME = "Remotes"
local SUSPICION_UPDATED_NAME = "SuspicionUpdated"
local SECURITY_STATE_UPDATED_NAME = "SecurityStateUpdated"
local REQUEST_SECURITY_STATE_NAME = "RequestSecurityState"
local POSTURE_CHANGED_NAME = "PostureChanged"
local SET_WEAPON_ACTIVE_NAME = "SetWeaponActive"
local FIRE_WEAPON_NAME = "FireWeapon"
local RELOAD_WEAPON_NAME = "ReloadWeapon"
local WEAPON_STATE_UPDATED_NAME = "WeaponStateUpdated"
local WEAPON_SHOT_NAME = "WeaponShot"
local REQUEST_TAKEDOWN_NAME = "RequestTakedown"
local GUARD_COMBAT_FX_NAME = "GuardCombatFx"
local MISSION_STATE_CHANGED_NAME = "MissionStateChanged"
local REQUEST_RESTART_NAME = "RequestRestart"
local REQUEST_PICKUP_LOOT_NAME = "RequestPickupLoot"
local REQUEST_DROP_LOOT_NAME = "RequestDropLoot"
local REQUEST_DEPOSIT_LOOT_NAME = "RequestDepositLoot"
local REQUEST_EXTRACT_NAME = "RequestExtract"
local REQUEST_LOOT_STATE_NAME = "RequestLootState"
local LOOT_STATE_UPDATED_NAME = "LootStateUpdated"
local STEALTH_STATUS_UPDATED_NAME = "StealthStatusUpdated"
local REQUEST_HACK_CAMERA_NAME = "RequestHackCamera"
local HACK_COOLDOWN_UPDATED_NAME = "HackCooldownUpdated"

local Remotes = {}

local function getOrCreateFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTES_FOLDER_NAME)
	if existing ~= nil then
		if existing:IsA("Folder") then
			return existing
		end
		existing:Destroy()
	end

	local folder = Instance.new("Folder")
	folder.Name = REMOTES_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

local function getOrCreateEvent(folder: Folder, eventName: string): RemoteEvent
	local existing = folder:FindFirstChild(eventName)
	if existing ~= nil then
		if existing:IsA("RemoteEvent") then
			return existing
		end
		existing:Destroy()
	end

	local remoteEvent = Instance.new("RemoteEvent")
	remoteEvent.Name = eventName
	remoteEvent.Parent = folder
	return remoteEvent
end

local function waitForFolder(): Folder
	return ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME) :: Folder
end

local function waitForEvent(folder: Folder, eventName: string): RemoteEvent
	local existing = folder:WaitForChild(eventName)
	if not existing:IsA("RemoteEvent") then
		error(string.format("[Remotes] Expected RemoteEvent named '%s'.", eventName))
	end
	return existing
end

local suspicionUpdated: RemoteEvent
local securityStateUpdated: RemoteEvent
local requestSecurityState: RemoteEvent
local postureChanged: RemoteEvent
local setWeaponActive: RemoteEvent
local fireWeapon: RemoteEvent
local reloadWeapon: RemoteEvent
local weaponStateUpdated: RemoteEvent
local weaponShot: RemoteEvent
local requestTakedown: RemoteEvent
local guardCombatFx: RemoteEvent
local missionStateChanged: RemoteEvent
local requestRestart: RemoteEvent
local requestPickupLoot: RemoteEvent
local requestDropLoot: RemoteEvent
local requestDepositLoot: RemoteEvent
local requestExtract: RemoteEvent
local requestLootState: RemoteEvent
local lootStateUpdated: RemoteEvent
local stealthStatusUpdated: RemoteEvent
local requestHackCamera: RemoteEvent
local hackCooldownUpdated: RemoteEvent

if RunService:IsServer() then
	local folder = getOrCreateFolder()
	suspicionUpdated = getOrCreateEvent(folder, SUSPICION_UPDATED_NAME)
	securityStateUpdated = getOrCreateEvent(folder, SECURITY_STATE_UPDATED_NAME)
	requestSecurityState = getOrCreateEvent(folder, REQUEST_SECURITY_STATE_NAME)
	postureChanged = getOrCreateEvent(folder, POSTURE_CHANGED_NAME)
	setWeaponActive = getOrCreateEvent(folder, SET_WEAPON_ACTIVE_NAME)
	fireWeapon = getOrCreateEvent(folder, FIRE_WEAPON_NAME)
	reloadWeapon = getOrCreateEvent(folder, RELOAD_WEAPON_NAME)
	weaponStateUpdated = getOrCreateEvent(folder, WEAPON_STATE_UPDATED_NAME)
	weaponShot = getOrCreateEvent(folder, WEAPON_SHOT_NAME)
	requestTakedown = getOrCreateEvent(folder, REQUEST_TAKEDOWN_NAME)
	guardCombatFx = getOrCreateEvent(folder, GUARD_COMBAT_FX_NAME)
	missionStateChanged = getOrCreateEvent(folder, MISSION_STATE_CHANGED_NAME)
	requestRestart = getOrCreateEvent(folder, REQUEST_RESTART_NAME)
	requestPickupLoot = getOrCreateEvent(folder, REQUEST_PICKUP_LOOT_NAME)
	requestDropLoot = getOrCreateEvent(folder, REQUEST_DROP_LOOT_NAME)
	requestDepositLoot = getOrCreateEvent(folder, REQUEST_DEPOSIT_LOOT_NAME)
	requestExtract = getOrCreateEvent(folder, REQUEST_EXTRACT_NAME)
	requestLootState = getOrCreateEvent(folder, REQUEST_LOOT_STATE_NAME)
	lootStateUpdated = getOrCreateEvent(folder, LOOT_STATE_UPDATED_NAME)
	stealthStatusUpdated = getOrCreateEvent(folder, STEALTH_STATUS_UPDATED_NAME)
	requestHackCamera = getOrCreateEvent(folder, REQUEST_HACK_CAMERA_NAME)
	hackCooldownUpdated = getOrCreateEvent(folder, HACK_COOLDOWN_UPDATED_NAME)
else
	local folder = waitForFolder()
	suspicionUpdated = waitForEvent(folder, SUSPICION_UPDATED_NAME)
	securityStateUpdated = waitForEvent(folder, SECURITY_STATE_UPDATED_NAME)
	requestSecurityState = waitForEvent(folder, REQUEST_SECURITY_STATE_NAME)
	postureChanged = waitForEvent(folder, POSTURE_CHANGED_NAME)
	setWeaponActive = waitForEvent(folder, SET_WEAPON_ACTIVE_NAME)
	fireWeapon = waitForEvent(folder, FIRE_WEAPON_NAME)
	reloadWeapon = waitForEvent(folder, RELOAD_WEAPON_NAME)
	weaponStateUpdated = waitForEvent(folder, WEAPON_STATE_UPDATED_NAME)
	weaponShot = waitForEvent(folder, WEAPON_SHOT_NAME)
	requestTakedown = waitForEvent(folder, REQUEST_TAKEDOWN_NAME)
	guardCombatFx = waitForEvent(folder, GUARD_COMBAT_FX_NAME)
	missionStateChanged = waitForEvent(folder, MISSION_STATE_CHANGED_NAME)
	requestRestart = waitForEvent(folder, REQUEST_RESTART_NAME)
	requestPickupLoot = waitForEvent(folder, REQUEST_PICKUP_LOOT_NAME)
	requestDropLoot = waitForEvent(folder, REQUEST_DROP_LOOT_NAME)
	requestDepositLoot = waitForEvent(folder, REQUEST_DEPOSIT_LOOT_NAME)
	requestExtract = waitForEvent(folder, REQUEST_EXTRACT_NAME)
	requestLootState = waitForEvent(folder, REQUEST_LOOT_STATE_NAME)
	lootStateUpdated = waitForEvent(folder, LOOT_STATE_UPDATED_NAME)
	stealthStatusUpdated = waitForEvent(folder, STEALTH_STATUS_UPDATED_NAME)
	requestHackCamera = waitForEvent(folder, REQUEST_HACK_CAMERA_NAME)
	hackCooldownUpdated = waitForEvent(folder, HACK_COOLDOWN_UPDATED_NAME)
end

function Remotes.getSuspicionUpdated(): RemoteEvent
	return suspicionUpdated
end

function Remotes.publishSuspicion(player: Player, level: number, state: Types.SuspicionState): ()
	suspicionUpdated:FireClient(player, level, state)
end

function Remotes.getSecurityStateUpdated(): RemoteEvent
	return securityStateUpdated
end

function Remotes.getRequestSecurityState(): RemoteEvent
	return requestSecurityState
end

function Remotes.publishSecurityState(snapshot: Types.SecuritySnapshot): ()
	securityStateUpdated:FireAllClients(snapshot)
end

function Remotes.publishSecurityStateTo(player: Player, snapshot: Types.SecuritySnapshot): ()
	securityStateUpdated:FireClient(player, snapshot)
end

function Remotes.getPostureChanged(): RemoteEvent
	return postureChanged
end

function Remotes.sendPostureChanged(posture: Types.MovementPosture): ()
	postureChanged:FireServer(posture)
end

function Remotes.getSetWeaponActive(): RemoteEvent
	return setWeaponActive
end

function Remotes.sendSetWeaponActive(active: boolean): ()
	setWeaponActive:FireServer(active)
end

function Remotes.getFireWeapon(): RemoteEvent
	return fireWeapon
end

function Remotes.sendFireWeapon(aimOrigin: Vector3, aimDirection: Vector3, shotId: number): ()
	fireWeapon:FireServer(aimOrigin, aimDirection, shotId)
end

function Remotes.getReloadWeapon(): RemoteEvent
	return reloadWeapon
end

function Remotes.sendReloadWeapon(): ()
	reloadWeapon:FireServer()
end

function Remotes.getWeaponStateUpdated(): RemoteEvent
	return weaponStateUpdated
end

function Remotes.publishWeaponState(player: Player, state: Types.WeaponState): ()
	weaponStateUpdated:FireClient(player, state)
end

function Remotes.getWeaponShot(): RemoteEvent
	return weaponShot
end

function Remotes.publishWeaponShot(event: Types.WeaponShotEvent): ()
	weaponShot:FireAllClients(event)
end

function Remotes.getRequestTakedown(): RemoteEvent
	return requestTakedown
end

function Remotes.sendRequestTakedown(guardId: string): ()
	requestTakedown:FireServer(guardId)
end

function Remotes.getGuardCombatFx(): RemoteEvent
	return guardCombatFx
end

function Remotes.publishGuardCombatFx(event: Types.GuardCombatFxEvent): ()
	guardCombatFx:FireAllClients(event)
end

function Remotes.getMissionStateChanged(): RemoteEvent
	return missionStateChanged
end

function Remotes.publishMissionState(player: Player, state: Types.MissionState, result: Types.MissionResult?): ()
	local event: Types.MissionStateEvent = {
		state = state,
		result = result,
	}
	missionStateChanged:FireClient(player, event)
end

function Remotes.getRequestRestart(): RemoteEvent
	return requestRestart
end

function Remotes.sendRequestRestart(): ()
	requestRestart:FireServer()
end

function Remotes.getRequestPickupLoot(): RemoteEvent
	return requestPickupLoot
end

function Remotes.sendRequestPickupLoot(lootId: string): ()
	requestPickupLoot:FireServer(lootId)
end

function Remotes.getRequestDropLoot(): RemoteEvent
	return requestDropLoot
end

function Remotes.sendRequestDropLoot(): ()
	requestDropLoot:FireServer()
end

function Remotes.getRequestDepositLoot(): RemoteEvent
	return requestDepositLoot
end

function Remotes.sendRequestDepositLoot(): ()
	requestDepositLoot:FireServer()
end

function Remotes.getRequestExtract(): RemoteEvent
	return requestExtract
end

function Remotes.sendRequestExtract(): ()
	requestExtract:FireServer()
end

function Remotes.getRequestLootState(): RemoteEvent
	return requestLootState
end

function Remotes.sendRequestLootState(): ()
	requestLootState:FireServer()
end

function Remotes.getLootStateUpdated(): RemoteEvent
	return lootStateUpdated
end

function Remotes.publishLootState(player: Player, snapshot: Types.LootSnapshot): ()
	lootStateUpdated:FireClient(player, snapshot)
end

function Remotes.publishLootStateToAll(snapshot: Types.LootSnapshot): ()
	lootStateUpdated:FireAllClients(snapshot)
end

function Remotes.getStealthStatusUpdated(): RemoteEvent
	return stealthStatusUpdated
end

function Remotes.publishStealthStatusToAll(compromised: boolean): ()
	stealthStatusUpdated:FireAllClients(compromised)
end

function Remotes.publishStealthStatusTo(player: Player, compromised: boolean): ()
	stealthStatusUpdated:FireClient(player, compromised)
end

function Remotes.getRequestHackCamera(): RemoteEvent
	return requestHackCamera
end

function Remotes.sendRequestHackCamera(cameraId: string?): ()
	requestHackCamera:FireServer(cameraId)
end

function Remotes.getHackCooldownUpdated(): RemoteEvent
	return hackCooldownUpdated
end

function Remotes.publishHackCooldownTo(player: Player, readyAt: number): ()
	hackCooldownUpdated:FireClient(player, readyAt)
end

function Remotes.publishHackCooldownToAll(readyAt: number): ()
	hackCooldownUpdated:FireAllClients(readyAt)
end

return Remotes
