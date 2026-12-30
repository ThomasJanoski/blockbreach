--!strict

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SecurityConfig = require(Shared.SecurityConfig)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local SecurityStateController = require(script.Parent.SecurityStateController)

local COLORS = UiTheme.COLORS
local STATUS_COLORS = UiTheme.STATUS_COLORS

local BEAM_WIDTH = 0.045
local SELECTED_BEAM_WIDTH = BEAM_WIDTH * 2.6
local BASE_BEAM_TRANSPARENCY = 0.45
local SELECTED_BEAM_TRANSPARENCY = 0.12
local DIM_BEAM_TRANSPARENCY = 0.85
local PULSE_SIZE = Vector3.new(0.055, 0.055, 0.11)
local SELECTED_PULSE_SIZE = Vector3.new(0.085, 0.085, 0.17)
local PULSES_PER_CONNECTION = 3
local PULSE_SPEED = 3.2
local MIN_SEGMENT_LENGTH = 0.1

type FlowConnection = {
	cameraId: string,
	breakerId: string,
	attachment0: Attachment,
	attachment1: Attachment,
	beam: Beam,
	pulses: { BasePart },
	phase: number,
	isPowered: boolean,
	color: Color3,
}

type DesiredConnection = {
	camera: Types.SecurityCameraSnapshot,
	breakerId: string,
	originPart: BasePart,
	destinationPart: BasePart,
}

local EnergyFlowController = {}

local started = false
local active = false
local flowTime = 0
local topologyDirty = false
local snapshotDirty = false
local selectedCameraId: string? = nil
local overlayFolder: Folder? = nil
local flowRoot: Part? = nil
local connections: { FlowConnection } = {}
local currentSignature: string? = nil
local renderConnection: RBXScriptConnection? = nil
local unsubscribeSnapshot: (() -> ())? = nil
local tagConnections: { RBXScriptConnection } = {}

local function markTopologyDirty(): ()
	topologyDirty = true
end

local function findCameraAnchor(cameraId: string): BasePart?
	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.SECURITY_CAMERA)) do
		if instance:GetFullName() == cameraId then
			local lens = instance:FindFirstChild("CameraLens", true)
			if lens ~= nil and lens:IsA("BasePart") then
				return lens
			end

			local head = instance:FindFirstChild("CameraHead", true)
			if head ~= nil and head:IsA("Model") then
				if head.PrimaryPart ~= nil then
					return head.PrimaryPart
				end
				local part = head:FindFirstChildWhichIsA("BasePart", true)
				if part ~= nil and part:IsA("BasePart") then
					return part
				end
			end

			local fallback = instance:FindFirstChildWhichIsA("BasePart", true)
			if fallback ~= nil and fallback:IsA("BasePart") then
				return fallback
			end
		end
	end
	return nil
end

local function findBreakerAnchor(breakerId: string): BasePart?
	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.POWER_BREAKER)) do
		local attributeValue = instance:GetAttribute(SecurityConfig.ATTRIBUTES.BREAKER_ID)
		if attributeValue == breakerId then
			local breakerBox = instance:FindFirstChild("BreakerBox", true)
			if breakerBox ~= nil and breakerBox:IsA("BasePart") then
				return breakerBox
			end
			if instance:IsA("BasePart") then
				return instance
			end
			local fallback = instance:FindFirstChildWhichIsA("BasePart", true)
			if fallback ~= nil and fallback:IsA("BasePart") then
				return fallback
			end
		end
	end
	return nil
end

local function ensureOverlay(): ()
	if overlayFolder ~= nil and overlayFolder.Parent ~= nil then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = "SecurityFlowOverlay"

	local root = Instance.new("Part")
	root.Name = "FlowRoot"
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CastShadow = false
	root.Transparency = 1
	root.Size = Vector3.new(0.1, 0.1, 0.1)
	root.CFrame = CFrame.identity
	root.Parent = folder

	folder.Parent = Workspace
	overlayFolder = folder
	flowRoot = root
end

local function cleanupConnections(): ()
	for _, connection in ipairs(connections) do
		connection.beam:Destroy()
		connection.attachment0:Destroy()
		connection.attachment1:Destroy()
		for _, pulse in ipairs(connection.pulses) do
			pulse:Destroy()
		end
	end
	table.clear(connections)
	currentSignature = nil
end

local function destroyOverlay(): ()
	cleanupConnections()
	if overlayFolder ~= nil then
		overlayFolder:Destroy()
		overlayFolder = nil
	end
	flowRoot = nil
end

local function collectDesiredConnections(snapshot: Types.SecuritySnapshot): { DesiredConnection }
	local desired: { DesiredConnection } = {}

	for _, camera in ipairs(snapshot.cameras) do
		local breakerId = camera.breakerId
		if breakerId ~= nil then
			local originPart = findBreakerAnchor(breakerId)
			local destinationPart = findCameraAnchor(camera.cameraId)
			if originPart ~= nil and destinationPart ~= nil then
				table.insert(desired, {
					camera = camera,
					breakerId = breakerId,
					originPart = originPart,
					destinationPart = destinationPart,
				})
			end
		end
	end

	return desired
end

local function createConnection(desired: DesiredConnection, index: number): FlowConnection?
	local root = flowRoot
	if root == nil then
		return nil
	end

	local attachment0 = Instance.new("Attachment")
	attachment0.Name = "EnergyFlowOrigin"
	attachment0.Parent = desired.originPart

	local attachment1 = Instance.new("Attachment")
	attachment1.Name = "EnergyFlowDestination"
	attachment1.Parent = desired.destinationPart

	local beam = Instance.new("Beam")
	beam.Name = "EnergyFlowBeam"
	beam.Attachment0 = attachment0
	beam.Attachment1 = attachment1
	beam.FaceCamera = true
	beam.LightInfluence = 0
	beam.Width0 = BEAM_WIDTH
	beam.Width1 = BEAM_WIDTH
	beam.Color = ColorSequence.new(COLORS.TextSecondary)
	beam.Transparency = NumberSequence.new(DIM_BEAM_TRANSPARENCY)
	beam.Parent = root

	local pulses: { BasePart } = {}
	for _ = 1, PULSES_PER_CONNECTION do
		local pulse = Instance.new("Part")
		pulse.Name = "EnergyPulse"
		pulse.Anchored = true
		pulse.CanCollide = false
		pulse.CanQuery = false
		pulse.CanTouch = false
		pulse.CastShadow = false
		pulse.Massless = true
		pulse.Material = Enum.Material.Neon
		pulse.Size = PULSE_SIZE
		pulse.Transparency = 1
		pulse.Parent = root
		table.insert(pulses, pulse)
	end

	return {
		cameraId = desired.camera.cameraId,
		breakerId = desired.breakerId,
		attachment0 = attachment0,
		attachment1 = attachment1,
		beam = beam,
		pulses = pulses,
		phase = (index * 0.17) % 1,
		isPowered = false,
		color = COLORS.TextSecondary,
	}
end

local function refreshVisuals(snapshot: Types.SecuritySnapshot): ()
	local cameraById: { [string]: Types.SecurityCameraSnapshot } = {}
	for _, camera in ipairs(snapshot.cameras) do
		cameraById[camera.cameraId] = camera
	end
	local breakerDisabledById: { [string]: boolean } = {}
	for _, breaker in ipairs(snapshot.breakers) do
		breakerDisabledById[breaker.breakerId] = breaker.isDisabled
	end

	for _, connection in ipairs(connections) do
		local camera = cameraById[connection.cameraId]
		local breakerDisabled = breakerDisabledById[connection.breakerId] == true
		local isHighlighted = active and selectedCameraId ~= nil and connection.cameraId == selectedCameraId

		if camera == nil then
			connection.isPowered = false
			connection.color = COLORS.TextSecondary
			connection.beam.Width0 = BEAM_WIDTH
			connection.beam.Width1 = BEAM_WIDTH
			connection.beam.Color = ColorSequence.new(COLORS.TextSecondary)
			connection.beam.Transparency = NumberSequence.new(DIM_BEAM_TRANSPARENCY)
			for _, pulse in ipairs(connection.pulses) do
				pulse.Size = PULSE_SIZE
				pulse.Transparency = 1
			end
		else
			local status = SecurityStateController.getCameraStatus(camera)
			local powered = not breakerDisabled and status ~= "OFFLINE"
			-- Hacked cameras stay powered for the flow overlay and pulse in cyan (#00D4FF)
			-- until the server snapshot returns them to Idle.
			local color = if status == "HACKED"
				then STATUS_COLORS.HACKED
				elseif powered then (STATUS_COLORS[status] or COLORS.TextSecondary)
				else COLORS.TextSecondary

			local beamWidth = if isHighlighted then SELECTED_BEAM_WIDTH else BEAM_WIDTH
			local beamTransparency = if not powered
				then DIM_BEAM_TRANSPARENCY
				elseif isHighlighted then SELECTED_BEAM_TRANSPARENCY
				else BASE_BEAM_TRANSPARENCY

			connection.isPowered = powered
			connection.color = color
			connection.beam.Width0 = beamWidth
			connection.beam.Width1 = beamWidth
			connection.beam.Color = ColorSequence.new(color)
			connection.beam.Transparency = NumberSequence.new(beamTransparency)
			for _, pulse in ipairs(connection.pulses) do
				pulse.Size = if isHighlighted then SELECTED_PULSE_SIZE else PULSE_SIZE
				pulse.Color = color
				pulse.Transparency = if powered then (if isHighlighted then 0 else 0.05) else 1
			end
		end
	end
end

local function rebuildConnections(): ()
	local snapshot = SecurityStateController.getSnapshot()
	local desired = collectDesiredConnections(snapshot)

	local signatureParts: { string } = {}
	for _, item in ipairs(desired) do
		table.insert(signatureParts, item.camera.cameraId .. "\1" .. item.breakerId)
	end
	local signature = table.concat(signatureParts, "\2")

	if currentSignature ~= nil and signature == currentSignature then
		refreshVisuals(snapshot)
		return
	end

	cleanupConnections()
	ensureOverlay()
	currentSignature = signature

	for index, item in ipairs(desired) do
		local connection = createConnection(item, index)
		if connection ~= nil then
			table.insert(connections, connection)
		end
	end

	refreshVisuals(snapshot)
end

local function animatePulses(deltaTime: number): ()
	flowTime += deltaTime
	local root = flowRoot
	if root == nil then
		return
	end

	for _, connection in ipairs(connections) do
		if connection.isPowered then
			local originPosition = connection.attachment0.WorldPosition
			local destinationPosition = connection.attachment1.WorldPosition
			local delta = destinationPosition - originPosition
			local length = delta.Magnitude

			if length > MIN_SEGMENT_LENGTH then
				local progressSpeed = PULSE_SPEED / length
				local pulseCount = #connection.pulses
				for index, pulse in ipairs(connection.pulses) do
					local t = (flowTime * progressSpeed + (index - 1) / pulseCount + connection.phase) % 1
					local position = originPosition + delta * t
					pulse.CFrame = CFrame.lookAt(position, destinationPosition)
				end
			end
		end
	end
end

local function onRenderStepped(deltaTime: number): ()
	if not active then
		return
	end

	if topologyDirty or snapshotDirty then
		topologyDirty = false
		snapshotDirty = false
		rebuildConnections()
	end

	animatePulses(math.clamp(deltaTime, 0, 0.1))
end

function EnergyFlowController.setActive(shouldBeActive: boolean): ()
	if not started or active == shouldBeActive then
		return
	end

	active = shouldBeActive
	if active then
		flowTime = 0
		topologyDirty = true
		snapshotDirty = true
		ensureOverlay()
	else
		topologyDirty = false
		snapshotDirty = false
		destroyOverlay()
	end
end

function EnergyFlowController.setSelectedCamera(cameraId: string?): ()
	if selectedCameraId == cameraId then
		return
	end
	selectedCameraId = cameraId
	if started and active then
		refreshVisuals(SecurityStateController.getSnapshot())
	end
end

function EnergyFlowController.isActive(): boolean
	return active
end

function EnergyFlowController.start(): ()
	if started then
		return
	end

	started = true
	active = false
	flowTime = 0
	topologyDirty = false
	snapshotDirty = false
	selectedCameraId = nil
	currentSignature = nil

	unsubscribeSnapshot = SecurityStateController.onChanged(function()
		if active then
			snapshotDirty = true
		end
	end)

	table.insert(
		tagConnections,
		CollectionService:GetInstanceAddedSignal(SecurityConfig.TAGS.SECURITY_CAMERA):Connect(markTopologyDirty)
	)
	table.insert(
		tagConnections,
		CollectionService:GetInstanceAddedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(markTopologyDirty)
	)
	table.insert(
		tagConnections,
		CollectionService:GetInstanceRemovedSignal(SecurityConfig.TAGS.SECURITY_CAMERA):Connect(markTopologyDirty)
	)
	table.insert(
		tagConnections,
		CollectionService:GetInstanceRemovedSignal(SecurityConfig.TAGS.POWER_BREAKER):Connect(markTopologyDirty)
	)

	renderConnection = RunService.RenderStepped:Connect(onRenderStepped)
end

function EnergyFlowController.stop(): ()
	if not started then
		return
	end

	started = false
	active = false
	selectedCameraId = nil

	if renderConnection ~= nil then
		renderConnection:Disconnect()
		renderConnection = nil
	end

	if unsubscribeSnapshot ~= nil then
		unsubscribeSnapshot()
		unsubscribeSnapshot = nil
	end

	for _, connection in ipairs(tagConnections) do
		connection:Disconnect()
	end
	table.clear(tagConnections)

	destroyOverlay()
end

return EnergyFlowController
