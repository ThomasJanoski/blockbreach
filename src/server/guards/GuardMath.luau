--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

local GuardMath = {}

function GuardMath.flatDistance(a: Vector3, b: Vector3): number
	local delta = b - a
	return Vector3.new(delta.X, 0, delta.Z).Magnitude
end

function GuardMath.flatUnit(vector: Vector3): Vector3?
	local flat = Vector3.new(vector.X, 0, vector.Z)
	if flat.Magnitude < 0.001 then
		return nil
	end
	return flat.Unit
end

function GuardMath.rotateYaw(vector: Vector3, yaw: number): Vector3
	local rotated = CFrame.Angles(0, yaw, 0) * vector
	return Vector3.new(rotated.X, 0, rotated.Z)
end

function GuardMath.newestGunshot(noises: { Types.NoiseEvent }): Types.NoiseEvent?
	local newest: Types.NoiseEvent? = nil
	for _, noise in ipairs(noises) do
		if noise.kind == "Gunshot" then
			if newest == nil or noise.emittedAt >= newest.emittedAt then
				newest = noise
			end
		end
	end
	return newest
end

function GuardMath.scanTarget(position: Vector3, baseForward: Vector3, elapsed: number, scanAngleDegrees: number, scanPeriod: number): Vector3
	local phase = if scanPeriod > 0 then (elapsed / scanPeriod) * math.pi * 2 else 0
	local yaw = math.rad(scanAngleDegrees) * math.sin(phase)
	local direction = GuardMath.rotateYaw(baseForward, yaw)
	return position + direction * 10
end

return GuardMath
