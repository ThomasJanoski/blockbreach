--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spring = require(Shared.Spring)
local UiTheme = require(Shared.UiTheme)

local HudLayout = require(script.Parent.HudLayout)

export type StaminaHudHandle = {
	update: (stamina: number, maxStamina: number, exhausted: boolean) -> (),
	destroy: () -> (),
}

local COLORS = UiTheme.COLORS
local RENDER_BIND_NAME = "BlockBreachStaminaHud"
local RATIO_SPRING_FREQUENCY = 12
local RATIO_SPRING_DAMPING = 1
local ALPHA_SPRING_FREQUENCY = 8
local ALPHA_SPRING_DAMPING = 1

local StaminaHud = {}

local function colorForRatio(ratio: number, exhausted: boolean): Color3
	if exhausted or ratio <= 0.25 then
		return COLORS.Danger
	elseif ratio <= 0.5 then
		return COLORS.Suspicious
	end
	return COLORS.Safe
end

function StaminaHud.create(): StaminaHudHandle
	local slot = HudLayout.getSlot("BottomLeft")

	-- Thin bar tucked directly under the health track; hidden at full stamina.
	local root = Instance.new("Frame")
	root.Name = "StaminaBlock"
	root.Position = UDim2.new(0, 0, 0, 37)
	root.Size = UDim2.new(1, 0, 0, 3)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Visible = false
	root.Parent = slot

	local track = Instance.new("Frame")
	track.Name = "StaminaTrack"
	track.Size = UDim2.fromScale(1, 1)
	track.BackgroundColor3 = COLORS.Panel
	track.BackgroundTransparency = 1
	track.BorderSizePixel = 0
	track.Parent = root

	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(0, 1)
	trackCorner.Parent = track

	local fill = Instance.new("Frame")
	fill.Name = "StaminaFill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = COLORS.Safe
	fill.BackgroundTransparency = 1
	fill.BorderSizePixel = 0
	fill.Parent = track

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 1)
	fillCorner.Parent = fill

	local targetRatio = 1
	local targetExhausted = false
	local targetAlpha = 0
	local currentColor = COLORS.Safe
	local ratioSpring: Spring.Spring<number> = Spring.new(1, RATIO_SPRING_FREQUENCY, RATIO_SPRING_DAMPING)
	local alphaSpring: Spring.Spring<number> = Spring.new(0, ALPHA_SPRING_FREQUENCY, ALPHA_SPRING_DAMPING)

	local function onRenderStep(deltaTime: number): ()
		if root.Parent == nil then
			return
		end
		local dt = math.clamp(deltaTime, 0, 0.1)
		ratioSpring.Target = targetRatio
		alphaSpring.Target = targetAlpha
		ratioSpring:Step(dt)
		alphaSpring:Step(dt)

		local ratio = math.clamp(ratioSpring.Value, 0, 1)
		local alpha = math.clamp(alphaSpring.Value, 0, 1)
		local targetColor = colorForRatio(ratio, targetExhausted)
		currentColor = currentColor:Lerp(targetColor, 1 - math.exp(-10 * dt))

		root.Visible = alpha > 0.01
		track.BackgroundTransparency = 1 - 0.85 * alpha
		fill.BackgroundTransparency = 1 - alpha
		fill.Size = UDim2.fromScale(ratio, 1)
		fill.BackgroundColor3 = currentColor
	end

	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 4, onRenderStep)

	local handle: StaminaHudHandle = {
		update = function(stamina: number, maxStamina: number, exhausted: boolean)
			if root.Parent == nil then
				return
			end
			local safeMax = math.max(maxStamina, 0.001)
			local ratio = math.clamp(stamina / safeMax, 0, 1)
			targetRatio = ratio
			targetExhausted = exhausted
			-- Show while recovering/using; fade fully out only at 100%.
			targetAlpha = if exhausted or ratio < 0.995 then 1 else 0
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

return StaminaHud
