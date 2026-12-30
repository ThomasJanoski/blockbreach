--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local WeaponFeedbackController = require(script.Parent.WeaponFeedbackController)

local WeaponEffectsController = {}

local RENDER_BIND_NAME = "BlockBreachWeaponEffects"
local FLASH_DURATION = 0.04
local TRACER_LIFETIME = 0.09
local MAX_TRACER_RIGS = 8
local MAX_IMPACT_RIGS = 8
local MUZZLE_SMOKE_COLOR = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(205, 210, 216)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(150, 158, 168)),
})

local FLASH_COLOR = Color3.fromRGB(255, 205, 120)
local TRACER_COLOR = Color3.fromRGB(255, 232, 180)
local SURFACE_SPARK_COLORS = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 235, 180)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(255, 170, 80)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(130, 80, 40)),
})
local GUARD_SPARK_COLORS = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 190, 190)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(255, 70, 90)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 30, 45)),
})

type TracerRig = {
	part: Part,
	fromAttachment: Attachment,
	toAttachment: Attachment,
	beam: Beam,
	active: boolean,
	startedAt: number,
	lifetime: number,
}

type ImpactRig = {
	part: Part,
	emitter: ParticleEmitter,
}

local started = false
local rng = Random.new()
local shotUnsubscribe: (() -> ())? = nil

local fxFolder: Folder? = nil
local flashFolder: Folder? = nil
local flashCore: Part? = nil
local flashFlareA: Part? = nil
local flashFlareB: Part? = nil
local flashLight: PointLight? = nil
local flashUntil = 0
local flashRoll = 0
local smokePart: Part? = nil
local smokeEmitter: ParticleEmitter? = nil

local tracerPool: { TracerRig } = {}
local impactPool: { ImpactRig } = {}
local impactCursor = 0

local function configureFxPart(part: Part, size: Vector3, color: Color3): ()
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Size = size
	part.Transparency = 1
end

local function ensureFlashFolder(): boolean
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return false
	end
	local folder = flashFolder
	if folder ~= nil and folder.Parent == camera and flashCore ~= nil and flashCore.Parent ~= nil then
		return true
	end
	if folder ~= nil then
		folder:Destroy()
	end
	folder = Instance.new("Folder")
	folder.Name = "WeaponMuzzleFlash"
	folder.Parent = camera
	flashFolder = folder

	local core = Instance.new("Part")
	core.Name = "FlashCore"
	configureFxPart(core, Vector3.new(0.07, 0.07, 0.12), FLASH_COLOR)
	core.Parent = folder
	flashCore = core

	local flareA = Instance.new("Part")
	flareA.Name = "FlashFlareA"
	configureFxPart(flareA, Vector3.new(0.26, 0.028, 0.012), FLASH_COLOR)
	flareA.Parent = folder
	flashFlareA = flareA

	local flareB = Instance.new("Part")
	flareB.Name = "FlashFlareB"
	configureFxPart(flareB, Vector3.new(0.028, 0.26, 0.012), FLASH_COLOR)
	flareB.Parent = folder
	flashFlareB = flareB

	local light = Instance.new("PointLight")
	light.Name = "FlashLight"
	light.Color = FLASH_COLOR
	light.Brightness = 5
	light.Range = 9
	light.Shadows = false
	light.Enabled = false
	light.Parent = core
	flashLight = light
	return true
end

local function turnOffFlash(): ()
	local core = flashCore
	if core ~= nil and core.Parent ~= nil then
		core.Transparency = 1
	end
	local flareA = flashFlareA
	if flareA ~= nil and flareA.Parent ~= nil then
		flareA.Transparency = 1
	end
	local flareB = flashFlareB
	if flareB ~= nil and flareB.Parent ~= nil then
		flareB.Transparency = 1
	end
	local light = flashLight
	if light ~= nil and light.Parent ~= nil then
		light.Enabled = false
	end
end

local function ensureFxFolder(): Folder?
	local folder = fxFolder
	if folder ~= nil and folder.Parent ~= nil then
		return folder
	end
	folder = Instance.new("Folder")
	folder.Name = "ClientWeaponFx"
	folder.Parent = Workspace
	fxFolder = folder
	return folder
end

local function ensureMuzzleSmoke(): boolean
	local part = smokePart
	local emitter = smokeEmitter
	if
		part ~= nil
		and part.Parent ~= nil
		and emitter ~= nil
		and emitter.Parent ~= nil
	then
		return true
	end
	local folder = ensureFxFolder()
	if folder == nil then
		return false
	end

	part = Instance.new("Part")
	part.Name = "MuzzleSmokeEmitter"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Transparency = 1
	part.Size = Vector3.new(0.05, 0.05, 0.05)
	part.CFrame = CFrame.new(0, -1000, 0)
	part.Parent = folder

	emitter = Instance.new("ParticleEmitter")
	emitter.Name = "MuzzleSmoke"
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.Lifetime = NumberRange.new(0.25, 0.45)
	emitter.Speed = NumberRange.new(1.2, 2.4)
	emitter.SpreadAngle = Vector2.new(14, 14)
	emitter.Acceleration = Vector3.new(0, 2, 0)
	emitter.Drag = 3
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.015),
		NumberSequenceKeypoint.new(0.5, 0.07),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.45, 0.75),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Color = MUZZLE_SMOKE_COLOR
	emitter.LightEmission = 0
	emitter.LightInfluence = 0.4
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.Parent = part

	smokePart = part
	smokeEmitter = emitter
	return true
end

local function createTracerRig(): TracerRig?
	local folder = ensureFxFolder()
	if folder == nil then
		return nil
	end

	local part = Instance.new("Part")
	part.Name = "WeaponTracer"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Size = Vector3.new(0.1, 0.1, 0.1)
	part.Transparency = 1
	part.Parent = folder

	local fromAttachment = Instance.new("Attachment")
	fromAttachment.Name = "From"
	fromAttachment.Parent = part

	local toAttachment = Instance.new("Attachment")
	toAttachment.Name = "To"
	toAttachment.Parent = part

	local beam = Instance.new("Beam")
	beam.Name = "TracerBeam"
	beam.FaceCamera = true
	beam.Segments = 1
	beam.Width0 = 0.05
	beam.Width1 = 0.02
	beam.Color = ColorSequence.new(TRACER_COLOR)
	beam.LightEmission = 0.9
	beam.LightInfluence = 0
	beam.Transparency = NumberSequence.new(1)
	beam.Enabled = false
	beam.Attachment0 = fromAttachment
	beam.Attachment1 = toAttachment
	beam.Parent = part

	return {
		part = part,
		fromAttachment = fromAttachment,
		toAttachment = toAttachment,
		beam = beam,
		active = false,
		startedAt = 0,
		lifetime = TRACER_LIFETIME,
	}
end

local function acquireTracerRig(): TracerRig?
	for _, rig in ipairs(tracerPool) do
		if not rig.active then
			return rig
		end
	end
	if #tracerPool < MAX_TRACER_RIGS then
		local rig = createTracerRig()
		if rig ~= nil then
			table.insert(tracerPool, rig)
		end
		return rig
	end
	local oldest = tracerPool[1]
	for _, rig in ipairs(tracerPool) do
		if rig.startedAt < oldest.startedAt then
			oldest = rig
		end
	end
	return oldest
end

local function deactivateTracer(rig: TracerRig): ()
	rig.active = false
	rig.beam.Enabled = false
	rig.beam.Transparency = NumberSequence.new(1)
end

local function createImpactRig(): ImpactRig?
	local folder = ensureFxFolder()
	if folder == nil then
		return nil
	end

	local part = Instance.new("Part")
	part.Name = "WeaponImpact"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Size = Vector3.new(0.05, 0.05, 0.05)
	part.Transparency = 1
	part.CFrame = CFrame.new(0, -1000, 0)
	part.Parent = folder

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "ImpactSparks"
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.Lifetime = NumberRange.new(0.12, 0.26)
	emitter.Speed = NumberRange.new(5, 11)
	emitter.SpreadAngle = Vector2.new(36, 36)
	emitter.Acceleration = Vector3.new(0, -18, 0)
	emitter.Drag = 4
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.055),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(0.6, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Color = SURFACE_SPARK_COLORS
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.Parent = part

	return {
		part = part,
		emitter = emitter,
	}
end

local function acquireImpactRig(): ImpactRig?
	if #impactPool < MAX_IMPACT_RIGS then
		local rig = createImpactRig()
		if rig ~= nil then
			table.insert(impactPool, rig)
		end
		return rig
	end
	impactCursor = (impactCursor % #impactPool) + 1
	return impactPool[impactCursor]
end

local function updateTracers(now: number): ()
	for _, rig in ipairs(tracerPool) do
		if rig.active then
			local alpha = (now - rig.startedAt) / rig.lifetime
			if alpha >= 1 then
				deactivateTracer(rig)
			else
				rig.beam.Transparency = NumberSequence.new(0.1 + 0.9 * alpha)
				rig.beam.Width0 = 0.05 * (1 - 0.5 * alpha)
				rig.beam.Width1 = 0.02 * (1 - 0.5 * alpha)
			end
		end
	end
end

local function onRenderStep(deltaTime: number): ()
	if not started then
		return
	end
	local now = os.clock()

	if now < flashUntil then
		local camera = Workspace.CurrentCamera
		local muzzleCFrame = WeaponFeedbackController.getMuzzleCFrame()
		local core = flashCore
		local flareA = flashFlareA
		local flareB = flashFlareB
		local light = flashLight
		if
			camera ~= nil
			and muzzleCFrame ~= nil
			and core ~= nil
			and core.Parent ~= nil
			and flareA ~= nil
			and flareA.Parent ~= nil
			and flareB ~= nil
			and flareB.Parent ~= nil
		then
			local coreCFrame = muzzleCFrame * CFrame.new(0, 0, -0.06)
			core.CFrame = coreCFrame
			core.Transparency = 0.05

			local flareCFrame = CFrame.new(coreCFrame.Position + camera.CFrame.LookVector * 0.07)
				* camera.CFrame.Rotation
				* CFrame.Angles(0, 0, flashRoll)
			flareA.CFrame = flareCFrame
			flareA.Transparency = 0.12
			flareB.CFrame = flareCFrame * CFrame.Angles(0, 0, math.pi * 0.5)
			flareB.Transparency = 0.12

			if light ~= nil and light.Parent ~= nil then
				light.Enabled = true
			end
		else
			turnOffFlash()
		end
	else
		turnOffFlash()
	end

	updateTracers(now)
end

function WeaponEffectsController.playMuzzleFlash(_adsActive: boolean): ()
	if not started then
		return
	end
	if not ensureFlashFolder() then
		return
	end
	flashUntil = os.clock() + FLASH_DURATION
	flashRoll = rng:NextNumber(0, math.pi * 2)
end

function WeaponEffectsController.playMuzzleSmoke(): ()
	if not started or not ensureMuzzleSmoke() then
		return
	end
	local muzzleCFrame = WeaponFeedbackController.getMuzzleCFrame()
	local part = smokePart
	local emitter = smokeEmitter
	if muzzleCFrame == nil or part == nil or emitter == nil then
		return
	end
	part.CFrame = muzzleCFrame
	emitter:Emit(rng:NextInteger(3, 5))
end

function WeaponEffectsController.playTracer(from: Vector3, to: Vector3): ()
	if not started then
		return
	end
	local delta = to - from
	local distance = delta.Magnitude
	if distance < 0.5 then
		return
	end
	local rig = acquireTracerRig()
	if rig == nil then
		return
	end

	local midpoint = from:Lerp(to, 0.5)
	rig.part.CFrame = CFrame.lookAt(midpoint, to)
	rig.fromAttachment.Position = Vector3.new(0, 0, distance * 0.5)
	rig.toAttachment.Position = Vector3.new(0, 0, -distance * 0.5)
	rig.active = true
	rig.startedAt = os.clock()
	rig.lifetime = TRACER_LIFETIME
	rig.beam.Enabled = true
	rig.beam.Transparency = NumberSequence.new(0.1)
	rig.beam.Width0 = 0.05
	rig.beam.Width1 = 0.02
end

function WeaponEffectsController.playImpact(position: Vector3, normal: Vector3, hitGuard: boolean): ()
	if not started then
		return
	end
	if normal.Magnitude < 0.001 then
		return
	end
	local unitNormal = normal.Unit
	local rig = acquireImpactRig()
	if rig == nil then
		return
	end

	local base = position + unitNormal * 0.03
	rig.part.CFrame = CFrame.lookAt(base, base + unitNormal)
	rig.emitter.Color = if hitGuard then GUARD_SPARK_COLORS else SURFACE_SPARK_COLORS
	rig.emitter:Emit(rng:NextInteger(6, 9))
end

function WeaponEffectsController.reset(): ()
	flashUntil = 0
	turnOffFlash()
	for _, rig in ipairs(tracerPool) do
		if rig.active then
			deactivateTracer(rig)
		end
	end
	for _, rig in ipairs(impactPool) do
		if rig.emitter.Parent ~= nil then
			rig.emitter:Clear()
		end
	end
	local emitter = smokeEmitter
	if emitter ~= nil and emitter.Parent ~= nil then
		emitter:Clear()
	end
end

function WeaponEffectsController.start(): ()
	if started then
		return
	end
	started = true
	ensureFxFolder()
	ensureFlashFolder()
	shotUnsubscribe = WeaponFeedbackController.onShotFired(function(adsActive: boolean)
		WeaponEffectsController.playMuzzleFlash(adsActive)
		WeaponEffectsController.playMuzzleSmoke()
	end)
	RunService:BindToRenderStep(RENDER_BIND_NAME, Enum.RenderPriority.Camera.Value + 4, onRenderStep)
end

function WeaponEffectsController.stop(): ()
	if not started then
		return
	end
	started = false
	RunService:UnbindFromRenderStep(RENDER_BIND_NAME)
	if shotUnsubscribe ~= nil then
		shotUnsubscribe()
		shotUnsubscribe = nil
	end
	WeaponEffectsController.reset()
	if flashFolder ~= nil then
		flashFolder:Destroy()
		flashFolder = nil
	end
	flashCore = nil
	flashFlareA = nil
	flashFlareB = nil
	flashLight = nil
	smokePart = nil
	smokeEmitter = nil
	table.clear(tracerPool)
	table.clear(impactPool)
	impactCursor = 0
	if fxFolder ~= nil then
		fxFolder:Destroy()
		fxFolder = nil
	end
end

return WeaponEffectsController
