--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local SecurityConfig = require(Shared.SecurityConfig)
local Spring = require(Shared.Spring)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local HudLayout = require(script.Parent.HudLayout)

local SuspicionController = {}

local RENDER_BIND_NAME = "BlockBreachSuspicionHud"
local LEVEL_SPRING_FREQUENCY = 11
local LEVEL_SPRING_DAMPING = 0.92
local FADE_RATE = 9
local ALERT_PULSE_SPEED = 7

local currentSnapshot: Types.SuspicionSnapshot = {
	level = 0,
	state = SecurityConfig.SUSPICION_STATES.HIDDEN,
}

local connection: RBXScriptConnection? = nil
local started = false
local barGroup: CanvasGroup? = nil
local fillBar: Frame? = nil
local track: Frame? = nil
local alertMarker: Frame? = nil
local alertMarkerScale: UIScale? = nil
local fadeAlpha = 0

local levelSpring: Spring.Spring<number> = Spring.new(0, LEVEL_SPRING_FREQUENCY, LEVEL_SPRING_DAMPING)

local function makeCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function buildUi(): ()
	local slot = HudLayout.getSlot("TopCenter")

	local group = Instance.new("CanvasGroup")
	group.Name = "SuspicionHud"
	group.Size = UDim2.fromScale(1, 1)
	group.BackgroundTransparency = 1
	group.BorderSizePixel = 0
	group.GroupTransparency = 1
	group.Visible = false
	group.Parent = slot
	barGroup = group

	local barTrack = Instance.new("Frame")
	barTrack.Name = "BarTrack"
	barTrack.AnchorPoint = Vector2.new(0.5, 0.5)
	barTrack.Position = UDim2.fromScale(0.5, 0.5)
	barTrack.Size = UDim2.new(1, 0, 0, 5)
	barTrack.BackgroundColor3 = UiTheme.COLORS.Panel
	barTrack.BackgroundTransparency = 0.2
	barTrack.BorderSizePixel = 0
	barTrack.Parent = group
	makeCorner(barTrack, 3)
	track = barTrack

	local barFill = Instance.new("Frame")
	barFill.Name = "BarFill"
	barFill.AnchorPoint = Vector2.new(0.5, 0.5)
	barFill.Position = UDim2.fromScale(0.5, 0.5)
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = UiTheme.COLORS.Suspicious
	barFill.BorderSizePixel = 0
	barFill.ZIndex = 2
	barFill.Parent = barTrack
	makeCorner(barFill, 3)
	fillBar = barFill

	local marker = Instance.new("Frame")
	marker.Name = "AlertMarker"
	marker.AnchorPoint = Vector2.new(0.5, 0.5)
	marker.Position = UDim2.fromScale(0.5, 0.5)
	marker.Size = UDim2.fromOffset(6, 6)
	marker.BackgroundColor3 = UiTheme.COLORS.TextPrimary
	marker.BorderSizePixel = 0
	marker.Visible = false
	marker.ZIndex = 3
	marker.Parent = barTrack
	makeCorner(marker, 3)
	alertMarker = marker

	local markerScale = Instance.new("UIScale")
	markerScale.Scale = 1
	markerScale.Parent = marker
	alertMarkerScale = markerScale
end

local function normalizeState(state: string): Types.SuspicionState
	if state == SecurityConfig.SUSPICION_STATES.ALERTED then
		return SecurityConfig.SUSPICION_STATES.ALERTED
	elseif state == SecurityConfig.SUSPICION_STATES.SUSPICIOUS then
		return SecurityConfig.SUSPICION_STATES.SUSPICIOUS
	end
	return SecurityConfig.SUSPICION_STATES.HIDDEN
end

local function onRenderStep(deltaTime: number): ()
	if not started then
		return
	end
	local group = barGroup
	local fill = fillBar
	if group == nil or group.Parent == nil or fill == nil or fill.Parent == nil then
		return
	end

	local dt = math.clamp(deltaTime, 0, 0.1)
	local now = os.clock()

	levelSpring.Target = currentSnapshot.level
	levelSpring:Step(dt)
	local level = math.clamp(levelSpring.Value, 0, 100)
	local alertActive = currentSnapshot.state == SecurityConfig.SUSPICION_STATES.ALERTED
	local shouldShow = level > 0.25 or currentSnapshot.level > 0.05 or alertActive
	local fadeTarget = if shouldShow then 1 else 0
	fadeAlpha += (fadeTarget - fadeAlpha) * (1 - math.exp(-FADE_RATE * dt))

	if fadeAlpha <= 0.01 and fadeTarget == 0 then
		group.Visible = false
		fadeAlpha = 0
	else
		group.Visible = true
		group.GroupTransparency = 1 - math.clamp(fadeAlpha, 0, 1)
	end

	local ratio = math.clamp(level / 100, 0, 1)
	local color = if alertActive
		then UiTheme.COLORS.Danger
		else UiTheme.COLORS.Suspicious:Lerp(UiTheme.COLORS.Danger, ratio)
	local pulse = 0.5 + 0.5 * math.sin(now * ALERT_PULSE_SPEED)

	fill.Size = UDim2.fromScale(ratio, 1)
	fill.BackgroundColor3 = color
	fill.BackgroundTransparency = if alertActive then 0.08 + 0.24 * pulse else 0

	local marker = alertMarker
	if marker ~= nil and marker.Parent ~= nil then
		marker.Visible = alertActive
		if alertActive then
			marker.BackgroundTransparency = 0.15 + 0.3 * pulse
			if alertMarkerScale ~= nil then
				alertMarkerScale.Scale = 0.9 + 0.45 * pulse
			end
		end
	end

	local barTrack = track
	if barTrack ~= nil and barTrack.Parent ~= nil then
		barTrack.BackgroundTransparency = if alertActive then 0.3 + 0.15 * pulse else 0.2
	end
end

function SuspicionController.start(): ()
	if started then
		return
	end

	started = true
	fadeAlpha = 0
	levelSpring:SnapTo(currentSnapshot.level)
	buildUi()
	onRenderStep(0)

	connection = Remotes.getSuspicionUpdated().OnClientEvent:Connect(function(level: number, state: string)
		currentSnapshot = {
			level = math.clamp(level, 0, 100),
			state = normalizeState(state),
		}
	end)

	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 4, onRenderStep)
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
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)

	if connection ~= nil then
		connection:Disconnect()
		connection = nil
	end
	if barGroup ~= nil then
		barGroup:Destroy()
		barGroup = nil
	end
	barGroup = nil
	fillBar = nil
	track = nil
	alertMarker = nil
	alertMarkerScale = nil
	fadeAlpha = 0
end

return SuspicionController
