--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

local GuardMath = require(script.Parent.Parent.GuardMath)

local Alerted = {}

local function idleIntent(): Types.GuardIntent
	return {
		moveTarget = nil,
		walkSpeed = 0,
		lookTarget = nil,
		bodyFaceTarget = nil,
	}
end

function Alerted.enter(agent: Types.GuardAgent, ctx: Types.GuardContext): ()
	agent.scanStartedAt = nil
	agent.waitUntil = 0
	agent.alertSearchUntil = 0

	if ctx.visibleTargetPosition ~= nil then
		agent.lastSeenPosition = ctx.visibleTargetPosition
		agent.lastSeenAt = ctx.now
	end

	if agent.lastSeenPosition == nil then
		agent.lastSeenPosition = agent.investigateTarget or ctx.guardPosition
	end
end

function Alerted.update(agent: Types.GuardAgent, ctx: Types.GuardContext, _dt: number): (Types.GuardState?, Types.GuardIntent)
	local cfg = ctx.guardConfig
	local lookHeight = Vector3.new(0, cfg.LOOK_TARGET_HEIGHT, 0)
	local visible = ctx.visibleTarget ~= nil and ctx.visibleTargetPosition ~= nil

	if visible then
		agent.lastSeenPosition = ctx.visibleTargetPosition
		agent.lastSeenAt = ctx.now
		agent.alertSearchUntil = 0
		agent.scanStartedAt = nil

		if ctx.combatEligible then
			return "Combat", idleIntent()
		end
	end

	if not visible then
		local gunshot = GuardMath.newestGunshot(ctx.noises)
		if gunshot ~= nil then
			agent.lastHeardPosition = gunshot.position
			agent.investigateTarget = gunshot.position
			agent.lastSeenPosition = gunshot.position
			agent.lastSeenAt = ctx.now
			agent.scanStartedAt = nil
			agent.alertSearchUntil = 0
		end
	end

	local target = agent.lastSeenPosition or agent.investigateTarget or ctx.guardPosition

	if visible then
		local distance = GuardMath.flatDistance(ctx.guardPosition, target)
		if distance > cfg.TARGET_STOP_RADIUS then
			return nil,
				{
					moveTarget = target,
					walkSpeed = cfg.CHASE_SPEED,
					lookTarget = ctx.visibleLookPosition or (target + lookHeight),
					bodyFaceTarget = nil,
				}
		end

		return nil,
			{
				moveTarget = nil,
				walkSpeed = 0,
				lookTarget = ctx.visibleLookPosition or (target + lookHeight),
				bodyFaceTarget = ctx.visibleTargetPosition,
			}
	end

	local distance = GuardMath.flatDistance(ctx.guardPosition, target)
	if distance > cfg.INVESTIGATE_ARRIVE_RADIUS then
		agent.alertSearchUntil = 0
		agent.scanStartedAt = nil
		return nil,
			{
				moveTarget = target,
				walkSpeed = cfg.CHASE_SPEED,
				lookTarget = target + lookHeight,
				bodyFaceTarget = nil,
			}
	end

	if agent.scanStartedAt == nil then
		agent.scanStartedAt = ctx.now
		agent.alertSearchUntil = ctx.now + cfg.ALERT_SEARCH_DURATION
	end

	if ctx.now >= agent.alertSearchUntil then
		agent.investigateTarget = target
		agent.investigateUntil = ctx.now + cfg.INVESTIGATE_DURATION
		agent.scanStartedAt = nil
		return "Suspicious", idleIntent()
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

function Alerted.exit(agent: Types.GuardAgent, _ctx: Types.GuardContext): ()
	agent.scanStartedAt = nil
	agent.alertSearchUntil = 0
end

return Alerted
