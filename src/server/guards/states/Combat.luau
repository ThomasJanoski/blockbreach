--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Types = require(Shared.Types)

local Combat = {}

local function idleIntent(): Types.GuardIntent
	return {
		moveTarget = nil,
		walkSpeed = 0,
		lookTarget = nil,
		bodyFaceTarget = nil,
	}
end

function Combat.enter(agent: Types.GuardAgent, ctx: Types.GuardContext): ()
	local cfg = CombatConfig.GUARD_COMBAT
	agent.combatStrafeDirection = 1
	agent.combatStrafeSwitchAt = ctx.now + cfg.STRAFE_SWITCH_INTERVAL

	if ctx.visibleTargetPosition ~= nil then
		agent.lastSeenPosition = ctx.visibleTargetPosition
		agent.lastSeenAt = ctx.now
	end
end

function Combat.update(agent: Types.GuardAgent, ctx: Types.GuardContext, _dt: number): (Types.GuardState?, Types.GuardIntent)
	if not ctx.guardConfig.COMBAT_ENABLED then
		return "Alerted", idleIntent()
	end

	local cfg = CombatConfig.GUARD_COMBAT
	local guardPosition = ctx.guardPosition
	local targetPosition: Vector3? = nil
	local visible = ctx.visibleTarget ~= nil and ctx.visibleTargetPosition ~= nil

	if visible then
		targetPosition = ctx.visibleTargetPosition
		agent.lastSeenPosition = targetPosition
		agent.lastSeenAt = ctx.now
	else
		if (ctx.now - agent.lastSeenAt) >= cfg.LOSE_SIGHT_TIME then
			return "Alerted", idleIntent()
		end
		targetPosition = agent.lastSeenPosition
		if targetPosition == nil then
			return "Alerted", idleIntent()
		end
	end

	local target = targetPosition :: Vector3
	local delta = Vector3.new(target.X - guardPosition.X, 0, target.Z - guardPosition.Z)
	local distance = delta.Magnitude

	if visible and distance > cfg.RELEASE_DISTANCE then
		return "Alerted", idleIntent()
	end

	local lookHeight = Vector3.new(0, ctx.guardConfig.LOOK_TARGET_HEIGHT, 0)
	local lookTarget = target + lookHeight
	if visible and ctx.visibleLookPosition ~= nil then
		lookTarget = ctx.visibleLookPosition
	end

	if not visible then
		return nil,
			{
				moveTarget = nil,
				strafeDirection = nil,
				walkSpeed = 0,
				lookTarget = lookTarget,
				bodyFaceTarget = target,
			}
	end

	if ctx.now >= agent.combatStrafeSwitchAt then
		agent.combatStrafeDirection = -agent.combatStrafeDirection
		agent.combatStrafeSwitchAt = ctx.now + cfg.STRAFE_SWITCH_INTERVAL
	end

	local strafeDirection: Vector3
	if distance > 0.1 then
		local unit = delta / distance
		strafeDirection = Vector3.new(-unit.Z, 0, unit.X) * agent.combatStrafeDirection
	else
		strafeDirection = Vector3.new(agent.combatStrafeDirection, 0, 0)
	end

	return nil,
		{
			moveTarget = nil,
			strafeDirection = strafeDirection,
			walkSpeed = cfg.STRAFE_SPEED,
			lookTarget = lookTarget,
			bodyFaceTarget = target,
		}
end

function Combat.exit(agent: Types.GuardAgent, _ctx: Types.GuardContext): ()
	agent.combatStrafeDirection = 1
	agent.combatStrafeSwitchAt = 0
end

return Combat
