--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LootConfig = require(Shared.LootConfig)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local HudLayout = require(script.Parent.HudLayout)

export type LootHudHandle = {
	setVisible: (visible: boolean) -> (),
	update: (snapshot: Types.LootSnapshot) -> (),
	destroy: () -> (),
}

local COLORS = UiTheme.COLORS
local LootHud = {}

local function formatCompactMoney(value: number): string
	local rounded = math.max(0, math.floor(value + 0.5))
	if rounded >= 1000000 then
		local text = string.format("%.1fM", rounded / 1000000):gsub("%.0M", "M")
		return "$" .. text
	elseif rounded >= 1000 then
		local text = string.format("%.1fk", rounded / 1000):gsub("%.0k", "k")
		return "$" .. text
	end
	return "$" .. tostring(rounded)
end

local function configureText(label: TextLabel, maxTextSize: number, minTextSize: number): ()
	label.Font = UiTheme.FONT
	label.TextScaled = true
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = maxTextSize
	constraint.MinTextSize = minTextSize
	constraint.Parent = label
end

local function resolveLoadColor(snapshot: Types.LootSnapshot): Color3
	local securedRatio = snapshot.securedValue / math.max(snapshot.requiredValue, 0.001)
	if snapshot.carriedWeight >= snapshot.carryCapacity - 0.001 then
		return COLORS.Danger
	elseif snapshot.carriedWeight > LootConfig.CARRY.SPRINT_WEIGHT_LIMIT then
		return COLORS.Suspicious
	elseif securedRatio >= 1 then
		return COLORS.Safe
	end
	return COLORS.TextSecondary
end

function LootHud.create(): LootHudHandle
	local slot = HudLayout.getSlot("BottomRight")

	local root = Instance.new("Frame")
	root.Name = "LootBlock"
	root.LayoutOrder = 1
	root.Size = UDim2.new(1, 0, 0, 34)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Visible = false
	root.Parent = slot

	local summaryLabel = Instance.new("TextLabel")
	summaryLabel.Name = "SummaryLabel"
	summaryLabel.Position = UDim2.fromScale(0, 0)
	summaryLabel.Size = UDim2.new(1, 0, 0, 22)
	summaryLabel.Text = "0/14 kg  •  $0/$55k"
	summaryLabel.TextColor3 = COLORS.TextPrimary
	summaryLabel.TextXAlignment = Enum.TextXAlignment.Right
	summaryLabel.TextYAlignment = Enum.TextYAlignment.Center
	summaryLabel.Parent = root
	configureText(summaryLabel, 15, 9)

	local track = Instance.new("Frame")
	track.Name = "GoalTrack"
	track.Position = UDim2.new(0, 0, 0, 26)
	track.Size = UDim2.new(1, 0, 0, 3)
	track.BackgroundColor3 = COLORS.Panel
	track.BackgroundTransparency = 0.3
	track.BorderSizePixel = 0
	track.Parent = root

	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(0, 2)
	trackCorner.Parent = track

	local fill = Instance.new("Frame")
	fill.Name = "GoalFill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = COLORS.Safe
	fill.BorderSizePixel = 0
	fill.Parent = track

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 2)
	fillCorner.Parent = fill

	local handle: LootHudHandle = {
		setVisible = function(visible: boolean)
			if root.Parent ~= nil then
				root.Visible = visible
			end
		end,
		update = function(snapshot: Types.LootSnapshot)
			if root.Parent == nil then
				return
			end
			local goalRatio = math.clamp(snapshot.securedValue / math.max(snapshot.requiredValue, 0.001), 0, 1)
			local accent = resolveLoadColor(snapshot)
			summaryLabel.Text = string.format(
				"%.0f/%.0f kg  •  %s/%s",
				snapshot.carriedWeight,
				snapshot.carryCapacity,
				formatCompactMoney(snapshot.securedValue),
				formatCompactMoney(snapshot.requiredValue)
			)
			if snapshot.canExtract then
				summaryLabel.TextColor3 = COLORS.Safe
			elseif snapshot.carriedWeight >= snapshot.carryCapacity - 0.001 then
				summaryLabel.TextColor3 = COLORS.Danger
			elseif snapshot.carriedValue > 0 then
				summaryLabel.TextColor3 = COLORS.TextPrimary
			else
				summaryLabel.TextColor3 = COLORS.TextSecondary
			end
			fill.Size = UDim2.fromScale(goalRatio, 1)
			fill.BackgroundColor3 = accent
		end,
		destroy = function()
			if root.Parent ~= nil then
				root:Destroy()
			end
		end,
	}

	return handle
end

return LootHud
