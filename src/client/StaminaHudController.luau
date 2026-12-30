--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StealthConfig = require(Shared.StealthConfig)

local StaminaHud = require(script.Parent.StaminaHud)

local StaminaHudController = {}

local started = false
local hudHandle: StaminaHud.StaminaHudHandle? = nil
local characterConnections: { RBXScriptConnection } = {}
local characterAddedConnection: RBXScriptConnection? = nil

local ATTRIBUTES = StealthConfig.ATTRIBUTES
local MAX_STAMINA = StealthConfig.STAMINA.MAX

local function clearCharacterConnections(): ()
	for _, connection in ipairs(characterConnections) do
		connection:Disconnect()
	end
	table.clear(characterConnections)
end

local function refresh(character: Model?): ()
	local handle = hudHandle
	if handle == nil then
		return
	end
	if character == nil then
		handle.update(MAX_STAMINA, MAX_STAMINA, false)
		return
	end
	local staminaValue = character:GetAttribute(ATTRIBUTES.STAMINA)
	local stamina = if typeof(staminaValue) == "number" then staminaValue else MAX_STAMINA
	local exhausted = character:GetAttribute(ATTRIBUTES.STAMINA_EXHAUSTED) == true
	handle.update(stamina, MAX_STAMINA, exhausted)
end

local function bindCharacter(character: Model?): ()
	clearCharacterConnections()
	refresh(character)
	if character == nil then
		return
	end
	table.insert(
		characterConnections,
		character:GetAttributeChangedSignal(ATTRIBUTES.STAMINA):Connect(function()
			refresh(character)
		end)
	)
	table.insert(
		characterConnections,
		character:GetAttributeChangedSignal(ATTRIBUTES.STAMINA_EXHAUSTED):Connect(function()
			refresh(character)
		end)
	)
end

function StaminaHudController.start(): ()
	if started then
		return
	end
	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	started = true
	hudHandle = StaminaHud.create()
	characterAddedConnection = player.CharacterAdded:Connect(bindCharacter)
	bindCharacter(player.Character)
end

function StaminaHudController.stop(): ()
	if not started then
		return
	end
	started = false

	if characterAddedConnection ~= nil then
		characterAddedConnection:Disconnect()
		characterAddedConnection = nil
	end
	clearCharacterConnections()

	if hudHandle ~= nil then
		hudHandle.destroy()
		hudHandle = nil
	end
end

return StaminaHudController
