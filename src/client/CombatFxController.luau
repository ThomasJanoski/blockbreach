--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local UiTheme = require(Shared.UiTheme)

type TelegraphRecord = {
	part: Part,
}

local CombatFxController = {}

local started = false
local fxFolder: Folder? = nil
local telegraphs: { [string]: TelegraphRecord } = {}
local activeTracers: { [Part]: boolean } = {}
local fxConnection: RBXScriptConnection? = nil
local missionConnection: RBXScriptConnection? = nil

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function isFiniteVector3(value: Vector3): boolean
	return isFiniteNumber(value.X) and isFiniteNumber(value.Y) and isFiniteNumber(value.Z)
end

local function makeLinePart(
	partName: string,
	color: Color3,
	thickness: number,
	transparency: number,
	from: Vector3,
	to: Vector3
): Part?
	local delta = to - from
	local distance = delta.Magnitude
	if distance < 0.2 then
		return nil
	end
	local folder = fxFolder
	if folder == nil or folder.Parent == nil then
		return nil
	end

	local part = Instance.new("Part")
	part.Name = partName
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = transparency
	part.Size = Vector3.new(thickness, thickness, distance)
	part.CFrame = CFrame.lookAt(from:Lerp(to, 0.5), to)
	part.Parent = folder
	return part
end

local function clearTelegraph(guardId: string): ()
	local record = telegraphs[guardId]
	if record == nil then
		return
	end
	telegraphs[guardId] = nil
	if record.part.Parent ~= nil then
		record.part:Destroy()
	end
end

local function clearAll(): ()
	for guardId in pairs(telegraphs) do
		clearTelegraph(guardId)
	end
	for part in pairs(activeTracers) do
		if part.Parent ~= nil then
			part:Destroy()
		end
	end
	table.clear(activeTracers)
end

local function handleTelegraph(guardId: string, origin: Vector3, target: Vector3, duration: number): ()
	clearTelegraph(guardId)
	local part = makeLinePart("GuardAimTelegraph", UiTheme.COLORS.Danger, 0.06, 0.35, origin, target)
	if part == nil then
		return
	end

	local record: TelegraphRecord = { part = part }
	telegraphs[guardId] = record
	task.delay(duration + 0.05, function()
		if telegraphs[guardId] == record then
			clearTelegraph(guardId)
		end
	end)
end

local function handleShot(origin: Vector3, hitPosition: Vector3): ()
	local part = makeLinePart("GuardShotTracer", UiTheme.COLORS.Danger, 0.035, 0.35, origin, hitPosition)
	if part == nil then
		return
	end
	activeTracers[part] = true
	task.delay(0.07, function()
		activeTracers[part] = nil
		if part.Parent ~= nil then
			part:Destroy()
		end
	end)
end

local function handleFxEvent(event: unknown): ()
	if typeof(event) ~= "table" then
		return
	end
	local data = event :: any
	local kind = data.kind
	local guardId = data.guardId
	if typeof(kind) ~= "string" or typeof(guardId) ~= "string" or guardId == "" then
		return
	end

	if kind == "Telegraph" then
		local origin = data.origin
		local target = data.target
		local duration = data.duration
		if typeof(origin) ~= "Vector3" or typeof(target) ~= "Vector3" then
			return
		end
		if typeof(duration) ~= "number" or not isFiniteNumber(duration) then
			return
		end
		if not isFiniteVector3(origin) or not isFiniteVector3(target) then
			return
		end
		handleTelegraph(guardId, origin, target, math.clamp(duration, 0.05, 2.0))
	elseif kind == "Cancel" then
		clearTelegraph(guardId)
	elseif kind == "Shot" then
		local origin = data.origin
		local hitPosition = data.hitPosition
		if typeof(origin) ~= "Vector3" or typeof(hitPosition) ~= "Vector3" then
			return
		end
		if not isFiniteVector3(origin) or not isFiniteVector3(hitPosition) then
			return
		end
		handleShot(origin, hitPosition)
	end
end

function CombatFxController.start(): ()
	if started then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = "ClientGuardCombatFx"
	folder.Parent = Workspace
	fxFolder = folder

	started = true
	fxConnection = Remotes.getGuardCombatFx().OnClientEvent:Connect(handleFxEvent)
	missionConnection = Remotes.getMissionStateChanged().OnClientEvent:Connect(function()
		clearAll()
	end)
end

function CombatFxController.stop(): ()
	if not started then
		return
	end

	started = false
	if fxConnection ~= nil then
		fxConnection:Disconnect()
		fxConnection = nil
	end
	if missionConnection ~= nil then
		missionConnection:Disconnect()
		missionConnection = nil
	end
	clearAll()
	if fxFolder ~= nil then
		fxFolder:Destroy()
		fxFolder = nil
	end
end

return CombatFxController
