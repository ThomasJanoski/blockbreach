--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LootConfig = require(Shared.LootConfig)
local Remotes = require(Shared.Remotes)
local SecurityConfig = require(Shared.SecurityConfig)
local UiTheme = require(Shared.UiTheme)

local InputController = require(script.Parent.InputController)
local LootController = require(script.Parent.LootController)
local MissionController = require(script.Parent.MissionController)
local TabletController = require(script.Parent.TabletController)
local TakedownController = require(script.Parent.TakedownController)

type CandidateKind = "Breaker" | "Extract" | "Deposit" | "Pickup" | "Takedown"
type Candidate = {
	kind: CandidateKind,
	pickup: LootController.PickupCandidate?,
	guardId: string?,
}

local COLORS = UiTheme.COLORS
local SCAN_INTERVAL = 0.1
local DROP_CLIENT_COOLDOWN = 0.25

local InteractionController = {}

local started = false
local localPlayer: Player? = nil
local currentCandidate: Candidate? = nil
local scanAccumulator = 0
local activeBreakerPrompts: { [ProximityPrompt]: boolean } = {}
local localActionCooldownUntil = 0
local localDropCooldownUntil = 0

local holdActive = false
local holdSent = false
local holdStartedAt = 0
local holdProgress = 0

local screenGui: ScreenGui? = nil
local promptPanel: Frame? = nil
local promptStroke: UIStroke? = nil
local keycap: Frame? = nil
local keycapStroke: UIStroke? = nil
local keyLabel: TextLabel? = nil
local actionLabel: TextLabel? = nil
local holdBarTrack: Frame? = nil
local holdBarFill: Frame? = nil

local heartbeatConnection: RBXScriptConnection? = nil
local interactPressedConnection: RBXScriptConnection? = nil
local interactReleasedConnection: RBXScriptConnection? = nil
local dropPressedConnection: RBXScriptConnection? = nil
local promptShownConnection: RBXScriptConnection? = nil
local promptHiddenConnection: RBXScriptConnection? = nil

local function formatMoney(value: number): string
	local reversed = tostring(math.max(0, math.floor(value))):reverse()
	local grouped = reversed:gsub("(%d%d%d)", "%1,")
	local result = grouped:reverse()
	if result:sub(1, 1) == "," then
		result = result:sub(2)
	end
	return "$" .. result
end

local function formatWeight(value: number): string
	return string.format("%.0fKG", value)
end

local function configureText(label: TextLabel, maxTextSize: number, minTextSize: number): ()
	label.Font = UiTheme.FONT
	label.TextScaled = true
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = maxTextSize
	constraint.MinTextSize = minTextSize
	constraint.Parent = label
end

local function addCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function buildUi(): ()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "InteractionHud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 4
	gui.Parent = playerGui
	screenGui = gui

	local panel = Instance.new("Frame")
	panel.Name = "InteractionPrompt"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.63)
	panel.Size = UDim2.fromScale(0.4, 0.058)
	panel.BackgroundColor3 = COLORS.Background
	panel.BackgroundTransparency = UiTheme.BACKGROUND_TRANSPARENCY
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = gui
	promptPanel = panel
	addCorner(panel, 6)

	local stroke = Instance.new("UIStroke")
	stroke.Color = COLORS.Safe
	stroke.Thickness = 1.5
	stroke.Transparency = 0.1
	stroke.Parent = panel
	promptStroke = stroke

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.035, 0)
	padding.PaddingRight = UDim.new(0.035, 0)
	padding.PaddingTop = UDim.new(0.13, 0)
	padding.PaddingBottom = UDim.new(0.13, 0)
	padding.Parent = panel

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 10)
	layout.Parent = panel

	local keycapFrame = Instance.new("Frame")
	keycapFrame.Name = "Keycap"
	keycapFrame.LayoutOrder = 1
	keycapFrame.Size = UDim2.fromScale(0.065, 0.78)
	keycapFrame.BackgroundColor3 = COLORS.Panel
	keycapFrame.BackgroundTransparency = 0.05
	keycapFrame.BorderSizePixel = 0
	keycapFrame.Parent = panel
	keycap = keycapFrame
	addCorner(keycapFrame, 4)

	local keyStroke = Instance.new("UIStroke")
	keyStroke.Color = COLORS.Safe
	keyStroke.Thickness = 1.5
	keyStroke.Transparency = 0.05
	keyStroke.Parent = keycapFrame
	keycapStroke = keyStroke

	local keyAspect = Instance.new("UIAspectRatioConstraint")
	keyAspect.AspectRatio = 1
	keyAspect.Parent = keycapFrame

	local keyText = Instance.new("TextLabel")
	keyText.Name = "KeyLabel"
	keyText.Size = UDim2.fromScale(1, 1)
	keyText.Text = "F"
	keyText.TextColor3 = COLORS.Safe
	keyText.TextXAlignment = Enum.TextXAlignment.Center
	keyText.TextYAlignment = Enum.TextYAlignment.Center
	keyText.Parent = keycapFrame
	configureText(keyText, 18, 9)
	keyLabel = keyText

	local label = Instance.new("TextLabel")
	label.Name = "ActionLabel"
	label.LayoutOrder = 2
	label.Size = UDim2.fromScale(0.9, 0.78)
	label.Text = ""
	label.TextColor3 = COLORS.Safe
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = panel
	configureText(label, 18, 8)
	actionLabel = label

	local barTrack = Instance.new("Frame")
	barTrack.Name = "HoldBarTrack"
	barTrack.AnchorPoint = Vector2.new(0.5, 0)
	barTrack.Position = UDim2.fromScale(0.5, 0.665)
	barTrack.Size = UDim2.fromScale(0.4, 0.007)
	barTrack.BackgroundColor3 = COLORS.Panel
	barTrack.BorderSizePixel = 0
	barTrack.Visible = false
	barTrack.Parent = gui
	holdBarTrack = barTrack
	addCorner(barTrack, 3)

	local barFill = Instance.new("Frame")
	barFill.Name = "HoldBarFill"
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = COLORS.Safe
	barFill.BorderSizePixel = 0
	barFill.Parent = barTrack
	holdBarFill = barFill
	addCorner(barFill, 3)
end

local function isPowerBreakerPrompt(prompt: ProximityPrompt): boolean
	local current: Instance? = prompt
	while current ~= nil and current ~= game do
		if CollectionService:HasTag(current, SecurityConfig.TAGS.POWER_BREAKER) then
			return true
		end
		current = current.Parent
	end
	return false
end

local function hasActiveBreakerPrompt(): boolean
	local stale: { ProximityPrompt } = {}
	for prompt in pairs(activeBreakerPrompts) do
		if prompt.Parent == nil or not prompt.Enabled then
			table.insert(stale, prompt)
		end
	end
	for _, prompt in ipairs(stale) do
		activeBreakerPrompts[prompt] = nil
	end
	return next(activeBreakerPrompts) ~= nil
end

local function onPromptShown(prompt: ProximityPrompt, _inputType: any): ()
	if isPowerBreakerPrompt(prompt) then
		activeBreakerPrompts[prompt] = true
	end
end

local function onPromptHidden(prompt: ProximityPrompt): ()
	activeBreakerPrompts[prompt] = nil
end

local function isBlocked(): boolean
	return MissionController.isEnded() or TabletController.isRaised()
end

local function cancelHold(): ()
	holdActive = false
	holdSent = false
	holdProgress = 0
	local track = holdBarTrack
	if track ~= nil and track.Parent ~= nil then
		track.Visible = false
	end
end

local function selectCandidate(player: Player): Candidate?
	if isBlocked() then
		return nil
	end
	if hasActiveBreakerPrompt() then
		return { kind = "Breaker", pickup = nil, guardId = nil }
	end

	local snapshot = LootController.getSnapshot()
	if snapshot.inExtractionZone and snapshot.canExtract then
		return { kind = "Extract", pickup = nil, guardId = nil }
	end
	if snapshot.inExtractionZone and snapshot.canDeposit then
		return { kind = "Deposit", pickup = nil, guardId = nil }
	end

	local pickup = LootController.findPickupCandidate(player)
	if pickup ~= nil then
		return { kind = "Pickup", pickup = pickup, guardId = nil }
	end

	local guardId = TakedownController.findCandidate(player)
	if guardId ~= nil then
		return { kind = "Takedown", pickup = nil, guardId = guardId }
	end
	return nil
end

local function applyAccent(color: Color3): ()
	if promptStroke ~= nil then
		promptStroke.Color = color
	end
	if keycapStroke ~= nil then
		keycapStroke.Color = color
	end
	if keyLabel ~= nil then
		keyLabel.TextColor3 = color
	end
	if actionLabel ~= nil then
		actionLabel.TextColor3 = color
	end
	if holdBarFill ~= nil then
		holdBarFill.BackgroundColor3 = color
	end
end

local function renderPrompt(): ()
	local panel = promptPanel
	local label = actionLabel
	local key = keyLabel
	local track = holdBarTrack
	if panel == nil or label == nil or key == nil then
		return
	end

	local candidate = currentCandidate
	if candidate == nil or candidate.kind == "Breaker" or isBlocked() then
		panel.Visible = false
		if track ~= nil then
			track.Visible = false
		end
		return
	end

	local accent = COLORS.Safe
	key.Text = "F"
	if candidate.kind == "Extract" then
		local awaitingRelease = not holdActive and InputController.isDown("Interact")
		if holdActive then
			label.Text = "HOLD F  //  EXTRACTING..."
		elseif awaitingRelease then
			label.Text = "RELEASE F  //  THEN HOLD TO EXTRACT"
		else
			label.Text = "HOLD F  //  EXTRACT LOOT"
		end
		if track ~= nil then
			track.Visible = holdActive
		end
	elseif candidate.kind == "Deposit" then
		label.Text = "TAP F  //  DEPOSIT " .. formatMoney(LootController.getSnapshot().carriedValue)
		if track ~= nil then
			track.Visible = false
		end
	elseif candidate.kind == "Pickup" then
		local pickup = candidate.pickup
		if pickup ~= nil then
			if pickup.affordable then
				label.Text = string.format(
					"TAKE %s  //  %s  //  %s",
					string.upper(pickup.lootName),
					formatWeight(pickup.lootWeight),
					formatMoney(pickup.lootValue)
				)
			else
				accent = COLORS.Danger
				label.Text = string.format(
					"TOO HEAVY  //  %s  //  G: DROP ITEM",
					string.upper(pickup.lootName)
				)
			end
		end
		if track ~= nil then
			track.Visible = false
		end
	elseif candidate.kind == "Takedown" then
		label.Text = "SILENT TAKEDOWN"
		if track ~= nil then
			track.Visible = false
		end
	end

	applyAccent(accent)
	panel.Visible = true
end

local function updateHold(player: Player): ()
	if not holdActive then
		return
	end
	if isBlocked() or not InputController.isDown("Interact") then
		cancelHold()
		renderPrompt()
		return
	end

	local fresh = selectCandidate(player)
	if fresh == nil or fresh.kind ~= "Extract" then
		cancelHold()
		currentCandidate = fresh
		renderPrompt()
		return
	end

	local now = os.clock()
	holdProgress = math.clamp((now - holdStartedAt) / LootConfig.INTERACTION.EXTRACT_HOLD_TIME, 0, 1)
	local fill = holdBarFill
	if fill ~= nil and fill.Parent ~= nil then
		fill.Size = UDim2.fromScale(holdProgress, 1)
	end
	if not holdSent and holdProgress >= 1 then
		holdSent = true
		Remotes.sendRequestExtract()
	end
end

local function onInteractPressed(): ()
	if not started or isBlocked() then
		return
	end
	local player = localPlayer
	if player == nil then
		return
	end
	local now = os.clock()
	if now < localActionCooldownUntil then
		return
	end

	local candidate = selectCandidate(player)
	currentCandidate = candidate
	if candidate == nil or candidate.kind == "Breaker" then
		renderPrompt()
		return
	end

	if candidate.kind == "Extract" then
		-- A new press is required every time; a held F after depositing never starts a hold.
		holdActive = true
		holdSent = false
		holdProgress = 0
		holdStartedAt = os.clock()
		renderPrompt()
	elseif candidate.kind == "Deposit" then
		localActionCooldownUntil = now + 0.2
		Remotes.sendRequestDepositLoot()
		renderPrompt()
	elseif candidate.kind == "Pickup" then
		local pickup = candidate.pickup
		if pickup ~= nil and pickup.affordable then
			localActionCooldownUntil = now + 0.15
			Remotes.sendRequestPickupLoot(pickup.lootId)
		end
		renderPrompt()
	elseif candidate.kind == "Takedown" then
		local guardId = candidate.guardId
		if guardId ~= nil then
			localActionCooldownUntil = now + 0.15
			TakedownController.requestTakedown(guardId)
		end
		renderPrompt()
	end
end

local function onInteractReleased(): ()
	if holdActive then
		cancelHold()
		renderPrompt()
	end
end

local function onDropPressed(): ()
	if not started or isBlocked() then
		return
	end
	if #LootController.getSnapshot().carriedItems == 0 then
		return
	end
	local now = os.clock()
	if now < localDropCooldownUntil then
		return
	end
	localDropCooldownUntil = now + DROP_CLIENT_COOLDOWN
	Remotes.sendRequestDropLoot()
end

function InteractionController.start(): ()
	if started then
		return
	end
	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	localPlayer = player
	started = true
	currentCandidate = nil
	scanAccumulator = 0
	localActionCooldownUntil = 0
	localDropCooldownUntil = 0
	table.clear(activeBreakerPrompts)
	cancelHold()

	buildUi()

	interactPressedConnection = InputController.getAction("Interact").Pressed:Connect(onInteractPressed)
	interactReleasedConnection = InputController.getAction("Interact").Released:Connect(onInteractReleased)
	dropPressedConnection = InputController.getAction("DropLoot").Pressed:Connect(onDropPressed)
	promptShownConnection = ProximityPromptService.PromptShown:Connect(onPromptShown)
	promptHiddenConnection = ProximityPromptService.PromptHidden:Connect(onPromptHidden)

	heartbeatConnection = RunService.Heartbeat:Connect(function(deltaTime: number)
		if not started then
			return
		end
		if isBlocked() then
			scanAccumulator = 0
			if currentCandidate ~= nil then
				currentCandidate = nil
				cancelHold()
				renderPrompt()
			else
				cancelHold()
				local panel = promptPanel
				if panel ~= nil and panel.Visible then
					renderPrompt()
				end
			end
			return
		end

		scanAccumulator += deltaTime
		if scanAccumulator >= SCAN_INTERVAL then
			scanAccumulator = 0
			local selected = selectCandidate(player)
			currentCandidate = selected
			if holdActive and (selected == nil or selected.kind ~= "Extract") then
				cancelHold()
			end
			renderPrompt()
		end
		updateHold(player)
	end)
end

function InteractionController.stop(): ()
	if not started then
		return
	end
	started = false
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if interactPressedConnection ~= nil then
		interactPressedConnection:Disconnect()
		interactPressedConnection = nil
	end
	if interactReleasedConnection ~= nil then
		interactReleasedConnection:Disconnect()
		interactReleasedConnection = nil
	end
	if dropPressedConnection ~= nil then
		dropPressedConnection:Disconnect()
		dropPressedConnection = nil
	end
	if promptShownConnection ~= nil then
		promptShownConnection:Disconnect()
		promptShownConnection = nil
	end
	if promptHiddenConnection ~= nil then
		promptHiddenConnection:Disconnect()
		promptHiddenConnection = nil
	end
	if screenGui ~= nil then
		screenGui:Destroy()
		screenGui = nil
	end
	promptPanel = nil
	promptStroke = nil
	keycap = nil
	keycapStroke = nil
	keyLabel = nil
	actionLabel = nil
	holdBarTrack = nil
	holdBarFill = nil
	currentCandidate = nil
	localPlayer = nil
	table.clear(activeBreakerPrompts)
	cancelHold()
end

return InteractionController
