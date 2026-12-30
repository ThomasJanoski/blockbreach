--!strict

export type SpringValue = number | Vector3

export type Spring<T> = {
	Target: T,
	Value: T,
	Velocity: T,
	Frequency: number,
	DampingRatio: number,
	Step: (self: Spring<T>, deltaTime: number) -> (),
	Impulse: (self: Spring<T>, deltaVelocity: T) -> (),
	SnapTo: (self: Spring<T>, value: T) -> (),
	Reset: (self: Spring<T>, value: T?) -> (),
}

type InternalSpring = {
	Target: any,
	Value: any,
	Velocity: any,
	Frequency: number,
	DampingRatio: number,
	_isVector3: boolean,
}

local DEFAULT_FREQUENCY = 8
local DEFAULT_DAMPING_RATIO = 1
local MIN_FREQUENCY = 0.001
local MIN_DAMPING_RATIO = 0.0001
local MAX_DELTA_TIME = 0.1

local Spring = {}
Spring.__index = Spring

local function stepScalar(
	value: number,
	target: number,
	velocity: number,
	frequency: number,
	dampingRatio: number,
	deltaTime: number
): (number, number)
	if deltaTime <= 0 then
		return value, velocity
	end

	local displacement = value - target
	local omega = math.pi * 2 * math.max(frequency, MIN_FREQUENCY)
	local zeta = math.max(dampingRatio, MIN_DAMPING_RATIO)

	if math.abs(displacement) < 1e-6 and math.abs(velocity) < 1e-6 then
		return target, 0
	end

	if zeta < 0.9999 then
		local omegaDamped = omega * math.sqrt(1 - zeta * zeta)
		local exponential = math.exp(-zeta * omega * deltaTime)
		local cosTerm = math.cos(omegaDamped * deltaTime)
		local sinTerm = math.sin(omegaDamped * deltaTime)
		local a = displacement
		local b = (velocity + zeta * omega * displacement) / omegaDamped
		local newDisplacement = exponential * (a * cosTerm + b * sinTerm)
		local newVelocity = exponential
			* ((b * omegaDamped - zeta * omega * a) * cosTerm - (a * omegaDamped + zeta * omega * b) * sinTerm)
		return target + newDisplacement, newVelocity
	elseif zeta <= 1.0001 then
		local exponential = math.exp(-omega * deltaTime)
		local a = displacement
		local b = velocity + omega * displacement
		local newDisplacement = exponential * (a + b * deltaTime)
		local newVelocity = exponential * (b - omega * (a + b * deltaTime))
		return target + newDisplacement, newVelocity
	else
		local root = math.sqrt(zeta * zeta - 1)
		local r1 = -omega * (zeta - root)
		local r2 = -omega * (zeta + root)
		local a = (velocity - r2 * displacement) / (r1 - r2)
		local b = displacement - a
		local exp1 = math.exp(r1 * deltaTime)
		local exp2 = math.exp(r2 * deltaTime)
		local newDisplacement = a * exp1 + b * exp2
		local newVelocity = a * r1 * exp1 + b * r2 * exp2
		return target + newDisplacement, newVelocity
	end
end

local function newInternal(initialValue: any, frequency: number?, dampingRatio: number?): InternalSpring
	local isVector3 = typeof(initialValue) == "Vector3"
	if typeof(initialValue) ~= "number" and not isVector3 then
		error("[Spring] Expected a number or Vector3 initial value.")
	end

	local spring: InternalSpring = setmetatable({
		Target = initialValue,
		Value = initialValue,
		Velocity = if isVector3 then Vector3.zero else 0,
		Frequency = frequency or DEFAULT_FREQUENCY,
		DampingRatio = dampingRatio or DEFAULT_DAMPING_RATIO,
		_isVector3 = isVector3,
	}, Spring) :: any

	return spring
end

function Spring.new<T>(initialValue: T, frequency: number?, dampingRatio: number?): Spring<T>
	return (newInternal(initialValue, frequency, dampingRatio) :: any) :: Spring<T>
end

function Spring.Step(self: any, deltaTime: number): ()
	local dt = if typeof(deltaTime) == "number" and deltaTime == deltaTime
		then math.clamp(deltaTime, 0, MAX_DELTA_TIME)
		else 0
	if dt <= 0 then
		return
	end

	if self._isVector3 then
		local value = self.Value :: Vector3
		local target = self.Target :: Vector3
		local velocity = self.Velocity :: Vector3
		local newX, newVx = stepScalar(value.X, target.X, velocity.X, self.Frequency, self.DampingRatio, dt)
		local newY, newVy = stepScalar(value.Y, target.Y, velocity.Y, self.Frequency, self.DampingRatio, dt)
		local newZ, newVz = stepScalar(value.Z, target.Z, velocity.Z, self.Frequency, self.DampingRatio, dt)
		self.Value = Vector3.new(newX, newY, newZ)
		self.Velocity = Vector3.new(newVx, newVy, newVz)
	else
		local newValue, newVelocity = stepScalar(
			self.Value :: number,
			self.Target :: number,
			self.Velocity :: number,
			self.Frequency,
			self.DampingRatio,
			dt
		)
		self.Value = newValue
		self.Velocity = newVelocity
	end
end

function Spring.Impulse(self: any, deltaVelocity: any): ()
	if self._isVector3 then
		if typeof(deltaVelocity) ~= "Vector3" then
			error("[Spring] Vector3 spring requires a Vector3 impulse.")
		end
		self.Velocity = (self.Velocity :: Vector3) + (deltaVelocity :: Vector3)
	else
		if typeof(deltaVelocity) ~= "number" then
			error("[Spring] Number spring requires a number impulse.")
		end
		self.Velocity = (self.Velocity :: number) + (deltaVelocity :: number)
	end
end

function Spring.SnapTo(self: any, value: any): ()
	if self._isVector3 then
		self.Value = value
		self.Target = value
		self.Velocity = Vector3.zero
	else
		self.Value = value
		self.Target = value
		self.Velocity = 0
	end
end

function Spring.Reset(self: any, value: any?): ()
	local target = if value ~= nil then value else self.Target
	self:SnapTo(target)
end

return Spring
