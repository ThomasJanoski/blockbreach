--!strict

export type CameraState = "Idle" | "Suspicious" | "Alerted" | "Disabled" | "Hacked"
export type SuspicionState = "Hidden" | "Suspicious" | "Alerted"
export type SecurityCameraStatus = "ONLINE" | "SUSPICIOUS" | "ALERTED" | "OFFLINE" | "HACKED"
export type MovementPosture = "Crouch" | "Walk" | "Sprint"
export type NoiseKind = "Movement" | "Gunshot"
export type NoiseLevel = MovementPosture | "Gunshot"
export type GuardState = "Patrol" | "Suspicious" | "Alerted" | "Combat" | "Neutralized"
export type GuardCone = "Short" | "Long"
export type MissionState = "Active" | "Failed" | "Completed"
export type WeaponFireMode = "Auto" | "Semi"
export type LootItemState = "Available" | "Carried" | "Dropped" | "Deposited"

export type CameraSettings = {
	sweepAngle: number,
	sweepPeriod: number,
	viewDistance: number,
	fieldOfView: number,
}

export type LedVisual = {
	color: Color3,
	material: Enum.Material,
	transparency: number,
}

export type SuspicionSnapshot = {
	level: number,
	state: SuspicionState,
}

export type SuspicionSourceEntry = {
	value: number,
	state: SuspicionState,
}

export type SecurityCameraSnapshot = {
	cameraId: string,
	label: string,
	breakerId: string?,
	state: CameraState,
	isPowered: boolean,
	hackedUntil: number?,
}

export type PowerBreakerSnapshot = {
	breakerId: string,
	label: string,
	isDisabled: boolean,
}

export type SecuritySnapshot = {
	revision: number,
	cameras: { SecurityCameraSnapshot },
	breakers: { PowerBreakerSnapshot },
}

export type NoiseLevelConfig = {
	radius: number,
	stride: number,
	minInterval: number,
	loudness: number,
}

export type NoiseEvent = {
	kind: NoiseKind,
	source: Player,
	level: NoiseLevel,
	position: Vector3,
	radius: number,
	loudness: number,
	emittedAt: number,
}

export type WeaponState = {
	ammoInMagazine: number,
	ammoReserve: number,
	magazineSize: number,
	isReloading: boolean,
	reloadRemaining: number,
	weaponActive: boolean,
	roundId: number,
	lastAcceptedShotId: number,
}

export type WeaponShotEvent = {
	shooter: Player,
	shotId: number,
	guardId: string?,
	origin: Vector3,
	hitPosition: Vector3,
	hitNormal: Vector3?,
	hitGuard: boolean,
	neutralized: boolean,
}

export type GuardCombatFxEvent = {
	kind: string,
	guardId: string,
	origin: Vector3?,
	target: Vector3?,
	duration: number?,
	hitPosition: Vector3?,
	hitPlayer: boolean?,
}

export type LootItemSummary = {
	lootId: string,
	lootName: string,
	lootValue: number,
	lootWeight: number,
}

export type LootSnapshot = {
	revision: number,
	carriedWeight: number,
	carryCapacity: number,
	carriedValue: number,
	securedValue: number,
	requiredValue: number,
	inExtractionZone: boolean,
	canDeposit: boolean,
	canExtract: boolean,
	carriedItems: { LootItemSummary },
}

export type MissionResult = {
	lootTotal: number,
	elapsedTime: number,
	fullStealth: boolean,
	stealthBonusRate: number,
	stealthBonus: number,
	totalPayout: number,
	goalValue: number,
}

export type MissionStateEvent = {
	state: MissionState,
	result: MissionResult?,
}

export type GuardVisibility = {
	weight: number,
	cone: GuardCone,
	distance: number,
}

export type GuardVisionSettings = {
	shortRange: number,
	shortFieldOfView: number,
	shortWeight: number,
	longRange: number,
	longFieldOfView: number,
	longWeight: number,
	rayStartOffset: number,
	rayEpsilon: number,
}

export type GuardFsmConfig = {
	PATROL_SPEED: number,
	INVESTIGATE_SPEED: number,
	CHASE_SPEED: number,
	WAYPOINT_ARRIVE_RADIUS: number,
	WAYPOINT_PAUSE_TIME: number,
	INVESTIGATE_ARRIVE_RADIUS: number,
	TARGET_STOP_RADIUS: number,
	INVESTIGATE_DURATION: number,
	ALERT_SEARCH_DURATION: number,
	SUSPICIOUS_THRESHOLD: number,
	ALERT_THRESHOLD: number,
	SCAN_ANGLE: number,
	SCAN_PERIOD: number,
	LOOK_TARGET_HEIGHT: number,
	COMBAT_ENABLED: boolean,
	COMBAT_ENGAGE_DISTANCE: number,
}

export type GuardIntent = {
	moveTarget: Vector3?,
	strafeDirection: Vector3?,
	walkSpeed: number,
	lookTarget: Vector3?,
	bodyFaceTarget: Vector3?,
}

export type GuardAgent = {
	state: GuardState,
	waypointIndex: number,
	waitUntil: number,
	scanStartedAt: number?,
	investigateTarget: Vector3?,
	investigateUntil: number,
	lastSeenPosition: Vector3?,
	lastHeardPosition: Vector3?,
	lastSeenAt: number,
	alertSearchUntil: number,
	stateEnteredAt: number,
	combatStrafeDirection: number,
	combatStrafeSwitchAt: number,
}

export type GuardContext = {
	now: number,
	dt: number,
	guardPosition: Vector3,
	bodyForward: Vector3,
	waypoints: { Vector3 },
	visibleTarget: Player?,
	visibleTargetPosition: Vector3?,
	visibleLookPosition: Vector3?,
	visibleDistance: number,
	suspicionValue: number,
	noises: { NoiseEvent },
	combatEligible: boolean,
	guardConfig: GuardFsmConfig,
}

export type GuardStateModule = {
	enter: (agent: GuardAgent, ctx: GuardContext) -> (),
	update: (agent: GuardAgent, ctx: GuardContext, dt: number) -> (GuardState?, GuardIntent),
	exit: (agent: GuardAgent, ctx: GuardContext) -> (),
}

return {}
