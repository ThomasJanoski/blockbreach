--!strict

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local InteractionConfig = require(Shared.InteractionConfig)
local SecurityConfig = require(Shared.SecurityConfig)
local Types = require(Shared.Types)

local InteractionGate = require(script.Parent.InteractionGate)
local SecurityCameraService = require(script.Parent.SecurityCameraService)

type BreakerRuntime = {
	instance: Instance,
	prompt: ProximityPrompt,
	referencePart: BasePart,
	frontAttachment: Attachment?,
	breakerId: string,
	used: boolean,
	lastTriggerAt: number,
	connections: { RBXScriptConnection },
	originalIndicatorMaterial: Enum.Material?,
	originalIndicatorColor: Color3?,
	originalIndicatorTransparency: number?,
}

local PowerBreakerService = {}

local breakers: { [Instance]: BreakerRuntime } = {}
local disabledBreakerIds: { [string]: boolean } = {}
local started = false
local tagAddedConnection: RBXScriptConnection? = nil
local tagRemovedConnection: RBXScriptConnection? = nil

local function getBreakerId(instance: Instance): string?
	local value = instance:GetAttribute(SecurityConfig.ATTRIBUTES.BREAKER_ID)
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local function applyDisabledVisual(runtime: BreakerRuntime): ()
	local indicator = runtime.instance:FindFirstChild("PowerIndicator", true)
	if indicator ~= nil and indicator:IsA("BasePart") then
		local visual = SecurityConfig.LED_VISUALS.Disabled :: Types.LedVisual
		indicator.Material = visual.material
		indicator.Color = visual.color
		indicator.Transparency = visual.transparency
	end
end

local function applyOriginalVisual(runtime: BreakerRuntime): ()
	local indicator = runtime.instance:FindFirstChild("PowerIndicator", true)
	if indicator ~= nil and indicator:IsA("BasePart") then
		if runtime.originalIndicatorMaterial ~= nil then
			indicator.Material = runtime.originalIndicatorMaterial
		end
		if runtime.originalIndicatorColor ~= nil then
			indicator.Color = runtime.originalIndicatorColor
		end
		if runtime.originalIndicatorTransparency ~= nil then
			indicator.Transparency = runtime.originalIndicatorTransparency
		end
	end
end

local BREAKER_CONFIG = InteractionConfig.POWER_BREAKER

local function getFrontTarget(runtime: BreakerRuntime): (Vector3, Vector3)
	local attachment = runtime.frontAttachment
	if attachment ~= nil and attachment.Parent ~= nil then
		local worldCFrame = attachment.WorldCFrame
		return worldCFrame.Position, worldCFrame.LookVector
	end
	-- Fallback for legacy breakers without the frontal attachment: the front
	-- of a BreakerBox is its local +Z axis (WorldCFrame.ZVector).
	local reference = runtime.referencePart
	return reference.Position, reference.CFrame.ZVector
end

local function hasLineOfSight(
	character: Model,
	origin: Vector3,
	targetPosition: Vector3,
	frontNormal: Vector3
): boolean
	local delta = targetPosition - origin
	local distance = delta.Magnitude
	if distance < 0.05 then
		return true
	end

	-- The player must be on the front side of the breaker, not behind the wall
	-- or behind the casing.
	if distance > 0.05 and (-delta / distance):Dot(frontNormal) < BREAKER_CONFIG.MIN_FACING_DOT then
		return false
	end

	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	-- Only the character is excluded. Any solid world part (walls, partitions,
	-- the breaker casing) blocks the ray before the front attachment target.
	raycastParams.FilterDescendantsInstances = { character }
	raycastParams.RespectCanCollide = true
	raycastParams.IgnoreWater = true

	local result = Workspace:Raycast(origin, delta, raycastParams)
	if result == nil then
		return true
	end
	return result.Distance >= distance - BREAKER_CONFIG.LINE_OF_SIGHT_EPSILON
end

local function validateInteraction(runtime: BreakerRuntime, player: Player): boolean
	local character = player.Character
	if character == nil or not character:IsA("Model") then
		return false
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return false
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return false
	end

	local targetPosition, frontNormal = getFrontTarget(runtime)
	local allowedDistance = math.min(runtime.prompt.MaxActivationDistance, BREAKER_CONFIG.MAX_DISTANCE)
		+ BREAKER_CONFIG.DISTANCE_MARGIN

	if (root.Position - targetPosition).Magnitude > allowedDistance then
		return false
	end

	local head = character:FindFirstChild("Head")
	local origin = if head ~= nil and head:IsA("BasePart")
		then head.Position
		else root.Position + Vector3.new(0, 1.5, 0)

	return hasLineOfSight(character, origin, targetPosition, frontNormal)
end

local function triggerBreaker(runtime: BreakerRuntime, player: Player): ()
	if runtime.used or not runtime.prompt.Enabled then
		return
	end

	local now = os.clock()
	if now - runtime.lastTriggerAt < BREAKER_CONFIG.COOLDOWN then
		return
	end
	-- Validate before consuming the interaction gate so blocked attempts do not
	-- steal the next valid interaction window.
	if not validateInteraction(runtime, player) then
		return
	end
	if not InteractionGate.tryBegin(player, "PowerBreaker") then
		return
	end
	runtime.lastTriggerAt = now

	runtime.used = true
	runtime.instance:SetAttribute(SecurityConfig.ATTRIBUTES.IS_DISABLED, true)
	runtime.prompt.Enabled = false
	disabledBreakerIds[runtime.breakerId] = true
	applyDisabledVisual(runtime)

	local disabledCount = SecurityCameraService.disableCamerasByBreakerId(runtime.breakerId)
	print(
		string.format(
			"[PowerBreakerService] %s used by %s; disabled %d camera(s) with BreakerId '%s'.",
			runtime.instance:GetFullName(),
			player.Name,
			disabledCount,
			runtime.breakerId
		)
	)
end

local function unregisterBreaker(instance: Instance): ()
	local runtime = breakers[instance]
	if runtime == nil then
		return
	end

	breakers[instance] = nil
	for _, connection in ipairs(runtime.connections) do
		connection:Disconnect()
	end
	table.clear(runtime.connections)
end

local function registerBreaker(instance: Instance): ()
	if breakers[instance] ~= nil then
		return
	end

	local breakerId = getBreakerId(instance)
	if breakerId == nil then
		warn("[PowerBreakerService] Missing BreakerId attribute in " .. instance:GetFullName())
		return
	end

	local promptInstance = instance:FindFirstChildWhichIsA("ProximityPrompt", true)
	if promptInstance == nil or not promptInstance:IsA("ProximityPrompt") then
		warn("[PowerBreakerService] Missing ProximityPrompt in " .. instance:GetFullName())
		return
	end
	local prompt = promptInstance :: ProximityPrompt
	prompt.KeyboardKeyCode = SecurityConfig.INTERACTION_KEY_CODE
	prompt.Style = Enum.ProximityPromptStyle.Custom
	prompt.HoldDuration = BREAKER_CONFIG.HOLD_DURATION
	prompt.RequiresLineOfSight = true
	prompt.MaxActivationDistance = BREAKER_CONFIG.MAX_DISTANCE

	local frontAttachmentInstance = instance:FindFirstChild("BreakerPromptAttachment", true)
	local frontAttachment: Attachment? = nil
	if frontAttachmentInstance ~= nil and frontAttachmentInstance:IsA("Attachment") then
		frontAttachment = frontAttachmentInstance
	end

	local referenceInstance: Instance? = nil
	if frontAttachment ~= nil and frontAttachment.Parent ~= nil and frontAttachment.Parent:IsA("BasePart") then
		local attachmentParent = frontAttachment.Parent :: BasePart
		referenceInstance = attachmentParent
		-- Keep the prompt anchored to the frontal attachment even if the Studio
		-- scene was not migrated yet.
		if prompt.Parent ~= frontAttachment then
			prompt.Parent = frontAttachment
		end
	elseif instance:IsA("BasePart") then
		referenceInstance = instance
	else
		referenceInstance = instance:FindFirstChildWhichIsA("BasePart", true)
	end

	if referenceInstance == nil or not referenceInstance:IsA("BasePart") then
		warn("[PowerBreakerService] Missing BasePart in " .. instance:GetFullName())
		return
	end
	local referencePart = referenceInstance :: BasePart

	local usedAttribute = instance:GetAttribute(SecurityConfig.ATTRIBUTES.IS_DISABLED)
	local used = usedAttribute == true

	local indicatorInstance = instance:FindFirstChild("PowerIndicator", true)
	local originalMaterial: Enum.Material? = nil
	local originalColor: Color3? = nil
	local originalTransparency: number? = nil
	if indicatorInstance ~= nil and indicatorInstance:IsA("BasePart") then
		originalMaterial = indicatorInstance.Material
		originalColor = indicatorInstance.Color
		originalTransparency = indicatorInstance.Transparency
	end

	local runtime: BreakerRuntime = {
		instance = instance,
		prompt = prompt,
		referencePart = referencePart,
		frontAttachment = frontAttachment,
		breakerId = breakerId,
		used = used,
		lastTriggerAt = -math.huge,
		connections = {},
		originalIndicatorMaterial = originalMaterial,
		originalIndicatorColor = originalColor,
		originalIndicatorTransparency = originalTransparency,
	}

	breakers[instance] = runtime

	if used then
		prompt.Enabled = false
		disabledBreakerIds[breakerId] = true
		applyDisabledVisual(runtime)
	end

	table.insert(
		runtime.connections,
		prompt.Triggered:Connect(function(player: Player)
			triggerBreaker(runtime, player)
		end)
	)
	table.insert(
		runtime.connections,
		instance.Destroying:Connect(function()
			unregisterBreaker(instance)
		end)
	)
end

function PowerBreakerService.isBreakerDisabled(breakerId: string): boolean
	return disabledBreakerIds[breakerId] == true
end

function PowerBreakerService.resetForRound(): ()
	for _, runtime in pairs(breakers) do
		runtime.used = false
		runtime.lastTriggerAt = -math.huge
		runtime.prompt.Enabled = true
		runtime.instance:SetAttribute(SecurityConfig.ATTRIBUTES.IS_DISABLED, false)
		applyOriginalVisual(runtime)
	end
	table.clear(disabledBreakerIds)
end

function PowerBreakerService.getSnapshots(): { Types.PowerBreakerSnapshot }
	local byBreakerId: { [string]: Types.PowerBreakerSnapshot } = {}

	for _, runtime in pairs(breakers) do
		local isDisabled = runtime.used or disabledBreakerIds[runtime.breakerId] == true
		local existing = byBreakerId[runtime.breakerId]
		if existing == nil then
			byBreakerId[runtime.breakerId] = {
				breakerId = runtime.breakerId,
				label = runtime.instance.Name,
				isDisabled = isDisabled,
			}
		elseif isDisabled then
			existing.isDisabled = true
		end
	end

	local snapshots: { Types.PowerBreakerSnapshot } = {}
	for _, snapshot in pairs(byBreakerId) do
		table.insert(snapshots, snapshot)
	end
	table.sort(snapshots, function(a, b)
		return a.breakerId < b.breakerId
	end)

	return snapshots
end

function PowerBreakerService.start(): ()
	if started then
		return
	end

	started = true
	tagAddedConnection = CollectionService:GetInstanceAddedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(registerBreaker)
	tagRemovedConnection = CollectionService:GetInstanceRemovedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(unregisterBreaker)

	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.POWER_BREAKER)) do
		registerBreaker(instance)
	end
end

function PowerBreakerService.stop(): ()
	if not started then
		return
	end

	started = false

	if tagAddedConnection ~= nil then
		tagAddedConnection:Disconnect()
		tagAddedConnection = nil
	end
	if tagRemovedConnection ~= nil then
		tagRemovedConnection:Disconnect()
		tagRemovedConnection = nil
	end

	local trackedBreakers: { Instance } = {}
	for instance in pairs(breakers) do
		table.insert(trackedBreakers, instance)
	end
	for _, instance in ipairs(trackedBreakers) do
		unregisterBreaker(instance)
	end

	table.clear(disabledBreakerIds)
end

return PowerBreakerService
