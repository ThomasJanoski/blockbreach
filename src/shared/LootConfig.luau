--!strict

local LootConfig = {
	TAGS = {
		LOOT_ITEM = "LootItem",
		EXTRACTION_ZONE = "ExtractionZone",
	},

	ATTRIBUTES = {
		LOOT_ID = "LootId",
		LOOT_NAME = "LootName",
		LOOT_VALUE = "LootValue",
		LOOT_WEIGHT = "LootWeight",
		LOOT_STATE = "LootState",
	},

	STATES = {
		AVAILABLE = "Available",
		CARRIED = "Carried",
		DROPPED = "Dropped",
		DEPOSITED = "Deposited",
	},

	CARRY = {
		CAPACITY = 14,
		SPRINT_WEIGHT_LIMIT = 8,
		MAX_SPEED_PENALTY = 0.35,
		MAX_NOISE_MULTIPLIER = 1.25,
	},

	MISSION = {
		REQUIRED_SECURED_VALUE = 55000,
		FULL_STEALTH_BONUS_RATE = 0.25,
	},

	INTERACTION = {
		MAX_PICKUP_DISTANCE = 6.5,
		MAX_VERTICAL_DELTA = 4.0,
		LINE_OF_SIGHT_EPSILON = 0.2,
		DROP_DISTANCE = 3.0,
		DROP_COOLDOWN = 0.25,
		DROP_FLOOR_PROBE_HEIGHT = 4.0,
		DROP_FLOOR_CLEARANCE = 0.05,
		EXTRACT_HOLD_TIME = 1.2,
		GATE_COOLDOWN = 0.15,
	},
}

return LootConfig
