--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.CombatConfig)
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local HudLayout = require(script.Parent.HudLayout)

export type WeaponHudHandle = {
	setVisible: (visible: boolean) -> (),
	update: (state: Types.WeaponState, reloadRemaining: number) -> (),
	destroy: () -> (),
}

local COLORS = UiTheme.COLORS
local RELOAD_TIME = CombatConfig.WEAPON.RELOAD_TIME
local WeaponHud = {}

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

function WeaponHud.create(): WeaponHudHandle
	local slot = HudLayout.getSlot("BottomRight")

	local root = Instance.new("Frame")
	root.Name = "WeaponBlock"
	root.LayoutOrder = 2
	root.Size = UDim2.new(1, 0, 0, 64)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Visible = false
	root.Parent = slot

	local ammoLabel = Instance.new("TextLabel")
	ammoLabel.Name = "AmmoLabel"
	ammoLabel.Position = UDim2.fromScale(0, 0)
	ammoLabel.Size = UDim2.new(1, 0, 1, -9)
	ammoLabel.Text = "30 / 90"
	ammoLabel.TextColor3 = COLORS.TextPrimary
	ammoLabel.TextXAlignment = Enum.TextXAlignment.Right
	ammoLabel.TextYAlignment = Enum.TextYAlignment.Bottom
	ammoLabel.Parent = root
	configureText(ammoLabel, 44, 16)

	local track = Instance.new("Frame")
	track.Name = "ReloadTrack"
	track.AnchorPoint = Vector2.new(0, 1)
	track.Position = UDim2.new(0, 0, 1, -2)
	track.Size = UDim2.new(1, 0, 0, 3)
	track.BackgroundColor3 = COLORS.Panel
	track.BackgroundTransparency = 0.3
	track.BorderSizePixel = 0
	track.Parent = root

	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(0, 2)
	trackCorner.Parent = track

	local fill = Instance.new("Frame")
	fill.Name = "ReloadFill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = COLORS.Suspicious
	fill.BackgroundTransparency = 0
	fill.BorderSizePixel = 0
	fill.Parent = track

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 2)
	fillCorner.Parent = fill

	local handle: WeaponHudHandle = {
		setVisible = function(visible: boolean)
			if root.Parent ~= nil then
				root.Visible = visible
			end
		end,
		update = function(state: Types.WeaponState, reloadRemaining: number)
			if root.Parent == nil then
				return
			end
			ammoLabel.Text = string.format("%d / %d", state.ammoInMagazine, state.ammoReserve)
			local lowAmmo = math.max(1, math.floor(state.magazineSize * 0.2))

			if state.isReloading then
				local progress = 1 - math.clamp(reloadRemaining / math.max(RELOAD_TIME, 0.001), 0, 1)
				fill.Size = UDim2.fromScale(progress, 1)
				fill.BackgroundTransparency = 0
				fill.BackgroundColor3 = COLORS.Suspicious
				ammoLabel.TextColor3 = COLORS.Suspicious
			else
				fill.Size = UDim2.fromScale(0, 1)
				fill.BackgroundTransparency = 1
				if state.ammoInMagazine <= lowAmmo then
					ammoLabel.TextColor3 = COLORS.Danger
				else
					ammoLabel.TextColor3 = COLORS.TextPrimary
				end
			end
		end,
		destroy = function()
			if root.Parent ~= nil then
				root:Destroy()
			end
		end,
	}

	return handle
end

return WeaponHud
