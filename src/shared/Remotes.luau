--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Types = require(script.Parent.Types)

local REMOTES_FOLDER_NAME = "Remotes"
local SUSPICION_UPDATED_NAME = "SuspicionUpdated"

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

local function getOrCreateEvent(folder: Folder): RemoteEvent
	local existing = folder:FindFirstChild(SUSPICION_UPDATED_NAME)
	if existing ~= nil then
		if existing:IsA("RemoteEvent") then
			return existing
		end
		existing:Destroy()
	end

	local remoteEvent = Instance.new("RemoteEvent")
	remoteEvent.Name = SUSPICION_UPDATED_NAME
	remoteEvent.Parent = folder
	return remoteEvent
end

local suspicionUpdated: RemoteEvent

if RunService:IsServer() then
	local folder = getOrCreateFolder()
	suspicionUpdated = getOrCreateEvent(folder)
else
	local folder = ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME) :: Folder
	suspicionUpdated = folder:WaitForChild(SUSPICION_UPDATED_NAME) :: RemoteEvent
end

function Remotes.getSuspicionUpdated(): RemoteEvent
	return suspicionUpdated
end

function Remotes.publishSuspicion(player: Player, level: number, state: Types.SuspicionState): ()
	suspicionUpdated:FireClient(player, level, state)
end

return Remotes
