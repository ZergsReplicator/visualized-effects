-- Prisma v1.0.4 | A general-use 3D particle emitter library
-- (TODO: thread link)
-- @spectrawiz

--!strict

const RunService = game:GetService("RunService")

const State = require("@self/State")
const Types = require("@self/Types")
const Emitter = require("@self/Classes/Emitter")
const Binder = require("@self/Utility/Binder")
const Frustum = require("@self/Utility/Frustum")
const Geometry = require("@self/Utility/Geometry")

local autoUpdateConnection: RBXScriptConnection?

const Prisma = {}

--[=[
	Returns a new Emitter, which automatically emits particles over time.
]=]
function Prisma.newEmitter(config: Types.EmitterConfig?): Types.Emitter
	return Emitter.new(config or {} :: Types.EmitterConfig)
end

--[=[
	Creates a new instance with attributes and the CollectionService tag "PrismaEmitter". 
	Similarly to a 2D ParticleEmitter, this instance will automatically emit particles while parented to a BasePart or Attachment which is a descendant of workspace.
	
	By default, some optional performance-related attributes are omitted for simplicity; Pass true to include them.
]=]
function Prisma.newInstance(fullAttributes: boolean?): Folder
	local config = Binder.Template:Clone()
	
	if fullAttributes ~= true then
		config:SetAttribute("EmissionCullingEnabled", nil)
		config:SetAttribute("AdaptiveEmissionEnabled", nil)
		config:SetAttribute("MaxEmissionDistance", nil)
		config:SetAttribute("ParticleCullingEnabled", nil)
		config:SetAttribute("AdaptiveFramerateEnabled", nil)
		config:SetAttribute("CacheEnabled", nil)
	end
	
	return config
end

--[=[
	Emits particles at the specified area without creating a new emitter.
	This is useful in cases where one would otherwise create and immediately destroy an emitter, such as one-off visual effects.
]=]
function Prisma.Emit(config: Types.EmitterConfig, cframe: CFrame?, size: Vector3?): {Types.Particle}
	return Emitter.Emit(config :: Types.Emitter, 1, cframe, size)
end

--[=[
	Returns an array containing every emitter.
]=]
function Prisma:GetEmitters(): {Types.Emitter}
	local emitters = {}
	
	for emitter in self:IterEmitters() do
		table.insert(emitters, emitter)
	end
	
	return emitters
end

--[=[
	Returns an iterator function for all emitters. Safe to break out of early. Faster alternative to GetEmitters when a table isn't needed.
]=]
function Prisma:IterEmitters(): () -> Types.Emitter?
	local lastKey: number?
	
	return function()
		local key, emitter = next(State.Emitters, lastKey)
		
		lastKey = key
		return emitter
	end
end

--[=[
	Returns the Emitter object associated with the given instance, if it exists.
	(Valid instances have the tag "PrismaEmitter")
]=]
function Prisma:GetEmitterFromInstance(instance: Instance): Types.Emitter?
	return State.TaggedInstances[instance]
end

--[=[
	Returns an array containing every particle.
]=]
function Prisma:GetParticles(): {Types.Particle}
	local particles = {}
	
	for particle in self:IterParticles() do
		table.insert(particles, particle)
	end
	
	return particles
end

--[=[
	Returns an iterator function for all particles. Safe to break out of early. Faster alternative to GetParticles when a table isn't needed.
]=]
function Prisma:IterParticles(): () -> Types.Particle?
	local lastKey: number?
	
	return function()
		local key, particle = next(State.Particles, lastKey)
		
		lastKey = key
		return particle
	end
end

--[=[
	Runs a callback function for all particles which intersect the given bounding box.
]=]
function Prisma:ForEachParticleInBounds(cframe: CFrame, size: Vector3, callback: (Types.Particle) -> ()): ()
	local pos, right, up, look = cframe.Position, cframe.RightVector, cframe.UpVector, cframe.LookVector
	local halfSize = size / 2
	
	local e = vector.abs(right :: any) * halfSize.X +
		vector.abs(up :: any) * halfSize.Y +
		vector.abs(look :: any) * halfSize.Z :: any
	
	local min, max = pos - e, pos + e
	
	State.ParticleOctree:ForEachNodeInBounds(min, max, function(node)
		local particle: Types.Particle = node.Object
		local class = particle._Class
		
		if class == "Attachment" and Geometry.BoxSphereIntersection(cframe, size, particle.Position, particle._Radius)
			or class ~= "Attachment" and Geometry.BoxIntersection(cframe, size, particle.CFrame, particle._VectorSize)
		then
			callback(particle)
		end
	end)
end

--[=[
	Runs a callback function for all particles which intersect the given bounding sphere.
]=]
function Prisma:ForEachParticleInRadius(position: Vector3, radius: number, callback: (Types.Particle) -> ()): ()
	State.ParticleOctree:ForEachNodeInRadius(position, radius, function(node)
		local particle: Types.Particle = node.Object
		local class = particle._Class
		
		if class == "Attachment" and Geometry.SphereIntersection(position, radius, particle.Position, particle._Radius)
			or class ~= "Attachment" and Geometry.BoxSphereIntersection(particle.CFrame, particle._VectorSize, position, radius)
		then
			callback(particle)
		end
	end)
end

--[=[
	Enables or disables the automatic simulation of emitters and particles.
	If disabled, Update() will need to be called manually to advance the simulation.
]=]
function Prisma:SetAutoUpdateEnabled(enabled: boolean): ()
	State.AutoUpdateEnabled = enabled
	
	if enabled then
		if not autoUpdateConnection then
			autoUpdateConnection = RunService.PostSimulation:Connect(function(deltaTime)
				self:Update(deltaTime)
			end)
		end
	elseif autoUpdateConnection then
		autoUpdateConnection:Disconnect()
		autoUpdateConnection = nil
	end
end

--[=[
	Sets the maximum number of particles that can exist at one time.
	
	If this limit is reached, emitters will no longer automatically emit particles.
	Particles created by Prisma.Emit() or Emitter:Emit() will replace existing particles in undefined order.
]=]
function Prisma:SetMaxParticles(maxParticles: number): ()
	State.MaxParticles = maxParticles
	
	local diff = math.max(State.ParticleCount - maxParticles, 0)
	
	for _, particle in State.Particles do
		if diff < 1 then return end
		
		particle:Destroy()
		diff -= 1
	end
end

--[=[
	Advances the simulation of all emitters and particles by the specified time, in seconds.
	Prisma automatically runs this method each frame unless disabled via SetAutoUpdateEnabled(false).
]=]
function Prisma:Update(deltaTime: number): ()
	debug.profilebegin("Prisma")
	debug.profilebegin("Particles")
	
	local frustum = Frustum.fromCurrentCamera()
	
	for particle in self:IterParticles() do
		particle:Update(deltaTime)
		
		if not particle._isDestroyed 
			and particle._VisualUpdateScheduled 
			and (particle.ParticleCullingEnabled or particle._isInViewportFrame) 
		then
			particle:VisualUpdate()
		end
	end
	
	State.ParticleOctree:ForEachNodeInFrustum(frustum, function(node)
		local particle: Types.Particle = node.Object
		
		if particle._VisualUpdateScheduled then
			particle:VisualUpdate()
		end
	end)
	
	debug.profileend()
	debug.profilebegin("Emitters")
	
	for emitter in self:IterEmitters() do
		emitter:Update(deltaTime)
	end
	
	debug.profileend()
	debug.profileend()
end

Prisma.ParticleAdded = State.ParticleAdded
Prisma.ParticleRemoved = State.ParticleRemoved

if RunService:IsRunning() then
	if RunService:IsServer() and not RunService:IsRunMode() then
		warn("[Prisma]: Module was required on the server and may not function correctly! It should be used on the client only.")
	end
	
	Prisma.SetAutoUpdateEnabled(Prisma :: any, State.AutoUpdateEnabled)
end

return Prisma
