--!strict

-- Central interaction tuning for BlockBreach.
-- Keep every hold duration, cooldown, range and line-of-sight margin here so
-- game feel can be tuned in one place without hunting through controllers.
--
-- Notes:
-- - HOLD durations are how long the interact key must remain pressed.
-- - *_COOLDOWN values are measured from the accepted interaction.
-- - Ranges are in studs and always validated again on the server.
local InteractionConfig = {
	POWER_BREAKER = {
		-- Hold F for one second to pull a breaker lever.
		HOLD_DURATION = 1.0,
		-- A second action on the same breaker is ignored during this window.
		COOLDOWN = 1.5,
		-- Prompt interaction radius. The server allows a small root-to-prompt margin.
		MAX_DISTANCE = 6.5,
		DISTANCE_MARGIN = 0.75,
		-- A raycast hit closer than targetDistance - epsilon blocks the action.
		LINE_OF_SIGHT_EPSILON = 0.15,
		-- Player must be on the front side of the breaker (dot product threshold).
		MIN_FACING_DOT = 0.15,
		-- How far in front of the BreakerBox face the prompt attachment sits.
		PROMPT_FRONT_OFFSET = 0.62,
	},

	LOOT = {
		-- Pickup is instant when tapped; this is the local/server request spacing.
		PICKUP_COOLDOWN = 0.15,
		-- Dropping is instant, with a short cooldown to prevent accidental spam.
		DROP_COOLDOWN = 0.25,
		-- Deposit is instant when tapped, with a short cooldown.
		DEPOSIT_COOLDOWN = 0.2,
		-- Hold F this long in the ExtractionZone to extract the mission.
		EXTRACT_HOLD_DURATION = 1.2,
		-- Shared minimum spacing between interaction requests from one player.
		GATE_COOLDOWN = 0.15,
		-- Pickup range/visibility checks.
		MAX_PICKUP_DISTANCE = 6.5,
		MAX_VERTICAL_DELTA = 4.0,
		LINE_OF_SIGHT_EPSILON = 0.2,
		-- Drop placement probes.
		DROP_DISTANCE = 3.0,
		DROP_FLOOR_PROBE_HEIGHT = 4.0,
		DROP_FLOOR_CLEARANCE = 0.05,
	},

	TAKEDOWN = {
		-- Takedown itself is instant; this cooldown is authoritative on the server.
		COOLDOWN = 0.8,
		-- Client-side debounce before sending another takedown request.
		CLIENT_COOLDOWN = 0.35,
	},
}

return InteractionConfig
