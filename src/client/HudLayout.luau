--!strict

local Players = game:GetService("Players")

export type SlotName = "TopCenter" | "TopBanner" | "BottomLeft" | "BottomRight"

local ROOT_NAME = "BlockBreachHud"

local HudLayout = {}

local function getRoot(): ScreenGui
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui
	local existing = playerGui:FindFirstChild(ROOT_NAME)
	if existing ~= nil then
		if existing:IsA("ScreenGui") then
			return existing
		end
		existing:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = ROOT_NAME
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 2
	gui.Parent = playerGui
	return gui
end

local function ensureSlot(root: ScreenGui, slotName: SlotName): Frame
	local existing = root:FindFirstChild(slotName)
	if existing ~= nil and existing:IsA("Frame") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end

	local slot = Instance.new("Frame")
	slot.Name = slotName
	slot.BackgroundTransparency = 1
	slot.BorderSizePixel = 0
	slot.Parent = root

	if slotName == "TopCenter" then
		slot.AnchorPoint = Vector2.new(0.5, 0)
		slot.Position = UDim2.fromScale(0.5, 0.035)
		slot.Size = UDim2.new(0.26, 0, 0, 12)
	elseif slotName == "TopBanner" then
		slot.AnchorPoint = Vector2.new(0.5, 0)
		slot.Position = UDim2.fromScale(0.5, 0.075)
		slot.Size = UDim2.fromScale(0.46, 0.052)
	elseif slotName == "BottomLeft" then
		slot.AnchorPoint = Vector2.new(0, 1)
		slot.Position = UDim2.fromScale(0.03, 0.955)
		slot.Size = UDim2.new(0.22, 0, 0, 42)
	else
		slot.AnchorPoint = Vector2.new(1, 1)
		slot.Position = UDim2.fromScale(0.975, 0.955)
		slot.Size = UDim2.new(0.24, 0, 0, 0)
		slot.AutomaticSize = Enum.AutomaticSize.Y

		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Vertical
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0, 4)
		layout.Parent = slot
	end

	return slot
end

function HudLayout.getSlot(slotName: SlotName): Frame
	local root = getRoot()
	return ensureSlot(root, slotName)
end

return HudLayout
