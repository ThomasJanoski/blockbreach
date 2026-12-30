--!strict

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local InteractionConfig = require(Shared.InteractionConfig)
local Remotes = require(Shared.Remotes)
local StealthConfig = require(Shared.StealthConfig)

local CONFIG = CombatConfig.TAKEDOWN
local LOCAL_ACTION_COOLDOWN = InteractionConfig.TAKEDOWN.CLIENT_COOLDOWN

local TakedownController = {}

local started = false
local localCooldownUntil = 0

local function flatUnit(vector: Vector3): Vector3?
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < 0.001 then
		return nil
	end
	return flat.Unit
end

local function flatDistance(a: Vector3, b: Vector3): number
	local delta = b - a
	return Vector3.new(delta.X, 0, delta.Z).Magnitude
end

function TakedownController.findCandidate(player: Player): string?
	local character = player.Character
	if character == nil then
		return nil
	end
	local rootInstance = character:FindFirstChild("HumanoidRootPart")
	if rootInstance == nil or not rootInstance:IsA("BasePart") then
		return nil
	end
	local playerRoot = rootInstance :: BasePart
	local playerPosition = playerRoot.Position

	local bestId: string? = nil
	local bestDistance = CONFIG.MAX_DISTANCE + 1
	local waypoints = Workspace:FindFirstChild("Waypoints")
	local rearThreshold = -math.cos(math.rad(CONFIG.REAR_HALF_ANGLE_DEGREES))

	for _, instance in ipairs(CollectionService:GetTagged(StealthConfig.TAGS.GUARD)) do
		if instance:IsA("Model") then
			local guard = instance
			local isNeutralized = guard:GetAttribute(StealthConfig.ATTRIBUTES.IS_NEUTRALIZED) == true
			local state = guard:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_STATE)
			local health = guard:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_HEALTH)
			local guardId = guard:GetAttribute(StealthConfig.ATTRIBUTES.GUARD_ID)
			local healthValue = if typeof(health) == "number" then health else 100

			if
				not isNeutralized
				and healthValue > 0
				and typeof(guardId) == "string"
				and guardId ~= ""
				and (state == "Patrol" or state == "Suspicious")
			then
				local guardRootInstance = guard:FindFirstChild("HumanoidRootPart")
				if guardRootInstance ~= nil and guardRootInstance:IsA("BasePart") then
					local guardRoot = guardRootInstance :: BasePart
					local distance = flatDistance(playerPosition, guardRoot.Position)
					if
						distance <= CONFIG.MAX_DISTANCE
						and math.abs(playerPosition.Y - guardRoot.Position.Y) <= CONFIG.MAX_VERTICAL_DELTA
					then
						local guardForward = flatUnit(guardRoot.CFrame.LookVector) or Vector3.new(0, 0, -1)
						local toPlayer = flatUnit(playerPosition - guardRoot.Position)
						if toPlayer ~= nil and toPlayer:Dot(guardForward) <= rearThreshold then
							local from = guardRoot.Position + Vector3.new(0, 1.2, 0)
							local to = playerPosition + Vector3.new(0, 1.2, 0)
							local delta = to - from
							local filter: { Instance } = { character, guard }
							if waypoints ~= nil then
								table.insert(filter, waypoints)
							end
							local params = RaycastParams.new()
							params.FilterType = Enum.RaycastFilterType.Exclude
							params.FilterDescendantsInstances = filter
							params.RespectCanCollide = false
							params.IgnoreWater = true

							local result = Workspace:Raycast(from, delta, params)
							local blocked = result ~= nil and result.Distance < delta.Magnitude - CONFIG.LINE_OF_SIGHT_EPSILON
							if not blocked and distance < bestDistance then
								bestDistance = distance
								bestId = guardId
							end
						end
					end
				end
			end
		end
	end

	return bestId
end

function TakedownController.requestTakedown(guardId: string): boolean
	if not started or guardId == "" then
		return false
	end
	local now = os.clock()
	if now < localCooldownUntil then
		return false
	end
	localCooldownUntil = now + LOCAL_ACTION_COOLDOWN
	Remotes.sendRequestTakedown(guardId)
	return true
end

function TakedownController.start(): ()
	if started then
		return
	end
	started = true
	localCooldownUntil = 0
end

function TakedownController.stop(): ()
	started = false
	localCooldownUntil = 0
end

return TakedownController
