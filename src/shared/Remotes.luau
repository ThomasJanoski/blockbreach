--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Types = require(script.Parent.Types)

local REMOTES_FOLDER_NAME = "Remotes"
local SUSPICION_UPDATED_NAME = "SuspicionUpdated"
local SECURITY_STATE_UPDATED_NAME = "SecurityStateUpdated"
local REQUEST_SECURITY_STATE_NAME = "RequestSecurityState"
local POSTURE_CHANGED_NAME = "PostureChanged"

local Remotes = {}

local function getOrCreateFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTES_FOLDER_NAME)
	if existing ~= nil then
		if existing:IsA("Folder") then
			return existing
		end
		existing:Destroy()
	end

	local folder = Instance.new("Folder")
	folder.Name = REMOTES_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

local function getOrCreateEvent(folder: Folder, eventName: string): RemoteEvent
	local existing = folder:FindFirstChild(eventName)
	if existing ~= nil then
		if existing:IsA("RemoteEvent") then
			return existing
		end
		existing:Destroy()
	end

	local remoteEvent = Instance.new("RemoteEvent")
	remoteEvent.Name = eventName
	remoteEvent.Parent = folder
	return remoteEvent
end

local function waitForFolder(): Folder
	return ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME) :: Folder
end

local function waitForEvent(folder: Folder, eventName: string): RemoteEvent
	local existing = folder:WaitForChild(eventName)
	if not existing:IsA("RemoteEvent") then
		error(string.format("[Remotes] Expected RemoteEvent named '%s'.", eventName))
	end
	return existing
end

local suspicionUpdated: RemoteEvent
local securityStateUpdated: RemoteEvent
local requestSecurityState: RemoteEvent
local postureChanged: RemoteEvent

if RunService:IsServer() then
	local folder = getOrCreateFolder()
	suspicionUpdated = getOrCreateEvent(folder, SUSPICION_UPDATED_NAME)
	securityStateUpdated = getOrCreateEvent(folder, SECURITY_STATE_UPDATED_NAME)
	requestSecurityState = getOrCreateEvent(folder, REQUEST_SECURITY_STATE_NAME)
	postureChanged = getOrCreateEvent(folder, POSTURE_CHANGED_NAME)
else
	local folder = waitForFolder()
	suspicionUpdated = waitForEvent(folder, SUSPICION_UPDATED_NAME)
	securityStateUpdated = waitForEvent(folder, SECURITY_STATE_UPDATED_NAME)
	requestSecurityState = waitForEvent(folder, REQUEST_SECURITY_STATE_NAME)
	postureChanged = waitForEvent(folder, POSTURE_CHANGED_NAME)
end

function Remotes.getSuspicionUpdated(): RemoteEvent
	return suspicionUpdated
end

function Remotes.publishSuspicion(player: Player, level: number, state: Types.SuspicionState): ()
	suspicionUpdated:FireClient(player, level, state)
end

function Remotes.getSecurityStateUpdated(): RemoteEvent
	return securityStateUpdated
end

function Remotes.getRequestSecurityState(): RemoteEvent
	return requestSecurityState
end

function Remotes.publishSecurityState(snapshot: Types.SecuritySnapshot): ()
	securityStateUpdated:FireAllClients(snapshot)
end

function Remotes.publishSecurityStateTo(player: Player, snapshot: Types.SecuritySnapshot): ()
	securityStateUpdated:FireClient(player, snapshot)
end

function Remotes.getPostureChanged(): RemoteEvent
	return postureChanged
end

function Remotes.sendPostureChanged(posture: Types.MovementPosture): ()
	postureChanged:FireServer(posture)
end

return Remotes
