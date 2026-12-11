--!native
--!strict
--!optimize 2

const State = require("../State")
const Types = require("../Types")
const Force = require("../Classes/Force")
const Container = require("../Utility/Container")
const Cache = require("../Utility/Cache")
const Signal = require("../Utility/Signal")
const Utils = require("../Utility/Utils")

const GetCameraPosition = Utils.GetCameraPosition
const GetCFrame = Utils.GetCFrame
const GetPosition = Utils.GetPosition
const GetSizeVectorAt = Utils.GetSizeVectorAt
const GetScaleAt = Utils.GetScaleAt
const ConvertNumberSequence = Utils.ConvertNumberSequence
const PointOnNumberSequence = Utils.PointOnNumberSequence
const PointOnColorSequence = Utils.PointOnColorSequence
const RandomInRange = Utils.RandomInRange

const FAR_CFRAME = CFrame.new(2^24, 2^24, 2^24)
const MIN_FPS = 10
const MIN_FPS_DISTANCE = 512

local particleTemplate = Instance.new("Part")
particleTemplate.Name = "ParticleTemplate"
particleTemplate.CastShadow = false
particleTemplate.Size = Vector3.one
particleTemplate.Anchored = true
particleTemplate.CanCollide = false
particleTemplate.CanTouch = false
particleTemplate.CanQuery = false
particleTemplate.AudioCanCollide = false

local defaultParams = RaycastParams.new()
defaultParams.IgnoreWater = true
defaultParams.RespectCanCollide = true

local random = Random.new()

local bulkUpdateThread: thread?
local updates: {[Instance]: CFrame} = {}
local parts: {Instance} = {}
local cframes: {CFrame} = {}

local function BulkUpdate(): ()
	bulkUpdateThread = nil
	
	for part, cframe in updates do
		table.insert(parts, part)
		table.insert(cframes, cframe)
	end
	
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	table.clear(updates)
	table.clear(parts)
	table.clear(cframes)
end

const Particle = {}
Particle.__index = Particle

--[=[ 
	Returns a new Particle.
]=]
function Particle.new(cframe: CFrame, config: Types.EmitterConfig): Types.Particle
	config = config or {} :: Types.EmitterConfig
	
	local template = config.Template or particleTemplate
	local class
	
	if template:IsA("BasePart") then
		class = "BasePart"
	elseif template:IsA("Model") then
		class = "Model"
		assert(template.PrimaryPart, "[Prisma]: Model Particles must have a PrimaryPart set!")
	elseif template:IsA("Attachment") then
		class = "Attachment"
	else
		template = particleTemplate
		class = "BasePart"
	end
	
	-- Randomize properties
	
	local size = config.Size
	
	if typeof(size) == "NumberSequence" then
		size = ConvertNumberSequence(size)
	elseif typeof(size) == "table" then
		size = {
			ConvertNumberSequence(size[1]),
			ConvertNumberSequence(size[2]),
			ConvertNumberSequence(size[3])
		}
	end
	
	local reflectance = config.Reflectance
	
	if typeof(reflectance) == "NumberSequence" then
		reflectance = ConvertNumberSequence(reflectance)
	end
	
	local transparency = config.Transparency
	
	if typeof(transparency) == "NumberSequence" then
		transparency = ConvertNumberSequence(transparency)
	end
	
	local rotation = config.Rotation or Vector3.zero
	
	if typeof(rotation) == "table" then
		rotation = Vector3.new(
			RandomInRange(rotation[1]),
			RandomInRange(rotation[2]),
			RandomInRange(rotation[3])
		)
	end
	
	local rotSpeed = config.RotSpeed or Vector3.zero
	
	if typeof(rotSpeed) == "table" then
		rotSpeed = Vector3.new(
			RandomInRange(rotSpeed[1]),
			RandomInRange(rotSpeed[2]),
			RandomInRange(rotSpeed[3])
		)
	end
	
	-- Initial CFrame and Velocity
	
	local spreadAngle = config.SpreadAngle or Vector2.zero
	
	if spreadAngle ~= Vector2.zero then
		cframe *= CFrame.Angles(
			math.rad(random:NextNumber(-spreadAngle.Y, spreadAngle.Y)),
			0,
			math.rad(random:NextNumber(-spreadAngle.X, spreadAngle.X))
		)
	end
	
	local speed = if config.Speed then RandomInRange(config.Speed) else 1
	local velocity = cframe.UpVector * speed
	
	local faceVelocity = config.FaceVelocity == true
	local lookAt = config.LookAt
	local lookPos = lookAt and GetPosition(lookAt)
	local lookAngle = config.LookAngle or CFrame.new()
	
	if faceVelocity then
		cframe = CFrame.lookAlong(cframe.Position, velocity) * lookAngle
	elseif lookPos then
		cframe = CFrame.lookAt(cframe.Position, lookPos) * lookAngle
	else
		cframe *= CFrame.fromEulerAnglesXYZ(math.rad((rotation :: Vector3).X), math.rad((rotation :: Vector3).Y), math.rad((rotation :: Vector3).Z))
	end
	
	local adornee = config.Adornee
	local adorneePart
	
	if adornee then
		adorneePart = if adornee:IsA("BasePart") then adornee 
			elseif (adornee:IsA("Attachment") or adornee:IsA("Bone")) then adornee:FindFirstAncestorWhichIsA("BasePart") :: BasePart
			else nil
		
		local velocityInheritance = config.VelocityInheritance or 0
		
		if adorneePart and velocityInheritance ~= 0 then
			velocity += adorneePart.AssemblyLinearVelocity * velocityInheritance
		end
	end
	
	-- Collision parameters
	
	local params = config.CollisionParams
	local newParams
	
	if params then
		newParams = RaycastParams.new()
		newParams.IncludeInstances = params.IncludeInstances
		newParams.ExcludeInstances = params.ExcludeInstances
		newParams.IgnoreWater = params.IgnoreWater ~= false
		newParams.CollisionGroup = params.CollisionGroup or "Default"
		newParams.RespectCanCollide = params.RespectCanCollide ~= false
		newParams.FilterDescendantsInstances = params.FilterDescendantsInstances
		newParams.FilterType = params.FilterType
	end
	
	-- Folder, Cache, Instance
	
	local directory = config.Directory or workspace
	local container = Container.new(directory)
	local cache, instance
	
	if config.CacheEnabled ~= false then
		cache = Cache.new(template, container.Folder)
		instance = cache:GetInstance() :: any
	else
		instance = template:Clone()
		instance.Parent = container.Folder
	end
	
	local color0 = config.Color and PointOnColorSequence(config.Color, 0)
	local reflectance0 = reflectance and PointOnNumberSequence(reflectance, 0)
	local transparency0 = transparency and PointOnNumberSequence(transparency, 0)
	local vectorSize, radius
	local baseExtents, scale, originalProperties
	local primaryPart, bone
	
	if class == "BasePart" then
		vectorSize = size and GetSizeVectorAt(size, 0) or template.Size
		radius = (vectorSize / 2).Magnitude
		bone = instance:FindFirstChildOfClass("Bone")
		
		instance.Anchored = true
		instance.CanCollide = false
		instance.CanTouch = false
		instance.CanQuery = false
		instance.AudioCanCollide = false
		instance.CastShadow = false
		instance.Color = color0 or template.Color
		instance.Reflectance = reflectance0 or template.Reflectance
		instance.Transparency = transparency0 or template.Transparency
		instance.Size = vectorSize
	elseif class == "Model" then
		scale = math.max(size and GetScaleAt(size, 0) or (template :: Model):GetScale(), 0.01)
		instance:ScaleTo(scale)
		vectorSize = instance:GetExtentsSize()
		radius = (vectorSize / 2).Magnitude
		baseExtents = vectorSize / scale
		
		primaryPart = instance.PrimaryPart
		bone = primaryPart:FindFirstChildOfClass("Bone")
		local hasJoints = #primaryPart:GetJoints() > 0
		
		if cache then
			originalProperties = {}
		end
		
		for _, part: BasePart in instance:QueryDescendants("BasePart") do
			local baseColor = part.Color
			local baseReflectance = part.Reflectance
			local baseTransparency = part.Transparency
			
			part.Anchored = part == primaryPart or not hasJoints
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			part.AudioCanCollide = false
			part.CastShadow = false
			
			if bone and part == primaryPart then continue end
			
			part.Color = color0 or baseColor
			part.Reflectance = reflectance0 or baseReflectance
			part.Transparency = transparency0 or baseTransparency
			
			if originalProperties then
				originalProperties[part] = {
					Color = baseColor,
					Reflectance = baseReflectance,
					Transparency = baseTransparency
				}
			end
		end
	else
		radius = size and GetScaleAt(size, 0) or 0
		vectorSize = Vector3.one * radius * 2
	end
	
	-- Object
	
	local self = setmetatable({
		Instance = instance,
		Color = config.Color,
		Size = size,
		Reflectance = reflectance,
		Transparency = transparency,
		
		Adornee = adornee,
		Lifetime = config.Lifetime and RandomInRange(config.Lifetime) or 1,
		
		CFrame = cframe,
		Position = cframe.Position,
		Velocity = velocity,
		RotSpeed = rotSpeed,
		
		Acceleration = config.Acceleration or Vector3.zero,
		FaceVelocity = faceVelocity,
		LookAt = lookAt,
		LookAngle = lookAngle,
		LookStrength = config.LookStrength or 1,
		
		Drag = config.Drag or 0,
		RotDrag = config.RotDrag or 0,
		LockedToPart = config.LockedToPart == true,
		IgnoreAdorneeRotation = config.IgnoreAdorneeRotation == true,
		TimeScale = 1,
		WindAffectsDrag = config.WindAffectsDrag == true,
		GravityInfluence = config.GravityInfluence or 0,
		
		CollisionsEnabled = config.CollisionsEnabled == true,
		Elasticity = config.Elasticity or 1,
		Friction = config.Friction or 0,
		CollisionParams = newParams,
		
		OnTransform = config.OnTransform,
		OnUpdate = config.OnUpdate,
		OnVisualUpdate = config.OnVisualUpdate,
		Collided = Signal.new(),
		Destroyed = Signal.new(),
		
		Framerate = config.Framerate or 240,
		AdaptiveFramerateEnabled = config.AdaptiveFramerateEnabled ~= false,
		ParticleCullingEnabled = config.ParticleCullingEnabled ~= false,
		
		Id = State.NextParticleId,
		CreationTime = os.clock(),
		ElapsedTime = 0,
		
		_Class = class,
		_PrimaryPart = primaryPart,
		_Bone = bone,
		_Container = container,
		_Cache = cache,
		_Forces = {},
		_Node = nil,
		_isInViewportFrame = instance:FindFirstAncestorWhichIsA("ViewportFrame") ~= nil,
		_OriginalProperties = originalProperties,
		
		_LastElapsedTime = 0,
		_LastCFrame = nil,
		_LastAdorneeCFrame = adorneePart and adorneePart.CFrame,
		_LastSize = class == "BasePart" and vectorSize or scale,
		_LastColor = color0,
		_LastReflectance = reflectance0,
		_LastTransparency = transparency0,
		_LastCollisionRadius = nil,
		
		_NextUpdate = 0,
		_VectorSize = vectorSize,
		_Radius = radius,
		_BaseExtents = baseExtents,
		_Scale = scale,
		_VisualUpdateScheduled = false,
		_isDestroyed = false
	}, Particle) :: Types.Particle
	
	if bone then
		if primaryPart then
			instance:PivotTo(cframe)
		end
		
		bone.WorldCFrame = CFrame.new()
	end
	
	self:MoveTo(cframe)
	
	for _, trail: Trail in instance:QueryDescendants("Trail") do
		trail:Clear()
	end
	
	if not self._isInViewportFrame then
		self._Node = State.ParticleOctree:AddNode(self, cframe, vectorSize)
	end
	
	for _, particle in State.Particles do
		if State.ParticleCount < State.MaxParticles then break end

		particle:Destroy()
	end
	
	State.Particles[self.Id] = self
	State.NextParticleId += 1
	State.ParticleCount += 1
	State.ParticleAdded:Fire(self)
	return self
end

--[=[
	Moves the particle and its instance to the given CFrame.
	This update is deferred and batched for performance, but will occur even if the particle is culled.
]=]
function Particle.MoveTo(self: Types.Particle, cframe: CFrame): ()
	if self._LastCFrame == cframe then return end
	
	local appliedCFrame = self.OnTransform and self:OnTransform(cframe) or cframe
	local instance = self.Instance
	
	if self._Bone then
		self._Bone.Transform = appliedCFrame
	elseif self._Class == "Attachment" then
		instance.CFrame = appliedCFrame
	else
		updates[self._PrimaryPart or instance] = appliedCFrame
		
		if not bulkUpdateThread then
			bulkUpdateThread = task.defer(BulkUpdate)
		end
	end
	
	self._LastCFrame = cframe
	self.CFrame = cframe
	self.Position = cframe.Position
	
	if self._Node then
		State.ParticleOctree:UpdateNode(self._Node, cframe, self._VectorSize)
	end
end

--[=[
	Advances the particle's simulation by the specified time, in seconds.
]=]
function Particle.Update(self: Types.Particle, deltaTime: number, _ignoreTimeScale: boolean?): ()
	assert(not self._isDestroyed, "[Prisma]: Cannot update destroyed particle!")
	
	local emitter = self.Emitter
	
	if not _ignoreTimeScale then
		deltaTime *= (emitter and emitter.TimeScale or 1) * self.TimeScale
	end
	
	if deltaTime == 0 then return end
	
	self.ElapsedTime += deltaTime
	
	local elapsed = self.ElapsedTime
	local now = os.clock()
	
	if elapsed > self.Lifetime or elapsed < 0 then
		self:Destroy()
		return
	elseif now < self._NextUpdate then
		return
	end
	
	local alpha = elapsed / self.Lifetime
	local step = elapsed - self._LastElapsedTime
	
	self._LastElapsedTime = elapsed
	
	-- CFrame & Velocity
	
	local cframe = self.CFrame
	local storedCFrame = cframe
	local velocity = self.Velocity
	local acceleration = self.Acceleration
	local lockedToPart = self.LockedToPart
	local ignoreAdorneeRotation = self.IgnoreAdorneeRotation
	
	if lockedToPart then
		local adornee = self.Adornee
		local adorneeCFrame = adornee and GetCFrame(adornee)
		local lastAdorneeCFrame = self._LastAdorneeCFrame
		
		if adorneeCFrame and lastAdorneeCFrame then
			if ignoreAdorneeRotation then
				cframe += adorneeCFrame.Position - lastAdorneeCFrame.Position
			else
				local cframeOffset = lastAdorneeCFrame:ToObjectSpace(cframe)
				cframe += (adorneeCFrame * cframeOffset).Position - cframe.Position
				
				local angle = (adorneeCFrame * lastAdorneeCFrame:Inverse()).Rotation
				velocity = angle * velocity
				
				if acceleration ~= Vector3.zero then
					acceleration = adorneeCFrame:VectorToWorldSpace(acceleration)
				end
			end
		end
		
		self._LastAdorneeCFrame = adorneeCFrame
	end
	
	local gravityInfluence = self.GravityInfluence
	
	if gravityInfluence ~= 0 then
		acceleration += Vector3.new(0, -workspace.Gravity * gravityInfluence, 0)
	end
	
	for _, force in self._Forces do
		velocity, acceleration = force:ApplyAt(cframe.Position, velocity, acceleration, step, alpha)
	end
	
	if emitter then
		for _, force in emitter._Forces do
			velocity, acceleration = force:ApplyAt(cframe.Position, velocity, acceleration, step, alpha)
		end
	end
	
	local drag = self.Drag
	
	if drag ~= 0 then
		local dragVector = if self.WindAffectsDrag then workspace.GlobalWind else Vector3.zero
		
		local stepCount = math.min(math.ceil(math.abs(step) * 60), 60)
		local stepDelta = step / stepCount
		local stepAlpha = 1 - 2 ^ (-drag * stepDelta)
		
		-- Iterative step due to lack of a closed-form drag solution
		-- Steps up to 60 times, distributed evenly across the total step time
		
		for _ = 1, stepCount do
			cframe += velocity * stepDelta + acceleration * (0.5 * stepDelta ^ 2)
			-- velocity = (velocity + acceleration * stepDelta) * 2 ^ (-drag * stepDelta)
			velocity = (velocity + acceleration * stepDelta):Lerp(dragVector, stepAlpha)
		end
	elseif acceleration ~= Vector3.zero then
		cframe += velocity * step + acceleration * (0.5 * step ^ 2)
		velocity += acceleration * step
	else
		cframe += velocity * step
	end
	
	-- Collisions
	
	local class = self._Class
	local size = self.Size
	size = size and (class == "BasePart" and GetSizeVectorAt(size, alpha) or GetScaleAt(size, alpha))
	local vectorSize, radius = self._VectorSize, self._Radius
	
	if self.CollisionsEnabled then
		local params = self.CollisionParams or defaultParams
		
		local diff = cframe.Position - storedCFrame.Position
		local direction = diff.Unit
		local length = math.min(diff.Magnitude, 10240)
		local collisionRadius
		
		if class == "Attachment" then
			collisionRadius = math.min(size :: number or radius, 1024)
		else
			local nextSize = size :: Vector3 or vectorSize
			collisionRadius = math.min(math.max(nextSize.X, nextSize.Y, nextSize.Z) / 2, 1024)
		end
		
		local ratio = (collisionRadius / (self._LastCollisionRadius or collisionRadius)) - 1
		params.SizeGradient = ratio
		
		while length > 0 do
			local rayLength = math.min(length, 1024)
			local result = workspace:Spherecast(storedCFrame.Position, collisionRadius, direction * rayLength, params)
			
			if result then
				local distance = result.Distance
				local normal = result.Normal
				local friction = math.max(self.Friction, 0)
				local elasticity = math.max(self.Elasticity, 0)
				
				local dot = normal * velocity:Dot(normal)
				local frictionVector = (velocity - dot) * friction * step
				
				velocity -= (dot + frictionVector) * (1 + elasticity)
				storedCFrame += direction * distance + normal * (0.01 + ratio)
				
				direction = velocity.Unit
				length -= distance
				
				self.Collided:Fire(result)
			else
				storedCFrame += direction * rayLength
				length -= rayLength
			end
		end
		
		cframe = storedCFrame
		self._LastCollisionRadius = collisionRadius
	end
	
	-- Rotation
	
	local lookPos = self.LookAt and GetPosition(self.LookAt)
	
	if self.FaceVelocity then
		cframe = CFrame.lookAlong(cframe.Position, velocity) * self.LookAngle
	elseif lookPos then
		local lookCFrame = CFrame.lookAt(cframe.Position, lookPos) * self.LookAngle
		cframe = cframe:Lerp(lookCFrame, math.clamp(self.LookStrength * math.abs(step), 0, 1))
	elseif self.RotSpeed ~= Vector3.zero then
		local rotDrag = self.RotDrag
		
		if rotDrag ~= 0 then
			self.RotSpeed *= 2 ^ (-rotDrag * step)
		end
		
		local rotDelta = self.RotSpeed * step
		cframe *= CFrame.fromOrientation(math.rad(rotDelta.X), math.rad(rotDelta.Y), math.rad(rotDelta.Z))
	end
	
	-- Events
	
	if self.OnUpdate then
		local newCFrame, newVelocity, newSize = self:OnUpdate(cframe, velocity, size)
		cframe = newCFrame or cframe
		velocity = newVelocity or velocity
		size = newSize or size
	end
	
	self.CFrame = cframe
	self.Position = cframe.Position
	self.Velocity = velocity
	
	-- Size
	
	if size then
		if class == "BasePart" then
			vectorSize = GetSizeVectorAt(size, alpha)
			radius = (vectorSize / 2).Magnitude
		else
			local scale = GetScaleAt(size, alpha)

			if class == "Model" then
				self._Scale = scale
				vectorSize = self._BaseExtents :: Vector3 * scale
				radius = (vectorSize / 2).Magnitude
			elseif class == "Attachment" then
				radius = scale
				vectorSize = Vector3.one * radius * 2
			end
		end
		
		self._VectorSize = vectorSize
		self._Radius = radius
	end
	
	-- Schedule updates
	
	local cameraPos = self.AdaptiveFramerateEnabled and not self._isInViewportFrame and GetCameraPosition()
	local min, max = 1 / MIN_FPS, 1 / self.Framerate
	
	if cameraPos and max < min then
		local distance = (cameraPos - cframe.Position).Magnitude
		local scale = math.max(1, math.sqrt(radius * 2 + math.sqrt(velocity.Magnitude)))
		local alpha = distance / scale / MIN_FPS_DISTANCE
		self._NextUpdate = now + math.clamp(min * alpha, max, min)
	else
		self._NextUpdate = now + max
	end
	
	if self._Node then
		State.ParticleOctree:UpdateNode(self._Node, cframe, vectorSize)
	end
	
	self._VisualUpdateScheduled = true
end

--[=[
	Immediately applies visual properties such as Size and Color to the particle's Instance, even if it is currently culled.
]=]
function Particle.VisualUpdate(self: Types.Particle): ()
	assert(not self._isDestroyed, "[Prisma]: Cannot perform visual update on destroyed particle!")
	
	self._VisualUpdateScheduled = false
	
	-- Apply size and transform
	
	self:MoveTo(self.CFrame)
	
	local class = self._Class
	local instance = self.Instance :: any
	local vectorSize, scale = self._VectorSize, self._Scale
	
	if class == "BasePart" and self._LastSize ~= vectorSize then
		instance.Size = vectorSize
		self._LastSize = vectorSize
	elseif class == "Model" and self._LastSize ~= scale then
		instance:ScaleTo(scale)
		self._LastSize = scale :: number
	end
	
	-- Visual properties
	
	local alpha = self.ElapsedTime / self.Lifetime
	local color = self.Color and PointOnColorSequence(self.Color, alpha)
	local reflectance = self.Reflectance and PointOnNumberSequence(self.Reflectance, alpha)
	local transparency = self.Transparency and PointOnNumberSequence(self.Transparency, alpha)
	
	if self.OnVisualUpdate then
		local newColor, newReflectance, newTransparency = self:OnVisualUpdate(color, reflectance, transparency)
		color = newColor or color
		reflectance = newReflectance or reflectance
		transparency = newTransparency or transparency
	end
	
	local function SetVisualProperties(target: BasePart): ()
		if color and color ~= self._LastColor then
			target.Color = color
			self._LastColor = color
		end
		
		if reflectance and reflectance ~= self._LastReflectance then
			target.Reflectance = reflectance
			self._LastReflectance = reflectance
		end
		
		if transparency and transparency ~= self._LastTransparency then
			target.Transparency = transparency
			self._LastTransparency = transparency
		end
	end
	
	if class == "BasePart" then
		SetVisualProperties(instance)
	elseif class == "Model" then
		for part, _ in self._OriginalProperties do
			SetVisualProperties(part)
		end
	end
end

--[=[
	Adds a new force object to the particle, accelerating it towards or away from a target location.
]=]
function Particle.AddForce(self: Types.Particle, config: Types.ForceConfig): Types.Force
	local force = Force.new(config)
	table.insert(self._Forces, force)
	return force
end

--[=[
	Removes a force from the Particle.
]=]
function Particle.RemoveForce(self: Types.Particle, force: Types.Force): ()
	local index = table.find(self._Forces, force)
	
	if index then
		table.remove(self._Forces, index)
	end
end

--[=[
	Destroys the particle and fires removal events.
]=]
function Particle.Destroy(self: Types.Particle): ()
	if self._isDestroyed then return end
	
	local instance = self.Instance
	
	if self._Node then
		State.ParticleOctree:RemoveNode(self._Node)
		self._Node = nil
	end
	
	if self._Cache then
		self:MoveTo(FAR_CFRAME)
		self._Cache:ReturnInstance(instance)
		self._Cache:Release()
		
		for _, trail: Trail in instance:QueryDescendants("Trail") do
			trail:Clear()
		end
		
		if self._OriginalProperties then
			for part: any, properties in self._OriginalProperties do
				for property, value in properties do
					part[property] = value
				end
			end
		end
	else
		instance:Destroy()
	end
	
	self._Container:Release()
	
	State.Particles[self.Id] = nil
	State.ParticleCount -= 1
	
	local emitter = self.Emitter
	
	if emitter then
		local particles = emitter._Particles
		local n = #particles
		
		particles[table.find(particles, self) :: number] = particles[n]
		particles[n] = nil
		emitter.ParticleRemoved:Fire(self)
	end
	
	self._isDestroyed = true
	self.Destroyed:Fire()
	State.ParticleRemoved:Fire(self)
end

Particle.Template = particleTemplate

return Particle
