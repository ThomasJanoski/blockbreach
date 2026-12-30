--!strict

local SecurityConfig = {
	TAGS = {
		SECURITY_CAMERA = "SecurityCamera",
		POWER_BREAKER = "PowerBreaker",
	},

	ATTRIBUTES = {
		BREAKER_ID = "BreakerId",
		CAMERA_STATE = "CameraState",
		HACKED_UNTIL = "HackedUntil",
		SWEEP_ANGLE = "SweepAngle",
		SWEEP_PERIOD = "SweepPeriod",
		VIEW_DISTANCE = "ViewDistance",
		FIELD_OF_VIEW = "FieldOfView",
		IS_DISABLED = "IsDisabled",
	},

	CAMERA_STATES = {
		IDLE = "Idle",
		SUSPICIOUS = "Suspicious",
		ALERTED = "Alerted",
		DISABLED = "Disabled",
		HACKED = "Hacked",
	},

	HACK = {
		CAMERA_DURATION = 10,
		PLAYER_COOLDOWN = 18,
		MAX_RANGE = 45,
		LED_BLINK_INTERVAL = 0.35,
		KEY_CODE = Enum.KeyCode.H,
	},

	SUSPICION_STATES = {
		HIDDEN = "Hidden",
		SUSPICIOUS = "Suspicious",
		ALERTED = "Alerted",
	},

	LED_VISUALS = {
		Idle = {
			color = Color3.fromRGB(46, 204, 113),
			material = Enum.Material.Neon,
			transparency = 0,
		},
		Suspicious = {
			color = Color3.fromRGB(255, 196, 0),
			material = Enum.Material.Neon,
			transparency = 0,
		},
		Alerted = {
			color = Color3.fromRGB(255, 60, 60),
			material = Enum.Material.Neon,
			transparency = 0,
		},
		Disabled = {
			color = Color3.fromRGB(25, 28, 32),
			material = Enum.Material.SmoothPlastic,
			transparency = 0,
		},
		Hacked = {
			color = Color3.fromRGB(0, 212, 255),
			material = Enum.Material.Neon,
			transparency = 0,
		},
	},

	DEFAULT_SWEEP_ANGLE = 55,
	MIN_SWEEP_ANGLE = 0,
	MAX_SWEEP_ANGLE = 180,

	DEFAULT_SWEEP_PERIOD = 8,
	MIN_SWEEP_PERIOD = 1,

	DEFAULT_VIEW_DISTANCE = 30,
	MIN_VIEW_DISTANCE = 4,

	DEFAULT_FIELD_OF_VIEW = 70,
	MIN_FIELD_OF_VIEW = 5,
	MAX_FIELD_OF_VIEW = 170,

	DETECTION_INTERVAL = 0.1,
	DETECTION_RAY_START_OFFSET = 0.15,
	RAY_EPSILON = 0.15,

	SUSPICION_FILL_TIME = 1.5,
	SUSPICION_DECAY_DELAY = 0.6,
	SUSPICION_DECAY_RATE = 40,
	ALERT_HOLD_TIME = 5,

	MAX_INTERACTION_DISTANCE = 8,
	INTERACTION_DISTANCE_MARGIN = 2,
	INTERACTION_COOLDOWN = 1.5,
	INTERACTION_KEY_CODE = Enum.KeyCode.F,
}

return SecurityConfig
