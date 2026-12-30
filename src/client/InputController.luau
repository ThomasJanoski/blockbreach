--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local InputController = {}

type ActionDefinition = {
	name: string,
	keyCodes: { Enum.KeyCode },
}

local ACTION_DEFINITIONS: { ActionDefinition } = {
	{
		name = "Crouch",
		keyCodes = { Enum.KeyCode.LeftControl, Enum.KeyCode.C },
	},
	{
		name = "Sprint",
		keyCodes = { Enum.KeyCode.LeftShift },
	},
	{
		name = "LeanLeft",
		keyCodes = { Enum.KeyCode.Q },
	},
	{
		name = "LeanRight",
		keyCodes = { Enum.KeyCode.E },
	},
	{
		name = "ToggleWeapon",
		keyCodes = { Enum.KeyCode.One },
	},
	{
		name = "Ads",
		keyCodes = { Enum.KeyCode.MouseRightButton },
	},
	{
		name = "Fire",
		keyCodes = { Enum.KeyCode.MouseLeftButton },
	},
	{
		name = "Reload",
		keyCodes = { Enum.KeyCode.R },
	},
	{
		name = "ToggleTablet",
		keyCodes = { Enum.KeyCode.Tab, Enum.KeyCode.T },
	},
	{
		name = "DropLoot",
		keyCodes = { Enum.KeyCode.G },
	},
	{
		name = "InspectWeapon",
		keyCodes = { Enum.KeyCode.Y },
	},
	{
		name = "HackCamera",
		keyCodes = { Enum.KeyCode.H },
	},
	{
		name = "PrevCamera",
		keyCodes = { Enum.KeyCode.LeftBracket },
	},
	{
		name = "NextCamera",
		keyCodes = { Enum.KeyCode.RightBracket },
	},
}

local INTERACT_ACTION: ActionDefinition = {
	name = "Interact",
	keyCodes = { Enum.KeyCode.F },
}

local started = false
local ownsContext = false
local ownsInteractContext = false
local context: InputContext? = nil
local interactContext: InputContext? = nil
local actions: { [string]: InputAction } = {}

local function ensureInputsFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild("Inputs")
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "Inputs"
	folder.Parent = ReplicatedStorage
	return folder
end

local function ensureContext(): (InputContext, boolean)
	local inputsFolder = ensureInputsFolder()
	local existing = inputsFolder:FindFirstChild("GameplayContext")
	if existing ~= nil and existing:IsA("InputContext") then
		return existing, false
	end

	local newContext = Instance.new("InputContext")
	newContext.Name = "GameplayContext"
	newContext.Enabled = true
	newContext.Priority = 2000
	newContext.Sink = true
	newContext.Parent = inputsFolder
	return newContext, true
end

local function ensureInteractContext(): (InputContext, boolean)
	local inputsFolder = ensureInputsFolder()
	local existing = inputsFolder:FindFirstChild("InteractionContext")
	if existing ~= nil and existing:IsA("InputContext") then
		return existing, false
	end

	local newContext = Instance.new("InputContext")
	newContext.Name = "InteractionContext"
	newContext.Enabled = true
	newContext.Priority = 2000
	newContext.Sink = false
	newContext.Parent = inputsFolder
	return newContext, true
end

local function ensureAction(targetContext: InputContext, definition: ActionDefinition): InputAction
	local existing = targetContext:FindFirstChild(definition.name)
	local action: InputAction
	if existing ~= nil and existing:IsA("InputAction") then
		action = existing
	else
		action = Instance.new("InputAction")
		action.Name = definition.name
		action.Parent = targetContext
	end

	action.Type = Enum.InputActionType.Bool
	action.Enabled = true

	local existingBindings: { [Enum.KeyCode]: boolean } = {}
	for _, child in ipairs(action:GetChildren()) do
		if child:IsA("InputBinding") then
			existingBindings[child.KeyCode] = true
		end
	end

	for _, keyCode in ipairs(definition.keyCodes) do
		if not existingBindings[keyCode] then
			local binding = Instance.new("InputBinding")
			binding.Name = "Key_" .. keyCode.Name
			binding.KeyCode = keyCode
			binding.Parent = action
		end
	end

	return action
end

function InputController.start(): ()
	if started then
		return
	end

	local targetContext, created = ensureContext()
	context = targetContext
	ownsContext = created

	targetContext.Enabled = true
	targetContext.Priority = 2000
	targetContext.Sink = true

	local targetInteractContext, interactCreated = ensureInteractContext()
	interactContext = targetInteractContext
	ownsInteractContext = interactCreated
	targetInteractContext.Enabled = true
	targetInteractContext.Priority = 2000
	-- F must stay available to the PowerBreaker ProximityPrompt. The unified interaction router listens passively.
	targetInteractContext.Sink = false

	table.clear(actions)
	for _, definition in ipairs(ACTION_DEFINITIONS) do
		actions[definition.name] = ensureAction(targetContext, definition)
	end
	actions[INTERACT_ACTION.name] = ensureAction(targetInteractContext, INTERACT_ACTION)

	started = true
end

function InputController.getAction(actionName: string): InputAction
	local action = actions[actionName]
	if action == nil then
		error(string.format("[InputController] Unknown or unstarted action '%s'.", actionName))
	end
	return action :: InputAction
end

function InputController.isDown(actionName: string): boolean
	local action = actions[actionName]
	if action == nil then
		return false
	end
	return action:GetState() == true
end

function InputController.stop(): ()
	if not started then
		return
	end

	started = false
	table.clear(actions)

	if ownsContext and context ~= nil then
		context:Destroy()
	end
	if ownsInteractContext and interactContext ~= nil then
		interactContext:Destroy()
	end
	context = nil
	interactContext = nil
	ownsContext = false
	ownsInteractContext = false
end

return InputController
