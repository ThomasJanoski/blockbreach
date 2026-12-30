--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiTheme = require(Shared.UiTheme)

export type RadialPromptHandle = {
	root: Frame,
	setVisible: (visible: boolean) -> (),
	setKey: (keyText: string) -> (),
	setAction: (actionText: string) -> (),
	setAccent: (color: Color3) -> (),
	setProgress: (progress: number) -> (),
	destroy: () -> (),
}

local COLORS = UiTheme.COLORS
local RING_SIZE = 64
local STROKE_THICKNESS = 4

local RadialPrompt = {}

local function addCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function addCircleCorner(parent: Instance): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = parent
	return corner
end

local function makeArcGradient(stroke: UIStroke, accent: Color3): UIGradient
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(accent)
	-- Sharp half-plane split: rotating the gradient sweeps the arc boundary.
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(0.5, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Parent = stroke
	return gradient
end

local function buildHalf(parent: Frame, name: string, isRight: boolean, accent: Color3): (Frame, UIGradient)
	local half = Instance.new("Frame")
	half.Name = name
	half.BackgroundTransparency = 1
	half.BorderSizePixel = 0
	half.ClipsDescendants = true
	half.ZIndex = 1
	if isRight then
		half.Position = UDim2.fromScale(0.5, 0)
		half.Size = UDim2.fromScale(0.5, 1)
	end
	half.Size = UDim2.fromScale(0.5, 1)
	if not isRight then
		half.Position = UDim2.fromScale(0, 0)
	end
	half.Parent = parent

	local ring = Instance.new("Frame")
	ring.Name = name .. "Ring"
	ring.BackgroundTransparency = 1
	ring.BorderSizePixel = 0
	ring.Size = UDim2.fromOffset(RING_SIZE, RING_SIZE)
	ring.Position = UDim2.fromOffset(if isRight then -RING_SIZE * 0.5 else 0, 0)
	ring.Parent = half
	addCircleCorner(ring)

	local stroke = Instance.new("UIStroke")
	stroke.Name = "ArcStroke"
	stroke.Color = Color3.new(1, 1, 1)
	stroke.Thickness = STROKE_THICKNESS
	stroke.Transparency = 0
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.BorderStrokePosition = Enum.BorderStrokePosition.Inner
	stroke.Parent = ring

	local gradient = makeArcGradient(stroke, accent)
	return half, gradient
end

function RadialPrompt.create(parent: Instance): RadialPromptHandle
	local root = Instance.new("Frame")
	root.Name = "RadialPromptRoot"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.62)
	root.Size = UDim2.fromOffset(260, 104)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Visible = false
	root.Parent = parent

	local ring = Instance.new("Frame")
	ring.Name = "Ring"
	ring.AnchorPoint = Vector2.new(0.5, 0)
	ring.Position = UDim2.fromScale(0.5, 0)
	ring.Size = UDim2.fromOffset(RING_SIZE, RING_SIZE)
	ring.BackgroundTransparency = 1
	ring.BorderSizePixel = 0
	ring.Parent = root

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.Size = UDim2.fromScale(1, 1)
	track.BackgroundTransparency = 1
	track.BorderSizePixel = 0
	track.Parent = ring
	addCircleCorner(track)

	local trackStroke = Instance.new("UIStroke")
	trackStroke.Name = "TrackStroke"
	trackStroke.Color = COLORS.Border
	trackStroke.Thickness = STROKE_THICKNESS
	trackStroke.Transparency = 0.3
	trackStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	trackStroke.BorderStrokePosition = Enum.BorderStrokePosition.Inner
	trackStroke.Parent = track

	local _, rightGradient = buildHalf(ring, "RightHalf", true, COLORS.Safe)
	local _, leftGradient = buildHalf(ring, "LeftHalf", false, COLORS.Safe)

	local keycap = Instance.new("Frame")
	keycap.Name = "Keycap"
	keycap.AnchorPoint = Vector2.new(0.5, 0.5)
	keycap.Position = UDim2.fromScale(0.5, 0.5)
	keycap.Size = UDim2.fromOffset(28, 28)
	keycap.BackgroundColor3 = COLORS.Background
	keycap.BackgroundTransparency = 0.08
	keycap.BorderSizePixel = 0
	keycap.ZIndex = 3
	keycap.Parent = ring
	addCorner(keycap, 5)

	local keyStroke = Instance.new("UIStroke")
	keyStroke.Name = "KeyStroke"
	keyStroke.Color = COLORS.Safe
	keyStroke.Thickness = 1.5
	keyStroke.Transparency = 0.05
	keyStroke.Parent = keycap

	local keyLabel = Instance.new("TextLabel")
	keyLabel.Name = "KeyLabel"
	keyLabel.Size = UDim2.fromScale(1, 1)
	keyLabel.BackgroundTransparency = 1
	keyLabel.BorderSizePixel = 0
	keyLabel.Font = UiTheme.FONT
	keyLabel.Text = "F"
	keyLabel.TextColor3 = COLORS.Safe
	keyLabel.TextScaled = true
	keyLabel.TextXAlignment = Enum.TextXAlignment.Center
	keyLabel.TextYAlignment = Enum.TextYAlignment.Center
	keyLabel.ZIndex = 4
	keyLabel.Parent = keycap

	local keyConstraint = Instance.new("UITextSizeConstraint")
	keyConstraint.MaxTextSize = 16
	keyConstraint.MinTextSize = 9
	keyConstraint.Parent = keyLabel

	local actionLabel = Instance.new("TextLabel")
	actionLabel.Name = "ActionLabel"
	actionLabel.Position = UDim2.new(0, 0, 0, 72)
	actionLabel.Size = UDim2.new(1, 0, 0, 26)
	actionLabel.BackgroundTransparency = 1
	actionLabel.BorderSizePixel = 0
	actionLabel.Font = UiTheme.FONT
	actionLabel.Text = ""
	actionLabel.TextColor3 = COLORS.Safe
	actionLabel.TextScaled = true
	actionLabel.TextXAlignment = Enum.TextXAlignment.Center
	actionLabel.TextYAlignment = Enum.TextYAlignment.Center
	actionLabel.Parent = root

	local actionConstraint = Instance.new("UITextSizeConstraint")
	actionConstraint.MaxTextSize = 14
	actionConstraint.MinTextSize = 8
	actionConstraint.Parent = actionLabel

	local function setAccent(color: Color3)
		trackStroke.Color = COLORS.Border
		keyStroke.Color = color
		keyLabel.TextColor3 = color
		actionLabel.TextColor3 = color
		rightGradient.Color = ColorSequence.new(color)
		leftGradient.Color = ColorSequence.new(color)
	end

	local function setProgress(progress: number)
		local clamped = math.clamp(progress, 0, 1)
		local rightProgress = math.clamp(clamped / 0.5, 0, 1)
		local leftProgress = math.clamp((clamped - 0.5) / 0.5, 0, 1)
		-- UIGradient.Rotation is clockwise from left-to-right:
		-- right half sweeps opaque side left -> top -> right; left half sweeps right -> bottom -> left.
		rightGradient.Rotation = 180 * rightProgress
		leftGradient.Rotation = 180 + 180 * leftProgress
	end

	local handle: RadialPromptHandle = {
		root = root,
		setVisible = function(visible: boolean)
			if root.Parent ~= nil then
				root.Visible = visible
			end
		end,
		setKey = function(keyText: string)
			if keyLabel.Parent ~= nil then
				keyLabel.Text = keyText
			end
		end,
		setAction = function(actionText: string)
			if actionLabel.Parent ~= nil then
				actionLabel.Text = actionText
			end
		end,
		setAccent = setAccent,
		setProgress = setProgress,
		destroy = function()
			if root.Parent ~= nil then
				root:Destroy()
			end
		end,
	}

	setAccent(COLORS.Safe)
	setProgress(0)
	return handle
end

return RadialPrompt
