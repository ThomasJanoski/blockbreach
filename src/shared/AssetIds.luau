--!strict

local Audio = table.freeze({
	WeaponShot = "",
	WeaponReload = "",
	WeaponImpact = "",
	Footstep = "",
	CameraBeep = "",
	PowerBreaker = "",
	LootPickup = "",
	Extraction = "",
	PlayerDamage = "",
})

local Images = table.freeze({
	GuardSuspicious = "",
	GuardAlert = "",
	Crosshair = "",
})

local AssetIds = table.freeze({
	Audio = Audio,
	Images = Images,
})

return AssetIds
