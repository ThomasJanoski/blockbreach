--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared.Remotes)
local UiTheme = require(Shared.UiTheme)

local HudLayout = require(script.Parent.HudLayout)
local LootController = require(script.Parent.LootController)

type BannerRequest = {
	text: string,
	color: Color3,
}

local SLIDE_IN_TIME = 0.18
local HOLD_TIME = 1.8
local SLIDE_OUT_TIME = 0.22
local MAX_QUEUE = 2
local HIDDEN_Y = -1.15

local COLORS = UiTheme.COLORS
local TacticalBannerController = {}

local started = false
local root: CanvasGroup? = nil
local accentBar: Frame? = nil
local stroke: UIStroke? = nil
local label: TextLabel? = nil
local queue: { BannerRequest } = {}
local activeRequest: BannerRequest? = nil
local activeToken = 0
local bannerTween: Tween? = nil
local lastCompromised = false
local goalAnnounced = false

local stealthConnection: RBXScriptConnection? = nil
local missionConnection: RBXScriptConnection? = nil
local lootUnsubscribe: (() -> ())? = nil

local function cancelBannerTween(): ()
	if bannerTween ~= nil then
		bannerTween:Cancel()
		bannerTween = nil
	end
end

local function setVisual(request: BannerRequest): ()
	local group = root
	local bar = accentBar
	local line = stroke
	local text = label
	if group == nil or bar == nil or line == nil or text == nil then
		return
	end
	bar.BackgroundColor3 = request.color
	line.Color = request.color
	text.TextColor3 = request.color
	text.Text = request.text
end

local function showNext(): ()
	if not started then
		return
	end
	local group = root
	if group == nil then
		return
	end
	local request = table.remove(queue, 1)
	if request == nil then
		activeRequest = nil
		group.Visible = false
		group.GroupTransparency = 1
		group.Position = UDim2.fromScale(0.5, HIDDEN_Y)
		return
	end

	activeToken += 1
	local token = activeToken
	activeRequest = request
	setVisual(request)
	group.Visible = true
	group.Position = UDim2.fromScale(0.5, HIDDEN_Y)
	group.GroupTransparency = 1

	cancelBannerTween()
	local slideIn = TweenService:Create(
		group,
		TweenInfo.new(SLIDE_IN_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{
			Position = UDim2.fromScale(0.5, 0),
			GroupTransparency = 0,
		}
	)
	bannerTween = slideIn
	slideIn:Play()

	task.delay(SLIDE_IN_TIME + HOLD_TIME, function()
		if not started or token ~= activeToken then
			return
		end
		local current = root
		if current == nil then
			return
		end
		cancelBannerTween()
		local slideOut = TweenService:Create(
			current,
			TweenInfo.new(SLIDE_OUT_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{
				Position = UDim2.fromScale(0.5, HIDDEN_Y),
				GroupTransparency = 1,
			}
		)
		bannerTween = slideOut
		slideOut:Play()
		slideOut.Completed:Once(function()
			if not started or token ~= activeToken then
				return
			end
			if bannerTween == slideOut then
				bannerTween = nil
			end
			showNext()
		end)
	end)
end

local function enqueueBanner(text: string, color: Color3): ()
	if not started then
		return
	end
	local current = activeRequest
	if current ~= nil and current.text == text then
		return
	end
	for _, pending in ipairs(queue) do
		if pending.text == text then
			return
		end
	end
	if #queue >= MAX_QUEUE then
		table.remove(queue, 1)
	end
	table.insert(queue, { text = text, color = color })
	if activeRequest == nil then
		showNext()
	end
end

local function buildUi(): ()
	local slot = HudLayout.getSlot("TopBanner")

	local group = Instance.new("CanvasGroup")
	group.Name = "TacticalBanner"
	group.AnchorPoint = Vector2.new(0.5, 0)
	group.Position = UDim2.fromScale(0.5, HIDDEN_Y)
	group.Size = UDim2.fromScale(1, 1)
	group.BackgroundColor3 = COLORS.Background
	group.BackgroundTransparency = UiTheme.BACKGROUND_TRANSPARENCY
	group.BorderSizePixel = 0
	group.GroupTransparency = 1
	group.Visible = false
	group.Parent = slot
	root = group

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = group

	local line = Instance.new("UIStroke")
	line.Color = COLORS.Safe
	line.Thickness = 1.5
	line.Transparency = 0.05
	line.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	line.Parent = group
	stroke = line

	local bar = Instance.new("Frame")
	bar.Name = "AccentBar"
	bar.AnchorPoint = Vector2.new(0, 0.5)
	bar.Position = UDim2.fromScale(0.012, 0.5)
	bar.Size = UDim2.fromScale(0.006, 0.58)
	bar.BackgroundColor3 = COLORS.Safe
	bar.BorderSizePixel = 0
	bar.Parent = group
	accentBar = bar

	local barCorner = Instance.new("UICorner")
	barCorner.CornerRadius = UDim.new(0, 2)
	barCorner.Parent = bar

	local text = Instance.new("TextLabel")
	text.Name = "BannerText"
	text.AnchorPoint = Vector2.new(0, 0.5)
	text.Position = UDim2.fromScale(0.035, 0.5)
	text.Size = UDim2.fromScale(0.94, 0.78)
	text.BackgroundTransparency = 1
	text.BorderSizePixel = 0
	text.Font = UiTheme.FONT
	text.Text = ""
	text.TextColor3 = COLORS.Safe
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.TextYAlignment = Enum.TextYAlignment.Center
	text.TextScaled = true
	text.Parent = group
	label = text

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = 20
	constraint.MinTextSize = 10
	constraint.Parent = text
end

function TacticalBannerController.start(): ()
	if started then
		return
	end
	started = true
	table.clear(queue)
	activeRequest = nil
	activeToken = 0
	lastCompromised = false
	goalAnnounced = false

	buildUi()

	stealthConnection = Remotes.getStealthStatusUpdated().OnClientEvent:Connect(function(value: unknown)
		if typeof(value) ~= "boolean" then
			return
		end
		local compromised = value :: boolean
		if compromised and not lastCompromised then
			enqueueBanner("// ALARM TRIGGERED — LOUD", COLORS.Danger)
		end
		lastCompromised = compromised
	end)

	missionConnection = Remotes.getMissionStateChanged().OnClientEvent:Connect(function(event: unknown)
		if typeof(event) ~= "table" then
			return
		end
		local state = (event :: any).state
		if state == "Active" then
			goalAnnounced = false
		end
	end)

	lootUnsubscribe = LootController.onChanged(function(snapshot)
		local required = snapshot.requiredValue
		local reached = required > 0 and snapshot.securedValue >= required
		if reached and not goalAnnounced then
			goalAnnounced = true
			enqueueBanner("// GOAL REACHED — EXTRACTION READY", COLORS.Safe)
		elseif not reached and snapshot.securedValue < required * 0.5 then
			goalAnnounced = false
		end
	end)
end

function TacticalBannerController.stop(): ()
	if not started then
		return
	end
	started = false
	activeToken += 1
	cancelBannerTween()

	if stealthConnection ~= nil then
		stealthConnection:Disconnect()
		stealthConnection = nil
	end
	if missionConnection ~= nil then
		missionConnection:Disconnect()
		missionConnection = nil
	end
	if lootUnsubscribe ~= nil then
		lootUnsubscribe()
		lootUnsubscribe = nil
	end

	table.clear(queue)
	activeRequest = nil
	if root ~= nil then
		root:Destroy()
		root = nil
	end
	accentBar = nil
	stroke = nil
	label = nil
	lastCompromised = false
	goalAnnounced = false
end

return TacticalBannerController
