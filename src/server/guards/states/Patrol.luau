--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

local GuardMath = require(script.Parent.Parent.GuardMath)

local Patrol = {}

local function idleIntent(walkSpeed: number): Types.GuardIntent
	return {
		moveTarget = nil,
		walkSpeed = walkSpeed,
		lookTarget = nil,
		bodyFaceTarget = nil,
	}
end

local function newestNoise(noises: { Types.NoiseEvent }): Types.NoiseEvent?
	local newest: Types.NoiseEvent? = nil
	for _, noise in ipairs(noises) do
		if newest == nil or noise.emittedAt >= newest.emittedAt then
			newest = noise
		end
	end
	return newest
end

function Patrol.enter(agent: Types.GuardAgent, _ctx: Types.GuardContext): ()
	agent.waitUntil = 0
	agent.scanStartedAt = nil
	agent.alertSearchUntil = 0
	agent.investigateTarget = nil
end

function Patrol.update(agent: Types.GuardAgent, ctx: Types.GuardContext, _dt: number): (Types.GuardState?, Types.GuardIntent)
	local cfg = ctx.guardConfig

	if
		ctx.visibleTarget ~= nil
		and ctx.visibleTargetPosition ~= nil
		and ctx.suspicionValue >= cfg.SUSPICIOUS_THRESHOLD
	then
		agent.lastSeenPosition = ctx.visibleTargetPosition
		agent.investigateTarget = ctx.visibleTargetPosition
		agent.investigateUntil = ctx.now + cfg.INVESTIGATE_DURATION
		agent.scanStartedAt = nil
		return "Suspicious", idleIntent(0)
	end

	local gunshot = GuardMath.newestGunshot(ctx.noises)
	if gunshot ~= nil then
		agent.lastHeardPosition = gunshot.position
		agent.investigateTarget = gunshot.position
		agent.lastSeenPosition = gunshot.position
		agent.lastSeenAt = ctx.now
		agent.scanStartedAt = nil
		agent.alertSearchUntil = 0
		return "Alerted", idleIntent(0)
	end

	local noise = newestNoise(ctx.noises)
	if noise ~= nil then
		agent.lastHeardPosition = noise.position
		agent.investigateTarget = noise.position
		agent.investigateUntil = ctx.now + cfg.INVESTIGATE_DURATION
		agent.scanStartedAt = nil
		return "Suspicious", idleIntent(0)
	end

	local waypoints = ctx.waypoints
	if #waypoints == 0 then
		return nil, idleIntent(0)
	end

	local index = math.clamp(agent.waypointIndex, 1, #waypoints)
	agent.waypointIndex = index

	if agent.waitUntil > 0 then
		if ctx.now < agent.waitUntil then
			local scanStartedAt = agent.scanStartedAt or ctx.now
			local lookBase = Vector3.new(
				ctx.guardPosition.X,
				ctx.guardPosition.Y + cfg.LOOK_TARGET_HEIGHT,
				ctx.guardPosition.Z
			)
			return nil,
				{
					moveTarget = nil,
					walkSpeed = 0,
					lookTarget = GuardMath.scanTarget(
						lookBase,
						ctx.bodyForward,
						ctx.now - scanStartedAt,
						cfg.SCAN_ANGLE,
						cfg.SCAN_PERIOD
					),
					bodyFaceTarget = nil,
				}
		end

		agent.waypointIndex = (index % #waypoints) + 1
		agent.waitUntil = 0
		agent.scanStartedAt = nil
		index = agent.waypointIndex
	end

	local target = waypoints[index]
	if GuardMath.flatDistance(ctx.guardPosition, target) <= cfg.WAYPOINT_ARRIVE_RADIUS then
		agent.waitUntil = ctx.now + cfg.WAYPOINT_PAUSE_TIME
		agent.scanStartedAt = ctx.now
		return nil, idleIntent(0)
	end

	return nil,
		{
			moveTarget = target,
			walkSpeed = cfg.PATROL_SPEED,
			lookTarget = nil,
			bodyFaceTarget = nil,
		}
end

function Patrol.exit(_agent: Types.GuardAgent, _ctx: Types.GuardContext): ()
	-- No persistent resources.
end

return Patrol
