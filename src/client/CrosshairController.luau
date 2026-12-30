--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiTheme = require(Shared.UiTheme)

local MissionController = require(script.Parent.MissionController)
local TabletController = require(script.Parent.TabletController)
local ViewmodelController = require(script.Parent.ViewmodelController)
local WeaponFeedbackController = require(script.Parent.WeaponFeedbackController)

local CrosshairController = {}

local RENDER_BIND_NAME = "BlockBreachCrosshair"
local BASE_GAP = 5
local SPEED_GAP = 5
local MAX_BLOOM = 10
local BLOOM_ON_SHOT = 4.8
local BLOOM_DECAY_RATE = 12
local GAP_SMOOTH_RATE = 24
local ALPHA_SMOOTH_RATE = 18

local HITMARKER_DURATION = 0.12
local HITMARKER_RADIUS = 8
local HITMARKER_LENGTH = 7
local HITMARKER_THICKNESS = 2

type Tick = {
	frame: Frame,
	stroke: UIStroke,
	anchor: Vector2,
	offsetDirection: Vector2,
}

local started = false
local localPlayer: Player? = nil
local screenGui: ScreenGui? = nil
local root: Frame? = nil
local ticks: { Tick } = {}
local shotUnsubscribe: (() -> ())? = nil
local guardHitUnsubscribe: (() -> ())? = nil

local currentGap = BASE_GAP
local currentAlpha = 0
local bloom = 0

type HitStroke = {
	frame: Frame,
	stroke: UIStroke,
}

local hitmarkerRoot: Frame? = nil
local hitmarkerScale: UIScale? = nil
local hitStrokes: { HitStroke } = {}
local hitStartedAt = 0
local hitUntil = 0
local hitColor = UiTheme.COLORS.TextPrimary

local function createTick(parent: Frame, name: string, size: Vector2, anchor: Vector2, direction: Vector2): Tick
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.AnchorPoint = anchor
	frame.Size = UDim2.fromOffset(size.X, size.Y)
	frame.BackgroundColor3 = UiTheme.COLORS.TextPrimary
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Parent = parent

	local stroke = Instance.new("UIStroke")
	stroke.Color = UiTheme.COLORS.Background
	stroke.Thickness = 1
	stroke.Transparency = 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = frame

	return {
		frame = frame,
		stroke = stroke,
		anchor = anchor,
		offsetDirection = direction,
	}
end

local buildHitmarker: (ScreenGui) -> ()

local function buildUi(): ()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "CrosshairHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 3
	gui.Parent = playerGui
	screenGui = gui

	local center = Instance.new("Frame")
	center.Name = "CrosshairRoot"
	center.AnchorPoint = Vector2.new(0.5, 0.5)
	center.Position = UDim2.fromScale(0.5, 0.5)
	center.Size = UDim2.fromOffset(0, 0)
	center.BackgroundTransparency = 1
	center.BorderSizePixel = 0
	center.Visible = false
	center.Parent = gui
	root = center

	table.clear(ticks)
	table.insert(ticks, createTick(center, "TickTop", Vector2.new(2, 8), Vector2.new(0.5, 1), Vector2.new(0, -1)))
	table.insert(ticks, createTick(center, "TickBottom", Vector2.new(2, 8), Vector2.new(0.5, 0), Vector2.new(0, 1)))
	table.insert(ticks, createTick(center, "TickLeft", Vector2.new(8, 2), Vector2.new(1, 0.5), Vector2.new(-1, 0)))
	table.insert(ticks, createTick(center, "TickRight", Vector2.new(8, 2), Vector2.new(0, 0.5), Vector2.new(1, 0)))

	buildHitmarker(gui)
end

function buildHitmarker(gui: ScreenGui): ()
	local hitRoot = Instance.new("Frame")
	hitRoot.Name = "HitmarkerRoot"
	hitRoot.AnchorPoint = Vector2.new(0.5, 0.5)
	hitRoot.Position = UDim2.fromScale(0.5, 0.5)
	hitRoot.Size = UDim2.fromOffset(0, 0)
	hitRoot.BackgroundTransparency = 1
	hitRoot.BorderSizePixel = 0
	hitRoot.Visible = false
	hitRoot.ZIndex = 4
	hitRoot.Parent = gui
	hitmarkerRoot = hitRoot

	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = hitRoot
	hitmarkerScale = scale

	table.clear(hitStrokes)
	local diagonal = 1 / math.sqrt(2)
	local corners = {
		{ x = -diagonal, y = -diagonal, rotation = -45 },
		{ x = diagonal, y = -diagonal, rotation = 45 },
		{ x = -diagonal, y = diagonal, rotation = 45 },
		{ x = diagonal, y = diagonal, rotation = -45 },
	}
	for index, corner in ipairs(corners) do
		local frame = Instance.new("Frame")
		frame.Name = "HitStroke" .. tostring(index)
		frame.AnchorPoint = Vector2.new(0.5, 0.5)
		frame.Position = UDim2.fromOffset(corner.x * HITMARKER_RADIUS, corner.y * HITMARKER_RADIUS)
		frame.Size = UDim2.fromOffset(HITMARKER_THICKNESS, HITMARKER_LENGTH)
		frame.Rotation = corner.rotation
		frame.BackgroundColor3 = UiTheme.COLORS.TextPrimary
		frame.BackgroundTransparency = 1
		frame.BorderSizePixel = 0
		frame.ZIndex = 4
		frame.Parent = hitRoot

		local line = Instance.new("UIStroke")
		line.Color = UiTheme.COLORS.Background
		line.Thickness = 1
		line.Transparency = 1
		line.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		line.Parent = frame

		table.insert(hitStrokes, { frame = frame, stroke = line })
	end
end

local function triggerHitmarker(neutralized: boolean): ()
	hitStartedAt = os.clock()
	hitUntil = hitStartedAt + HITMARKER_DURATION
	hitColor = if neutralized then UiTheme.COLORS.Danger else UiTheme.COLORS.TextPrimary
	local root = hitmarkerRoot
	if root == nil or root.Parent == nil then
		return
	end
	local scale = hitmarkerScale
	if scale ~= nil then
		scale.Scale = 1.16
	end
	for _, item in ipairs(hitStrokes) do
		item.frame.BackgroundColor3 = hitColor
		item.frame.BackgroundTransparency = 0
		item.stroke.Transparency = 0.4
	end
	root.Visible = true
end

local function onRenderStep(deltaTime: number): ()
	if not started then
		return
	end
	local center = root
	if center == nil or center.Parent == nil then
		return
	end

	local dt = math.clamp(deltaTime, 0, 0.1)
	bloom *= math.exp(-BLOOM_DECAY_RATE * dt)

	local adsActive = ViewmodelController.isAdsActive()
	local blocked = MissionController.isEnded()
		or TabletController.isRaised()
		or not ViewmodelController.isEquipped()

	local speedGap = 0
	local player = localPlayer
	if player ~= nil then
		local character = player.Character
		if character ~= nil then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if humanoid == nil or humanoid.Health <= 0 then
				blocked = true
			end
			local rootPart = character:FindFirstChild("HumanoidRootPart")
			if not blocked and not adsActive and rootPart ~= nil and rootPart:IsA("BasePart") then
				local velocity = rootPart.AssemblyLinearVelocity
				local horizontal = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
				speedGap = math.clamp(horizontal / 24, 0, 1) * SPEED_GAP
			end
		end
	end

	local targetGap = BASE_GAP + speedGap + bloom
	local targetAlpha = 1
	if adsActive then
		targetGap = 0
		targetAlpha = 0
	elseif blocked then
		targetGap = BASE_GAP
		targetAlpha = 0
	end

	currentGap += (targetGap - currentGap) * (1 - math.exp(-GAP_SMOOTH_RATE * dt))
	currentAlpha += (targetAlpha - currentAlpha) * (1 - math.exp(-ALPHA_SMOOTH_RATE * dt))

	if currentAlpha <= 0.01 and targetAlpha == 0 then
		center.Visible = false
		currentAlpha = 0
	else
		center.Visible = true
		for _, tick in ipairs(ticks) do
			local tickFrame = tick.frame
			tickFrame.Position = UDim2.fromOffset(
				tick.offsetDirection.X * currentGap,
				tick.offsetDirection.Y * currentGap
			)
			tickFrame.BackgroundTransparency = 1 - currentAlpha
			tick.stroke.Transparency = 1 - currentAlpha * 0.65
		end
	end

	if blocked then
		hitUntil = 0
	end
	local hitRoot = hitmarkerRoot
	if hitRoot ~= nil and hitRoot.Parent ~= nil then
		local now = os.clock()
		if now >= hitUntil then
			hitRoot.Visible = false
		else
			local elapsed = now - hitStartedAt
			local progress = math.clamp(elapsed / HITMARKER_DURATION, 0, 1)
			local fade = if progress < 0.55 then 1 else 1 - (progress - 0.55) / 0.45
			hitRoot.Visible = true
			local scale = hitmarkerScale
			if scale ~= nil then
				scale.Scale = 1.16 - 0.16 * math.min(progress / 0.35, 1)
			end
			for _, item in ipairs(hitStrokes) do
				item.frame.BackgroundColor3 = hitColor
				item.frame.BackgroundTransparency = 1 - fade
				item.stroke.Transparency = 1 - fade * 0.6
			end
		end
	end
end

function CrosshairController.start(): ()
	if started then
		return
	end
	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	localPlayer = player
	started = true
	currentGap = BASE_GAP
	currentAlpha = 0
	bloom = 0

	buildUi()
	shotUnsubscribe = WeaponFeedbackController.onShotFired(function(_adsActive: boolean)
		bloom = math.min(MAX_BLOOM, bloom + BLOOM_ON_SHOT)
	end)
	guardHitUnsubscribe = WeaponFeedbackController.onGuardHit(triggerHitmarker)

	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 4, onRenderStep)
end

function CrosshairController.stop(): ()
	if not started then
		return
	end
	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)
	if shotUnsubscribe ~= nil then
		shotUnsubscribe()
		shotUnsubscribe = nil
	end
	if guardHitUnsubscribe ~= nil then
		guardHitUnsubscribe()
		guardHitUnsubscribe = nil
	end
	if screenGui ~= nil then
		screenGui:Destroy()
		screenGui = nil
	end
	root = nil
	hitmarkerRoot = nil
	hitmarkerScale = nil
	table.clear(hitStrokes)
	hitStartedAt = 0
	hitUntil = 0
	localPlayer = nil
end

return CrosshairController
