--!strict

export type CameraState = "Idle" | "Suspicious" | "Alerted" | "Disabled"
export type SuspicionState = "Hidden" | "Suspicious" | "Alerted"
export type SecurityCameraStatus = "ONLINE" | "SUSPICIOUS" | "ALERTED" | "OFFLINE"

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

export type SecurityCameraSnapshot = {
	cameraId: string,
	label: string,
	breakerId: string?,
	state: CameraState,
	isPowered: boolean,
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

return {}
