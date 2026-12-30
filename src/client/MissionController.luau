--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local Spring = require(Shared.Spring)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local TabletController = require(script.Parent.TabletController)
local WeaponFeedbackController = require(script.Parent.WeaponFeedbackController)

local COLORS = UiTheme.COLORS
local CURSOR_RENDER_BIND_NAME = "BlockBreachMissionCursor"
local DAMAGE_FREQUENCY = 3.2
local DAMAGE_DAMPING = 0.9
local DAMAGE_PEAK_TRANSPARENCY = 0.12
local RESTART_FALLBACK_TIME = 2.0

local MissionController = {}

local started = false
local failed = false
local restartPending = false
local restartResetToken = 0
local localPlayer: Player? = nil
local previousHealth = 100

local gui: ScreenGui? = nil
local damageGroup: CanvasGroup? = nil
local failedOverlay: Frame? = nil
local restartButton: TextButton? = nil

local healthConnection: RBXScriptConnection? = nil
local characterAddedConnection: RBXScriptConnection? = nil
local missionConnection: RBXScriptConnection? = nil
local heartbeatConnection: RBXScriptConnection? = nil
local cursorOverrideBound = false

local damageSpring: Spring.Spring<number> = Spring.new(1, DAMAGE_FREQUENCY, DAMAGE_DAMPING)

local function enforceFreeCursor(): ()
	UserInputService.MouseIconEnabled = true
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
end

local function setCursorOverride(enabled: boolean): ()
	if enabled then
		if not cursorOverrideBound then
			cursorOverrideBound = true
			RunService:BindToRenderStep(
				CURSOR_RENDER_BIND_NAME,
				Enum.RenderPriority.Camera.Value + 5,
				enforceFreeCursor
			)
		end
		enforceFreeCursor()
	else
		if cursorOverrideBound then
			cursorOverrideBound = false
			RunService:UnbindFromRenderStep(CURSOR_RENDER_BIND_NAME)
		end
	end
end

local function addCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function addStroke(parent: Instance, color: Color3, thickness: number, transparency: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = transparency
	stroke.Parent = parent
	return stroke
end

local function configureText(object: TextLabel | TextButton, maxTextSize: number, minTextSize: number): ()
	object.Font = UiTheme.FONT
	object.TextScaled = true
	if object:IsA("TextLabel") then
		object.BackgroundTransparency = 1
	end
	object.BorderSizePixel = 0

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = maxTextSize
	constraint.MinTextSize = minTextSize
	constraint.Parent = object
end

local function addVignetteBar(
	parent: CanvasGroup,
	barName: string,
	position: UDim2,
	size: UDim2,
	rotation: number,
	edgeTransparency: number,
	innerTransparency: number
): ()
	local bar = Instance.new("Frame")
	bar.Name = barName
	bar.Position = position
	bar.Size = size
	bar.BackgroundColor3 = COLORS.Danger
	bar.BackgroundTransparency = 0
	bar.BorderSizePixel = 0
	bar.Parent = parent

	local gradient = Instance.new("UIGradient")
	gradient.Rotation = rotation
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, edgeTransparency),
		NumberSequenceKeypoint.new(1, innerTransparency),
	})
	gradient.Parent = bar
end

local function buildUi(): ()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "MissionOverlay"
	screenGui.ResetOnSpawn = false
	screenGui.IgnoreGuiInset = true
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.DisplayOrder = 10
	screenGui.Parent = playerGui
	gui = screenGui

	local damage = Instance.new("CanvasGroup")
	damage.Name = "DamageVignette"
	damage.Size = UDim2.fromScale(1, 1)
	damage.BackgroundTransparency = 1
	damage.BorderSizePixel = 0
	damage.GroupTransparency = 1
	damage.Active = false
	damage.ZIndex = 1
	damage.Parent = screenGui
	damageGroup = damage

	local flash = Instance.new("Frame")
	flash.Name = "DamageFlash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = COLORS.Danger
	flash.BackgroundTransparency = 0.55
	flash.BorderSizePixel = 0
	flash.Parent = damage

	addVignetteBar(damage, "VignetteTop", UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.17), 90, 0.15, 1)
	addVignetteBar(damage, "VignetteBottom", UDim2.fromScale(0, 0.83), UDim2.fromScale(1, 0.17), 90, 1, 0.15)
	addVignetteBar(damage, "VignetteLeft", UDim2.fromScale(0, 0), UDim2.fromScale(0.12, 1), 0, 0.15, 1)
	addVignetteBar(damage, "VignetteRight", UDim2.fromScale(0.88, 0), UDim2.fromScale(0.12, 1), 0, 1, 0.15)

	local overlay = Instance.new("Frame")
	overlay.Name = "FailedOverlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundColor3 = COLORS.Background
	overlay.BackgroundTransparency = 0.2
	overlay.BorderSizePixel = 0
	overlay.Visible = false
	overlay.Active = true
	overlay.ZIndex = 20
	overlay.Parent = screenGui
	failedOverlay = overlay

	local panel = Instance.new("Frame")
	panel.Name = "FailedPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromScale(0.42, 0.46)
	panel.BackgroundColor3 = COLORS.Panel
	panel.BackgroundTransparency = 0.05
	panel.BorderSizePixel = 0
	panel.ZIndex = 21
	panel.Parent = overlay
	addCorner(panel, 8)
	addStroke(panel, COLORS.Danger, 2, 0.05)

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.065, 0)
	padding.PaddingRight = UDim.new(0.065, 0)
	padding.PaddingTop = UDim.new(0.07, 0)
	padding.PaddingBottom = UDim.new(0.07, 0)
	padding.Parent = panel

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 10)
	layout.Parent = panel

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.LayoutOrder = 1
	title.Size = UDim2.fromScale(1, 0.22)
	title.Text = "MISSION FAILED"
	title.TextColor3 = COLORS.Danger
	title.TextXAlignment = Enum.TextXAlignment.Center
	title.TextYAlignment = Enum.TextYAlignment.Center
	title.ZIndex = 22
	title.Parent = panel
	configureText(title, 42, 18)

	local subtitle = Instance.new("TextLabel")
	subtitle.Name = "Subtitle"
	subtitle.LayoutOrder = 2
	subtitle.Size = UDim2.fromScale(1, 0.13)
	subtitle.Text = "OPERATIVE DOWN // SECURITY BREACH"
	subtitle.TextColor3 = COLORS.TextSecondary
	subtitle.TextXAlignment = Enum.TextXAlignment.Center
	subtitle.TextYAlignment = Enum.TextYAlignment.Center
	subtitle.ZIndex = 22
	subtitle.Parent = panel
	configureText(subtitle, 16, 8)

	local button = Instance.new("TextButton")
	button.Name = "RestartButton"
	button.LayoutOrder = 3
	button.Size = UDim2.fromScale(1, 0.24)
	button.BackgroundColor3 = COLORS.Background
	button.BackgroundTransparency = 0.05
	button.Text = "RESTART"
	button.TextColor3 = COLORS.TextPrimary
	button.TextXAlignment = Enum.TextXAlignment.Center
	button.TextYAlignment = Enum.TextYAlignment.Center
	button.AutoButtonColor = true
	button.Modal = true
	button.Active = true
	button.ZIndex = 22
	button.Parent = panel
	configureText(button, 28, 12)
	addCorner(button, 6)
	addStroke(button, COLORS.Danger, 2, 0.05)
	restartButton = button

	local hint = Instance.new("TextLabel")
	hint.Name = "Hint"
	hint.LayoutOrder = 4
	hint.Size = UDim2.fromScale(1, 0.1)
	hint.Text = "RESTART RESETS THE TEST ROOM"
	hint.TextColor3 = COLORS.TextSecondary
	hint.TextXAlignment = Enum.TextXAlignment.Center
	hint.TextYAlignment = Enum.TextYAlignment.Center
	hint.ZIndex = 22
	hint.Parent = panel
	configureText(hint, 13, 7)
end

local function resetRestartButton(): ()
	local button = restartButton
	if button == nil or button.Parent == nil then
		return
	end
	button.Active = true
	button.Text = "RESTART"
	button.TextColor3 = COLORS.TextPrimary
end

local function setFailed(newFailed: boolean): ()
	if failed == newFailed then
		return
	end
	failed = newFailed

	local overlay = failedOverlay
	if overlay ~= nil and overlay.Parent ~= nil then
		overlay.Visible = failed
	end

	local player = localPlayer
	local camera = Workspace.CurrentCamera
	if player ~= nil then
		if camera ~= nil then
			camera.CameraType = Enum.CameraType.Custom
		end
		if failed then
			TabletController.setTabletRaised(false)
			WeaponFeedbackController.reset()
			player.CameraMode = Enum.CameraMode.Classic
			setCursorOverride(true)
		else
			setCursorOverride(false)
			player.CameraMode = Enum.CameraMode.LockFirstPerson
			UserInputService.MouseIconEnabled = false
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		end
	end

	if not failed then
		restartResetToken += 1
		restartPending = false
	end
	resetRestartButton()
end

local function attemptRestart(): ()
	if not started or not failed or restartPending then
		return
	end
	restartPending = true
	local button = restartButton
	if button ~= nil and button.Parent ~= nil then
		button.Active = false
		button.Text = "RESTARTING..."
		button.TextColor3 = COLORS.TextSecondary
	end

	Remotes.sendRequestRestart()

	restartResetToken += 1
	local token = restartResetToken
	task.delay(RESTART_FALLBACK_TIME, function()
		if started and token == restartResetToken and restartPending then
			restartPending = false
			resetRestartButton()
		end
	end)
end

local function triggerDamageFlash(): ()
	damageSpring:SnapTo(DAMAGE_PEAK_TRANSPARENCY)
	damageSpring.Target = 1
end

local function onCharacter(character: Model): ()
	if healthConnection ~= nil then
		healthConnection:Disconnect()
		healthConnection = nil
	end

	WeaponFeedbackController.reset()

	local humanoidInstance = character:FindFirstChildOfClass("Humanoid")
	if humanoidInstance == nil then
		previousHealth = 100
		return
	end
	local humanoid = humanoidInstance :: Humanoid
	previousHealth = humanoid.Health

	healthConnection = humanoid.HealthChanged:Connect(function(newHealth: number)
		if newHealth < (previousHealth - 0.05) and previousHealth > 0 then
			triggerDamageFlash()
		end
		previousHealth = newHealth
	end)
end

function MissionController.isFailed(): boolean
	return failed
end

function MissionController.start(): ()
	if started then
		return
	end

	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	localPlayer = player
	started = true

	buildUi()

	damageSpring:SnapTo(1)
	damageSpring.Target = 1
	local damage = damageGroup
	if damage ~= nil then
		damage.GroupTransparency = 1
	end

	local button = restartButton
	if button ~= nil then
		button.Activated:Connect(attemptRestart)
	end

	missionConnection = Remotes.getMissionStateChanged().OnClientEvent:Connect(function(event: unknown)
		if typeof(event) ~= "table" then
			return
		end
		local state = (event :: any).state
		if state == "Failed" then
			setFailed(true)
		elseif state == "Active" then
			setFailed(false)
		end
	end)

	if player.Character ~= nil then
		onCharacter(player.Character)
	end
	characterAddedConnection = player.CharacterAdded:Connect(onCharacter)

	heartbeatConnection = RunService.Heartbeat:Connect(function(deltaTime: number)
		damageSpring:Step(math.clamp(deltaTime, 0, 0.1))
		local group = damageGroup
		if group ~= nil and group.Parent ~= nil then
			group.GroupTransparency = math.clamp(damageSpring.Value, 0, 1)
		end
	end)
end

function MissionController.stop(): ()
	if not started then
		return
	end

	started = false

	if healthConnection ~= nil then
		healthConnection:Disconnect()
		healthConnection = nil
	end
	if characterAddedConnection ~= nil then
		characterAddedConnection:Disconnect()
		characterAddedConnection = nil
	end
	if missionConnection ~= nil then
		missionConnection:Disconnect()
		missionConnection = nil
	end
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	setCursorOverride(false)

	if gui ~= nil then
		gui:Destroy()
		gui = nil
	end
	damageGroup = nil
	failedOverlay = nil
	restartButton = nil
	failed = false
	restartPending = false
	local player = localPlayer
	if player ~= nil then
		player.CameraMode = Enum.CameraMode.LockFirstPerson
	end
	localPlayer = nil
end

return MissionController
