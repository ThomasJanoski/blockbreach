--!strict

export type CameraState = "Idle" | "Suspicious" | "Alerted" | "Disabled"
export type SuspicionState = "Hidden" | "Suspicious" | "Alerted"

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

return {}
