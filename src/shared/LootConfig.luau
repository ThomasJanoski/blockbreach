--!strict

export type LootDefinition = {
	displayName: string,
	value: number,
	weight: number,
}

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

	-- Canonical loot catalog. Edit values and weights here; LootService writes
	-- them to the LootName/LootValue/LootWeight attributes when a loot item is
	-- registered, so Studio instances always match this table.
	--
	-- LootId convention: "<CatalogKey>_<number>" (for example "CashBundle_01").
	-- You can add more instances of an existing type without adding a new entry.
	LOOT_CATALOG = {
		CashBundle = {
			displayName = "Cash Bundle",
			value = 15000,
			weight = 2,
		},
		GoldBars = {
			displayName = "Gold Bars",
			value = 30000,
			weight = 4,
		},
		EncryptedServer = {
			displayName = "Encrypted Server",
			value = 45000,
			weight = 6,
		},
	} :: { [string]: LootDefinition },

	-- Carry and weight tuning.
	-- Total loot available: 2 + 4 + 6 = 12kg, capacity 14kg.
	-- Sprint limit 8kg means a full haul forces the player to choose what to
	-- carry while sprinting, and the 55k goal needs at least two item types.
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
}

-- Resolve "CashBundle_01" -> LOOT_CATALOG.CashBundle.
-- Returns nil for unlisted loot ids so legacy Studio items still fall back to
-- their instance attributes.
function LootConfig.getDefinition(lootId: string): LootDefinition?
	local catalog = LootConfig.LOOT_CATALOG
	local direct = catalog[lootId]
	if direct ~= nil then
		return direct
	end
	local prefix = string.match(lootId, "^(.-)_%d+$")
	if prefix ~= nil then
		return catalog[prefix]
	end
	return nil
end

return LootConfig
