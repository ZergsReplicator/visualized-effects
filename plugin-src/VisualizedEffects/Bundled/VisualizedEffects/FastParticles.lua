--!strict
--[[
	FastParticles
	=============
	Our own lightweight particle system, built for phones. Raindrops, splashes,
	ripples, waterfall spray, mist, foam and fog all use it.

	Why it's fast:
	  • Every particle follows a formula (a straight line, an arc under gravity,
	    or a path that slows down with drag), so its position at any moment is
	    worked out directly. Nothing is simulated step by step.
	  • All particles are moved with ONE workspace:BulkMoveTo call per frame.
	  • Moving a part is the expensive bit, so particles the camera can't see
	    (behind it or far to the side) are not moved until they come into view.
	  • Fading and growing change a particle's look only a few times over its
	    life (Steps), not every frame, and never while it's off-screen.
	  • Slow things (fog) can update less often (Interval).
	  • Parts are pooled and reused; a finished particle is parked far below
	    the world. After warming up, no new parts are ever created.

	  local splashes = FastParticles.new(folder, template, 300)
	  splashes.Transparency = NumberSequence.new(0.2, 1)  -- fades out over its life
	  splashes.Scale = NumberSequence.new(1, 0.4)         -- shrinks over its life
	  splashes:emit(now, { Origin = p, Velocity = v, Gravity = 40, Life = 0.4, Spin = Vector3.new(0, 6, 3) })
	  splashes:update(now, camera.CFrame)                 -- every frame
]]

local PARK = CFrame.new(0, -100000, 0) -- where unused parts wait, far out of sight
local VIEW_CONE = 0.25 -- cosine of the half-angle of what counts as "in view" (about 75 degrees)
local SEE_ALWAYS = 10 -- particles this close to the camera are always moved
local TAU = 2 * math.pi

-- How one particle moves. Only Origin, Velocity and Life are required.
export type Spec = {
	Origin: Vector3,
	Velocity: Vector3,
	Life: number,
	Gravity: number?, -- downward pull, studs/s²
	Drag: number?, -- how quickly it slows down (per second); 0 = never
	FaceVelocity: boolean?, -- point along the way it moves (raindrops, streaks)
	Rotation: CFrame?, -- starting rotation (default: random, unless FaceVelocity)
	Spin: Vector3?, -- tumbling speed in radians per second, around X, Y and Z
	Size: Vector3?, -- this particle's size (default: the template's)
}

type Particle = {
	Part: BasePart,
	Mesh: SpecialMesh?,
	Born: number,
	Life: number,
	Origin: Vector3,
	Velocity: Vector3,
	Gravity: number,
	Drag: number,
	FaceVelocity: boolean,
	Rotation: CFrame,
	Spin: Vector3?,
	Size: Vector3,
	Step: number, -- which look step was last applied (-1 = none yet)
}

export type FastParticles = {
	Folder: Instance,
	Template: BasePart,
	Capacity: number,
	-- Look over a particle's life (time 0 = born, 1 = gone). nil = constant.
	Transparency: NumberSequence?,
	Scale: NumberSequence?, -- multiplies the particle's size
	Steps: number, -- how many times the look changes over a life
	Interval: number, -- seconds between moves (0 = every frame)
	LastUpdate: number,
	Active: { Particle },
	Free: { BasePart },
	Parts: { BasePart },
	CFrames: { CFrame },
	spawn: (self: FastParticles, now: number, origin: Vector3, velocity: Vector3, gravity: number, lifetime: number, faceVelocity: boolean) -> boolean,
	emit: (self: FastParticles, now: number, spec: Spec) -> boolean,
	update: (self: FastParticles, now: number, camera: CFrame?) -> (),
	setTemplate: (self: FastParticles, template: BasePart) -> (),
	setCapacity: (self: FastParticles, capacity: number) -> (),
	clear: (self: FastParticles) -> (),
	count: (self: FastParticles) -> number,
	destroy: (self: FastParticles) -> (),
}

local FastParticles = {}
FastParticles.__index = FastParticles

local random = Random.new()

function FastParticles.new(folder: Instance, template: BasePart, capacity: number): FastParticles
	return setmetatable({
		Folder = folder,
		Template = template,
		Capacity = capacity,
		Transparency = nil,
		Scale = nil,
		Steps = 6,
		Interval = 0,
		LastUpdate = -math.huge,
		Active = {},
		Free = {},
		Parts = {},
		CFrames = {},
	}, FastParticles) :: any
end

-- A value on a NumberSequence at time `t` (0..1).
local function sample(sequence: NumberSequence, t: number): number
	local keypoints = sequence.Keypoints
	for index = 1, #keypoints - 1 do
		local a, b = keypoints[index], keypoints[index + 1]
		if t <= b.Time then
			local span = b.Time - a.Time
			local alpha = if span > 0 then (t - a.Time) / span else 0
			return a.Value + (b.Value - a.Value) * alpha
		end
	end
	return keypoints[#keypoints].Value
end

-- Starts one particle. Returns false if the pool is full (the particle is skipped).
function FastParticles.emit(self: FastParticles, now: number, spec: Spec): boolean
	if #self.Active >= self.Capacity then
		return false
	end
	local part = table.remove(self.Free)
	if not part then
		part = self.Template:Clone()
		part.CFrame = PARK
		part.Parent = self.Folder
	end
	local thePart = part :: BasePart
	local size = spec.Size or self.Template.Size
	local mesh = thePart:FindFirstChildWhichIsA("SpecialMesh")
	if thePart.Size ~= size and not self.Scale then
		thePart.Size = size
		if mesh then
			mesh.Scale = size -- our meshes are 1 x 1 x 1, so their scale is their size
		end
	end

	local faceVelocity = spec.FaceVelocity == true
	local rotation = spec.Rotation
	if not rotation then
		rotation = if faceVelocity
			then CFrame.lookAlong(Vector3.zero, spec.Velocity)
			else CFrame.Angles(random:NextNumber() * TAU, random:NextNumber() * TAU, random:NextNumber() * TAU)
	end

	table.insert(self.Active, {
		Part = thePart,
		Mesh = mesh,
		Born = now,
		Life = spec.Life,
		Origin = spec.Origin,
		Velocity = spec.Velocity,
		Gravity = spec.Gravity or 0,
		Drag = spec.Drag or 0,
		-- A straight line never turns, so its rotation (worked out above) is kept.
		FaceVelocity = faceVelocity and (spec.Gravity or 0) ~= 0 or faceVelocity and (spec.Drag or 0) ~= 0,
		Rotation = rotation,
		Spin = spec.Spin,
		Size = size,
		Step = -1,
	})
	return true
end

-- The short form used by rain: a straight or falling particle.
function FastParticles.spawn(
	self: FastParticles,
	now: number,
	origin: Vector3,
	velocity: Vector3,
	gravity: number,
	lifetime: number,
	faceVelocity: boolean
): boolean
	return self:emit(now, {
		Origin = origin,
		Velocity = velocity,
		Gravity = gravity,
		Life = lifetime,
		FaceVelocity = faceVelocity,
	})
end

-- Moves every particle to where it is at `now`, and updates its look.
-- Pass the camera's CFrame so particles out of view are skipped.
function FastParticles.update(self: FastParticles, now: number, camera: CFrame?): ()
	if self.Interval > 0 and now - self.LastUpdate < self.Interval then
		return
	end
	self.LastUpdate = now

	local active = self.Active
	local parts, cframes = self.Parts, self.CFrames
	local transparencyCurve, scaleCurve = self.Transparency, self.Scale
	local steps = self.Steps
	local count = 0
	local index = 1
	local cameraPosition = if camera then camera.Position else Vector3.zero
	local look = if camera then camera.LookVector else Vector3.zero

	while index <= #active do
		local particle = active[index]
		local t = now - particle.Born
		if t >= particle.Life or t < 0 then
			-- Done: park it and put it back in the pool.
			count += 1
			parts[count] = particle.Part
			cframes[count] = PARK
			table.insert(self.Free, particle.Part)
			active[index] = active[#active]
			active[#active] = nil
			continue
		end
		index += 1

		-- Where is it? (Closed-form paths: no step-by-step simulation.)
		local position: Vector3
		local velocity = particle.Velocity
		local drag = particle.Drag
		local gravity = particle.Gravity
		if drag > 0 then
			-- Slows towards its falling speed: v(t) = g/k + (v0 - g/k) e^(-kt)
			local terminal = Vector3.new(0, -gravity / drag, 0)
			local fade = math.exp(-drag * t)
			position = particle.Origin + terminal * t + (velocity - terminal) * ((1 - fade) / drag)
			velocity = terminal + (velocity - terminal) * fade
		else
			position = particle.Origin + velocity * t
			if gravity ~= 0 then
				position -= Vector3.new(0, 0.5 * gravity * t * t, 0)
				velocity -= Vector3.new(0, gravity * t, 0)
			end
		end

		if camera then
			local offset = position - cameraPosition
			local distance = offset.Magnitude
			if distance >= SEE_ALWAYS and offset:Dot(look) <= distance * VIEW_CONE then
				continue -- out of view: leave it where it is
			end
		end

		-- Look: only changes at a few steps over its life.
		if transparencyCurve or scaleCurve then
			local step = math.min(math.floor(t / particle.Life * steps), steps - 1)
			if step ~= particle.Step then
				particle.Step = step
				local alpha = (step + 0.5) / steps
				local part = particle.Part
				if transparencyCurve then
					part.Transparency = sample(transparencyCurve, alpha)
				end
				if scaleCurve then
					local size = particle.Size * math.max(sample(scaleCurve, alpha), 0.01)
					part.Size = size
					if particle.Mesh then
						particle.Mesh.Scale = size
					end
				end
			end
		end

		local cframe: CFrame
		if particle.FaceVelocity then
			cframe = CFrame.lookAlong(position, velocity)
		else
			local rotation = particle.Rotation
			local spin = particle.Spin
			if spin then
				rotation *= CFrame.fromEulerAnglesXYZ(spin.X * t, spin.Y * t, spin.Z * t)
			end
			cframe = rotation + position
		end
		count += 1
		parts[count] = particle.Part
		cframes[count] = cframe
	end

	-- Trim the reused buffers to this frame's length.
	for extra = count + 1, #parts do
		parts[extra] = nil
		cframes[extra] = nil
	end
	if count > 0 then
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- Gives every particle (live and pooled) a new look.
function FastParticles.setTemplate(self: FastParticles, template: BasePart): ()
	self.Template = template
	local function restyle(part: BasePart)
		part.Size = template.Size
		part.Color = template.Color
		part.Material = template.Material
		part.MaterialVariant = template.MaterialVariant
		part.Transparency = template.Transparency
		part.Reflectance = template.Reflectance
		if part:IsA("Part") and template:IsA("Part") then
			part.Shape = template.Shape
		end
		for _, child in part:GetChildren() do
			child:Destroy()
		end
		for _, child in template:GetChildren() do
			child:Clone().Parent = part
		end
	end
	for _, particle in self.Active do
		restyle(particle.Part)
		particle.Mesh = particle.Part:FindFirstChildWhichIsA("SpecialMesh")
		particle.Step = -1
	end
	for _, part in self.Free do
		restyle(part)
	end
end

function FastParticles.setCapacity(self: FastParticles, capacity: number): ()
	self.Capacity = capacity
	-- Spare pooled parts beyond the new capacity are removed.
	while #self.Free > 0 and #self.Free + #self.Active > capacity do
		(table.remove(self.Free) :: BasePart):Destroy()
	end
end

-- Ends every particle right away.
function FastParticles.clear(self: FastParticles): ()
	for _, particle in self.Active do
		particle.Part.CFrame = PARK
		table.insert(self.Free, particle.Part)
	end
	table.clear(self.Active)
end

function FastParticles.count(self: FastParticles): number
	return #self.Active
end

function FastParticles.destroy(self: FastParticles): ()
	for _, particle in self.Active do
		particle.Part:Destroy()
	end
	for _, part in self.Free do
		part:Destroy()
	end
	table.clear(self.Active)
	table.clear(self.Free)
end

return FastParticles
