--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Types = require(Shared.Types)
local UiTheme = require(Shared.UiTheme)

local SecurityStateController = require(script.Parent.SecurityStateController)

export type TabletUiHandle = {
	surfaceGui: SurfaceGui,
	setSnapshot: (snapshot: Types.SecuritySnapshot) -> (),
	setEnabled: (enabled: boolean) -> (),
	destroy: () -> (),
}

type RowWidgets = {
	row: Frame,
	strip: Frame,
	dot: Frame,
	cameraLabel: TextLabel,
	breakerLabel: TextLabel,
	chip: Frame,
	chipStroke: UIStroke,
	chipText: TextLabel,
}

local CANVAS_SIZE = Vector2.new(512, 294)
local ROW_HEIGHT = 44
local COLORS = UiTheme.COLORS
local STATUS_COLORS = UiTheme.STATUS_COLORS

local TabletUi = {}

local function addCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function addStroke(parent: Instance, color: Color3, thickness: number, transparency: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = transparency
	stroke.Parent = parent
	return stroke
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

local function createRow(camera: Types.SecurityCameraSnapshot, order: number, parent: Instance): RowWidgets
	local status = SecurityStateController.getCameraStatus(camera)
	local accent = STATUS_COLORS[status] or COLORS.TextSecondary

	local row = Instance.new("Frame")
	row.Name = "CameraRow"
	row.LayoutOrder = order
	row.Size = UDim2.new(1, 0, 0, ROW_HEIGHT)
	row.BackgroundColor3 = COLORS.Panel
	row.BackgroundTransparency = 0.05
	row.BorderSizePixel = 0
	row.Parent = parent
	addCorner(row, 4)
	addStroke(row, COLORS.Border, 1, 0.15)

	local strip = Instance.new("Frame")
	strip.Name = "StatusStrip"
	strip.Position = UDim2.fromScale(0, 0)
	strip.Size = UDim2.new(0, 5, 1, 0)
	strip.BackgroundColor3 = accent
	strip.BorderSizePixel = 0
	strip.Parent = row
	addCorner(strip, 2)

	local dot = Instance.new("Frame")
	dot.Name = "StatusDot"
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.055, 0.5)
	dot.Size = UDim2.new(0, 20, 0, 20)
	dot.BackgroundColor3 = accent
	dot.BackgroundTransparency = 0.05
	dot.BorderSizePixel = 0
	dot.Parent = row
	addCorner(dot, 4)
	local dotAspect = Instance.new("UIAspectRatioConstraint")
	dotAspect.AspectRatio = 1
	dotAspect.Parent = dot

	local cameraLabel = Instance.new("TextLabel")
	cameraLabel.Name = "CameraName"
	cameraLabel.Position = UDim2.fromScale(0.115, 0.1)
	cameraLabel.Size = UDim2.fromScale(0.5, 0.42)
	cameraLabel.Text = camera.label
	cameraLabel.TextColor3 = COLORS.TextPrimary
	cameraLabel.TextXAlignment = Enum.TextXAlignment.Left
	cameraLabel.TextYAlignment = Enum.TextYAlignment.Center
	cameraLabel.Parent = row
	configureText(cameraLabel, 16, 9)

	local breakerLabel = Instance.new("TextLabel")
	breakerLabel.Name = "BreakerLabel"
	breakerLabel.Position = UDim2.fromScale(0.115, 0.52)
	breakerLabel.Size = UDim2.fromScale(0.5, 0.34)
	breakerLabel.Text = "BREAKER: " .. (camera.breakerId or "UNLINKED")
	breakerLabel.TextColor3 = COLORS.TextSecondary
	breakerLabel.TextXAlignment = Enum.TextXAlignment.Left
	breakerLabel.TextYAlignment = Enum.TextYAlignment.Center
	breakerLabel.Parent = row
	configureText(breakerLabel, 12, 8)

	local chip = Instance.new("Frame")
	chip.Name = "StatusChip"
	chip.AnchorPoint = Vector2.new(1, 0.5)
	chip.Position = UDim2.new(1, -10, 0.5, 0)
	chip.Size = UDim2.new(0.28, 0, 0, 26)
	chip.BackgroundColor3 = COLORS.Background
	chip.BackgroundTransparency = 0.1
	chip.BorderSizePixel = 0
	chip.Parent = row
	addCorner(chip, 4)
	local chipStroke = addStroke(chip, accent, 1.5, 0.05)

	local chipText = Instance.new("TextLabel")
	chipText.Name = "StatusText"
	chipText.Size = UDim2.fromScale(1, 1)
	chipText.Text = status
	chipText.TextColor3 = accent
	chipText.TextXAlignment = Enum.TextXAlignment.Center
	chipText.TextYAlignment = Enum.TextYAlignment.Center
	chipText.Parent = chip
	configureText(chipText, 12, 7)

	return {
		row = row,
		strip = strip,
		dot = dot,
		cameraLabel = cameraLabel,
		breakerLabel = breakerLabel,
		chip = chip,
		chipStroke = chipStroke,
		chipText = chipText,
	}
end

local function updateRow(widgets: RowWidgets, camera: Types.SecurityCameraSnapshot): ()
	local status = SecurityStateController.getCameraStatus(camera)
	local accent = STATUS_COLORS[status] or COLORS.TextSecondary

	widgets.cameraLabel.Text = camera.label
	widgets.breakerLabel.Text = "BREAKER: " .. (camera.breakerId or "UNLINKED")
	widgets.strip.BackgroundColor3 = accent
	widgets.dot.BackgroundColor3 = accent
	widgets.chipStroke.Color = accent
	widgets.chipText.TextColor3 = accent
	widgets.chipText.Text = status
end

function TabletUi.create(screenPart: BasePart): TabletUiHandle
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui

	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "TacticalTabletGui"
	surfaceGui.ResetOnSpawn = false
	surfaceGui.Adornee = screenPart
	surfaceGui.Face = Enum.NormalId.Front
	surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	surfaceGui.CanvasSize = CANVAS_SIZE
	surfaceGui.LightInfluence = 0
	surfaceGui.Brightness = 1
	surfaceGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	surfaceGui.Enabled = false

	local root = Instance.new("Frame")
	root.Name = "TerminalRoot"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundColor3 = COLORS.Background
	root.BackgroundTransparency = UiTheme.BACKGROUND_TRANSPARENCY
	root.BorderSizePixel = 0
	root.Parent = surfaceGui
	addStroke(root, COLORS.Border, 2, 0.1)

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.035, 0)
	padding.PaddingRight = UDim.new(0.035, 0)
	padding.PaddingTop = UDim.new(0.045, 0)
	padding.PaddingBottom = UDim.new(0.04, 0)
	padding.Parent = root

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Position = UDim2.fromScale(0, 0)
	header.Size = UDim2.fromScale(1, 0.15)
	header.BackgroundTransparency = 1
	header.BorderSizePixel = 0
	header.Parent = root

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.Position = UDim2.fromScale(0, 0)
	titleLabel.Size = UDim2.fromScale(0.62, 1)
	titleLabel.Text = "BLOCKBREACH // SECURITY GRID"
	titleLabel.TextColor3 = COLORS.TextPrimary
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextYAlignment = Enum.TextYAlignment.Center
	titleLabel.Parent = header
	configureText(titleLabel, 20, 10)

	local summaryLabel = Instance.new("TextLabel")
	summaryLabel.Name = "Summary"
	summaryLabel.Position = UDim2.fromScale(0.62, 0)
	summaryLabel.Size = UDim2.fromScale(0.38, 1)
	summaryLabel.Text = "0 ONLINE  |  0 ALERTED"
	summaryLabel.TextColor3 = COLORS.Safe
	summaryLabel.TextXAlignment = Enum.TextXAlignment.Right
	summaryLabel.TextYAlignment = Enum.TextYAlignment.Center
	summaryLabel.Parent = header
	configureText(summaryLabel, 14, 8)

	local rule = Instance.new("Frame")
	rule.Name = "HeaderRule"
	rule.Position = UDim2.fromScale(0, 0.165)
	rule.Size = UDim2.fromScale(1, 0.005)
	rule.BackgroundColor3 = COLORS.Border
	rule.BorderSizePixel = 0
	rule.Parent = root

	local cameraList = Instance.new("ScrollingFrame")
	cameraList.Name = "CameraList"
	cameraList.Position = UDim2.fromScale(0, 0.19)
	cameraList.Size = UDim2.fromScale(1, 0.67)
	cameraList.BackgroundTransparency = 1
	cameraList.BorderSizePixel = 0
	cameraList.CanvasSize = UDim2.new()
	cameraList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	cameraList.ScrollingDirection = Enum.ScrollingDirection.Y
	cameraList.ScrollBarThickness = 4
	cameraList.ScrollBarImageColor3 = COLORS.Border
	cameraList.ClipsDescendants = true
	cameraList.Parent = root

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	listLayout.Padding = UDim.new(0, 6)
	listLayout.Parent = cameraList

	local listPadding = Instance.new("UIPadding")
	listPadding.PaddingRight = UDim.new(0, 8)
	listPadding.Parent = cameraList

	local emptyLabel = Instance.new("TextLabel")
	emptyLabel.Name = "EmptyLabel"
	emptyLabel.Position = UDim2.fromScale(0, 0.19)
	emptyLabel.Size = UDim2.fromScale(1, 0.67)
	emptyLabel.Text = "NO CAMERAS DETECTED"
	emptyLabel.TextColor3 = COLORS.TextSecondary
	emptyLabel.TextXAlignment = Enum.TextXAlignment.Center
	emptyLabel.TextYAlignment = Enum.TextYAlignment.Center
	emptyLabel.Parent = root
	configureText(emptyLabel, 16, 8)

	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.Position = UDim2.fromScale(0, 0.9)
	footer.Size = UDim2.fromScale(1, 0.1)
	footer.BackgroundTransparency = 1
	footer.BorderSizePixel = 0
	footer.Parent = root

	local powerGridLabel = Instance.new("TextLabel")
	powerGridLabel.Name = "PowerGridLabel"
	powerGridLabel.Position = UDim2.fromScale(0, 0)
	powerGridLabel.Size = UDim2.fromScale(0.72, 1)
	powerGridLabel.Text = "POWER: --"
	powerGridLabel.TextColor3 = COLORS.TextSecondary
	powerGridLabel.TextXAlignment = Enum.TextXAlignment.Left
	powerGridLabel.TextYAlignment = Enum.TextYAlignment.Center
	powerGridLabel.Parent = footer
	configureText(powerGridLabel, 12, 7)

	local hintLabel = Instance.new("TextLabel")
	hintLabel.Name = "HintLabel"
	hintLabel.Position = UDim2.fromScale(0.72, 0)
	hintLabel.Size = UDim2.fromScale(0.28, 1)
	hintLabel.Text = "[TAB] STOW"
	hintLabel.TextColor3 = COLORS.TextSecondary
	hintLabel.TextXAlignment = Enum.TextXAlignment.Right
	hintLabel.TextYAlignment = Enum.TextYAlignment.Center
	hintLabel.Parent = footer
	configureText(hintLabel, 12, 7)

	surfaceGui.Parent = playerGui

	local rows: { [string]: RowWidgets } = {}
	local currentSignature = ""
	local destroyed = false

	local function rebuildRows(snapshot: Types.SecuritySnapshot): ()
		for _, widgets in pairs(rows) do
			widgets.row:Destroy()
		end
		table.clear(rows)

		local signatureParts: { string } = {}
		for index, camera in ipairs(snapshot.cameras) do
			table.insert(signatureParts, table.concat({ camera.cameraId, camera.label, camera.breakerId or "" }, "\1"))
			rows[camera.cameraId] = createRow(camera, index, cameraList)
		end
		currentSignature = table.concat(signatureParts, "\2")

		for _, camera in ipairs(snapshot.cameras) do
			local widgets = rows[camera.cameraId]
			if widgets ~= nil then
				updateRow(widgets, camera)
			end
		end

		emptyLabel.Visible = #snapshot.cameras == 0
	end

	local function setSnapshot(snapshot: Types.SecuritySnapshot): ()
		if destroyed then
			return
		end

		local signatureParts: { string } = {}
		for _, camera in ipairs(snapshot.cameras) do
			table.insert(signatureParts, table.concat({ camera.cameraId, camera.label, camera.breakerId or "" }, "\1"))
		end
		local signature = table.concat(signatureParts, "\2")

		if signature ~= currentSignature then
			rebuildRows(snapshot)
		else
			for _, camera in ipairs(snapshot.cameras) do
				local widgets = rows[camera.cameraId]
				if widgets ~= nil then
					updateRow(widgets, camera)
				end
			end
		end

		local onlineCount = 0
		local alertedCount = 0
		for _, camera in ipairs(snapshot.cameras) do
			local status = SecurityStateController.getCameraStatus(camera)
			if status == "ONLINE" then
				onlineCount += 1
			elseif status == "ALERTED" then
				alertedCount += 1
			end
		end
		summaryLabel.Text = string.format("%d ONLINE  |  %d ALERTED", onlineCount, alertedCount)
		summaryLabel.TextColor3 = if alertedCount > 0 then COLORS.Danger else COLORS.Safe

		local breakerParts: { string } = {}
		for _, breaker in ipairs(snapshot.breakers) do
			table.insert(breakerParts, breaker.breakerId .. (if breaker.isDisabled then " OFF" else " ON"))
		end
		if #breakerParts > 0 then
			powerGridLabel.Text = "POWER: " .. table.concat(breakerParts, "  ")
		else
			powerGridLabel.Text = "POWER: NO BREAKERS"
		end
	end

	local function setEnabled(enabled: boolean): ()
		if destroyed then
			return
		end
		surfaceGui.Enabled = enabled
	end

	local function destroy(): ()
		if destroyed then
			return
		end
		destroyed = true
		for _, widgets in pairs(rows) do
			widgets.row:Destroy()
		end
		table.clear(rows)
		surfaceGui:Destroy()
	end

	return {
		surfaceGui = surfaceGui,
		setSnapshot = setSnapshot,
		setEnabled = setEnabled,
		destroy = destroy,
	}
end

return TabletUi
