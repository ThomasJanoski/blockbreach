--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AssetIds = require(Shared.AssetIds)

export type SoundOptions = {
	volume: number?,
	playbackSpeed: number?,
	looped: boolean?,
}

export type SoundHandle = {
	stop: () -> (),
	destroy: () -> (),
}

local OUTPUT_NAME = "BlockBreachAudioOutput"
local FALLBACK_CLEANUP_SECONDS = 30

local SoundHelper = {}

local function normalizeAssetId(raw: unknown): string?
	if typeof(raw) == "number" then
		if raw ~= raw or raw == math.huge or raw == -math.huge or raw <= 0 then
			return nil
		end
		return "rbxassetid://" .. tostring(math.floor(raw))
	end
	if typeof(raw) ~= "string" then
		return nil
	end

	local trimmed = string.match(raw, "^%s*(.-)%s*$")
	if trimmed == nil or trimmed == "" then
		return nil
	end
	if string.match(trimmed, "^%d+$") ~= nil then
		return "rbxassetid://" .. trimmed
	end
	return trimmed
end

local function resolveAudioId(slotName: string): string?
	local raw = (AssetIds.Audio :: any)[slotName]
	return normalizeAssetId(raw)
end

local function ensureOutput(): AudioDeviceOutput?
	if not game:GetService("RunService"):IsClient() then
		return nil
	end
	local existing = SoundService:FindFirstChild(OUTPUT_NAME)
	if existing ~= nil and existing:IsA("AudioDeviceOutput") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local output = Instance.new("AudioDeviceOutput")
	output.Name = OUTPUT_NAME
	output.Parent = SoundService
	return output
end

local function makeProbe(assetId: string, slotName: string, looped: boolean): AudioPlayer
	-- The probe reads configuration from AssetIds; it is never parented or played while empty.
	local player = Instance.new("AudioPlayer")
	player.Name = "BlockBreachSfx_" .. slotName
	player.Asset = assetId
	player.Looping = looped
	return player
end

local function normalizeOptions(options: SoundOptions?): (number, number, boolean)
	local volume = if options ~= nil and typeof(options.volume) == "number" then options.volume else 0.6
	local speed = if options ~= nil and typeof(options.playbackSpeed) == "number" then options.playbackSpeed else 1
	local looped = options ~= nil and options.looped == true
	return math.clamp(volume, 0, 10), math.clamp(speed, 0, 20), looped
end

local function buildHandle(cleanup: () -> (), player: AudioPlayer): SoundHandle
	local cleaned = false
	local function runCleanup()
		if cleaned then
			return
		end
		cleaned = true
		pcall(function()
			player:Stop()
		end)
		cleanup()
	end
	return {
		stop = runCleanup,
		destroy = runCleanup,
	}
end

function SoundHelper.isConfigured(slotName: string): boolean
	return resolveAudioId(slotName) ~= nil
end

function SoundHelper.normalizeAssetId(raw: unknown): string?
	return normalizeAssetId(raw)
end

function SoundHelper.play(slotName: string, options: SoundOptions?): SoundHandle?
	local assetId = resolveAudioId(slotName)
	if assetId == nil then
		return nil
	end
	local output = ensureOutput()
	if output == nil then
		return nil
	end

	local volume, speed, looped = normalizeOptions(options)
	local player = makeProbe(assetId, slotName, looped)
	player.Volume = volume
	player.PlaybackSpeed = speed
	player.Parent = SoundService

	local wire = Instance.new("Wire")
	wire.Name = "BlockBreachSfxWire"
	wire.SourceInstance = player
	wire.TargetInstance = output
	wire.Parent = player

	local handle: SoundHandle
	local endedConnection: RBXScriptConnection? = nil
	local fallbackThread: thread? = nil

	local function cleanup()
		if endedConnection ~= nil then
			endedConnection:Disconnect()
			endedConnection = nil
		end
		if not looped and fallbackThread ~= nil then
			task.cancel(fallbackThread)
			fallbackThread = nil
		end
		if wire.Parent ~= nil then
			wire:Destroy()
		end
		if player.Parent ~= nil then
			player:Destroy()
		end
	end

	handle = buildHandle(cleanup, player)
	if not looped then
		endedConnection = player.Ended:Connect(function()
			handle.destroy()
		end)
		fallbackThread = task.delay(FALLBACK_CLEANUP_SECONDS, function()
			fallbackThread = nil
			handle.destroy()
		end)
	end

	player:Play()
	return handle
end

function SoundHelper.playAt(slotName: string, position: Vector3, options: SoundOptions?): SoundHandle?
	local assetId = resolveAudioId(slotName)
	if assetId == nil then
		return nil
	end
	if not game:GetService("RunService"):IsClient() then
		return nil
	end
	if typeof(position) ~= "Vector3" then
		return nil
	end
	if position.X ~= position.X or position.Y ~= position.Y or position.Z ~= position.Z then
		return nil
	end

	local volume, speed, looped = normalizeOptions(options)

	local anchor = Instance.new("Attachment")
	anchor.Name = "BlockBreachSfxAnchor"
	anchor.Position = Vector3.zero
	anchor.WorldPosition = position
	anchor.Parent = Workspace.Terrain

	local emitter = Instance.new("AudioEmitter")
	emitter.Name = "BlockBreachSfxEmitter"
	emitter.Parent = anchor

	local player = makeProbe(assetId, slotName, looped)
	player.Volume = volume
	player.PlaybackSpeed = speed
	player.Parent = SoundService

	local wire = Instance.new("Wire")
	wire.Name = "BlockBreachSfxWire"
	wire.SourceInstance = player
	wire.TargetInstance = emitter
	wire.Parent = anchor

	local handle: SoundHandle
	local endedConnection: RBXScriptConnection? = nil
	local fallbackThread: thread? = nil

	local function cleanup()
		if endedConnection ~= nil then
			endedConnection:Disconnect()
			endedConnection = nil
		end
		if not looped and fallbackThread ~= nil then
			task.cancel(fallbackThread)
			fallbackThread = nil
		end
		if wire.Parent ~= nil then
			wire:Destroy()
		end
		if player.Parent ~= nil then
			player:Destroy()
		end
		if emitter.Parent ~= nil then
			emitter:Destroy()
		end
		if anchor.Parent ~= nil then
			anchor:Destroy()
		end
	end

	handle = buildHandle(cleanup, player)
	if not looped then
		endedConnection = player.Ended:Connect(function()
			handle.destroy()
		end)
		fallbackThread = task.delay(FALLBACK_CLEANUP_SECONDS, function()
			fallbackThread = nil
			handle.destroy()
		end)
	end

	player:Play()
	return handle
end

function SoundHelper.normalizeId(raw: unknown): string?
	return normalizeAssetId(raw)
end

return SoundHelper
