--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)
local UiTheme = require(Shared.UiTheme)

local HudLayout = require(script.Parent.HudLayout)

export type HealthHudHandle = {
	update: (health: number, maxHealth: number) -> (),
	destroy: () -> (),
}

local COLORS = UiTheme.COLORS
local RENDER_BIND_NAME = "BlockBreachHealthHud"
local SPRING_FREQUENCY = 10
local SPRING_DAMPING = 0.95

local HealthHud = {}

local function colorForRatio(ratio: number): Color3
	if ratio < 0.35 then
		return COLORS.Danger
	elseif ratio <= 0.6 then
		return COLORS.Suspicious
	end
	return COLORS.Safe
end

function HealthHud.create(): HealthHudHandle
	local slot = HudLayout.getSlot("BottomLeft")

	local root = Instance.new("Frame")
	root.Name = "HealthBlock"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Parent = slot

	local valueLabel = Instance.new("TextLabel")
	valueLabel.Name = "HealthValue"
	valueLabel.Position = UDim2.fromScale(0, 0)
	valueLabel.Size = UDim2.new(1, 0, 0, 18)
	valueLabel.BackgroundTransparency = 1
	valueLabel.BorderSizePixel = 0
	valueLabel.Font = UiTheme.FONT
	valueLabel.Text = "HP 100"
	valueLabel.TextColor3 = COLORS.Safe
	valueLabel.TextScaled = true
	valueLabel.TextXAlignment = Enum.TextXAlignment.Left
	valueLabel.TextYAlignment = Enum.TextYAlignment.Center
	valueLabel.Parent = root

	local textConstraint = Instance.new("UITextSizeConstraint")
	textConstraint.MaxTextSize = 14
	textConstraint.MinTextSize = 8
	textConstraint.Parent = valueLabel

	local track = Instance.new("Frame")
	track.Name = "HealthTrack"
	track.Position = UDim2.new(0, 0, 0, 24)
	track.Size = UDim2.new(1, 0, 0, 10)
	track.BackgroundColor3 = COLORS.Panel
	track.BackgroundTransparency = 0.15
	track.BorderSizePixel = 0
	track.Parent = root

	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(0, 2)
	trackCorner.Parent = track

	local fill = Instance.new("Frame")
	fill.Name = "HealthFill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = COLORS.Safe
	fill.BorderSizePixel = 0
	fill.Parent = track

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 2)
	fillCorner.Parent = fill

	for _, position in ipairs({ 0.25, 0.5, 0.75 }) do
		local notch = Instance.new("Frame")
		notch.Name = "Notch"
		notch.AnchorPoint = Vector2.new(0.5, 0)
		notch.Position = UDim2.fromScale(position, 0)
		notch.Size = UDim2.new(0, 1, 1, 0)
		notch.BackgroundColor3 = COLORS.Background
		notch.BackgroundTransparency = 0.2
		notch.BorderSizePixel = 0
		notch.ZIndex = 2
		notch.Parent = track
	end

	local currentRatio = 1
	local targetRatio = 1
	local currentColor = COLORS.Safe
	local targetColor = COLORS.Safe
	local ratioSpring: Spring.Spring<number> = Spring.new(1, SPRING_FREQUENCY, SPRING_DAMPING)

	local function onRenderStep(deltaTime: number): ()
		if root.Parent == nil then
			return
		end
		local dt = math.clamp(deltaTime, 0, 0.1)
		ratioSpring.Target = targetRatio
		ratioSpring:Step(dt)
		currentRatio = math.clamp(ratioSpring.Value, 0, 1)
		currentColor = currentColor:Lerp(targetColor, 1 - math.exp(-8 * dt))
		fill.Size = UDim2.fromScale(currentRatio, 1)
		fill.BackgroundColor3 = currentColor
		valueLabel.TextColor3 = currentColor
	end

	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 4, onRenderStep)

	local handle: HealthHudHandle = {
		update = function(health: number, maxHealth: number)
			if root.Parent == nil then
				return
			end
			local safeMax = math.max(maxHealth, 0.001)
			local ratio = math.clamp(health / safeMax, 0, 1)
			targetRatio = ratio
			targetColor = colorForRatio(ratio)
			valueLabel.Text = string.format("HP %d", math.max(0, math.ceil(health)))
		end,
		destroy = function()
			RunService:UnbindFromRenderStep(RENDER_BIND_NAME)
			if root.Parent ~= nil then
				root:Destroy()
			end
		end,
	}

	return handle
end

return HealthHud
