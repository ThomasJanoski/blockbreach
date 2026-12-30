--!strict

local GuardService = require(script.Parent.GuardService)
local MissionService = require(script.Parent.MissionService)
local NoiseService = require(script.Parent.NoiseService)
local PlayerHealthService = require(script.Parent.PlayerHealthService)
local PostureService = require(script.Parent.PostureService)
local PowerBreakerService = require(script.Parent.PowerBreakerService)
local SecurityCameraService = require(script.Parent.SecurityCameraService)
local SecurityStateService = require(script.Parent.SecurityStateService)
local SuspicionService = require(script.Parent.SuspicionService)
local TakedownService = require(script.Parent.TakedownService)
local WeaponService = require(script.Parent.WeaponService)

SuspicionService.start()
PostureService.start()
NoiseService.start()
PlayerHealthService.start()
GuardService.start()
WeaponService.start()
TakedownService.start()
PowerBreakerService.start()
SecurityCameraService.start(function(breakerId: string): boolean
	return not PowerBreakerService.isBreakerDisabled(breakerId)
end)
SecurityStateService.start()
MissionService.start()

print("[ServerBootstrap] BlockBreach security systems started.")
