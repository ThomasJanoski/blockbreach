--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

local GuardMath = require(script.Parent.Parent.GuardMath)

local Suspicious = {}

local function idleIntent(): Types.GuardIntent
	return {
		moveTarget = nil,
		walkSpeed = 0,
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

function Suspicious.enter(agent: Types.GuardAgent, ctx: Types.GuardContext): ()
	local cfg = ctx.guardConfig
	agent.scanStartedAt = nil
	agent.waitUntil = 0

	local target = agent.investigateTarget or agent.lastSeenPosition or agent.lastHeardPosition or ctx.guardPosition
	agent.investigateTarget = target

	if agent.investigateUntil < ctx.now then
		agent.investigateUntil = ctx.now + cfg.INVESTIGATE_DURATION
	end
end

function Suspicious.update(agent: Types.GuardAgent, ctx: Types.GuardContext, _dt: number): (Types.GuardState?, Types.GuardIntent)
	local cfg = ctx.guardConfig
	local lookHeight = Vector3.new(0, cfg.LOOK_TARGET_HEIGHT, 0)

	local visible = ctx.visibleTarget ~= nil and ctx.visibleTargetPosition ~= nil
	if visible then
		local visiblePosition = ctx.visibleTargetPosition :: Vector3
		agent.lastSeenPosition = visiblePosition
		agent.investigateTarget = visiblePosition
		agent.investigateUntil = ctx.now + cfg.INVESTIGATE_DURATION
		agent.scanStartedAt = nil

		if ctx.suspicionValue >= cfg.ALERT_THRESHOLD then
			return "Alerted", idleIntent()
		end
	end

	local gunshot = GuardMath.newestGunshot(ctx.noises)
	if gunshot ~= nil then
		agent.lastHeardPosition = gunshot.position
		agent.investigateTarget = gunshot.position
		agent.lastSeenPosition = gunshot.position
		agent.lastSeenAt = ctx.now
		agent.scanStartedAt = nil
		agent.alertSearchUntil = 0
		return "Alerted", idleIntent()
	end

	local noise = newestNoise(ctx.noises)
	if noise ~= nil then
		agent.lastHeardPosition = noise.position
		agent.investigateTarget = noise.position
		agent.investigateUntil = ctx.now + cfg.INVESTIGATE_DURATION
		agent.scanStartedAt = nil
	end

	local target = agent.investigateTarget or agent.lastSeenPosition or ctx.guardPosition
	local distance = GuardMath.flatDistance(ctx.guardPosition, target)
	local targetStopRadius = if visible then cfg.TARGET_STOP_RADIUS else cfg.INVESTIGATE_ARRIVE_RADIUS

	if distance > targetStopRadius then
		local lookTarget = if visible and ctx.visibleLookPosition ~= nil
			then ctx.visibleLookPosition
			else target + lookHeight
		return nil,
			{
				moveTarget = target,
				walkSpeed = cfg.INVESTIGATE_SPEED,
				lookTarget = lookTarget,
				bodyFaceTarget = nil,
			}
	end

	if visible then
		return nil,
			{
				moveTarget = nil,
				walkSpeed = 0,
				lookTarget = ctx.visibleLookPosition or (target + lookHeight),
				bodyFaceTarget = ctx.visibleTargetPosition,
			}
	end

	if agent.scanStartedAt == nil then
		agent.scanStartedAt = ctx.now
		agent.investigateUntil = math.max(agent.investigateUntil, ctx.now + cfg.INVESTIGATE_DURATION)
	end

	if ctx.now >= agent.investigateUntil then
		return "Patrol", idleIntent()
	end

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
				ctx.now - agent.scanStartedAt,
				cfg.SCAN_ANGLE,
				cfg.SCAN_PERIOD
			),
			bodyFaceTarget = nil,
		}
end

function Suspicious.exit(agent: Types.GuardAgent, _ctx: Types.GuardContext): ()
	agent.scanStartedAt = nil
end

return Suspicious
