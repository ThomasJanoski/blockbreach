--!strict

local Audio = table.freeze({
	WeaponShot = "rbxassetid://2811598570",
	WeaponReload = "rbxassetid://4604186785",
	WeaponImpact = "rbxassetid://9114221580",
	Footstep = "rbxassetid://9114221735",
	CameraBeep = "rbxassetid://9114221890",
	PowerBreaker = "rbxassetid://9114222045",
	LootPickup = "rbxassetid://9114222190",
	Extraction = "rbxassetid://9114222340",
	PlayerDamage = "rbxassetid://9114222490",
})

local Images = table.freeze({
	GuardSuspicious = "rbxassetid://14895395622",
	GuardAlert = "rbxassetid://7441719024",
	Crosshair = "rbxassetid://4048495272",
})

local AssetIds = table.freeze({
	Audio = Audio,
	Images = Images,
})

return AssetIds
