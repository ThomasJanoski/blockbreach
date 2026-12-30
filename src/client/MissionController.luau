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

local SoundHelper = require(script.Parent.SoundHelper)
local TabletController = require(script.Parent.TabletController)
local WeaponFeedbackController = require(script.Parent.WeaponFeedbackController)

type OverlayMode = "None" | "Failed" | "Complete"

local COLORS = UiTheme.COLORS
local CURSOR_RENDER_BIND_NAME = "BlockBreachMissionCursor"
local COMPLETE_RENDER_BIND_NAME = "BlockBreachMissionCompleteAnim"
local RESTART_FALLBACK_TIME = 2.0

local PAYOUT_COUNT_DURATION = 1.15
local SEAL_FADE_TIME = 0.18
local SEAL_SPRING_FREQUENCY = 7.5
local SEAL_SPRING_DAMPING = 0.55
local SEAL_START_SCALE = 0.35

local MissionController = {}

local started = false
local overlayMode: OverlayMode = "None"
local restartPending = false
local restartResetToken = 0
local localPlayer: Player? = nil

local gui: ScreenGui? = nil
local failedOverlay: Frame? = nil
local restartButton: TextButton? = nil
local completeOverlay: Frame? = nil
local playAgainButton: TextButton? = nil
local completeLootValue: TextLabel? = nil
local completeTimeValue: TextLabel? = nil
local completeStealthValue: TextLabel? = nil
local completePayoutValue: TextLabel? = nil
local stealthSeal: CanvasGroup? = nil
local stealthSealLabel: TextLabel? = nil
local stealthSealStroke: UIStroke? = nil
local stealthSealScale: UIScale? = nil
local completeResult: Types.MissionResult? = nil
local payoutAnimStartedAt = 0
local payoutAnimActive = false
local sealFadeStartedAt = 0
local completeAnimBound = false

local sealScaleSpring: Spring.Spring<number> = Spring.new(1, SEAL_SPRING_FREQUENCY, SEAL_SPRING_DAMPING)

local characterAddedConnection: RBXScriptConnection? = nil
local missionConnection: RBXScriptConnection? = nil
local cursorOverrideBound = false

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

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function formatMoney(value: number): string
	local reversed = tostring(math.max(0, math.floor(value))):reverse()
	local grouped = reversed:gsub("(%d%d%d)", "%1,")
	local result = grouped:reverse()
	if result:sub(1, 1) == "," then
		result = result:sub(2)
	end
	return "$" .. result
end

local function formatDuration(seconds: number): string
	local total = math.max(0, math.floor(seconds))
	local minutes = math.floor(total / 60)
	local remainingSeconds = total % 60
	return string.format("%02d:%02d", minutes, remainingSeconds)
end

local function readMissionResult(raw: unknown): Types.MissionResult?
	if typeof(raw) ~= "table" then
		return nil
	end
	local data = raw :: any
	if
		typeof(data.lootTotal) ~= "number"
		or typeof(data.elapsedTime) ~= "number"
		or typeof(data.fullStealth) ~= "boolean"
		or typeof(data.stealthBonusRate) ~= "number"
		or typeof(data.stealthBonus) ~= "number"
		or typeof(data.totalPayout) ~= "number"
		or typeof(data.goalValue) ~= "number"
	then
		return nil
	end
	if
		not isFiniteNumber(data.lootTotal)
		or not isFiniteNumber(data.elapsedTime)
		or not isFiniteNumber(data.stealthBonusRate)
		or not isFiniteNumber(data.stealthBonus)
		or not isFiniteNumber(data.totalPayout)
		or not isFiniteNumber(data.goalValue)
	then
		return nil
	end
	return {
		lootTotal = math.max(0, data.lootTotal),
		elapsedTime = math.max(0, data.elapsedTime),
		fullStealth = data.fullStealth,
		stealthBonusRate = math.max(0, data.stealthBonusRate),
		stealthBonus = math.max(0, data.stealthBonus),
		totalPayout = math.max(0, data.totalPayout),
		goalValue = math.max(0, data.goalValue),
	}
end

local function createStatRow(parent: Instance, order: number, labelText: string): (TextLabel, TextLabel, Frame)
	local row = Instance.new("Frame")
	row.Name = labelText .. "Row"
	row.LayoutOrder = order
	row.Size = UDim2.fromScale(1, 0.2)
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.Parent = parent

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Position = UDim2.fromScale(0, 0)
	label.Size = UDim2.fromScale(0.38, 1)
	label.Text = labelText
	label.TextColor3 = COLORS.TextSecondary
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = row
	configureText(label, 16, 8)

	local value = Instance.new("TextLabel")
	value.Name = "Value"
	value.Position = UDim2.fromScale(0.4, 0)
	value.Size = UDim2.fromScale(0.6, 1)
	value.Text = "--"
	value.TextColor3 = COLORS.TextPrimary
	value.TextXAlignment = Enum.TextXAlignment.Right
	value.TextYAlignment = Enum.TextYAlignment.Center
	value.Parent = row
	configureText(value, 18, 8)

	return label, value, row
end

local function buildCompletePanel(overlay: Frame): ()
	local panel = Instance.new("Frame")
	panel.Name = "CompletePanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromScale(0.46, 0.64)
	panel.BackgroundColor3 = COLORS.Panel
	panel.BackgroundTransparency = 0.05
	panel.BorderSizePixel = 0
	panel.ZIndex = 21
	panel.Parent = overlay
	addCorner(panel, 8)
	addStroke(panel, COLORS.Safe, 2, 0.05)

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.06, 0)
	padding.PaddingRight = UDim.new(0.06, 0)
	padding.PaddingTop = UDim.new(0.055, 0)
	padding.PaddingBottom = UDim.new(0.055, 0)
	padding.Parent = panel

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = panel

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.LayoutOrder = 1
	title.Size = UDim2.fromScale(1, 0.13)
	title.Text = "MISSION COMPLETE"
	title.TextColor3 = COLORS.Safe
	title.TextXAlignment = Enum.TextXAlignment.Center
	title.TextYAlignment = Enum.TextYAlignment.Center
	title.ZIndex = 22
	title.Parent = panel
	configureText(title, 42, 18)

	local subtitle = Instance.new("TextLabel")
	subtitle.Name = "Subtitle"
	subtitle.LayoutOrder = 2
	subtitle.Size = UDim2.fromScale(1, 0.055)
	subtitle.Text = "EXTRACTION CONFIRMED // OPERATIVE SAFE"
	subtitle.TextColor3 = COLORS.TextSecondary
	subtitle.TextXAlignment = Enum.TextXAlignment.Center
	subtitle.TextYAlignment = Enum.TextYAlignment.Center
	subtitle.ZIndex = 22
	subtitle.Parent = panel
	configureText(subtitle, 16, 8)

	local stats = Instance.new("Frame")
	stats.Name = "Stats"
	stats.LayoutOrder = 3
	stats.Size = UDim2.fromScale(1, 0.38)
	stats.BackgroundColor3 = COLORS.Background
	stats.BackgroundTransparency = 0.1
	stats.BorderSizePixel = 0
	stats.ZIndex = 22
	stats.Parent = panel
	addCorner(stats, 6)
	addStroke(stats, COLORS.Border, 1.5, 0.1)

	local statsPadding = Instance.new("UIPadding")
	statsPadding.PaddingLeft = UDim.new(0.045, 0)
	statsPadding.PaddingRight = UDim.new(0.045, 0)
	statsPadding.PaddingTop = UDim.new(0.07, 0)
	statsPadding.PaddingBottom = UDim.new(0.06, 0)
	statsPadding.Parent = stats

	local statsLayout = Instance.new("UIListLayout")
	statsLayout.FillDirection = Enum.FillDirection.Vertical
	statsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	statsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	statsLayout.Padding = UDim.new(0, 4)
	statsLayout.Parent = stats

	local _, lootValue = createStatRow(stats, 1, "LOOT TOTAL")
	local _, timeValue = createStatRow(stats, 2, "TIME")
	local _, stealthValue, stealthRow = createStatRow(stats, 3, "STEALTH")
	local _, payoutValue = createStatRow(stats, 4, "TOTAL PAYOUT")
	completeLootValue = lootValue
	completeTimeValue = timeValue
	completeStealthValue = stealthValue
	completePayoutValue = payoutValue
	stealthValue.Visible = false

	local seal = Instance.new("CanvasGroup")
	seal.Name = "StealthSeal"
	seal.AnchorPoint = Vector2.new(1, 0.5)
	seal.Position = UDim2.fromScale(1, 0.5)
	seal.Size = UDim2.fromScale(0.59, 0.82)
	seal.BackgroundColor3 = COLORS.Background
	seal.BackgroundTransparency = 0.08
	seal.BorderSizePixel = 0
	seal.ZIndex = 23
	seal.Visible = false
	seal.Parent = stealthRow
	addCorner(seal, 4)
	local sealStroke = addStroke(seal, COLORS.Safe, 1.5, 0.05)
	local sealLabel = Instance.new("TextLabel")
	sealLabel.Name = "SealLabel"
	sealLabel.Size = UDim2.fromScale(1, 1)
	sealLabel.Text = "FULL STEALTH"
	sealLabel.TextColor3 = COLORS.Safe
	sealLabel.TextXAlignment = Enum.TextXAlignment.Center
	sealLabel.TextYAlignment = Enum.TextYAlignment.Center
	sealLabel.ZIndex = 24
	sealLabel.Parent = seal
	configureText(sealLabel, 14, 7)
	local sealScale = Instance.new("UIScale")
	sealScale.Scale = 1
	sealScale.Parent = seal

	stealthSeal = seal
	stealthSealLabel = sealLabel
	stealthSealStroke = sealStroke
	stealthSealScale = sealScale

	local button = Instance.new("TextButton")
	button.Name = "PlayAgainButton"
	button.LayoutOrder = 4
	button.Size = UDim2.fromScale(1, 0.13)
	button.BackgroundColor3 = COLORS.Background
	button.BackgroundTransparency = 0.05
	button.Text = "PLAY AGAIN"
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
	addStroke(button, COLORS.Safe, 2, 0.05)
	playAgainButton = button

	local hint = Instance.new("TextLabel")
	hint.Name = "Hint"
	hint.LayoutOrder = 5
	hint.Size = UDim2.fromScale(1, 0.055)
	hint.Text = "FULL RESET // LOOT AND SECURITY RESTORED"
	hint.TextColor3 = COLORS.TextSecondary
	hint.TextXAlignment = Enum.TextXAlignment.Center
	hint.TextYAlignment = Enum.TextYAlignment.Center
	hint.ZIndex = 22
	hint.Parent = panel
	configureText(hint, 13, 7)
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

	local completed = Instance.new("Frame")
	completed.Name = "CompleteOverlay"
	completed.Size = UDim2.fromScale(1, 1)
	completed.BackgroundColor3 = COLORS.Background
	completed.BackgroundTransparency = 0.2
	completed.BorderSizePixel = 0
	completed.Visible = false
	completed.Active = true
	completed.ZIndex = 20
	completed.Parent = screenGui
	completeOverlay = completed

	buildCompletePanel(completed)
end

local function getActiveRestartButton(): TextButton?
	if overlayMode == "Complete" then
		return playAgainButton
	elseif overlayMode == "Failed" then
		return restartButton
	end
	return nil
end

local function resetRestartButtons(): ()
	local failedButton = restartButton
	if failedButton ~= nil and failedButton.Parent ~= nil then
		failedButton.Active = true
		failedButton.Text = "RESTART"
		failedButton.TextColor3 = COLORS.TextPrimary
	end
	local completeButton = playAgainButton
	if completeButton ~= nil and completeButton.Parent ~= nil then
		completeButton.Active = true
		completeButton.Text = "PLAY AGAIN"
		completeButton.TextColor3 = COLORS.TextPrimary
	end
end

local function stopCompleteAnimation(): ()
	payoutAnimActive = false
	if completeAnimBound then
		completeAnimBound = false
		RunService:UnbindFromRenderStep(COMPLETE_RENDER_BIND_NAME)
	end
end

local function onCompleteRenderStep(deltaTime: number): ()
	if not started or overlayMode ~= "Complete" then
		return
	end
	local result = completeResult
	if result == nil then
		return
	end
	local dt = math.clamp(deltaTime, 0, 0.1)
	local now = os.clock()

	sealScaleSpring.Target = 1
	sealScaleSpring:Step(dt)
	local seal = stealthSeal
	if seal ~= nil and seal.Parent ~= nil then
		local scale = stealthSealScale
		if scale ~= nil then
			scale.Scale = math.max(0.05, sealScaleSpring.Value)
		end
		local fade = math.clamp((now - sealFadeStartedAt) / SEAL_FADE_TIME, 0, 1)
		seal.GroupTransparency = 1 - fade
	end

	local payoutLabel = completePayoutValue
	if payoutLabel ~= nil and payoutLabel.Parent ~= nil and payoutAnimActive then
		local progress = math.clamp((now - payoutAnimStartedAt) / PAYOUT_COUNT_DURATION, 0, 1)
		local eased = 1 - (1 - progress) * (1 - progress) * (1 - progress)
		if progress >= 1 then
			payoutAnimActive = false
			payoutLabel.Text = formatMoney(result.totalPayout)
			payoutLabel.TextColor3 = COLORS.Safe
		else
			payoutLabel.Text = formatMoney(result.totalPayout * eased)
			payoutLabel.TextColor3 = COLORS.TextPrimary:Lerp(COLORS.Safe, progress)
		end
	end
end

local function ensureCompleteAnimationBinding(): ()
	if completeAnimBound then
		return
	end
	completeAnimBound = true
	RunService:BindToRenderStep(
		COMPLETE_RENDER_BIND_NAME,
		Enum.RenderPriority.Camera.Value + 5,
		onCompleteRenderStep
	)
end

local function applySealStatic(result: Types.MissionResult): ()
	local seal = stealthSeal
	local sealLabel = stealthSealLabel
	local sealStroke = stealthSealStroke
	local scale = stealthSealScale
	if seal == nil or sealLabel == nil or sealStroke == nil then
		return
	end
	if result.fullStealth then
		sealLabel.Text = "FULL STEALTH +" .. formatMoney(result.stealthBonus)
		sealLabel.TextColor3 = COLORS.Safe
		sealStroke.Color = COLORS.Safe
	else
		sealLabel.Text = "LOUD // NO BONUS"
		sealLabel.TextColor3 = COLORS.Danger
		sealStroke.Color = COLORS.Danger
	end
	seal.Visible = true
	seal.GroupTransparency = 0
	if scale ~= nil then
		scale.Scale = 1
	end
end

local function updateCompleteSummary(result: Types.MissionResult): ()
	completeResult = result
	if completeLootValue ~= nil then
		completeLootValue.Text = formatMoney(result.lootTotal)
		completeLootValue.TextColor3 = COLORS.TextPrimary
	end
	if completeTimeValue ~= nil then
		completeTimeValue.Text = formatDuration(result.elapsedTime)
		completeTimeValue.TextColor3 = COLORS.TextPrimary
	end
	applySealStatic(result)
	sealScaleSpring:SnapTo(1)
	if completePayoutValue ~= nil then
		completePayoutValue.Text = formatMoney(result.totalPayout)
		completePayoutValue.TextColor3 = COLORS.Safe
	end
	payoutAnimActive = false
end

local function startCompleteReveal(result: Types.MissionResult): ()
	local now = os.clock()
	completeResult = result
	if completeLootValue ~= nil then
		completeLootValue.Text = formatMoney(result.lootTotal)
		completeLootValue.TextColor3 = COLORS.TextPrimary
	end
	if completeTimeValue ~= nil then
		completeTimeValue.Text = formatDuration(result.elapsedTime)
		completeTimeValue.TextColor3 = COLORS.TextPrimary
	end

	local seal = stealthSeal
	local sealLabel = stealthSealLabel
	local sealStroke = stealthSealStroke
	local scale = stealthSealScale
	if seal ~= nil and sealLabel ~= nil and sealStroke ~= nil then
		if result.fullStealth then
			sealLabel.Text = "FULL STEALTH +" .. formatMoney(result.stealthBonus)
			sealLabel.TextColor3 = COLORS.Safe
			sealStroke.Color = COLORS.Safe
		else
			sealLabel.Text = "LOUD // NO BONUS"
			sealLabel.TextColor3 = COLORS.Danger
			sealStroke.Color = COLORS.Danger
		end
		seal.Visible = true
		seal.GroupTransparency = 1
		if scale ~= nil then
			scale.Scale = SEAL_START_SCALE
		end
		sealScaleSpring:SnapTo(SEAL_START_SCALE)
		sealScaleSpring.Target = 1
		sealFadeStartedAt = now
	end

	if completePayoutValue ~= nil then
		completePayoutValue.Text = "$0"
		completePayoutValue.TextColor3 = COLORS.TextPrimary
	end
	payoutAnimStartedAt = now
	payoutAnimActive = true
	ensureCompleteAnimationBinding()
end

local function setOverlayMode(newMode: OverlayMode, result: Types.MissionResult?): ()
	if overlayMode == newMode then
		if newMode == "Complete" and result ~= nil then
			updateCompleteSummary(result)
		end
		return
	end

	overlayMode = newMode
	if newMode ~= "Complete" then
		stopCompleteAnimation()
	end

	local failed = failedOverlay
	if failed ~= nil and failed.Parent ~= nil then
		failed.Visible = overlayMode == "Failed"
	end
	local completed = completeOverlay
	if completed ~= nil and completed.Parent ~= nil then
		completed.Visible = overlayMode == "Complete"
	end
	if newMode == "Complete" and result ~= nil then
		startCompleteReveal(result)
	end

	local player = localPlayer
	local camera = Workspace.CurrentCamera
	if player ~= nil then
		if camera ~= nil then
			camera.CameraType = Enum.CameraType.Custom
		end
		if overlayMode ~= "None" then
			TabletController.setTabletRaised(false)
			TabletController.setInputLocked(true)
			WeaponFeedbackController.reset()
			player.CameraMode = Enum.CameraMode.Classic
			setCursorOverride(true)
		else
			TabletController.setInputLocked(false)
			setCursorOverride(false)
			player.CameraMode = Enum.CameraMode.LockFirstPerson
			UserInputService.MouseIconEnabled = false
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		end
	end

	if overlayMode == "None" then
		restartResetToken += 1
		restartPending = false
	end
	resetRestartButtons()
end

local function attemptRestart(): ()
	if not started or overlayMode == "None" or restartPending then
		return
	end
	restartPending = true
	local button = getActiveRestartButton()
	if button ~= nil and button.Parent ~= nil then
		button.Active = false
		button.Text = if overlayMode == "Complete" then "RESETTING..." else "RESTARTING..."
		button.TextColor3 = COLORS.TextSecondary
	end

	Remotes.sendRequestRestart()

	restartResetToken += 1
	local token = restartResetToken
	task.delay(RESTART_FALLBACK_TIME, function()
		if started and token == restartResetToken and restartPending then
			restartPending = false
			resetRestartButtons()
		end
	end)
end

local function onCharacter(_character: Model): ()
	WeaponFeedbackController.reset()
end

function MissionController.isFailed(): boolean
	return overlayMode == "Failed"
end

function MissionController.isEnded(): boolean
	return overlayMode ~= "None"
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
	overlayMode = "None"
	restartPending = false

	buildUi()

	local button = restartButton
	if button ~= nil then
		button.Activated:Connect(attemptRestart)
	end
	local playButton = playAgainButton
	if playButton ~= nil then
		playButton.Activated:Connect(attemptRestart)
	end

	missionConnection = Remotes.getMissionStateChanged().OnClientEvent:Connect(function(event: unknown)
		if typeof(event) ~= "table" then
			return
		end
		local data = event :: any
		local state = data.state
		if state == "Failed" then
			setOverlayMode("Failed", nil)
		elseif state == "Completed" then
			local result = readMissionResult(data.result)
			if result ~= nil then
				SoundHelper.play("Extraction", { volume = 0.75 })
				setOverlayMode("Complete", result)
			end
		elseif state == "Active" then
			setOverlayMode("None", nil)
		end
	end)

	if player.Character ~= nil then
		onCharacter(player.Character)
	end
	characterAddedConnection = player.CharacterAdded:Connect(onCharacter)
end

function MissionController.stop(): ()
	if not started then
		return
	end

	started = false

	if characterAddedConnection ~= nil then
		characterAddedConnection:Disconnect()
		characterAddedConnection = nil
	end
	if missionConnection ~= nil then
		missionConnection:Disconnect()
		missionConnection = nil
	end
	setCursorOverride(false)
	TabletController.setInputLocked(false)
	stopCompleteAnimation()

	if gui ~= nil then
		gui:Destroy()
		gui = nil
	end
	failedOverlay = nil
	restartButton = nil
	completeOverlay = nil
	playAgainButton = nil
	completeLootValue = nil
	completeTimeValue = nil
	completeStealthValue = nil
	completePayoutValue = nil
	stealthSeal = nil
	stealthSealLabel = nil
	stealthSealStroke = nil
	stealthSealScale = nil
	completeResult = nil
	payoutAnimActive = false
	sealFadeStartedAt = 0
	sealScaleSpring:SnapTo(1)
	overlayMode = "None"
	restartPending = false
	local player = localPlayer
	if player ~= nil then
		player.CameraMode = Enum.CameraMode.LockFirstPerson
	end
	localPlayer = nil
end

return MissionController
