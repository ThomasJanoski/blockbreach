--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)

local EnergyFlowController = require(script.Parent.EnergyFlowController)
local InputController = require(script.Parent.InputController)
local SecurityStateController = require(script.Parent.SecurityStateController)
local TabletUi = require(script.Parent.TabletUi)
local ViewmodelController = require(script.Parent.ViewmodelController)

local TEMPLATE_FOLDER_NAME = "Viewmodels"
local TABLET_TEMPLATE_NAME = "PlaceholderTablet"
local RENDER_BIND_NAME = "BlockBreachTablet"

local SPRING_FREQUENCY = 11
local SPRING_DAMPING = 1

-- The tablet template is authored with its screen facing local -Z (Front face),
-- so both poses apply a 180 degree yaw to turn the screen toward the camera.
local SCREEN_FACING_YAW = CFrame.Angles(0, math.pi, 0)
local RAISED_POSE = CFrame.new(0, -0.12, -1.3) * CFrame.Angles(math.rad(-6), 0, 0) * SCREEN_FACING_YAW
local STOWED_POSE = CFrame.new(0, -1.25, -0.9) * CFrame.Angles(math.rad(35), 0, 0) * SCREEN_FACING_YAW

local TabletController = {}

local started = false
local raised = false
local inputLocked = false
local tabletModel: Model? = nil
local uiHandle: TabletUi.TabletUiHandle? = nil
local unsubscribeSnapshot: (() -> ())? = nil
local toggleTabletConnection: RBXScriptConnection? = nil

local positionSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SPRING_FREQUENCY, SPRING_DAMPING)
local rotationSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, SPRING_FREQUENCY, SPRING_DAMPING)

local function eulerOf(cframe: CFrame): Vector3
	local rx, ry, rz = cframe:ToOrientation()
	return Vector3.new(rx, ry, rz)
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
	model:PivotTo(camera.CFrame * localCFrame)
end

local function applyRaisedState(newRaised: boolean): ()
	if raised == newRaised then
		return
	end

	raised = newRaised
	ViewmodelController.setTabletRaised(raised)
	EnergyFlowController.setActive(raised)

	local ui = uiHandle
	if ui ~= nil then
		ui.setEnabled(raised)
		if raised then
			ui.setSnapshot(SecurityStateController.getSnapshot())
			SecurityStateController.requestRefresh()
		end
	end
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

	local ui = TabletUi.create(typedScreen)
	ui.setSnapshot(SecurityStateController.getSnapshot())
	ui.setEnabled(false)

	tabletModel = clone
	uiHandle = ui
	raised = false
	started = true

	unsubscribeSnapshot = SecurityStateController.onChanged(function(snapshot)
		local currentUi = uiHandle
		if currentUi ~= nil then
			currentUi.setSnapshot(snapshot)
		end
	end)

	toggleTabletConnection = InputController.getAction("ToggleTablet").Pressed:Connect(function()
		if not started or inputLocked then
			return
		end
		applyRaisedState(not raised)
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
	if unsubscribeSnapshot ~= nil then
		unsubscribeSnapshot()
		unsubscribeSnapshot = nil
	end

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

	raised = false
	inputLocked = false
end

return TabletController
