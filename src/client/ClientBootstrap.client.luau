--!strict

local EnergyFlowController = require(script.Parent.EnergyFlowController)
local FirstPersonController = require(script.Parent.FirstPersonController)
local InputController = require(script.Parent.InputController)
local PostureController = require(script.Parent.PostureController)
local SecurityStateController = require(script.Parent.SecurityStateController)
local SuspicionController = require(script.Parent.SuspicionController)
local TabletController = require(script.Parent.TabletController)
local ViewmodelController = require(script.Parent.ViewmodelController)

InputController.start()
PostureController.start()
SecurityStateController.start()
SuspicionController.start()
FirstPersonController.start()
ViewmodelController.start()
EnergyFlowController.start()
TabletController.start()

print("[ClientBootstrap] BlockBreach client systems started.")
