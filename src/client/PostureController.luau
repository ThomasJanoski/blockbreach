--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)
local Types = require(Shared.Types)

local InputController = require(script.Parent.InputController)

local PostureController = {}

local started = false
local localPlayer: Player? = nil
local currentPosture: Types.MovementPosture = "Walk"
local serverPosture: Types.MovementPosture = "Walk"
local lastSentPosture: Types.MovementPosture? = nil
local pendingPosture: Types.MovementPosture? = nil
local lastSentAt = -math.huge
local heartbeatConnection: RBXScriptConnection? = nil
local characterAddedConnection: RBXScriptConnection? = nil
local characterConnections: { RBXScriptConnection } = {}

local character: Model? = nil
local humanoid: Humanoid? = nil
local rootPart: BasePart? = nil
local standingHipHeight: number? = nil
local physicalCrouch = false
local staminaExhausted = false

local CROUCH_CONFIG = StealthConfig.POSTURE.CROUCH
local ATTRIBUTES = StealthConfig.ATTRIBUTES
local VALID_POSTURES: { [string]: Types.MovementPosture } = {
	Crouch = "Crouch",
	Walk = "Walk",
	Sprint = "Sprint",
}

local ceilingRayParams = RaycastParams.new()
ceilingRayParams.FilterType = Enum.RaycastFilterType.Exclude
ceilingRayParams.RespectCanCollide = true
ceilingRayParams.IgnoreWater = true

local function hasLiveCharacter(player: Player): boolean
	local currentCharacter = player.Character
	if currentCharacter == nil then
		return false
	end
	local currentHumanoid = currentCharacter:FindFirstChildOfClass("Humanoid")
	return currentHumanoid ~= nil and currentHumanoid.Health > 0
end

local function clearCharacterConnections(): ()
	for _, connection in ipairs(characterConnections) do
		connection:Disconnect()
	end
	table.clear(characterConnections)
end

-- Mirrors the server probe: can the crouched R15 stand up without its root
-- colliding with Duct_Ceiling or any other low collidable part?
local function hasStandingClearance(): boolean
	local currentCharacter = character
	local root = rootPart
	if currentCharacter == nil or root == nil or root.Parent == nil then
		return true
	end
	local probeLength = CROUCH_CONFIG.HIP_HEIGHT_REDUCTION + CROUCH_CONFIG.STANDING_CLEARANCE_MARGIN
	local origin = root.Position + Vector3.new(0, root.Size.Y * 0.5, 0)
	ceilingRayParams.FilterDescendantsInstances = { currentCharacter }
	local result = Workspace:Raycast(origin, Vector3.new(0, probeLength, 0), ceilingRayParams)
	return result == nil
end

-- Detects a low ceiling directly above a standing root (e.g. entering the
-- VentDuct without pressing crouch). Keeps only a thin margin probe so normal
-- rooms are never affected.
local function isUnderLowCeiling(): boolean
	local currentCharacter = character
	local root = rootPart
	if currentCharacter == nil or root == nil or root.Parent == nil then
		return false
	end
	local origin = root.Position + Vector3.new(0, root.Size.Y * 0.5, 0)
	ceilingRayParams.FilterDescendantsInstances = { currentCharacter }
	local result = Workspace:Raycast(
		origin,
		Vector3.new(0, CROUCH_CONFIG.STANDING_CLEARANCE_MARGIN, 0),
		ceilingRayParams
	)
	return result ~= nil
end

local function setPhysicalCrouch(shouldCrouch: boolean): ()
	local currentHumanoid = humanoid
	local standingHip = standingHipHeight
	if currentHumanoid == nil or standingHip == nil then
		physicalCrouch = shouldCrouch
		return
	end

	local targetHipHeight = if shouldCrouch
		then math.max(CROUCH_CONFIG.MIN_HIP_HEIGHT, standingHip - CROUCH_CONFIG.HIP_HEIGHT_REDUCTION)
		else standingHip

	if physicalCrouch ~= shouldCrouch or math.abs(currentHumanoid.HipHeight - targetHipHeight) > 0.001 then
		physicalCrouch = shouldCrouch
		-- Change once per transition (never per frame) to avoid ground jitter.
		currentHumanoid.HipHeight = targetHipHeight
	end
end

local function updatePhysicalCrouch(): ()
	if not started then
		return
	end
	local blockedByCeiling = physicalCrouch and not hasStandingClearance()
	local shouldCrouch = currentPosture == StealthConfig.POSTURES.CROUCH
		or serverPosture == StealthConfig.POSTURES.CROUCH
		or blockedByCeiling
		or isUnderLowCeiling()
	if shouldCrouch ~= physicalCrouch then
		setPhysicalCrouch(shouldCrouch)
	end
end

local function onCharacterAttributeChanged(attributeName: string): ()
	local currentCharacter = character
	if currentCharacter == nil then
		return
	end
	if attributeName == ATTRIBUTES.MOVEMENT_POSTURE then
		local value = currentCharacter:GetAttribute(ATTRIBUTES.MOVEMENT_POSTURE)
		if typeof(value) == "string" and VALID_POSTURES[value] ~= nil then
			serverPosture = VALID_POSTURES[value]
		end
	elseif attributeName == ATTRIBUTES.STAMINA_EXHAUSTED then
		staminaExhausted = currentCharacter:GetAttribute(ATTRIBUTES.STAMINA_EXHAUSTED) == true
	end
end

local function bindCharacter(newCharacter: Model): ()
	clearCharacterConnections()
	character = newCharacter
	humanoid = newCharacter:FindFirstChildOfClass("Humanoid")
	local rootInstance = newCharacter:FindFirstChild("HumanoidRootPart")
	rootPart = if rootInstance ~= nil and rootInstance:IsA("BasePart") then rootInstance else nil

	physicalCrouch = false
	standingHipHeight = if humanoid ~= nil then humanoid.HipHeight else nil
	staminaExhausted = newCharacter:GetAttribute(ATTRIBUTES.STAMINA_EXHAUSTED) == true

	local serverPostureValue = newCharacter:GetAttribute(ATTRIBUTES.MOVEMENT_POSTURE)
	serverPosture = if typeof(serverPostureValue) == "string" and VALID_POSTURES[serverPostureValue] ~= nil
		then VALID_POSTURES[serverPostureValue]
		else StealthConfig.POSTURES.WALK

	table.insert(
		characterConnections,
		newCharacter:GetAttributeChangedSignal(ATTRIBUTES.MOVEMENT_POSTURE):Connect(function()
			onCharacterAttributeChanged(ATTRIBUTES.MOVEMENT_POSTURE)
		end)
	)
	table.insert(
		characterConnections,
		newCharacter:GetAttributeChangedSignal(ATTRIBUTES.STAMINA_EXHAUSTED):Connect(function()
			onCharacterAttributeChanged(ATTRIBUTES.STAMINA_EXHAUSTED)
		end)
	)

	if serverPosture == StealthConfig.POSTURES.CROUCH then
		setPhysicalCrouch(true)
	end
end

local function onHeartbeat(): ()
	local now = os.clock()
	updatePhysicalCrouch()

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
	-- Low ceilings (the VentDuct) force a crouched posture until there is
	-- enough headroom to stand, even if Ctrl is not held.
	local forcedCrouch = isUnderLowCeiling() or (physicalCrouch and not hasStandingClearance())
	local desired: Types.MovementPosture
	if crouchHeld or forcedCrouch then
		desired = StealthConfig.POSTURES.CROUCH
	elseif sprintHeld and not staminaExhausted then
		desired = StealthConfig.POSTURES.SPRINT
	else
		desired = StealthConfig.POSTURES.WALK
	end

	currentPosture = desired
	if desired ~= lastSentPosture then
		pendingPosture = desired
	end
end

local function resetForCharacter(newCharacter: Model?): ()
	if humanoid ~= nil and standingHipHeight ~= nil and humanoid.Parent ~= nil then
		humanoid.HipHeight = standingHipHeight
	end
	physicalCrouch = false
	standingHipHeight = nil
	humanoid = nil
	rootPart = nil
	character = nil
	currentPosture = StealthConfig.POSTURES.WALK
	serverPosture = StealthConfig.POSTURES.WALK
	staminaExhausted = false
	lastSentPosture = nil
	pendingPosture = StealthConfig.POSTURES.WALK
	lastSentAt = -math.huge
	if newCharacter ~= nil then
		bindCharacter(newCharacter)
	end
end

function PostureController.getPredictedPosture(): Types.MovementPosture
	if physicalCrouch then
		return StealthConfig.POSTURES.CROUCH
	end
	if currentPosture == StealthConfig.POSTURES.SPRINT and not staminaExhausted then
		return StealthConfig.POSTURES.SPRINT
	end
	return StealthConfig.POSTURES.WALK
end

function PostureController.isPhysicallyCrouched(): boolean
	return physicalCrouch
end

function PostureController.getPhysicalCrouchDrop(): number
	local currentHumanoid = humanoid
	local standingHip = standingHipHeight
	if currentHumanoid == nil or standingHip == nil then
		return 0
	end
	return math.max(0, standingHip - currentHumanoid.HipHeight)
end

function PostureController.isSprintingLocally(): boolean
	return currentPosture == StealthConfig.POSTURES.SPRINT
		and not staminaExhausted
		and not physicalCrouch
		and serverPosture ~= StealthConfig.POSTURES.CROUCH
end

function PostureController.isStaminaExhausted(): boolean
	return staminaExhausted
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
	serverPosture = StealthConfig.POSTURES.WALK
	lastSentPosture = nil
	pendingPosture = nil
	lastSentAt = -math.huge
	staminaExhausted = false

	characterAddedConnection = player.CharacterAdded:Connect(function(newCharacter: Model)
		resetForCharacter(newCharacter)
	end)
	if player.Character ~= nil then
		resetForCharacter(player.Character)
	end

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

	if humanoid ~= nil and standingHipHeight ~= nil and humanoid.Parent ~= nil then
		humanoid.HipHeight = standingHipHeight
	end
	clearCharacterConnections()

	localPlayer = nil
	character = nil
	humanoid = nil
	rootPart = nil
	standingHipHeight = nil
	physicalCrouch = false
	currentPosture = StealthConfig.POSTURES.WALK
	serverPosture = StealthConfig.POSTURES.WALK
	staminaExhausted = false
	lastSentPosture = nil
	pendingPosture = nil
	lastSentAt = -math.huge
end

return PostureController
