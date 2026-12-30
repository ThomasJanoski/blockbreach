--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local InteractionConfig = require(Shared.InteractionConfig)
local Remotes = require(Shared.Remotes)
local SecurityConfig = require(Shared.SecurityConfig)
local UiTheme = require(Shared.UiTheme)

local InputController = require(script.Parent.InputController)
local LootController = require(script.Parent.LootController)
local MissionController = require(script.Parent.MissionController)
local RadialPrompt = require(script.Parent.RadialPrompt)
local SoundHelper = require(script.Parent.SoundHelper)
local TabletController = require(script.Parent.TabletController)
local TakedownController = require(script.Parent.TakedownController)

type CandidateKind = "Breaker" | "Extract" | "Deposit" | "Pickup" | "Takedown"
type HoldKind = "Extract" | "DepositExtract"
type Candidate = {
	kind: CandidateKind,
	pickup: LootController.PickupCandidate?,
	guardId: string?,
}

local COLORS = UiTheme.COLORS
local SCAN_INTERVAL = 0.1
local DROP_CLIENT_COOLDOWN = InteractionConfig.LOOT.DROP_COOLDOWN
local DEPOSIT_CLIENT_COOLDOWN = InteractionConfig.LOOT.DEPOSIT_COOLDOWN
local PICKUP_CLIENT_COOLDOWN = InteractionConfig.LOOT.PICKUP_COOLDOWN
local EXTRACT_HOLD_DURATION = InteractionConfig.LOOT.EXTRACT_HOLD_DURATION
local BREAKER_DECAY_RATE = 6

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
local holdKind: HoldKind? = nil

local activeBreakerPrompt: ProximityPrompt? = nil
local breakerConnections: { RBXScriptConnection } = {}
local breakerHoldActive = false
local breakerHoldStartedAt = 0
local breakerDisplayProgress = 0
local breakerSoundPlayed = false

local screenGui: ScreenGui? = nil
local radialPrompt: RadialPrompt.RadialPromptHandle? = nil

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

	radialPrompt = RadialPrompt.create(gui)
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

local function clearBreakerConnections(): ()
	for _, connection in ipairs(breakerConnections) do
		connection:Disconnect()
	end
	table.clear(breakerConnections)
end

local function clearActiveBreakerPrompt(prompt: ProximityPrompt?): ()
	if prompt ~= nil and activeBreakerPrompt ~= prompt then
		return
	end
	clearBreakerConnections()
	activeBreakerPrompt = nil
	breakerHoldActive = false
	breakerDisplayProgress = 0
	breakerSoundPlayed = false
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
		if prompt == activeBreakerPrompt then
			clearActiveBreakerPrompt(prompt)
		end
	end
	return next(activeBreakerPrompts) ~= nil
end

local function getActiveBreakerPrompt(): ProximityPrompt?
	local prompt = activeBreakerPrompt
	if prompt == nil then
		return nil
	end
	if prompt.Parent == nil or not prompt.Enabled then
		activeBreakerPrompts[prompt] = nil
		clearActiveBreakerPrompt(prompt)
		return nil
	end
	return prompt
end

local function isBlocked(): boolean
	return MissionController.isEnded() or TabletController.isRaised()
end

local function cancelHold(): ()
	holdActive = false
	holdSent = false
	holdProgress = 0
	holdKind = nil
end

local function isHoldValidForCandidate(candidate: Candidate?): boolean
	if candidate == nil or not holdActive then
		return false
	end
	if holdKind == "Extract" then
		return candidate.kind == "Extract"
	elseif holdKind == "DepositExtract" then
		return candidate.kind == "Deposit" and LootController.getSnapshot().canExtract
	end
	return false
end

local function selectCandidate(player: Player): Candidate?
	if isBlocked() then
		return nil
	end
	if hasActiveBreakerPrompt() then
		return { kind = "Breaker", pickup = nil, guardId = nil }
	end

	local snapshot = LootController.getSnapshot()
	-- Deposit has priority while carrying loot, even after the goal is met.
	-- A quick tap deposits; holding F extracts (handled in onInteractPressed).
	if snapshot.inExtractionZone and snapshot.canDeposit then
		return { kind = "Deposit", pickup = nil, guardId = nil }
	end
	if snapshot.inExtractionZone and snapshot.canExtract then
		return { kind = "Extract", pickup = nil, guardId = nil }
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

local function renderPrompt(): ()
	local radial = radialPrompt
	if radial == nil then
		return
	end

	if isBlocked() then
		radial.setVisible(false)
		return
	end

	local breaker = getActiveBreakerPrompt()
	if breaker ~= nil then
		local keyName = breaker.KeyboardKeyCode.Name
		if keyName == "" or keyName == "Unknown" then
			keyName = "F"
		end
		local actionText = if breaker.ActionText ~= "" then string.upper(breaker.ActionText) else "INTERACT"
		if breaker.ObjectText ~= "" then
			actionText ..= " " .. string.upper(breaker.ObjectText)
		end
		radial.setKey(keyName)
		radial.setAction(actionText)
		radial.setAccent(COLORS.Safe)
		radial.setProgress(breakerDisplayProgress)
		radial.setVisible(true)
		return
	end

	local candidate = currentCandidate
	if candidate == nil or candidate.kind == "Breaker" then
		radial.setVisible(false)
		return
	end

	local accent = COLORS.Safe
	local keyText = "F"
	local actionText = ""
	local progress = 0

	if candidate.kind == "Extract" then
		local awaitingRelease = not holdActive and InputController.isDown("Interact")
		if holdActive then
			actionText = "EXTRACTING LOOT"
			progress = holdProgress
		elseif awaitingRelease then
			actionText = "RELEASE F  //  THEN HOLD TO EXTRACT"
		else
			actionText = "HOLD F  //  EXTRACT LOOT"
		end
	elseif candidate.kind == "Deposit" then
		local snapshot = LootController.getSnapshot()
		if holdActive and holdKind == "DepositExtract" then
			actionText = "EXTRACTING LOOT"
			progress = holdProgress
		elseif snapshot.canExtract then
			actionText = "TAP F // DEPOSIT "
				.. formatMoney(snapshot.carriedValue)
				.. "  //  HOLD F // EXTRACT"
		else
			actionText = "TAP F  //  DEPOSIT " .. formatMoney(snapshot.carriedValue)
		end
	elseif candidate.kind == "Pickup" then
		local pickup = candidate.pickup
		if pickup ~= nil then
			if pickup.affordable then
				actionText = string.format(
					"TAKE %s  //  %s  //  %s",
					string.upper(pickup.lootName),
					formatWeight(pickup.lootWeight),
					formatMoney(pickup.lootValue)
				)
			else
				accent = COLORS.Danger
				actionText = string.format("TOO HEAVY  //  %s  //  G: DROP ITEM", string.upper(pickup.lootName))
			end
		end
	elseif candidate.kind == "Takedown" then
		actionText = "SILENT TAKEDOWN"
	end

	radial.setKey(keyText)
	radial.setAction(actionText)
	radial.setAccent(accent)
	radial.setProgress(progress)
	radial.setVisible(true)
end

local function setActiveBreakerPrompt(prompt: ProximityPrompt): ()
	if activeBreakerPrompt == prompt then
		return
	end
	clearBreakerConnections()
	activeBreakerPrompt = prompt
	breakerHoldActive = false
	breakerDisplayProgress = 0
	breakerSoundPlayed = false

	table.insert(
		breakerConnections,
		prompt.PromptButtonHoldBegan:Connect(function()
			if activeBreakerPrompt ~= prompt then
				return
			end
			breakerHoldActive = true
			breakerHoldStartedAt = os.clock()
			breakerSoundPlayed = false
		end)
	)
	table.insert(
		breakerConnections,
		prompt.PromptButtonHoldEnded:Connect(function()
			if activeBreakerPrompt ~= prompt then
				return
			end
			breakerHoldActive = false
		end)
	)
	table.insert(
		breakerConnections,
		prompt.Triggered:Connect(function(_player: Player)
			if activeBreakerPrompt ~= prompt then
				return
			end
			breakerHoldActive = false
			if not breakerSoundPlayed then
				breakerSoundPlayed = true
				SoundHelper.play("PowerBreaker", { volume = 0.7 })
			end
		end)
	)
end

local function onPromptShown(prompt: ProximityPrompt, _inputType: any): ()
	if isPowerBreakerPrompt(prompt) then
		activeBreakerPrompts[prompt] = true
		setActiveBreakerPrompt(prompt)
		renderPrompt()
	end
end

local function onPromptHidden(prompt: ProximityPrompt): ()
	activeBreakerPrompts[prompt] = nil
	if activeBreakerPrompt == prompt then
		clearActiveBreakerPrompt(prompt)
		renderPrompt()
	end
end

local function updateBreakerPrompt(deltaTime: number): ()
	local prompt = getActiveBreakerPrompt()
	if prompt == nil then
		return
	end
	if isBlocked() then
		breakerHoldActive = false
	end

	if breakerHoldActive then
		local duration = math.max(prompt.HoldDuration, 0.01)
		local progress = math.clamp((os.clock() - breakerHoldStartedAt) / duration, 0, 1)
		breakerDisplayProgress = progress
		if progress >= 1 and not breakerSoundPlayed then
			breakerSoundPlayed = true
			SoundHelper.play("PowerBreaker", { volume = 0.7 })
		end
	else
		breakerDisplayProgress *= math.exp(-BREAKER_DECAY_RATE * math.clamp(deltaTime, 0, 0.1))
		if breakerDisplayProgress < 0.005 then
			breakerDisplayProgress = 0
		end
	end

	local radial = radialPrompt
	if radial ~= nil and not isBlocked() then
		radial.setProgress(breakerDisplayProgress)
	end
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
	if not isHoldValidForCandidate(fresh) then
		cancelHold()
		currentCandidate = fresh
		renderPrompt()
		return
	end

	local now = os.clock()
	holdProgress = math.clamp((now - holdStartedAt) / EXTRACT_HOLD_DURATION, 0, 1)
	local radial = radialPrompt
	if radial ~= nil then
		radial.setProgress(holdProgress)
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
		-- Extraction always requires a fresh hold.
		holdActive = true
		holdKind = "Extract"
		holdSent = false
		holdProgress = 0
		holdStartedAt = os.clock()
		renderPrompt()
	elseif candidate.kind == "Deposit" then
		local snapshot = LootController.getSnapshot()
		if snapshot.canExtract then
			-- Quick release deposits; holding through the full duration extracts.
			holdActive = true
			holdKind = "DepositExtract"
			holdSent = false
			holdProgress = 0
			holdStartedAt = os.clock()
			renderPrompt()
		else
			localActionCooldownUntil = now + DEPOSIT_CLIENT_COOLDOWN
			Remotes.sendRequestDepositLoot()
			renderPrompt()
		end
	elseif candidate.kind == "Pickup" then
		local pickup = candidate.pickup
		if pickup ~= nil and pickup.affordable then
			localActionCooldownUntil = now + PICKUP_CLIENT_COOLDOWN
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
	if not holdActive then
		return
	end
	local releasedKind = holdKind
	local alreadySent = holdSent
	cancelHold()

	-- Releasing before the hold completes is a deposit tap, never an extract.
	if releasedKind == "DepositExtract" and not alreadySent then
		local snapshot = LootController.getSnapshot()
		local now = os.clock()
		if snapshot.inExtractionZone and snapshot.canDeposit and now >= localActionCooldownUntil then
			localActionCooldownUntil = now + DEPOSIT_CLIENT_COOLDOWN
			Remotes.sendRequestDepositLoot()
		end
	end
	renderPrompt()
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
	clearActiveBreakerPrompt(nil)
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
		updateBreakerPrompt(deltaTime)

		if isBlocked() then
			scanAccumulator = 0
			if currentCandidate ~= nil or holdActive then
				currentCandidate = nil
				cancelHold()
			end
			renderPrompt()
			return
		end

		scanAccumulator += deltaTime
		if scanAccumulator >= SCAN_INTERVAL then
			scanAccumulator = 0
			local selected = selectCandidate(player)
			currentCandidate = selected
			if holdActive and not isHoldValidForCandidate(selected) then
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

	clearActiveBreakerPrompt(nil)
	if radialPrompt ~= nil then
		radialPrompt.destroy()
		radialPrompt = nil
	end
	if screenGui ~= nil then
		screenGui:Destroy()
		screenGui = nil
	end
	currentCandidate = nil
	localPlayer = nil
	table.clear(activeBreakerPrompts)
	cancelHold()
end

return InteractionController
