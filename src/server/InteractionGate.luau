--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local InteractionConfig = require(Shared.InteractionConfig)

type GateRecord = {
	lastAcceptedAt: number,
	lastAction: string,
}

local InteractionGate = {}

local records: { [Player]: GateRecord } = {}

local function getRecord(player: Player): GateRecord
	local record = records[player]
	if record == nil then
		record = {
			lastAcceptedAt = -math.huge,
			lastAction = "",
		}
		records[player] = record
	end
	return record
end

function InteractionGate.tryBegin(player: Player, action: string): boolean
	local record = getRecord(player)
	local now = os.clock()
	if (now - record.lastAcceptedAt) < InteractionConfig.LOOT.GATE_COOLDOWN then
		return false
	end
	record.lastAcceptedAt = now
	record.lastAction = action
	return true
end

function InteractionGate.resetForRound(): ()
	for _, record in pairs(records) do
		record.lastAcceptedAt = -math.huge
		record.lastAction = ""
	end
end

function InteractionGate.detachPlayer(player: Player): ()
	records[player] = nil
end

return InteractionGate
