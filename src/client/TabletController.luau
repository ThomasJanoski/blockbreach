--!strict

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local SecurityConfig = require(Shared.SecurityConfig)
local Spring = require(Shared.Spring)
local Types = require(Shared.Types)

local EnergyFlowController = require(script.Parent.EnergyFlowController)
local InputController = require(script.Parent.InputController)
local JumpFeelController = require(script.Parent.JumpFeelController)
local SecurityStateController = require(script.Parent.SecurityStateController)
local TabletUi = require(script.Parent.TabletUi)
local ViewmodelController = require(script.Parent.ViewmodelController)

local TEMPLATE_FOLDER_NAME = "Viewmodels"
local TABLET_TEMPLATE_NAME = "PlaceholderTablet"
local RENDER_BIND_NAME = "BlockBreachTablet"

-- Raise/stow slightly slower so the tablet feels handled rather than snapped.
local SPRING_FREQUENCY = 9.2
local SPRING_DAMPING = 0.95

-- The tablet template is authored with its screen facing local -Z (Front face),
-- so both poses apply a 180 degree yaw to turn the screen toward the camera.
local SCREEN_FACING_YAW = CFrame.Angles(0, math.pi, 0)
local RAISED_POSE = CFrame.new(0, -0.12, -1.3) * CFrame.Angles(math.rad(-6), 0, 0) * SCREEN_FACING_YAW
local STOWED_POSE = CFrame.new(0, -1.25, -0.9) * CFrame.Angles(math.rad(35), 0, 0) * SCREEN_FACING_YAW

local TabletController = {}

local UI_UPDATE_INTERVAL = 0.1
local LOCAL_HACK_REQUEST_INTERVAL = 0.2

local HIGHLIGHT_COLOR = Color3.fromRGB(0, 212, 255)
local HIGHLIGHT_FILL_TRANSPARENCY = 0.88
local AUTO_AIM_CONE_DEGREES = 22
local MANUAL_HOLD_RELEASE_DEGREES = 12

type SelectionListener = (string?) -> ()

local started = false
local raised = false
local inputLocked = false
local missionActive = true
local hackCooldownUntil = 0
local lastLocalHackRequestAt = -math.huge
local selectedCameraId: string? = nil
local manualHoldLook: Vector3? = nil
local selectionListeners: { SelectionListener } = {}
local selectionHighlight: Highlight? = nil
local uiTimerAccumulator = 0
local tabletModel: Model? = nil
local uiHandle: TabletUi.TabletUiHandle? = nil
local unsubscribeSnapshot: (() -> ())? = nil
local toggleTabletConnection: RBXScriptConnection? = nil
local hackCameraConnection: RBXScriptConnection? = nil
local fireActionConnection: RBXScriptConnection? = nil
local prevCameraConnection: RBXScriptConnection? = nil
local nextCameraConnection: RBXScriptConnection? = nil
local scrollConnection: RBXScriptConnection? = nil
local hackCooldownConnection: RBXScriptConnection? = nil
local missionStateConnection: RBXScriptConnection? = nil

local positionSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SPRING_FREQUENCY, SPRING_DAMPING)
local rotationSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SPRING_FREQUENCY, SPRING_DAMPING)

local function eulerOf(cframe: CFrame): Vector3
	local rx, ry, rz = cframe:ToOrientation()
	return Vector3.new(rx, ry, rz)
end

local function findCameraModel(cameraId: string): Instance?
	for _, instance in ipairs(CollectionService:GetTagged(SecurityConfig.TAGS.SECURITY_CAMERA)) do
		if instance:GetFullName() == cameraId then
			return instance
		end
	end
	return nil
end

local function isCameraEligibleInRange(camera: Types.SecurityCameraSnapshot): boolean
	if not TabletUi.isCameraEligible(camera) then
		return false
	end
	local distance = TabletUi.getCameraDistance(camera.cameraId)
	return distance ~= nil and distance <= SecurityConfig.HACK.MAX_RANGE
end

local function updateHighlight(): ()
	local highlight = selectionHighlight
	if highlight == nil then
		return
	end

	local cameraId = selectedCameraId
	if not started or not raised or cameraId == nil then
		highlight.Enabled = false
		highlight.Adornee = nil
		return
	end

	local target = findCameraModel(cameraId)
	if target == nil then
		highlight.Enabled = false
		highlight.Adornee = nil
		return
	end

	highlight.Adornee = target
	highlight.Enabled = true
end

local function setSelectedCameraId(cameraId: string?): ()
	if selectedCameraId == cameraId then
		return
	end
	selectedCameraId = cameraId

	local ui = uiHandle
	if ui ~= nil then
		ui.setSelectedCamera(cameraId)
	end

	updateHighlight()
	EnergyFlowController.setSelectedCamera(if raised then cameraId else nil)

	for _, listener in ipairs(table.clone(selectionListeners)) do
		listener(cameraId)
	end
end

local function updateAutoAim(camera: Camera): ()
	if not raised or inputLocked or not missionActive then
		return
	end

	local snapshot = SecurityStateController.getSnapshot()
	local selectedIsValid = false
	if selectedCameraId ~= nil then
		for _, snapshotCamera in ipairs(snapshot.cameras) do
			if snapshotCamera.cameraId == selectedCameraId then
				selectedIsValid = isCameraEligibleInRange(snapshotCamera)
				break
			end
		end
	end
	if selectedCameraId ~= nil and not selectedIsValid then
		manualHoldLook = nil
		setSelectedCameraId(nil)
	end

	local lookVector = camera.CFrame.LookVector
	local holdLook = manualHoldLook
	if holdLook ~= nil then
		local dot = math.clamp(lookVector:Dot(holdLook), -1, 1)
		local angleDeg = math.deg(math.acos(dot))
		if angleDeg <= MANUAL_HOLD_RELEASE_DEGREES then
			return
		end
		manualHoldLook = nil
	end

	local origin = camera.CFrame.Position
	local bestId: string? = nil
	local bestAngle = AUTO_AIM_CONE_DEGREES
	for _, snapshotCamera in ipairs(snapshot.cameras) do
		if isCameraEligibleInRange(snapshotCamera) then
			local targetPosition = TabletUi.getCameraWorldPosition(snapshotCamera.cameraId)
			if targetPosition ~= nil then
				local toTarget = targetPosition - origin
				local distance = toTarget.Magnitude
				if distance > 0.001 then
					local dot = math.clamp(lookVector:Dot(toTarget / distance), -1, 1)
					local angleDeg = math.deg(math.acos(dot))
					if angleDeg <= AUTO_AIM_CONE_DEGREES and (bestId == nil or angleDeg < bestAngle) then
						bestAngle = angleDeg
						bestId = snapshotCamera.cameraId
					end
				end
			end
		end
	end

	if bestId ~= nil and bestId ~= selectedCameraId then
		setSelectedCameraId(bestId)
	end
end

local function prepareTabletParts(model: Model): ()
	for _, descendant in ipairs(model:GetDescendants()) do
		if descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
			descendant.CanQuery = false
			descendant.CanTouch = false
			descendant.CastShadow = false
			descendant.Massless = true
		end
	end
end

local function onRenderStep(deltaTime: number): ()
	local model = tabletModel
	if not started or model == nil then
		return
	end

	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end

	local dt = math.clamp(deltaTime, 0, 0.1)
	local targetPose = if raised then RAISED_POSE else STOWED_POSE

	positionSpring.Target = targetPose.Position
	rotationSpring.Target = eulerOf(targetPose)
	positionSpring:Step(dt)
	rotationSpring:Step(dt)

	local localCFrame = CFrame.new(positionSpring.Value)
		* CFrame.Angles(rotationSpring.Value.X, rotationSpring.Value.Y, rotationSpring.Value.Z)
	model:PivotTo(camera.CFrame * localCFrame * JumpFeelController.getViewmodelOffsetCFrame())

	if raised then
		updateAutoAim(camera)
		uiTimerAccumulator += dt
		if uiTimerAccumulator >= UI_UPDATE_INTERVAL then
			uiTimerAccumulator = 0
			local ui = uiHandle
			if ui ~= nil then
				ui.updateTimers(Workspace:GetServerTimeNow())
			end
		end
	end
end

local function syncSelection(snapshot: Types.SecuritySnapshot): ()
	local cameras = snapshot.cameras
	local keepSelected = false
	if selectedCameraId ~= nil then
		for _, camera in ipairs(cameras) do
			if camera.cameraId == selectedCameraId then
				keepSelected = isCameraEligibleInRange(camera)
				break
			end
		end
	end

	if keepSelected then
		local ui = uiHandle
		if ui ~= nil then
			ui.setSelectedCamera(selectedCameraId)
		end
		updateHighlight()
		return
	end

	local fallbackId: string? = nil
	for _, camera in ipairs(cameras) do
		if isCameraEligibleInRange(camera) then
			fallbackId = camera.cameraId
			break
		end
	end
	manualHoldLook = nil
	setSelectedCameraId(fallbackId)
	updateHighlight()
end

local function stepSelection(delta: number): ()
	if not started or inputLocked or not raised or not missionActive then
		return
	end
	local snapshot = SecurityStateController.getSnapshot()
	local eligible: { Types.SecurityCameraSnapshot } = {}
	for _, camera in ipairs(snapshot.cameras) do
		if isCameraEligibleInRange(camera) then
			table.insert(eligible, camera)
		end
	end
	if #eligible == 0 then
		manualHoldLook = nil
		setSelectedCameraId(nil)
		return
	end

	local currentIndex: number? = nil
	for index, camera in ipairs(eligible) do
		if camera.cameraId == selectedCameraId then
			currentIndex = index
			break
		end
	end
	local nextIndex: number
	if currentIndex == nil then
		nextIndex = if delta >= 0 then 1 else #eligible
	else
		nextIndex = ((currentIndex - 1 + delta) % #eligible) + 1
	end

	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		manualHoldLook = camera.CFrame.LookVector
	end
	setSelectedCameraId(eligible[nextIndex].cameraId)
end

local function tryHackSelected(): ()
	if not started or inputLocked or not raised or not missionActive then
		return
	end
	local now = Workspace:GetServerTimeNow()
	if now < hackCooldownUntil then
		return
	end
	local clock = os.clock()
	if (clock - lastLocalHackRequestAt) < LOCAL_HACK_REQUEST_INTERVAL then
		return
	end
	local cameraId = selectedCameraId
	if cameraId == nil then
		return
	end
	lastLocalHackRequestAt = clock
	Remotes.sendRequestHackCamera(cameraId)
end

local function applyRaisedState(newRaised: boolean): ()
	if raised == newRaised then
		return
	end

	raised = newRaised
	manualHoldLook = nil
	ViewmodelController.setTabletRaised(raised)
	EnergyFlowController.setActive(raised)

	local ui = uiHandle
	if ui ~= nil then
		ui.setEnabled(raised)
		if raised then
			local snapshot = SecurityStateController.getSnapshot()
			ui.setSnapshot(snapshot)
			syncSelection(snapshot)
			SecurityStateController.requestRefresh()
		end
	end

	if raised then
		EnergyFlowController.setSelectedCamera(selectedCameraId)
	else
		EnergyFlowController.setSelectedCamera(nil)
	end
	updateHighlight()
end

function TabletController.setTabletRaised(newRaised: boolean): ()
	if not started then
		return
	end
	applyRaisedState(newRaised)
end

function TabletController.isRaised(): boolean
	return raised
end

function TabletController.getSelectedCameraId(): string?
	return selectedCameraId
end

function TabletController.onSelectedCameraChanged(callback: SelectionListener): () -> ()
	table.insert(selectionListeners, callback)
	local connected = true
	return function()
		if not connected then
			return
		end
		connected = false
		local index = table.find(selectionListeners, callback)
		if index ~= nil then
			table.remove(selectionListeners, index)
		end
	end
end

function TabletController.setInputLocked(locked: boolean): ()
	inputLocked = locked
	if locked then
		applyRaisedState(false)
	end
end

function TabletController.start(): ()
	if started then
		return
	end

	local viewmodelsFolder = ReplicatedStorage:WaitForChild(TEMPLATE_FOLDER_NAME)
	local template = viewmodelsFolder:WaitForChild(TABLET_TEMPLATE_NAME)
	if not template:IsA("Model") then
		error("[TabletController] PlaceholderTablet must be a Model.")
	end

	local clone = template:Clone() :: Model
	clone.Name = "PlayerTablet"
	prepareTabletParts(clone)

	local body = clone:FindFirstChild("TabletBody")
	if body ~= nil and body:IsA("BasePart") then
		clone.PrimaryPart = body
	else
		local primary = clone:FindFirstChildWhichIsA("BasePart", true)
		if primary ~= nil and primary:IsA("BasePart") then
			clone.PrimaryPart = primary
		end
	end

	local screen = clone:FindFirstChild("TabletScreen")
	if screen == nil or not screen:IsA("BasePart") then
		clone:Destroy()
		error("[TabletController] PlaceholderTablet is missing the TabletScreen BasePart.")
	end
	local typedScreen = screen :: BasePart

	local camera = Workspace.CurrentCamera
	if camera == nil then
		camera = Workspace:WaitForChild("Camera") :: Camera
	end
	clone.Parent = camera

	positionSpring:SnapTo(STOWED_POSE.Position)
	rotationSpring:SnapTo(eulerOf(STOWED_POSE))
	clone:PivotTo(camera.CFrame * STOWED_POSE)

	local existingHighlight = selectionHighlight
	if existingHighlight ~= nil then
		existingHighlight:Destroy()
	end
	local highlight = Instance.new("Highlight")
	highlight.Name = "SelectedCameraHighlight"
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.OutlineColor = HIGHLIGHT_COLOR
	highlight.FillColor = HIGHLIGHT_COLOR
	highlight.FillTransparency = HIGHLIGHT_FILL_TRANSPARENCY
	highlight.OutlineTransparency = 0
	highlight.Enabled = false
	highlight.Adornee = nil
	highlight.Parent = Workspace
	selectionHighlight = highlight

	local ui = TabletUi.create(typedScreen)
	ui.setSnapshot(SecurityStateController.getSnapshot())
	ui.setEnabled(false)

	tabletModel = clone
	uiHandle = ui
	raised = false
	started = true
	syncSelection(SecurityStateController.getSnapshot())

	unsubscribeSnapshot = SecurityStateController.onChanged(function(snapshot)
		local currentUi = uiHandle
		if currentUi ~= nil then
			currentUi.setSnapshot(snapshot)
		end
		syncSelection(snapshot)
	end)

	toggleTabletConnection = InputController.getAction("ToggleTablet").Pressed:Connect(function()
		if not started or inputLocked then
			return
		end
		applyRaisedState(not raised)
	end)

	hackCameraConnection = InputController.getAction("HackCamera").Pressed:Connect(tryHackSelected)
	fireActionConnection = InputController.getAction("Fire").Pressed:Connect(tryHackSelected)
	prevCameraConnection = InputController.getAction("PrevCamera").Pressed:Connect(function()
		stepSelection(-1)
	end)
	nextCameraConnection = InputController.getAction("NextCamera").Pressed:Connect(function()
		stepSelection(1)
	end)
	scrollConnection = UserInputService.InputChanged:Connect(function(input: InputObject)
		if input.UserInputType ~= Enum.UserInputType.MouseWheel then
			return
		end
		if input.Position.Z > 0 then
			stepSelection(-1)
		elseif input.Position.Z < 0 then
			stepSelection(1)
		end
	end)

	hackCooldownConnection = Remotes.getHackCooldownUpdated().OnClientEvent:Connect(function(readyAt: unknown)
		if typeof(readyAt) ~= "number" or readyAt ~= readyAt then
			return
		end
		hackCooldownUntil = math.max(0, readyAt)
		local ui = uiHandle
		if ui ~= nil then
			ui.setCooldownUntil(hackCooldownUntil)
		end
	end)

	missionStateConnection = Remotes.getMissionStateChanged().OnClientEvent:Connect(function(event: unknown)
		if typeof(event) ~= "table" then
			return
		end
		local state = (event :: any).state
		if state == "Active" then
			missionActive = true
		elseif state == "Failed" or state == "Completed" then
			missionActive = false
		end
	end)

	RunService:BindToRenderStep(
		RENDER_BIND_NAME,
		Enum.RenderPriority.Camera.Value + 2,
		onRenderStep
	)
end

function TabletController.stop(): ()
	if not started then
		return
	end

	applyRaisedState(false)
	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)

	if toggleTabletConnection ~= nil then
		toggleTabletConnection:Disconnect()
		toggleTabletConnection = nil
	end
	if hackCameraConnection ~= nil then
		hackCameraConnection:Disconnect()
		hackCameraConnection = nil
	end
	if fireActionConnection ~= nil then
		fireActionConnection:Disconnect()
		fireActionConnection = nil
	end
	if prevCameraConnection ~= nil then
		prevCameraConnection:Disconnect()
		prevCameraConnection = nil
	end
	if nextCameraConnection ~= nil then
		nextCameraConnection:Disconnect()
		nextCameraConnection = nil
	end
	if scrollConnection ~= nil then
		scrollConnection:Disconnect()
		scrollConnection = nil
	end
	if hackCooldownConnection ~= nil then
		hackCooldownConnection:Disconnect()
		hackCooldownConnection = nil
	end
	if missionStateConnection ~= nil then
		missionStateConnection:Disconnect()
		missionStateConnection = nil
	end
	if unsubscribeSnapshot ~= nil then
		unsubscribeSnapshot()
		unsubscribeSnapshot = nil
	end

	setSelectedCameraId(nil)
	manualHoldLook = nil

	local ui = uiHandle
	uiHandle = nil
	if ui ~= nil then
		ui.destroy()
	end

	local model = tabletModel
	tabletModel = nil
	if model ~= nil then
		model:Destroy()
	end

	local highlight = selectionHighlight
	selectionHighlight = nil
	if highlight ~= nil then
		highlight:Destroy()
	end

	raised = false
	inputLocked = false
	missionActive = true
	hackCooldownUntil = 0
	lastLocalHackRequestAt = -math.huge
	selectedCameraId = nil
	uiTimerAccumulator = 0
end

return TabletController
