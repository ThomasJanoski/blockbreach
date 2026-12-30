--!strict

local StealthConfig = {
	TAGS = {
		GUARD = "Guard",
		GUARD_WAYPOINT = "GuardWaypoint",
	},

	ATTRIBUTES = {
		GUARD_ID = "GuardId",
		GUARD_STATE = "GuardState",
		GUARD_HEALTH = "GuardHealth",
		GUARD_MAX_HEALTH = "GuardMaxHealth",
		IS_NEUTRALIZED = "IsNeutralized",
		WAYPOINT_INDEX = "WaypointIndex",
		MOVEMENT_POSTURE = "MovementPosture",
	},

	POSTURES = {
		CROUCH = "Crouch",
		WALK = "Walk",
		SPRINT = "Sprint",
	},

	GUARD_STATES = {
		PATROL = "Patrol",
		SUSPICIOUS = "Suspicious",
		ALERTED = "Alerted",
		COMBAT = "Combat",
		NEUTRALIZED = "Neutralized",
	},

	POSTURE = {
		SPEEDS = {
			Crouch = 8,
			Walk = 16,
			Sprint = 24,
		},

		CROUCH_CAMERA_OFFSET_Y = -1.35,
		CLIENT_SEND_INTERVAL = 0.05,
		SERVER_MAX_CHANGES_PER_SECOND = 8,
		SERVER_MIN_CHANGE_INTERVAL = 0.03,
		RECONCILE_INTERVAL = 0.5,
		SPEED_TOLERANCE = 2.0,
	},

	NOISE = {
		MIN_SPEED = 2.0,
		MIN_EMIT_INTERVAL = 0.25,
		TELEPORT_DISTANCE = 12.0,
		LOUD_TELEPORT_MAX_DISTANCE = 50.0,
		GUNSHOT = {
			radius = 55,
			loudness = 1.5,
		},
		LEVELS = {
			Crouch = {
				radius = 5,
				stride = 7,
				minInterval = 0.5,
				loudness = 0.25,
			},
			Walk = {
				radius = 14,
				stride = 8,
				minInterval = 0.4,
				loudness = 0.6,
			},
			Sprint = {
				radius = 28,
				stride = 10,
				minInterval = 0.3,
				loudness = 1.0,
			},
		},
	},

	VISION = {
		SHORT_RANGE = 16,
		SHORT_FIELD_OF_VIEW = 80,
		SHORT_WEIGHT = 2.5,
		LONG_RANGE = 40,
		LONG_FIELD_OF_VIEW = 60,
		LONG_WEIGHT = 0.5,
		RAY_START_OFFSET = 0.15,
		RAY_EPSILON = 0.15,
	},

	GUARD = {
		PATROL_SPEED = 10,
		INVESTIGATE_SPEED = 12,
		CHASE_SPEED = 20,
		WAYPOINT_ARRIVE_RADIUS = 2.5,
		WAYPOINT_PAUSE_TIME = 2.0,
		INVESTIGATE_ARRIVE_RADIUS = 3.0,
		TARGET_STOP_RADIUS = 7.0,
		INVESTIGATE_DURATION = 3.0,
		ALERT_SEARCH_DURATION = 6.0,
		SUSPICIOUS_THRESHOLD = 20,
		ALERT_THRESHOLD = 100,
		SCAN_ANGLE = 55,
		SCAN_PERIOD = 4.0,
		LOOK_TARGET_HEIGHT = 2.5,
		COMBAT_ENABLED = true,
		COMBAT_ENGAGE_DISTANCE = 18,

		HEAD_LOOK_YAW_LIMIT = 60,
		HEAD_LOOK_PITCH_LIMIT = 30,
		WAIST_LOOK_YAW_LIMIT = 35,
		WAIST_YAW_SHARE = 0.35,
		WAIST_PITCH_SHARE = 0.3,
		LOOK_SMOOTHING_RATE = 10,
		BODY_ROTATION_RESPONSIVENESS = 25,

		DETECTION_INTERVAL = 0.1,
		PATH_WAYPOINT_ARRIVE_RADIUS = 2.0,
		STUCK_REPATH_INTERVAL = 4.0,
		STUCK_PROGRESS_DISTANCE = 1.0,
	},

	BILLBOARD = {
		NAME = "GuardStateBillboard",
		LABEL_NAME = "StateLabel",
		SIZE_X = 36,
		SIZE_Y = 36,
		MAX_DISTANCE = 70,
		STUDS_OFFSET_Y = 1.6,
		ICONS = {
			Suspicious = "?",
			Alerted = "!",
			Combat = "!",
		},
		VISIBLE_STATES = {
			Suspicious = true,
			Alerted = true,
			Combat = true,
		},
	},

	ANIMATION = {
		IDLE_FOLDER_NAME = "GuardAnimations",
		IDLE_NAME = "Idle",
		WALK_NAME = "Walk",
		RUN_NAME = "Run",
		WALK_SPEED_REFERENCE = 10,
		RUN_SPEED_REFERENCE = 20,
		MOVE_START_SPEED = 0.6,
		MOVE_BLEND_RANGE = 3.0,
		RUN_START_SPEED = 12,
		RUN_BLEND_RANGE = 8,
		WEIGHT_SMOOTH_RATE = 12,
		REPLICATE_INTERVAL = 0.05,
	},

	DEBUG_NOISE = false,
	DEBUG_GUARD = false,
}

return StealthConfig
