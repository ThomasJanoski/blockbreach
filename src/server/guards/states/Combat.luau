--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

-- v0.3 stub: Combat is unreachable while StealthConfig.GUARD.COMBAT_ENABLED is false.
-- v0.4 will replace this module's intent handling with aiming, weapon fire and damage.
local Combat = {}

local function idleIntent(): Types.GuardIntent
	return {
		moveTarget = nil,
		walkSpeed = 0,
		lookTarget = nil,
		bodyFaceTarget = nil,
	}
end

function Combat.enter(_agent: Types.GuardAgent, _ctx: Types.GuardContext): ()
	-- v0.4: equip weapon, expose combat target to FireIntent handler.
end

function Combat.update(agent: Types.GuardAgent, ctx: Types.GuardContext, _dt: number): (Types.GuardState?, Types.GuardIntent)
	if not ctx.guardConfig.COMBAT_ENABLED then
		return "Alerted", idleIntent()
	end

	local lookPosition = ctx.visibleLookPosition or agent.lastSeenPosition
	return nil,
		{
			moveTarget = nil,
			walkSpeed = 0,
			lookTarget = lookPosition,
			bodyFaceTarget = ctx.visibleTargetPosition or agent.lastSeenPosition,
		}
end

function Combat.exit(_agent: Types.GuardAgent, _ctx: Types.GuardContext): ()
	-- v0.4: holster weapon, clear fire intents.
end

return Combat
