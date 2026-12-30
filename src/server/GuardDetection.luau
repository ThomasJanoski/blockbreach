--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

export type DetectionView = {
	guardModel: Model,
	head: BasePart,
	forward: Vector3,
	settings: Types.GuardVisionSettings,
}

local GuardDetection = {}

local function isPointVisible(
	origin: Vector3,
	flatForward: Vector3,
	point: Vector3,
	view: DetectionView,
	maxRange: number,
	fovDegrees: number,
	raycastParams: RaycastParams
): (boolean, number)
	local delta = point - origin
	local distance = delta.Magnitude
	if distance < 0.05 or distance > maxRange then
		return false, distance
	end

	local cosHalfFov = math.cos(math.rad(fovDegrees * 0.5))
	local flatDelta = Vector3.new(delta.X, 0, delta.Z)

	if flatDelta.Magnitude > 0.05 then
		if flatDelta.Unit:Dot(flatForward) < cosHalfFov then
			return false, distance
		end
	elseif delta.Unit:Dot(flatForward) < cosHalfFov then
		return false, distance
	end

	local result = Workspace:Raycast(origin, delta, raycastParams)
	if result ~= nil and result.Distance < distance - view.settings.rayEpsilon then
		return false, distance
	end

	return true, distance
end

local function collectTargetPoints(character: Model, root: BasePart): { Vector3 }
	local points: { Vector3 } = { root.Position }

	local torso = character:FindFirstChild("UpperTorso")
	if torso ~= nil and torso:IsA("BasePart") then
		table.insert(points, torso.Position)
	end
	local head = character:FindFirstChild("Head")
	if head ~= nil and head:IsA("BasePart") then
		table.insert(points, head.Position)
	end

	return points
end

function GuardDetection.findVisiblePlayers(
	view: DetectionView,
	players: { Player }
): { [Player]: Types.GuardVisibility }
	local visiblePlayers: { [Player]: Types.GuardVisibility } = {}

	local flatForwardRaw = Vector3.new(view.forward.X, 0, view.forward.Z)
	if flatForwardRaw.Magnitude < 0.001 then
		return visiblePlayers
	end
	local flatForward = flatForwardRaw.Unit
	local settings = view.settings
	local origin = view.head.Position + flatForward * settings.rayStartOffset

	for _, player in ipairs(players) do
		local character = player.Character
		if character ~= nil and character:IsA("Model") then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			local root = character:FindFirstChild("HumanoidRootPart")

			if humanoid ~= nil and humanoid.Health > 0 and root ~= nil and root:IsA("BasePart") then
				local raycastParams = RaycastParams.new()
				raycastParams.FilterType = Enum.RaycastFilterType.Exclude
				raycastParams.FilterDescendantsInstances = { view.guardModel, character }
				raycastParams.RespectCanCollide = true
				raycastParams.IgnoreWater = true

				local targetPoints = collectTargetPoints(character, root)
				local shortVisibleDistance: number? = nil
				local longVisibleDistance: number? = nil

				for _, point in ipairs(targetPoints) do
					local shortVisible, distance = isPointVisible(
						origin,
						flatForward,
						point,
						view,
						settings.shortRange,
						settings.shortFieldOfView,
						raycastParams
					)
					if shortVisible then
						if shortVisibleDistance == nil or distance < shortVisibleDistance then
							shortVisibleDistance = distance
						end
					elseif distance > settings.shortRange then
						local longVisible = isPointVisible(
							origin,
							flatForward,
							point,
							view,
							settings.longRange,
							settings.longFieldOfView,
							raycastParams
						)
						if longVisible then
							if longVisibleDistance == nil or distance < longVisibleDistance then
								longVisibleDistance = distance
							end
						end
					end
				end

				if shortVisibleDistance ~= nil then
					visiblePlayers[player] = {
						weight = settings.shortWeight,
						cone = "Short",
						distance = shortVisibleDistance,
					}
				elseif longVisibleDistance ~= nil then
					visiblePlayers[player] = {
						weight = settings.longWeight,
						cone = "Long",
						distance = longVisibleDistance,
					}
				end
			end
		end
	end

	return visiblePlayers
end

return GuardDetection
