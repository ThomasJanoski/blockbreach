--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)
local UiTheme = require(Shared.UiTheme)

local InputController = require(script.Parent.InputController)
local MissionController = require(script.Parent.MissionController)
local TabletController = require(script.Parent.TabletController)

local COLORS = UiTheme.COLORS
local CONFIG = CombatConfig.TAKEDOWN
local SCAN_INTERVAL = 0.1
local LOCAL_ACTION_COOLDOWN = 0.35

local TakedownController = {}

local started = false
local candidateId: string? = nil
local localCooldownUntil = 0
local scanAccumulator = 0

local screenGui: ScreenGui? = nil
local promptPanel: Frame? = nil
local takedownActionConnection: RBXScriptConnection? = nil
local heartbeatConnection: RBXScriptConnection? = nil

local function flatUnit(vector: Vector3): Vector3?
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < 0.001 then
		return nil
	end
	return flat.Unit
end

local function flatDistance(a: Vector3, b: Vector3): number
	local delta = b - a
	return Vector3.new(delta.X, 0, delta.Z).Magnitude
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

local function buildUi(): ()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "TakedownHud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 3
	gui.Parent = playerGui
	screenGui = gui

	local panel = Instance.new("Frame")
	panel.Name = "TakedownPrompt"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.63)
	panel.Size = UDim2.fromScale(0.21, 0.052)
	panel.BackgroundColor3 = COLORS.Background
	panel.BackgroundTransparency = UiTheme.BACKGROUND_TRANSPARENCY
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = gui
	promptPanel = panel

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = panel

	local stroke = Instance.new("UIStroke")
	stroke.Color = COLORS.Safe
	stroke.Thickness = 1.5
	stroke.Transparency = 0.1
	stroke.Parent = panel

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.04, 0)
	padding.PaddingRight = UDim.new(0.04, 0)
	padding.PaddingTop = UDim.new(0.14, 0)
	padding.PaddingBottom = UDim.new(0.14, 0)
	padding.Parent = panel

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = panel

	local keycap = Instance.new("Frame")
	keycap.Name = "Keycap"
	keycap.LayoutOrder = 1
	keycap.Size = UDim2.fromScale(0.12, 0.72)
	keycap.BackgroundColor3 = COLORS.Panel
	keycap.BackgroundTransparency = 0.05
	keycap.BorderSizePixel = 0
	keycap.Parent = panel

	local keyCorner = Instance.new("UICorner")
	keyCorner.CornerRadius = UDim.new(0, 4)
	keyCorner.Parent = keycap

	local keyStroke = Instance.new("UIStroke")
	keyStroke.Color = COLORS.Safe
	keyStroke.Thickness = 1.5
	keyStroke.Transparency = 0.05
	keyStroke.Parent = keycap

	local keyAspect = Instance.new("UIAspectRatioConstraint")
	keyAspect.AspectRatio = 1
	keyAspect.Parent = keycap

	local keyLabel = Instance.new("TextLabel")
	keyLabel.Name = "KeyLabel"
	keyLabel.Size = UDim2.fromScale(1, 1)
	keyLabel.Text = "F"
	keyLabel.TextColor3 = COLORS.Safe
	keyLabel.TextXAlignment = Enum.TextXAlignment.Center
	keyLabel.TextYAlignment = Enum.TextYAlignment.Center
	keyLabel.Parent = keycap
	configureText(keyLabel, 18, 9)

	local label = Instance.new("TextLabel")
	label.Name = "ActionLabel"
	label.LayoutOrder = 2
	label.Size = UDim2.fromScale(0.8, 0.72)
	label.Text = "SILENT TAKEDOWN"
	label.TextColor3 = COLORS.Safe
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = panel
	configureText(label, 18, 8)
end

local function setPromptVisible(visible: boolean): ()
	local panel = promptPanel
	if panel ~= nil and panel.Parent ~= nil then
		panel.Visible = visible
	end
end

local function findCandidate(player: Player): string?
	local character = player.Character
	if character == nil then
		return nil
	end
	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	if rootInstance == nil or not rootInstance:IsA("BasePart") then
		return nil
	end
	local playerRoot = rootInstance :: BasePart
	local playerPosition = playerRoot.Position

	local bestId: string? = nil
	local bestDistance = CONFIG.MAX_DISTANCE + 1
	local waypoints = Workspace:FindFirstChild("Waypoints")
	local rearThreshold = -math.cos(math.rad(CONFIG.REAR_HALF_ANGLE_DEGREES))

	for _, instance in ipairs(CollectionService:GetTagged(StealthConfig.TAGS.GUARD)) do
		if instance:IsA("Model") then
			local guard = instance
			local isNeutralized = guard:GetAttribute(StealthConfig.ATTRIBUTES.IS_NEUTRALIZED) == true
			local state = guard:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_STATE)
			local health = guard:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_HEALTH)
			local guardId = guard:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_ID)
			local healthValue = if typeof(health) == "number" then health else 100

			if
				not isNeutralized
				and healthValue > 0
				and typeof(guardId) == "string"
				and guardId ~= ""
				and (state == "Patrol" or state == "Suspicious")
			then
				local guardRootInstance = guard:FindFirstChild("HumanoidRootPart")
				if guardRootInstance ~= nil and guardRootInstance:IsA("BasePart") then
					local guardRoot = guardRootInstance :: BasePart
					local distance = flatDistance(playerPosition, guardRoot.Position)
					if
						distance <= CONFIG.MAX_DISTANCE
						and math.abs(playerPosition.Y - guardRoot.Position.Y) <= CONFIG.MAX_VERTICAL_DELTA
					then
						local guardForward = flatUnit(guardRoot.CFrame.LookVector) or Vector3.new(0, 0, -1)
						local toPlayer = flatUnit(playerPosition - guardRoot.Position)
						if toPlayer ~= nil and toPlayer:Dot(guardForward) <= rearThreshold then
							local from = guardRoot.Position + Vector3.new(0, 1.2, 0)
							local to = playerPosition + Vector3.new(0, 1.2, 0)
							local delta = to - from
							local filter: { Instance } = { character, guard }
							if waypoints ~= nil then
								table.insert(filter, waypoints)
							end
							local params = RaycastParams.new()
							params.FilterType = Enum.RaycastFilterType.Exclude
							params.FilterDescendantsInstances = filter
							params.RespectCanCollide = false
							params.IgnoreWater = true

							local result = Workspace:Raycast(from, delta, params)
							local blocked = result ~= nil and result.Distance < delta.Magnitude - CONFIG.LINE_OF_SIGHT_EPSILON
							if not blocked and distance < bestDistance then
								bestDistance = distance
								bestId = guardId
							end
						end
					end
				end
			end
		end
	end

	return bestId
end

local function tryTakedown(): ()
	if not started or MissionController.isFailed() then
		return
	end
	if TabletController.isRaised() then
		return
	end
	local id = candidateId
	if id == nil then
		return
	end
	local now = os.clock()
	if now < localCooldownUntil then
		return
	end
	localCooldownUntil = now + LOCAL_ACTION_COOLDOWN
	candidateId = nil
	setPromptVisible(false)
	Remotes.sendRequestTakedown(id)
end

function TakedownController.start(): ()
	if started then
		return
	end

	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	started = true
	candidateId = nil
	scanAccumulator = 0
	localCooldownUntil = 0
	buildUi()

	takedownActionConnection = InputController.getAction("Takedown").Pressed:Connect(tryTakedown)

	heartbeatConnection = RunService.Heartbeat:Connect(function(deltaTime: number)
		scanAccumulator += deltaTime
		if scanAccumulator < SCAN_INTERVAL then
			return
		end
		scanAccumulator = 0

		if not started then
			return
		end
		if MissionController.isFailed() or TabletController.isRaised() then
			candidateId = nil
			setPromptVisible(false)
			return
		end

		candidateId = findCandidate(player)
		setPromptVisible(candidateId ~= nil)
	end)
end

function TakedownController.stop(): ()
	if not started then
		return
	end

	started = false
	if takedownActionConnection ~= nil then
		takedownActionConnection:Disconnect()
		takedownActionConnection = nil
	end
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	if screenGui ~= nil then
		screenGui:Destroy()
		screenGui = nil
	end
	promptPanel = nil
	candidateId = nil
end

return TakedownController
