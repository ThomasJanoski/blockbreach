--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local Types = require(Shared.Types)

local SoundHelper = require(script.Parent.SoundHelper)

export type ChangedCallback = (Types.SecuritySnapshot) -> ()

local SecurityStateController = {}

local started = false
local hasReceivedSnapshot = false
local snapshot: Types.SecuritySnapshot = {
	revision = 0,
	cameras = {},
	breakers = {},
}
local listeners: { ChangedCallback } = {}
local updatedConnection: RBXScriptConnection? = nil
local previousCameraStates: { [string]: Types.CameraState } = {}
local lastCameraBeepAt = -math.huge

local function isValidCameraState(value: any): boolean
	return value == "Idle"
		or value == "Suspicious"
		or value == "Alerted"
		or value == "Disabled"
		or value == "Hacked"
end

local function normalizeSnapshot(raw: any): Types.SecuritySnapshot?
	if typeof(raw) ~= "table" then
		return nil
	end
	if typeof(raw.revision) ~= "number" or typeof(raw.cameras) ~= "table" or typeof(raw.breakers) ~= "table" then
		return nil
	end

	local cameras: { Types.SecurityCameraSnapshot } = {}
	for _, item in ipairs(raw.cameras) do
		if
			typeof(item) == "table"
			and typeof(item.cameraId) == "string"
			and typeof(item.label) == "string"
			and typeof(item.isPowered) == "boolean"
			and isValidCameraState(item.state)
		then
			local breakerId: string? = nil
			if typeof(item.breakerId) == "string" and item.breakerId ~= "" then
				breakerId = item.breakerId
			end
			local hackedUntil: number? = nil
			if typeof(item.hackedUntil) == "number"
				and item.hackedUntil == item.hackedUntil
				and item.hackedUntil ~= math.huge
				and item.hackedUntil ~= -math.huge
			then
				hackedUntil = item.hackedUntil
			end
			table.insert(cameras, {
				cameraId = item.cameraId :: string,
				label = item.label :: string,
				breakerId = breakerId,
				state = item.state :: Types.CameraState,
				isPowered = item.isPowered :: boolean,
				hackedUntil = hackedUntil,
			})
		end
	end

	local breakers: { Types.PowerBreakerSnapshot } = {}
	for _, item in ipairs(raw.breakers) do
		if
			typeof(item) == "table"
			and typeof(item.breakerId) == "string"
			and typeof(item.label) == "string"
			and typeof(item.isDisabled) == "boolean"
		then
			table.insert(breakers, {
				breakerId = item.breakerId :: string,
				label = item.label :: string,
				isDisabled = item.isDisabled :: boolean,
			})
		end
	end

	return {
		revision = raw.revision :: number,
		cameras = cameras,
		breakers = breakers,
	}
end

local function emitChanged(): ()
	for _, callback in ipairs(listeners) do
		task.spawn(callback, snapshot)
	end
end

function SecurityStateController.getCameraStatus(camera: Types.SecurityCameraSnapshot): Types.SecurityCameraStatus
	if not camera.isPowered or camera.state == "Disabled" then
		return "OFFLINE"
	elseif camera.state == "Hacked" then
		return "HACKED"
	elseif camera.state == "Suspicious" then
		return "SUSPICIOUS"
	elseif camera.state == "Alerted" then
		return "ALERTED"
	end
	return "ONLINE"
end

function SecurityStateController.getSnapshot(): Types.SecuritySnapshot
	return snapshot
end

function SecurityStateController.onChanged(callback: ChangedCallback): () -> ()
	table.insert(listeners, callback)
	local connected = true
	return function()
		if not connected then
			return
		end
		connected = false
		local index = table.find(listeners, callback)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function SecurityStateController.requestRefresh(): ()
	if not started then
		return
	end
	Remotes.getRequestSecurityState():FireServer()
end

function SecurityStateController.start(): ()
	if started then
		return
	end

	started = true
	hasReceivedSnapshot = false

	updatedConnection = Remotes.getSecurityStateUpdated().OnClientEvent:Connect(function(rawSnapshot: any)
		local normalized = normalizeSnapshot(rawSnapshot)
		if normalized == nil then
			return
		end
		local shouldBeep = false
		local shouldHackPulse = false
		if hasReceivedSnapshot then
			for _, camera in ipairs(normalized.cameras) do
				local previous = previousCameraStates[camera.cameraId]
				if camera.state == "Hacked" and previous ~= "Hacked" then
					shouldHackPulse = true
				end
				if
					camera.isPowered
					and (camera.state == "Suspicious" or camera.state == "Alerted")
					and previous ~= camera.state
					and previous ~= "Alerted"
				then
					shouldBeep = true
				end
			end
		end
		table.clear(previousCameraStates)
		for _, camera in ipairs(normalized.cameras) do
			previousCameraStates[camera.cameraId] = camera.state
		end

		hasReceivedSnapshot = true
		snapshot = normalized
		if (shouldBeep or shouldHackPulse) and (os.clock() - lastCameraBeepAt) >= 0.25 then
			lastCameraBeepAt = os.clock()
			if shouldHackPulse then
				SoundHelper.play("CameraBeep", { volume = 0.45, playbackSpeed = 1.35 })
			else
				SoundHelper.play("CameraBeep", { volume = 0.55 })
			end
		end
		emitChanged()
	end)

	SecurityStateController.requestRefresh()

	task.spawn(function()
		for _ = 1, 20 do
			if not started or hasReceivedSnapshot then
				return
			end
			task.wait(0.25)
			if not started or hasReceivedSnapshot then
				return
			end
			SecurityStateController.requestRefresh()
		end
	end)
end

function SecurityStateController.stop(): ()
	if not started then
		return
	end

	started = false
	if updatedConnection ~= nil then
		updatedConnection:Disconnect()
		updatedConnection = nil
	end
	table.clear(previousCameraStates)
	lastCameraBeepAt = -math.huge
	table.clear(listeners)
end

return SecurityStateController
