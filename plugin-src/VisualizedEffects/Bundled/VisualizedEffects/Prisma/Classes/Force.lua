--!strict

const TweenService = game:GetService("TweenService")

const Types = require("../Types")
const Utils = require("../Utility/Utils")

const GetPosition = Utils.GetPosition
const PointOnNumberSequence = Utils.PointOnNumberSequence

const Force = {}
Force.__index = Force

--[=[
	Returns a new Force.
]=]
function Force.new(config: Types.ForceConfig): Types.Force
	assert(config.Origin, "[Prisma]: Forces must have a defined Origin!")

	return setmetatable({
		Type = config.Type or "Linear",
		Origin = config.Origin,
		Strength = config.Strength or 0,
		Radius = config.Radius or math.huge,
		RadiusLimitEnabled = config.RadiusLimitEnabled ~= false,
		EasingStyle = config.EasingStyle,
		EasingDirection = config.EasingDirection or Enum.EasingDirection.Out,
	}, Force) :: Types.Force
end

--[=[
	Transforms the initial velocity and acceleration based on the time parameters and force configuration, returning a new position and acceleration.
	Particle updates handle force application automatically, so in most cases there is no need to call this method manually.
]=]
function Force.ApplyAt(
	self: Types.Force,
	position: Vector3,
	velocity: Vector3,
	acceleration: Vector3,
	deltaTime: number,
	alpha: number
): (Vector3, Vector3)
	local origin = GetPosition(self.Origin)

	if not origin then return velocity, acceleration end

	local radius = self.Radius
	local diff = origin - position
	local unit = diff.Unit
	local distance = diff.Magnitude
	local distAlpha

	if distance > radius then
		if self.RadiusLimitEnabled then
			return velocity, acceleration
		else
			distAlpha = 1
		end
	else
		distAlpha = distance / radius
	end

	local easing = self.EasingStyle
	local direction = self.EasingDirection or Enum.EasingDirection.Out
	local easingMult: number

	if typeof(easing) == "EnumItem" then
		easingMult = TweenService:GetValue(distAlpha, easing :: Enum.EasingStyle, direction)
	elseif easing then
		local isInverse = direction == Enum.EasingDirection.In or (direction == Enum.EasingDirection.InOut and distAlpha < 0.5)

		if isInverse then
			distAlpha = 1 - distAlpha
		end

		if direction == Enum.EasingDirection.InOut then
			distAlpha /= 2
		end

		if typeof(easing) == "NumberSequence" then
			easingMult = PointOnNumberSequence(easing, distAlpha)
		elseif typeof(easing) == "function" then
			easingMult = easing(distAlpha)
		end

	else
		easingMult = 1
	end

	local strength = self.Strength
	local strMult = if typeof(strength) == "NumberSequence" then PointOnNumberSequence(strength, alpha) else strength

	if self.Type == "Linear" then
		acceleration += (unit * strMult * easingMult)
	elseif self.Type == "Angular" then
		local dirAlpha = math.clamp(deltaTime * strMult * easingMult, 0, 1)
		local newDir = velocity.Unit:Lerp(unit, dirAlpha)
		velocity = newDir.Unit * velocity.Magnitude
	end

	return velocity, acceleration
end

return Force
