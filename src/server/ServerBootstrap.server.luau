--!strict

local PowerBreakerService = require(script.Parent.PowerBreakerService)
local SecurityCameraService = require(script.Parent.SecurityCameraService)
local SecurityStateService = require(script.Parent.SecurityStateService)
local SuspicionService = require(script.Parent.SuspicionService)

SuspicionService.start()
PowerBreakerService.start()
SecurityCameraService.start(function(breakerId: string): boolean
	return not PowerBreakerService.isBreakerDisabled(breakerId)
end)
SecurityStateService.start()

print("[ServerBootstrap] BlockBreach security systems started.")
