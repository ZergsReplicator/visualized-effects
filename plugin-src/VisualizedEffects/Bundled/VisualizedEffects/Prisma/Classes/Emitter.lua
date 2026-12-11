--!strict
--!native
--!optimize 2

const State = require("../State")
const Types = require("../Types")
const Particle = require("./Particle")
const Force = require("./Force")
const Container = require("../Utility/Container")
const Cache = require("../Utility/Cache")
const Frustum = require("../Utility/Frustum")
const Geometry = require("../Utility/Geometry")
const Signal = require("../Utility/Signal")
const Utils = require("../Utility/Utils")

const GetCameraPosition = Utils.GetCameraPosition
const GetCFrame = Utils.GetCFrame
const GetSize = Utils.GetSize
const RandomInRange = Utils.RandomInRange

const Y_AXIS = Vector3.new(0, 1, 0)
const YZ_AXIS = Vector3.new(0, 1, 1)
const UNIT_VECTORS = {Vector3.xAxis, Vector3.yAxis, Vector3.zAxis}
const BASE_EMISSION_ANGLE = CFrame.Angles(math.rad(-90), 0, 0)
const IN_ANGLE = CFrame.Angles(math.pi, 0, 0)

const EMITTER_DEFAULTS = {
	Directory = workspace,
	Template = Particle.Template,
	EmissionDirection = Enum.NormalId.Top,
	Shape = Enum.ParticleEmitterShape.Box,
	ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward,
	ShapePartial = 1,
	ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
	
	Color = nil,
	Size = nil,
	Reflectance = nil,
	Transparency = nil,
	
	Enabled = true,
	Rate = 20,
	Amount = 1,
	Lifetime = NumberRange.new(5, 10),
	Speed = 5,
	Rotation = Vector3.zero,
	RotSpeed = Vector3.zero,
	SpreadAngle = Vector2.zero,
	
	Acceleration = Vector3.zero,
	FaceVelocity = false,
	LookAngle = CFrame.new(),
	LookStrength = 1,
	
	Drag = 0,
	RotDrag = 0,
	LockedToPart = false,
	IgnoreAdorneeRotation = false,
	TimeScale = 1,
	VelocityInheritance = 0,
	WindAffectsDrag = false,
	GravityInfluence = 0,
	
	CollisionsEnabled = false,
	Elasticity = 1,
	Friction = 0,
	
	EmissionCullingEnabled = false,
	AdaptiveEmissionEnabled = false,
	MaxEmissionDistance = 2048,
	
	ParticleCullingEnabled = true,
	AdaptiveFramerateEnabled = true,
	Framerate = 240,
	CacheEnabled = true,
}

local random = Random.new()

const Emitter = {}
Emitter.__index = Emitter

--[=[
	Returns a new Emitter, which automatically emits particles over time.
]=]
function Emitter.new(config: Types.EmitterConfig?): Types.Emitter
	config = config or {} :: Types.EmitterConfig
	
	local self = setmetatable(table.clone(EMITTER_DEFAULTS), Emitter) :: any
	
	for i, v in config do
		self[i] = v
	end
	
	self.Id = State.NextEmitterId
	
	self.ParticleAdded = Signal.new()
	self.ParticleRemoved = Signal.new()

	self._Particles = {}
	self._Forces = {}
	self._Connections = {}
	
	self._EmitProgress = 0
	self._LastRate = self.Rate
	self._NextEmit = 1 / RandomInRange(self.Rate)
	
	self:SetDirectory(self.Directory)
	
	State.Emitters[self.Id] = self
	State.NextEmitterId += 1
	
	return self
end

function Emitter.fromInstance(instance: Instance): Types.Emitter
	local config = instance:GetAttributes()
	local parent = instance.Parent
	
	config.Adornee = if parent and (parent:IsA("BasePart") or parent:IsA("Attachment") or parent:IsA("Bone")) then parent else nil
	config.Directory = instance:FindFirstAncestorWhichIsA("ViewportFrame") or instance:FindFirstAncestorWhichIsA("Workspace")
	
	local template = config.Template and config.Template:Get()
	
	config.Template = template
	
	local templateSize = if template and template:IsA("BasePart") then template.Size 
		elseif template and template:IsA("Model") then Vector3.one * template:GetScale() 
		else Vector3.zero
	
	config.Size = Utils.SimplifyVectorSequence(
		config.SizeX or templateSize.X,
		config.SizeY or templateSize.Y,
		config.SizeZ or templateSize.Z)
	
	config.Rotation = {
		config.RotationX or 0,
		config.RotationY or 0,
		config.RotationZ or 0
	}
	
	config.RotSpeed = {
		config.RotSpeedX or 0,
		config.RotSpeedY or 0,
		config.RotSpeedZ or 0
	}
	
	if typeof(config.LookAt) == "InstanceHandle" then
		config.LookAt = (config.LookAt :: InstanceHandle):Get()
	end
	
	if config.LookAngle then
		config.LookAngle = CFrame.Angles(
			math.rad(config.LookAngle.X),
			math.rad(config.LookAngle.Y),
			math.rad(config.LookAngle.Z)
		)
	end
	
	local emitter = Emitter.new(config :: Types.EmitterConfig)
	
	if not config.Directory then
		emitter:SetDirectory(nil)
	end
	
	return emitter
end

--[=[
	Emits particles a given number of times.
]=]
function Emitter.Emit(self: Types.Emitter, particleCount: number?, _cframe: CFrame?, _size: Vector3?, _step: number?): {Types.Particle}
	local adornee = self.Adornee
	local cframe = _cframe or self.EmitterCFrame or (adornee and GetCFrame(adornee)) or CFrame.new()
	local position = cframe.Position
	local size = _size or self.EmitterSize or adornee and GetSize(adornee) or Vector3.zero
	local newParticles = {}
	
	if self.EmissionCullingEnabled then
		local radius = size and (size / 2).Magnitude or 0
		if not Frustum.fromCurrentCamera():IsPointInView(position, radius) then return newParticles end
	end
	
	local amount = self.Amount or 1
	
	if typeof(amount) == "NumberRange" then 
		amount = RandomInRange(amount)
	end
	
	for i = 1, (particleCount or 1) * amount :: number do
		if State.ParticleCount >= State.MaxParticles then break end
		
		local offset = Emitter.GetEmissionOffset(self, size)
		local emissionPoint = if self.IgnoreAdorneeRotation then offset + position else cframe * offset
		local particle = Particle.new(emissionPoint, self :: Types.EmitterConfig)
		table.insert(newParticles, particle)
		
		if getmetatable(self :: any) == Emitter then
			particle.Emitter = self
			table.insert(self._Particles, particle)
			self.ParticleAdded:Fire(particle)
		end
		
		local step = _step or 0
		
		if step < 0 then
			step += particle.Lifetime
		end
		
		if step ~= 0 then
			particle:Update(step, true)
			
			if not particle._isDestroyed then
				particle:VisualUpdate()
			end
		end
	end
	
	return newParticles
end

--[=[
	Advances the emitter's simulation by the specified time in seconds, emitting new particles if enough time has elapsed.
]=]
function Emitter.Update(self: Types.Emitter, deltaTime: number, _ignoreTimeScale: boolean?): ()
	if not _ignoreTimeScale then
		deltaTime *= self.TimeScale
	end
	
	local adornee = self.Adornee
	local cframe = self.EmitterCFrame or (adornee and GetCFrame(adornee))
	local rate = self.Rate
	
	if not self.Enabled or not self.Directory or not cframe or rate == 0 or deltaTime == 0 then return end
	
	local maxDistance = self.MaxEmissionDistance
	
	if maxDistance then
		local cameraPos = GetCameraPosition()
		local distance = cameraPos and (cameraPos - cframe.Position).Magnitude
		
		if not distance or distance > maxDistance then return end
		
		if self.AdaptiveEmissionEnabled then
			deltaTime *= 1 - math.clamp(distance / maxDistance, 0, 1)
		end
	end
	
	local timeIsPositive = deltaTime > 0
	
	-- If rate was changed, limit to one emission
	
	if self._LastRate ~= rate then
		self._NextEmit = 1 / RandomInRange(rate)
		self._EmitProgress = math.clamp(self._EmitProgress + deltaTime, 0, self._NextEmit)
		self._LastRate = rate
	else
		self._EmitProgress += deltaTime
	end
	
	while ((timeIsPositive and self._EmitProgress > self._NextEmit) or (not timeIsPositive and self._EmitProgress < 0))
		and State.ParticleCount < State.MaxParticles
	do
		local step = if timeIsPositive then self._EmitProgress - self._NextEmit else self._EmitProgress
		self:Emit(1, cframe, nil, step)
		self._EmitProgress -= if timeIsPositive then self._NextEmit else -self._NextEmit
		self._NextEmit = 1 / RandomInRange(rate)
	end
end

--[=[
	Destroys all particles that originate from this emitter.
]=]
function Emitter.Clear(self: Types.Emitter): ()
	for _, particle in self._Particles do
		particle:Destroy()
	end
end

--[=[
	Returns a random CFrame offset for particle emission based on the emitter's shape properties.
]=]
function Emitter.GetEmissionOffset(self: Types.Emitter, size: Vector3?): CFrame
	local normalId = self.EmissionDirection or Enum.NormalId.Top
	local adornee = self.Adornee
	
	size = size or self.EmitterSize or (adornee and GetSize(adornee)) or Vector3.zero
	
	-- Convert to local axes based on EmissionDirection
	
	if normalId == Enum.NormalId.Left or normalId == Enum.NormalId.Right then
		size = Vector3.new(size.Y, size.X, size.Z)
	elseif normalId == Enum.NormalId.Front or normalId == Enum.NormalId.Back then
		size = Vector3.new(size.X, size.Z, size.Y)
	end
	
	local halfSize = size / 2
	local shape = self.Shape or Enum.PartType.Block
	local style = self.ShapeStyle or Enum.ParticleEmitterShapeStyle.Volume
	local isVolume = style == Enum.ParticleEmitterShapeStyle.Volume
	local partial = self.ShapePartial or 1
	local inOut = self.ShapeInOut or Enum.ParticleEmitterShapeInOut.Outward
	local offset
	
	if shape == Enum.ParticleEmitterShape.Box then
		local minSize = Vector3.zero
		
		if partial < 1 then
			local factor = 1 - partial
			minSize = halfSize * factor
			
			local surfaces
			
			if isVolume then
				surfaces = {
					(size.Z * size.Y) ^ factor,
					(size.X * size.Z) ^ factor,
					(size.X * size.Y) ^ factor
				}
			else
				surfaces = {size.X, 0, size.Z}
			end
			
			local totalWeight = surfaces[1] + surfaces[2] + surfaces[3]
			local randomWeight = random:NextNumber(0, totalWeight)
			local unit: Vector3
			
			for i, weight in surfaces do
				if randomWeight <= weight then
					unit = UNIT_VECTORS[i]
					break
				else
					randomWeight -= weight
				end
			end
			
			minSize = Vector3.new(
				if unit.X == 0 then 0 else minSize.X,
				if unit.Y == 0 then 0 else minSize.Y,
				if unit.Z == 0 then 0 else minSize.Z
			)
		end
		
		offset = CFrame.new(
			random:NextNumber(minSize.X, halfSize.X) * ((random:NextInteger(0, 1) * 2) - 1),
			if isVolume then random:NextNumber(minSize.Y, halfSize.Y) * ((random:NextInteger(0, 1) * 2) - 1) else halfSize.Y,
			random:NextNumber(minSize.Z, halfSize.Z) * ((random:NextInteger(0, 1) * 2) - 1)
		)
	elseif shape == Enum.ParticleEmitterShape.Cylinder then
		local exp = 3 + (1 - 3) * partial
		local depth = random:NextNumber() ^ exp
		local radius = 1 + (partial - 1) * depth
		
		if isVolume then
			radius *= math.sqrt(random:NextNumber())
		end
		
		local angle = random:NextNumber(0, 2 * math.pi)
		local position = Vector3.new(
			size.X * (depth - 0.5),
			math.cos(angle) * radius * halfSize.Y,
			math.sin(angle) * radius * halfSize.Z
		)
		
		offset = CFrame.lookAlong(position, position * YZ_AXIS) * BASE_EMISSION_ANGLE
	elseif shape == Enum.ParticleEmitterShape.Disc then
		local angle = random:NextNumber(0, 2 * math.pi)
		local alpha = math.sqrt(random:NextNumber(1 - math.sqrt(partial), 1))
		local depth = if isVolume then random:NextNumber(-halfSize.Y, halfSize.Y) else halfSize.Y
		
		local position = Vector3.new(
			alpha * math.cos(angle) * halfSize.X,
			depth,
			alpha * math.sin(angle) * halfSize.Z
		)
		
		offset = CFrame.lookAlong(position, alpha * Vector3.new(1, 0, 1))
	elseif shape == Enum.ParticleEmitterShape.Sphere then
		local spread = math.rad(180 * partial)
		local z = 1 - random:NextNumber() * (1 - math.cos(spread))
		local radius = math.sqrt(1 - z * z)
		local theta = 2 * math.pi * random:NextNumber()
		local unit = Vector3.new(radius * math.cos(theta), z, radius * math.sin(theta))
		local alpha = if isVolume then random:NextNumber() ^ (1 / 3) else 1
		
		offset = CFrame.lookAlong(unit * halfSize * alpha, unit) * BASE_EMISSION_ANGLE
	elseif typeof(shape) == "function" then
		offset = shape(size, style, partial)
		assert(offset, "[Prisma]: Custom shape functions must return a CFrame offset!")
	else
		offset = CFrame.new()
	end
	
	if inOut == Enum.ParticleEmitterShapeInOut.Inward 
		or inOut == Enum.ParticleEmitterShapeInOut.InAndOut and random:NextInteger(0, 1) == 1
	then
		offset *= IN_ANGLE
	end
	
	return CFrame.fromRotationBetweenVectors(Y_AXIS, Vector3.FromNormalId(normalId)):ToWorldSpace(offset)
end

--[=[
	Returns an array containing every particle originating from the emitter.
]=]
function Emitter:GetParticles(): {Types.Particle}
	return self._Particles
end

--[=[
	Runs a callback function for all particles which originate from this emitter and intersect the given bounding box.
]=]
function Emitter.ForEachParticleInBounds(self: Types.Emitter, cframe: CFrame, size: Vector3, callback: (Types.Particle) -> ()): ()
	for _, particle in self._Particles do
		local class = particle._Class
		
		if class == "Attachment" and Geometry.BoxSphereIntersection(cframe, size, particle.Position, particle._Radius)
			or class ~= "Attachment" and Geometry.BoxIntersection(cframe, size, particle.CFrame, particle._VectorSize)
		then
			callback(particle)
		end
	end
end

--[=[
	Runs a callback function for all particles which originate from this emitter and intersect the given bounding sphere.
]=]
function Emitter.ForEachParticleInRadius(self: Types.Emitter, position: Vector3, radius: number, callback: (Types.Particle) -> ()): ()
	for _, particle in self._Particles do
		local class = particle._Class
		
		if class == "Attachment" and Geometry.SphereIntersection(position, radius, particle.Position, particle._Radius)
			or class ~= "Attachment" and Geometry.BoxSphereIntersection(particle.CFrame, particle._VectorSize, position, radius)
		then
			callback(particle)
		end
	end
end

--[=[
	Updates the location of the Folder where new particles are parented to. Setting to nil will prevent particle emission.
]=]
function Emitter.SetDirectory(self: Types.Emitter, directory: Instance?): ()
	if self._Cache then
		self._Cache:Release()
		self._Cache = nil
	end

	if self._Container then
		self._Container:Release()
		self._Container = nil
	end
	
	self.Directory = directory
	
	if directory then
		local container = Container.new(directory)
		self._Container = container

		if self.CacheEnabled then
			self._Cache = Cache.new(self.Template, container.Folder)
		end
	end
end

--[=[
	Updates the instance that new particles are cloned from.
]=]
function Emitter.SetTemplate(self: Types.Emitter, template: BasePart | Model | Attachment?): ()
	template = template or Particle.Template
	self.Template = template
	self:SetDirectory(self.Directory)
end

--[=[
	Adds a new force object to the emitter, which accelerates particles towards or away from a target location.
	Note that emitter forces apply to both existing and future particles.
]=]
function Emitter.AddForce(self: Types.Emitter, config: Types.ForceConfig): Types.Force
	local force = Force.new(config)
	table.insert(self._Forces, force)
	return force
end

--[=[
	Removes a force from the emitter, causing it to no longer affect particles.
]=]
function Emitter.RemoveForce(self: Types.Emitter, force: Types.Force): ()
	local index = table.find(self._Forces, force)
	
	if index then
		table.remove(self._Forces, index)
	end
end

--[=[
	Destroys the emitter and all particles originating from it.
]=]
function Emitter.Destroy(self: Types.Emitter): ()
	self:Clear()
	
	for _, connection in self._Connections do
		connection:Disconnect()
	end
	
	if self._Cache then
		self._Cache:Release()
	end
	
	if self._Container then
		self._Container:Release()
	end
	
	State.Emitters[self.Id] = nil
end

Emitter.DefaultProperties = EMITTER_DEFAULTS

return Emitter
