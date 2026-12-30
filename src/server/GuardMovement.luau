--!strict

local PathfindingService = game:GetService("PathfindingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StealthConfig = require(Shared.StealthConfig)

export type GuardMovement = {
	humanoid: Humanoid,
	root: BasePart,
	waypoints: { PathWaypoint },
	waypointIndex: number,
	destination: Vector3?,
	fallback: boolean,
	computing: boolean,
	requestId: number,
	activePath: Path?,
	blockedConnection: RBXScriptConnection?,
	lastProgressAt: number,
	progressPosition: Vector3,
	repathCooldownUntil: number,
}

local GuardMovement = {}

local PATH_PARAMS = {
	AgentRadius = 2,
	AgentHeight = 5,
	AgentCanJump = false,
	AgentCanClimb = false,
	WaypointSpacing = 4,
}

local function flatDistance(a: Vector3, b: Vector3): number
	local delta = b - a
	return Vector3.new(delta.X, 0, delta.Z).Magnitude
end

local function disconnectBlocked(movement: GuardMovement): ()
	if movement.blockedConnection ~= nil then
		movement.blockedConnection:Disconnect()
		movement.blockedConnection = nil
	end
end

-- Starts a non-yielding path request. Results are applied only if requestId still matches,
-- so Heartbeat never yields and stale path results are discarded.
local function requestPath(movement: GuardMovement, destination: Vector3): ()
	movement.requestId += 1
	local requestId = movement.requestId

	disconnectBlocked(movement)
	movement.waypoints = {}
	movement.waypointIndex = 0
	movement.fallback = false
	movement.computing = true
	movement.progressPosition = movement.root.Position
	movement.lastProgressAt = os.clock()

	local path = PathfindingService:CreatePath(PATH_PARAMS)
	movement.activePath = path

	movement.blockedConnection = path.Blocked:Connect(function(blockedWaypointIndex: number)
		if movement.requestId ~= requestId or movement.destination == nil then
			return
		end
		if movement.computing then
			return
		end
		if movement.fallback or blockedWaypointIndex >= movement.waypointIndex then
			requestPath(movement, destination)
		end
	end)

	local startPosition = movement.root.Position
	task.spawn(function()
		local success, errorMessage = pcall(function()
			path:ComputeAsync(startPosition, destination)
		end)

		if movement.requestId ~= requestId then
			return
		end

		movement.computing = false

		if not success or path.Status ~= Enum.PathStatus.Success then
			movement.waypoints = {}
			movement.waypointIndex = 0
			movement.fallback = true
			if StealthConfig.DEBUG_GUARD then
				print(
					string.format(
						"[GuardMovement] Path failed for %s (%s); using direct fallback.",
						movement.root:GetFullName(),
						tostring(errorMessage or path.Status)
					)
				)
			end
			return
		end

		local waypoints = path:GetWaypoints()
		if #waypoints < 2 then
			movement.waypoints = {}
			movement.waypointIndex = 0
			movement.fallback = true
			return
		end

		movement.waypoints = waypoints
		movement.waypointIndex = 2
		movement.fallback = false
		movement.progressPosition = movement.root.Position
		movement.lastProgressAt = os.clock()
	end)
end

local function stopMotion(movement: GuardMovement): ()
	movement.requestId += 1
	movement.computing = false
	disconnectBlocked(movement)
	movement.waypoints = {}
	movement.waypointIndex = 0
	movement.destination = nil
	movement.fallback = false
	movement.activePath = nil
	if movement.humanoid.Parent ~= nil then
		movement.humanoid:Move(Vector3.zero)
	end
	if movement.root.Parent ~= nil then
		local velocity = movement.root.AssemblyLinearVelocity
		movement.root.AssemblyLinearVelocity = Vector3.new(0, velocity.Y, 0)
	end
end

function GuardMovement.new(humanoid: Humanoid, root: BasePart): GuardMovement
	return {
		humanoid = humanoid,
		root = root,
		waypoints = {},
		waypointIndex = 0,
		destination = nil,
		fallback = false,
		computing = false,
		requestId = 0,
		activePath = nil,
		blockedConnection = nil,
		lastProgressAt = 0,
		progressPosition = root.Position,
		repathCooldownUntil = 0,
	}
end

function GuardMovement.setDestination(movement: GuardMovement, destination: Vector3?): ()
	if destination == nil then
		stopMotion(movement)
		return
	end

	local current = movement.destination
	if current ~= nil and not movement.fallback and flatDistance(current, destination) <= 0.75 then
		return
	end

	movement.destination = destination
	movement.repathCooldownUntil = 0
	requestPath(movement, destination)
end

function GuardMovement.update(movement: GuardMovement, _deltaTime: number): ()
	local destination = movement.destination
	if destination == nil then
		return
	end

	local humanoid = movement.humanoid
	local root = movement.root
	if humanoid.Parent == nil or root.Parent == nil or humanoid.Health <= 0 then
		stopMotion(movement)
		return
	end

	if movement.computing then
		return
	end

	local now = os.clock()
	local guardConfig = StealthConfig.GUARD

	if flatDistance(root.Position, movement.progressPosition) >= guardConfig.STUCK_PROGRESS_DISTANCE then
		movement.progressPosition = root.Position
		movement.lastProgressAt = now
	elseif
		(now - movement.lastProgressAt) >= guardConfig.STUCK_REPATH_INTERVAL
		and now >= movement.repathCooldownUntil
	then
		movement.repathCooldownUntil = now + guardConfig.STUCK_REPATH_INTERVAL
		requestPath(movement, destination)
		return
	end

	if movement.fallback then
		local delta = destination - root.Position
		local flat = Vector3.new(delta.X, 0, delta.Z)
		if flat.Magnitude > 0.1 then
			humanoid:Move(flat)
		else
			humanoid:Move(Vector3.zero)
		end
		return
	end

	local waypoints = movement.waypoints
	local waypointCount = #waypoints
	if waypointCount == 0 then
		return
	end

	local index = math.max(movement.waypointIndex, 1)
	while index <= waypointCount do
		local waypoint = waypoints[index]
		if waypoint == nil then
			break
		end
		if flatDistance(root.Position, waypoint.Position) <= guardConfig.PATH_WAYPOINT_ARRIVE_RADIUS then
			index += 1
		else
			break
		end
	end
	movement.waypointIndex = index

	if index > waypointCount then
		humanoid:Move(Vector3.zero)
		return
	end

	local waypoint = waypoints[index]
	if waypoint == nil then
		humanoid:Move(Vector3.zero)
		return
	end

	local delta = waypoint.Position - root.Position
	humanoid:Move(Vector3.new(delta.X, 0, delta.Z))
end

function GuardMovement.destroy(movement: GuardMovement): ()
	stopMotion(movement)
end

return GuardMovement
