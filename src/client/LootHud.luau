--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LootConfig = require(Shared.LootConfig)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

export type LootHudHandle = {
	setVisible: (visible: boolean) -> (),
	update: (snapshot: Types.LootSnapshot) -> (),
	destroy: () -> (),
}

local COLORS = UiTheme.COLORS
local LootHud = {}

local function formatMoney(value: number): string
	local reversed = tostring(math.max(0, math.floor(value))):reverse()
	local grouped = reversed:gsub("(%d%d%d)", "%1,")
	local result = grouped:reverse()
	if result:sub(1, 1) == "," then
		result = result:sub(2)
	end
	return "$" .. result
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
	if snapshot.carriedWeight >= snapshot.carryCapacity - 0.001 then
		return COLORS.Danger
	elseif snapshot.carriedWeight > LootConfig.CARRY.SPRINT_WEIGHT_LIMIT then
		return COLORS.Suspicious
	end
	return COLORS.Safe
end

function LootHud.create(): LootHudHandle
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "LootHud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 2
	gui.Enabled = false
	gui.Parent = playerGui

	local panel = Instance.new("Frame")
	panel.Name = "LoadPanel"
	panel.AnchorPoint = Vector2.new(0, 1)
	panel.Position = UDim2.fromScale(0.03, 0.955)
	panel.Size = UDim2.fromScale(0.24, 0.145)
	panel.BackgroundColor3 = COLORS.Background
	panel.BackgroundTransparency = UiTheme.BACKGROUND_TRANSPARENCY
	panel.BorderSizePixel = 0
	panel.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = panel

	local stroke = Instance.new("UIStroke")
	stroke.Color = COLORS.Border
	stroke.Thickness = 1.5
	stroke.Transparency = 0.1
	stroke.Parent = panel

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.06, 0)
	padding.PaddingRight = UDim.new(0.06, 0)
	padding.PaddingTop = UDim.new(0.1, 0)
	padding.PaddingBottom = UDim.new(0.08, 0)
	padding.Parent = panel

	local weightLabel = Instance.new("TextLabel")
	weightLabel.Name = "WeightLabel"
	weightLabel.Position = UDim2.fromScale(0, 0)
	weightLabel.Size = UDim2.fromScale(1, 0.24)
	weightLabel.Text = "LOAD 0 / 14 KG"
	weightLabel.TextColor3 = COLORS.Safe
	weightLabel.TextXAlignment = Enum.TextXAlignment.Left
	weightLabel.TextYAlignment = Enum.TextYAlignment.Center
	weightLabel.Parent = panel
	configureText(weightLabel, 18, 8)

	local barTrack = Instance.new("Frame")
	barTrack.Name = "WeightBarTrack"
	barTrack.Position = UDim2.fromScale(0, 0.27)
	barTrack.Size = UDim2.fromScale(1, 0.085)
	barTrack.BackgroundColor3 = COLORS.Panel
	barTrack.BorderSizePixel = 0
	barTrack.Parent = panel

	local barCorner = Instance.new("UICorner")
	barCorner.CornerRadius = UDim.new(0, 3)
	barCorner.Parent = barTrack

	local barFill = Instance.new("Frame")
	barFill.Name = "WeightBarFill"
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = COLORS.Safe
	barFill.BorderSizePixel = 0
	barFill.Parent = barTrack

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 3)
	fillCorner.Parent = barFill

	local carriedLabel = Instance.new("TextLabel")
	carriedLabel.Name = "CarriedLabel"
	carriedLabel.Position = UDim2.fromScale(0, 0.41)
	carriedLabel.Size = UDim2.fromScale(1, 0.2)
	carriedLabel.Text = "CARRIED $0"
	carriedLabel.TextColor3 = COLORS.TextPrimary
	carriedLabel.TextXAlignment = Enum.TextXAlignment.Left
	carriedLabel.TextYAlignment = Enum.TextYAlignment.Center
	carriedLabel.Parent = panel
	configureText(carriedLabel, 16, 8)

	local securedLabel = Instance.new("TextLabel")
	securedLabel.Name = "SecuredLabel"
	securedLabel.Position = UDim2.fromScale(0, 0.62)
	securedLabel.Size = UDim2.fromScale(1, 0.18)
	securedLabel.Text = "SECURED $0 / $55,000"
	securedLabel.TextColor3 = COLORS.TextSecondary
	securedLabel.TextXAlignment = Enum.TextXAlignment.Left
	securedLabel.TextYAlignment = Enum.TextYAlignment.Center
	securedLabel.Parent = panel
	configureText(securedLabel, 14, 7)

	local hintLabel = Instance.new("TextLabel")
	hintLabel.Name = "HintLabel"
	hintLabel.Position = UDim2.fromScale(0, 0.82)
	hintLabel.Size = UDim2.fromScale(1, 0.16)
	hintLabel.Text = "G: DROP LAST ITEM"
	hintLabel.TextColor3 = COLORS.TextSecondary
	hintLabel.TextXAlignment = Enum.TextXAlignment.Left
	hintLabel.TextYAlignment = Enum.TextYAlignment.Center
	hintLabel.Visible = false
	hintLabel.Parent = panel
	configureText(hintLabel, 12, 7)

	local handle: LootHudHandle = {
		setVisible = function(visible: boolean)
			if gui.Parent == nil then
				return
			end
			gui.Enabled = visible
		end,
		update = function(snapshot: Types.LootSnapshot)
			if gui.Parent == nil then
				return
			end
			local weightRatio = math.clamp(snapshot.carriedWeight / math.max(snapshot.carryCapacity, 0.001), 0, 1)
			local accent = resolveLoadColor(snapshot)

			local suffix = ""
			if snapshot.carriedWeight >= snapshot.carryCapacity - 0.001 then
				suffix = "  //  FULL"
			elseif snapshot.carriedWeight > LootConfig.CARRY.SPRINT_WEIGHT_LIMIT then
				suffix = "  //  NO SPRINT"
			end
			weightLabel.Text = string.format("LOAD %.0f / %.0f KG%s", snapshot.carriedWeight, snapshot.carryCapacity, suffix)
			weightLabel.TextColor3 = accent
			barFill.Size = UDim2.fromScale(weightRatio, 1)
			barFill.BackgroundColor3 = accent

			carriedLabel.Text = "CARRIED " .. formatMoney(snapshot.carriedValue)
			carriedLabel.TextColor3 = if snapshot.carriedValue > 0 then COLORS.TextPrimary else COLORS.TextSecondary
			securedLabel.Text = if snapshot.canExtract
				then "GOAL MET  //  HOLD F IN EXTRACTION ZONE"
				else string.format("SECURED %s / %s", formatMoney(snapshot.securedValue), formatMoney(snapshot.requiredValue))
			securedLabel.TextColor3 = if snapshot.canExtract then COLORS.Safe else COLORS.TextSecondary
			hintLabel.Visible = #snapshot.carriedItems > 0
		end,
		destroy = function()
			if gui.Parent ~= nil then
				gui:Destroy()
			end
		end,
	}

	return handle
end

return LootHud
