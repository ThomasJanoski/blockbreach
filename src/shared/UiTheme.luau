--!strict

local UiTheme = {
	COLORS = {
		Background = Color3.fromRGB(15, 20, 25),
		Panel = Color3.fromRGB(27, 36, 48),
		Border = Color3.fromRGB(46, 61, 79),
		Safe = Color3.fromRGB(0, 229, 163),
		Suspicious = Color3.fromRGB(255, 176, 32),
		Danger = Color3.fromRGB(255, 59, 92),
		TextPrimary = Color3.fromRGB(242, 246, 250),
		TextSecondary = Color3.fromRGB(143, 163, 184),
	},

	BACKGROUND_TRANSPARENCY = 0.15,

	FONT = Enum.Font.RobotoMono,

	STATUS_COLORS = {
		ONLINE = Color3.fromRGB(0, 229, 163),
		SUSPICIOUS = Color3.fromRGB(255, 176, 32),
		ALERTED = Color3.fromRGB(255, 59, 92),
		OFFLINE = Color3.fromRGB(143, 163, 184),
		HACKED = Color3.fromRGB(0, 212, 255),
	},
}

return UiTheme
