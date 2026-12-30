--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SecurityConfig = require(Shared.SecurityConfig)
local Types = require(Shared.Types)

export type DetectionView = {
	model: Model,
	head: Model,
	lens: BasePart,
	pivot: CFrame,
	settings: Types.CameraSettings,
}

local CameraDetection = {}

local function isPointVisible(
	view: DetectionView,
	origin: Vector3,
	flatForward: Vector3,
	point: Vector3,
	raycastParams: RaycastParams
): boolean
	local delta = point - origin
	local distance = delta.Magnitude
	if distance < 0.05 or distance > view.settings.viewDistance then
		return false
	end

	local cosHalfFov = math.cos(math.rad(view.settings.fieldOfView * 0.5))
	local flatDelta = Vector3.new(delta.X, 0, delta.Z)

	if flatDelta.Magnitude > 0.05 then
		if flatDelta.Unit:Dot(flatForward) < cosHalfFov then
			return false
		end
	elseif view.pivot.LookVector:Dot(delta.Unit) < cosHalfFov then
		return false
	end

	local result = Workspace:Raycast(origin, delta, raycastParams)
	if result ~= nil and result.Distance < distance - SecurityConfig.RAY_EPSILON then
		return false
	end

	return true
end

function CameraDetection.findVisiblePlayers(view: DetectionView, players: { Player }): { [Player]: boolean }
	local visiblePlayers: { [Player]: boolean } = {}

	local forward = view.pivot.LookVector
	local flatForwardRaw = Vector3.new(forward.X, 0, forward.Z)
	if flatForwardRaw.Magnitude < 0.001 then
		return visiblePlayers
	end

	local flatForward = flatForwardRaw.Unit
	local origin = view.lens.Position + forward * SecurityConfig.DETECTION_RAY_START_OFFSET

	for _, player in ipairs(players) do
		local character = player.Character
		if character ~= nil and character:IsA("Model") then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			local root = character:FindFirstChild("HumanoidRootPart")

			if humanoid ~= nil and humanoid.Health > 0 and root ~= nil and root:IsA("BasePart") then
				local raycastParams = RaycastParams.new()
				raycastParams.FilterType = Enum.RaycastFilterType.Exclude
				raycastParams.FilterDescendantsInstances = { view.model, character }
				raycastParams.RespectCanCollide = true
				raycastParams.IgnoreWater = true

				local targetPoints: { Vector3 } = { root.Position }
				local torso = character:FindFirstChild("UpperTorso")
				if torso ~= nil and torso:IsA("BasePart") then
					table.insert(targetPoints, torso.Position)
				end
				local head = character:FindFirstChild("Head")
				if head ~= nil and head:IsA("BasePart") then
					table.insert(targetPoints, head.Position)
				end

				for _, point in ipairs(targetPoints) do
					if isPointVisible(view, origin, flatForward, point, raycastParams) then
						visiblePlayers[player] = true
						break
					end
				end
			end
		end
	end

	return visiblePlayers
end

return CameraDetection
