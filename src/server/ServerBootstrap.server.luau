--!strict

local PowerBreakerService = require(script.Parent.PowerBreakerService)
local SecurityCameraService = require(script.Parent.SecurityCameraService)
local SuspicionService = require(script.Parent.SuspicionService)

SuspicionService.start()
PowerBreakerService.start()
SecurityCameraService.start(function(breakerId: string): boolean
	return not PowerBreakerService.isBreakerDisabled(breakerId)
end)

print("[ServerBootstrap] BlockBreach security systems started.")
