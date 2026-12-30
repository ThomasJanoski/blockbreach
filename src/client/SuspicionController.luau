--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local SecurityConfig = require(Shared.SecurityConfig)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local SuspicionController = {}

local currentSnapshot: Types.SuspicionSnapshot = {
	level = 0,
	state = SecurityConfig.SUSPICION_STATES.HIDDEN,
}

local connection: RBXScriptConnection? = nil
local started = false
local statusLabel: TextLabel? = nil
local fillBar: Frame? = nil
local screenGui: ScreenGui? = nil

local STATE_COLORS: { [string]: Color3 } = {
	Hidden = UiTheme.COLORS.Safe,
	Suspicious = UiTheme.COLORS.Suspicious,
	Alerted = UiTheme.COLORS.Danger,
}

local function makeCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function buildUi(): ()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = "SecurityHud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui
	screenGui = gui

	local panel = Instance.new("Frame")
	panel.Name = "SuspicionPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	panel.Position = UDim2.fromScale(0.5, 0.035)
	panel.Size = UDim2.fromScale(0.24, 0.065)
	panel.BackgroundColor3 = UiTheme.COLORS.Background
	panel.BackgroundTransparency = UiTheme.BACKGROUND_TRANSPARENCY
	panel.BorderSizePixel = 0
	panel.Parent = gui

	makeCorner(panel, 6)

	local stroke = Instance.new("UIStroke")
	stroke.Color = UiTheme.COLORS.Border
	stroke.Thickness = 1.5
	stroke.Transparency = 0.1
	stroke.Parent = panel

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0.14, 0)
	padding.PaddingBottom = UDim.new(0.12, 0)
	padding.PaddingLeft = UDim.new(0.03, 0)
	padding.PaddingRight = UDim.new(0.03, 0)
	padding.Parent = panel

	local barTrack = Instance.new("Frame")
	barTrack.Name = "BarTrack"
	barTrack.Position = UDim2.fromScale(0, 0)
	barTrack.Size = UDim2.fromScale(1, 0.28)
	barTrack.BackgroundColor3 = UiTheme.COLORS.Panel
	barTrack.BorderSizePixel = 0
	barTrack.Parent = panel
	makeCorner(barTrack, 4)

	local barFill = Instance.new("Frame")
	barFill.Name = "BarFill"
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = STATE_COLORS.Hidden
	barFill.BorderSizePixel = 0
	barFill.Parent = barTrack
	makeCorner(barFill, 4)
	fillBar = barFill

	local label = Instance.new("TextLabel")
	label.Name = "StatusLabel"
	label.Position = UDim2.fromScale(0, 0.42)
	label.Size = UDim2.fromScale(1, 0.52)
	label.BackgroundTransparency = 1
	label.Font = UiTheme.FONT
	label.Text = "SUSPICION  0%  |  HIDDEN"
	label.TextColor3 = STATE_COLORS.Hidden
	label.TextScaled = true
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = panel

	local textConstraint = Instance.new("UITextSizeConstraint")
	textConstraint.MaxTextSize = 18
	textConstraint.MinTextSize = 8
	textConstraint.Parent = label
	statusLabel = label
end

local function updateUi(snapshot: Types.SuspicionSnapshot): ()
	local accent = STATE_COLORS[snapshot.state] or STATE_COLORS.Hidden
	local level = math.clamp(snapshot.level, 0, 100)

	if fillBar ~= nil then
		fillBar.Size = UDim2.fromScale(level / 100, 1)
		fillBar.BackgroundColor3 = accent
	end

	if statusLabel ~= nil then
		statusLabel.Text = string.format("SUSPICION  %d%%  |  %s", level, string.upper(snapshot.state))
		statusLabel.TextColor3 = accent
	end
end

local function normalizeState(state: string): Types.SuspicionState
	if state == SecurityConfig.SUSPICION_STATES.ALERTED then
		return SecurityConfig.SUSPICION_STATES.ALERTED
	elseif state == SecurityConfig.SUSPICION_STATES.SUSPICIOUS then
		return SecurityConfig.SUSPICION_STATES.SUSPICIOUS
	end
	return SecurityConfig.SUSPICION_STATES.HIDDEN
end

function SuspicionController.start(): ()
	if started then
		return
	end

	started = true
	buildUi()
	updateUi(currentSnapshot)

	connection = Remotes.getSuspicionUpdated().OnClientEvent:Connect(function(level: number, state: string)
		currentSnapshot = {
			level = math.clamp(level, 0, 100),
			state = normalizeState(state),
		}
		updateUi(currentSnapshot)
	end)
end

function SuspicionController.getSnapshot(): Types.SuspicionSnapshot
	return {
		level = currentSnapshot.level,
		state = currentSnapshot.state,
	}
end

function SuspicionController.stop(): ()
	if not started then
		return
	end

	started = false

	if connection ~= nil then
		connection:Disconnect()
		connection = nil
	end
	if screenGui ~= nil then
		screenGui:Destroy()
		screenGui = nil
	end
	statusLabel = nil
	fillBar = nil
end

return SuspicionController
