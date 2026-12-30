--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)

local Patrol = require(script.Parent.states.Patrol)
local Suspicious = require(script.Parent.states.Suspicious)
local Alerted = require(script.Parent.states.Alerted)
local Combat = require(script.Parent.states.Combat)

local STATE_MODULES: { [string]: Types.GuardStateModule } = {
	Patrol = Patrol,
	Suspicious = Suspicious,
	Alerted = Alerted,
	Combat = Combat,
}

local GuardBrain = {}

local function idleIntent(): Types.GuardIntent
	return {
		moveTarget = nil,
		walkSpeed = 0,
		lookTarget = nil,
		bodyFaceTarget = nil,
	}
end

function GuardBrain.new(): Types.GuardAgent
	return {
		state = "Patrol",
		waypointIndex = 1,
		waitUntil = 0,
		scanStartedAt = nil,
		investigateTarget = nil,
		investigateUntil = 0,
		lastSeenPosition = nil,
		lastHeardPosition = nil,
		lastSeenAt = -math.huge,
		alertSearchUntil = 0,
		stateEnteredAt = 0,
		combatStrafeDirection = 1,
		combatStrafeSwitchAt = 0,
	}
end

function GuardBrain.update(agent: Types.GuardAgent, ctx: Types.GuardContext): (Types.GuardState, Types.GuardIntent)
	local module = STATE_MODULES[agent.state] or Patrol
	local nextState, intent = module.update(agent, ctx, ctx.dt)

	local transitions = 0
	while nextState ~= nil and nextState ~= agent.state and transitions < 3 do
		transitions += 1
		module.exit(agent, ctx)
		agent.state = nextState
		agent.stateEnteredAt = ctx.now
		module = STATE_MODULES[nextState] or Patrol
		module.enter(agent, ctx)

		local chainedState, chainedIntent = module.update(agent, ctx, 0)
		nextState = chainedState
		intent = chainedIntent or idleIntent()
	end

	return agent.state, intent
end

return GuardBrain
