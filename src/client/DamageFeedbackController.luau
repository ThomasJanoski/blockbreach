--!strict

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Remotes = require(Shared.Remotes)
local Spring = require(Shared.Spring)
local UiTheme = require(Shared.UiTheme)

local HealthHud = require(script.Parent.HealthHud)
local SoundHelper = require(script.Parent.SoundHelper)

local DamageFeedbackController = {}

local RENDER_BIND_NAME = "BlockBreachDamageFeedback"
local COLOR_CORRECTION_NAME = "BlockBreachLowHealthCC"
local LOW_HEALTH_THRESHOLD = 0.35

local FLINCH_FREQUENCY = 14
local FLINCH_DAMPING = 0.68
local HIT_DECAY_RATE = 5.2
local LOW_VIGNETTE_RATE = 6

local CC_TWEEN_TIME = 0.35
local CC_TARGET_BRIGHTNESS = -0.02
local CC_TARGET_CONTRAST = 0.08
local CC_TARGET_SATURATION = -0.28
local CC_TARGET_TINT = Color3.fromRGB(255, 232, 236)

local COLORS = UiTheme.COLORS
local rng = Random.new()

local started = false
local localPlayer: Player? = nil
local screenGui: ScreenGui? = nil
local hitGroup: CanvasGroup? = nil
local lowGroup: CanvasGroup? = nil
local healthHud: HealthHud.HealthHudHandle? = nil
local lowHealthCorrection: ColorCorrectionEffect? = nil
local ccTween: Tween? = nil
local ccGeneration = 0

local currentHumanoid: Humanoid? = nil
local healthConnection: RBXScriptConnection? = nil
local characterAddedConnection: RBXScriptConnection? = nil
local missionConnection: RBXScriptConnection? = nil
local previousHealth = 100
local maxHealth = CombatConfig.PLAYER.MAX_HEALTH
local lowHealthActive = false
local hitAlpha = 0
local lowAlpha = 0

local flinchSpring: Spring.Spring<Vector3> = Spring.new(Vector3.zero, FLINCH_FREQUENCY, FLINCH_DAMPING)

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

local function buildVignetteLayer(gui: ScreenGui, layerName: string, zIndex: number): CanvasGroup
	local group = Instance.new("CanvasGroup")
	group.Name = layerName
	group.Size = UDim2.fromScale(1, 1)
	group.BackgroundTransparency = 1
	group.BorderSizePixel = 0
	group.GroupTransparency = 1
	group.Active = false
	group.Visible = false
	group.ZIndex = zIndex
	group.Parent = gui

	addVignetteBar(group, layerName .. "Top", UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.16), 90, 0.05, 1)
	addVignetteBar(group, layerName .. "Bottom", UDim2.fromScale(0, 0.84), UDim2.fromScale(1, 0.16), 90, 1, 0.05)
	addVignetteBar(group, layerName .. "Left", UDim2.fromScale(0, 0), UDim2.fromScale(0.12, 1), 0, 0.05, 1)
	addVignetteBar(group, layerName .. "Right", UDim2.fromScale(0.88, 0), UDim2.fromScale(0.12, 1), 0, 1, 0.05)
	return group
end

local function buildUi(): ()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "DamageFeedback"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 6
	gui.Parent = playerGui
	screenGui = gui

	lowGroup = buildVignetteLayer(gui, "LowHealthVignette", 1)
	hitGroup = buildVignetteLayer(gui, "HitVignette", 2)
end

local function ensureLowHealthCorrection(): ColorCorrectionEffect
	local existing = Lighting:FindFirstChild(COLOR_CORRECTION_NAME)
	local effect: ColorCorrectionEffect
	if existing ~= nil and existing:IsA("ColorCorrectionEffect") then
		effect = existing
	else
		if existing ~= nil then
			existing:Destroy()
		end
		effect = Instance.new("ColorCorrectionEffect")
		effect.Name = COLOR_CORRECTION_NAME
		effect.Parent = Lighting
	end
	effect.Brightness = 0
	effect.Contrast = 0
	effect.Saturation = 0
	effect.TintColor = Color3.new(1, 1, 1)
	effect.Enabled = false
	lowHealthCorrection = effect
	return effect
end

local function cancelColorTween(): ()
	ccGeneration += 1
	if ccTween ~= nil then
		ccTween:Cancel()
		ccTween = nil
	end
end

local function resetColorCorrection(): ()
	cancelColorTween()
	local effect = lowHealthCorrection
	if effect == nil or effect.Parent == nil then
		return
	end
	effect.Brightness = 0
	effect.Contrast = 0
	effect.Saturation = 0
	effect.TintColor = Color3.new(1, 1, 1)
	effect.Enabled = false
end

local function applyLowHealthCorrection(active: boolean, immediate: boolean): ()
	local effect = lowHealthCorrection
	if effect == nil or effect.Parent == nil then
		return
	end
	cancelColorTween()

	if active then
		effect.Enabled = true
		if immediate then
			effect.Brightness = CC_TARGET_BRIGHTNESS
			effect.Contrast = CC_TARGET_CONTRAST
			effect.Saturation = CC_TARGET_SATURATION
			effect.TintColor = CC_TARGET_TINT
			return
		end
		local tween = TweenService:Create(
			effect,
			TweenInfo.new(CC_TWEEN_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{
				Brightness = CC_TARGET_BRIGHTNESS,
				Contrast = CC_TARGET_CONTRAST,
				Saturation = CC_TARGET_SATURATION,
				TintColor = CC_TARGET_TINT,
			}
		)
		ccTween = tween
		tween:Play()
		return
	end

	if immediate then
		effect.Brightness = 0
		effect.Contrast = 0
		effect.Saturation = 0
		effect.TintColor = Color3.new(1, 1, 1)
		effect.Enabled = false
		return
	end

	local generation = ccGeneration
	local tween = TweenService:Create(
		effect,
		TweenInfo.new(CC_TWEEN_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{
			Brightness = 0,
			Contrast = 0,
			Saturation = 0,
			TintColor = Color3.new(1, 1, 1),
		}
	)
	ccTween = tween
	tween.Completed:Connect(function()
		if generation == ccGeneration and effect.Parent ~= nil then
			effect.Enabled = false
		end
	end)
	tween:Play()
end

local function setLowHealth(active: boolean, immediate: boolean?): ()
	local isImmediate = immediate == true
	if lowHealthActive == active and not isImmediate then
		return
	end
	lowHealthActive = active
	applyLowHealthCorrection(active, isImmediate)
	if isImmediate and not active then
		lowAlpha = 0
	end
end

local function clearTransientFeedback(): ()
	hitAlpha = 0
	lowAlpha = 0
	lowHealthActive = false
	flinchSpring:SnapTo(Vector3.zero)
	local hit = hitGroup
	if hit ~= nil and hit.Parent ~= nil then
		hit.Visible = false
		hit.GroupTransparency = 1
	end
	local low = lowGroup
	if low ~= nil and low.Parent ~= nil then
		low.Visible = false
		low.GroupTransparency = 1
	end
	resetColorCorrection()
end

local function triggerDamageFeedback(damage: number): ()
	local clampedDamage = math.max(0.01, damage)
	hitAlpha = math.max(hitAlpha, math.clamp(0.55 + clampedDamage / 60, 0.55, 0.95))

	local intensity = math.clamp(clampedDamage / 22, 0.45, 1.45)
	flinchSpring:Impulse(
		Vector3.new(
			math.rad(3.2) * intensity,
			math.rad(rng:NextNumber(-1.1, 1.1)) * intensity,
			math.rad(rng:NextNumber(-1.5, 1.5)) * intensity
		)
	)
	SoundHelper.play("PlayerDamage", { volume = 0.65, playbackSpeed = rng:NextNumber(0.96, 1.04) })
end

local function updateHealthVisuals(newHealth: number): ()
	local hud = healthHud
	if hud ~= nil then
		hud.update(newHealth, maxHealth)
	end
	local ratio = if maxHealth > 0 then newHealth / maxHealth else 0
	setLowHealth(ratio < LOW_HEALTH_THRESHOLD and ratio > 0, false)
end

local function onCharacter(character: Model): ()
	if healthConnection ~= nil then
		healthConnection:Disconnect()
		healthConnection = nil
	end
	currentHumanoid = nil
	clearTransientFeedback()

	local humanoidInstance = character:FindFirstChildOfClass("Humanoid")
	if humanoidInstance == nil then
		previousHealth = CombatConfig.PLAYER.MAX_HEALTH
		maxHealth = CombatConfig.PLAYER.MAX_HEALTH
		updateHealthVisuals(previousHealth)
		return
	end
	local humanoid = humanoidInstance :: Humanoid
	currentHumanoid = humanoid
	maxHealth = math.max(1, humanoid.MaxHealth)
	previousHealth = humanoid.Health
	updateHealthVisuals(previousHealth)

	healthConnection = humanoid.HealthChanged:Connect(function(newHealth: number)
		if currentHumanoid ~= humanoid then
			return
		end
		local oldHealth = previousHealth
		previousHealth = newHealth
		if newHealth < (oldHealth - 0.05) and oldHealth > 0 then
			triggerDamageFeedback(oldHealth - newHealth)
		end
		updateHealthVisuals(newHealth)
	end)
end

local function disableCoreHealthGui(): ()
	task.spawn(function()
		for _ = 1, 20 do
			if not started then
				return
			end
			local success = pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
			end)
			if success then
				return
			end
			task.wait(0.1)
		end
	end)
end

local function onRenderStep(deltaTime: number): ()
	if not started then
		return
	end
	local dt = math.clamp(deltaTime, 0, 0.1)
	local now = os.clock()

	flinchSpring.Target = Vector3.zero
	flinchSpring:Step(dt)

	hitAlpha *= math.exp(-HIT_DECAY_RATE * dt)
	local hit = hitGroup
	if hit ~= nil and hit.Parent ~= nil then
		if hitAlpha <= 0.005 then
			hitAlpha = 0
			hit.Visible = false
			hit.GroupTransparency = 1
		else
			hit.Visible = true
			hit.GroupTransparency = 1 - math.clamp(hitAlpha, 0, 1)
		end
	end

	local lowTarget = if lowHealthActive then 1 else 0
	lowAlpha += (lowTarget - lowAlpha) * (1 - math.exp(-LOW_VIGNETTE_RATE * dt))
	local low = lowGroup
	if low ~= nil and low.Parent ~= nil then
		local breath = 0.72 + 0.28 * math.sin(now * 2.8)
		local lowVisualAlpha = lowAlpha * breath * 0.55
		if lowVisualAlpha <= 0.005 then
			low.Visible = false
			low.GroupTransparency = 1
		else
			low.Visible = true
			low.GroupTransparency = 1 - math.clamp(lowVisualAlpha, 0, 1)
		end
	end
end

function DamageFeedbackController.getCameraFlinchOffset(): Vector3
	if not started then
		return Vector3.zero
	end
	return flinchSpring.Value
end

function DamageFeedbackController.reset(): ()
	clearTransientFeedback()
end

function DamageFeedbackController.start(): ()
	if started then
		return
	end
	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	localPlayer = player
	started = true
	lowHealthActive = false
	hitAlpha = 0
	lowAlpha = 0
	flinchSpring:SnapTo(Vector3.zero)

	buildUi()
	healthHud = HealthHud.create()
	ensureLowHealthCorrection()
	disableCoreHealthGui()

	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value - 2, onRenderStep)

	characterAddedConnection = player.CharacterAdded:Connect(onCharacter)
	missionConnection = Remotes.getMissionStateChanged().OnClientEvent:Connect(function(event: unknown)
		if typeof(event) ~= "table" then
			return
		end
		local state = (event :: any).state
		if state == "Active" or state == "Failed" or state == "Completed" then
			clearTransientFeedback()
		end
	end)

	if player.Character ~= nil then
		onCharacter(player.Character)
	else
		previousHealth = CombatConfig.PLAYER.MAX_HEALTH
		maxHealth = CombatConfig.PLAYER.MAX_HEALTH
		updateHealthVisuals(previousHealth)
	end
end

function DamageFeedbackController.stop(): ()
	if not started then
		return
	end
	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)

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

	clearTransientFeedback()
	if lowHealthCorrection ~= nil then
		lowHealthCorrection:Destroy()
		lowHealthCorrection = nil
	end
	if healthHud ~= nil then
		healthHud.destroy()
		healthHud = nil
	end
	if screenGui ~= nil then
		screenGui:Destroy()
		screenGui = nil
	end
	hitGroup = nil
	lowGroup = nil
	currentHumanoid = nil
	localPlayer = nil
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, true)
	end)
end

return DamageFeedbackController
