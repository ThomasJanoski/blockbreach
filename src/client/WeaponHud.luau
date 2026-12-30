--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

export type WeaponHudHandle = {
	setVisible: (visible: boolean) -> (),
	update: (state: Types.WeaponState, reloadRemaining: number) -> (),
	destroy: () -> (),
}

local COLORS = UiTheme.COLORS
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
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "WeaponHud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 2
	gui.Enabled = false
	gui.Parent = playerGui

	local panel = Instance.new("Frame")
	panel.Name = "AmmoPanel"
	panel.AnchorPoint = Vector2.new(1, 1)
	panel.Position = UDim2.fromScale(0.97, 0.955)
	panel.Size = UDim2.fromScale(0.17, 0.095)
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
	padding.PaddingLeft = UDim.new(0.07, 0)
	padding.PaddingRight = UDim.new(0.07, 0)
	padding.PaddingTop = UDim.new(0.09, 0)
	padding.PaddingBottom = UDim.new(0.09, 0)
	padding.Parent = panel

	local weaponLabel = Instance.new("TextLabel")
	weaponLabel.Name = "WeaponLabel"
	weaponLabel.Position = UDim2.fromScale(0, 0.02)
	weaponLabel.Size = UDim2.fromScale(1, 0.24)
	weaponLabel.Text = "PLACEHOLDER CARBINE"
	weaponLabel.TextColor3 = COLORS.TextSecondary
	weaponLabel.TextXAlignment = Enum.TextXAlignment.Left
	weaponLabel.TextYAlignment = Enum.TextYAlignment.Center
	weaponLabel.Parent = panel
	configureText(weaponLabel, 13, 8)

	local ammoLabel = Instance.new("TextLabel")
	ammoLabel.Name = "AmmoLabel"
	ammoLabel.Position = UDim2.fromScale(0, 0.26)
	ammoLabel.Size = UDim2.fromScale(0.7, 0.46)
	ammoLabel.Text = "30 / 90"
	ammoLabel.TextColor3 = COLORS.TextPrimary
	ammoLabel.TextXAlignment = Enum.TextXAlignment.Left
	ammoLabel.TextYAlignment = Enum.TextYAlignment.Center
	ammoLabel.Parent = panel
	configureText(ammoLabel, 34, 14)

	local statusLabel = Instance.new("TextLabel")
	statusLabel.Name = "StatusLabel"
	statusLabel.Position = UDim2.fromScale(0, 0.74)
	statusLabel.Size = UDim2.fromScale(1, 0.24)
	statusLabel.Text = "READY"
	statusLabel.TextColor3 = COLORS.TextSecondary
	statusLabel.TextXAlignment = Enum.TextXAlignment.Left
	statusLabel.TextYAlignment = Enum.TextYAlignment.Center
	statusLabel.Parent = panel
	configureText(statusLabel, 13, 7)

	local handle: WeaponHudHandle = {
		setVisible = function(visible: boolean)
			if gui.Parent == nil then
				return
			end
			gui.Enabled = visible
		end,
		update = function(state: Types.WeaponState, reloadRemaining: number)
			if gui.Parent == nil then
				return
			end
			ammoLabel.Text = string.format("%d / %d", state.ammoInMagazine, state.ammoReserve)
			local lowAmmo = math.max(1, math.floor(state.magazineSize * 0.2))

			if state.isReloading then
				ammoLabel.TextColor3 = COLORS.TextSecondary
				statusLabel.TextColor3 = COLORS.Suspicious
				statusLabel.Text = string.format("RELOADING // %.1fs", math.max(0, reloadRemaining))
			elseif state.ammoInMagazine <= lowAmmo then
				ammoLabel.TextColor3 = COLORS.Danger
				statusLabel.TextColor3 = COLORS.Danger
				statusLabel.Text = if state.ammoInMagazine == 0 then "EMPTY // R TO RELOAD" else "LOW AMMO // R TO RELOAD"
			else
				ammoLabel.TextColor3 = COLORS.TextPrimary
				statusLabel.TextColor3 = COLORS.TextSecondary
				statusLabel.Text = if state.ammoInMagazine < state.magazineSize then "READY // R TO RELOAD" else "READY"
			end
		end,
		destroy = function()
			if gui.Parent ~= nil then
				gui:Destroy()
			end
		end,
	}

	return handle
end

return WeaponHud
