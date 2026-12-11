--!strict
--[[
	Emitter  (Particle Emitter)
	=======
	Runs ONE particle emitter on a player's computer.

	A particle emitter is a box part tagged "VisualizedEmitter". Its attributes
	hold the settings (see Settings.Emitter). Particles are real 3D parts that
	fly out of the box, moved by Prisma.

	The settings are made for people (Speed, Lifetime, Randomness, EndSize...).
	This file turns them into what Prisma wants (number ranges, sequences...),
	in one place: Emitter.toPrisma().

	Bursts: a script calls effect:Emit(30), which writes ONE attribute on the
	part: Burst = "time|count" (time = the shared server clock). Every player's
	computer sees the change and emits the burst. A server script's burst is
	seen by everyone, a LocalScript's only by that player. No RemoteEvents.
	Several Emit calls in the same frame keep the same time and add up the
	count, so a player who sees each step emits only the new particles.

	Everything here is visual and only exists on this player's computer.
]]

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local Prisma = require(script.Parent.Parent.Prisma)
local Quality = require(script.Parent.Parent.Quality)
local Weather = require(script.Parent.Parent.Weather)

local TAG = "VisualizedEmitter"

-- A burst older than this (seconds) is ignored: someone who joins late
-- (or a part that streams in later) doesn't replay old bursts.
local BURST_MAX_AGE = 1.5

local FILTER_REFRESH_INTERVAL = 5 -- seconds between updates of what particles pass through

local SHAPES: { [string]: Enum.ParticleEmitterShape } = {
	Box = Enum.ParticleEmitterShape.Box,
	Sphere = Enum.ParticleEmitterShape.Sphere,
	Cylinder = Enum.ParticleEmitterShape.Cylinder,
	Disc = Enum.ParticleEmitterShape.Disc,
}

local DIRECTIONS: { [string]: Enum.NormalId } = {
	Up = Enum.NormalId.Top,
	Down = Enum.NormalId.Bottom,
	Front = Enum.NormalId.Front,
	Back = Enum.NormalId.Back,
	Left = Enum.NormalId.Left,
	Right = Enum.NormalId.Right,
}

local PART_SHAPES: { [string]: Enum.PartType } = {
	Block = Enum.PartType.Block,
	Ball = Enum.PartType.Ball,
	Wedge = Enum.PartType.Wedge,
	Cylinder = Enum.PartType.Cylinder,
}

-- Settings that change the particle part itself (its template), not how it moves.
local TEMPLATE_SETTINGS = {
	ParticleShape = true, ParticleMaterial = true, ParticleTexture = true,
	ParticleTextureImage = true, ParticleTextureTile = true, ParticleTextureSides = true,
}

export type Emitter = {
	Part: BasePart,
	Settings: Settings.Values,
	Folder: Folder,
	Prisma: any, -- the Prisma emitter
	RaycastParams: RaycastParams,
	Connections: { RBXScriptConnection },
	LastRate: number,
	LastBurstAt: number, -- the latest burst's time and count, already emitted
	LastBurstCount: number,
	FilterTimer: number,
	-- Set by the plugin's preview (time-lapse); particle emitters ignore it.
	TimeScale: number,
}

local Emitter = {}
Emitter.__index = Emitter
Emitter.TAG = TAG

---------------------------------------------------------------------------
-- Settings -> Prisma
---------------------------------------------------------------------------

-- A number range around `value`: Randomness 0 = exactly `value`, 1 = 0 to double.
local function around(value: number, randomness: number): NumberRange
	local low = math.max(value * (1 - randomness), 0)
	return NumberRange.new(low, value * (1 + randomness))
end

-- A size that goes from `start` to `start * endScale` over a particle's life.
local function sizeOverLife(start: Vector3, endScale: number): Vector3 | { NumberSequence }
	if endScale == 1 then
		return start
	end
	local function axis(value: number): NumberSequence
		return NumberSequence.new(value, value * endScale)
	end
	return { axis(start.X), axis(start.Y), axis(start.Z) }
end

-- See-through-ness over a particle's life (with an optional fade at the end).
local function transparencyOverLife(base: number, fadeOut: boolean): number | NumberSequence
	if not fadeOut or base >= 1 then
		return base
	end
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, base),
		NumberSequenceKeypoint.new(0.7, base),
		NumberSequenceKeypoint.new(1, 1),
	})
end

-- Turns the friendly settings into Prisma emitter properties.
-- (Template, Adornee and Directory are handled separately.)
function Emitter.toPrisma(settings: Settings.Values): { [string]: any }
	local randomness = settings.Randomness
	local spin = if settings.FaceMovement then 0 else settings.Spin
	local spread = settings.Spread
	local rotation = if settings.RandomRotation
		then { NumberRange.new(0, 360), NumberRange.new(0, 360), NumberRange.new(0, 360) }
		else Vector3.zero

	return {
		Shape = SHAPES[settings.EmitShape] or Enum.ParticleEmitterShape.Box,
		ShapeStyle = if settings.EmitFrom == "Surface"
			then Enum.ParticleEmitterShapeStyle.Surface
			else Enum.ParticleEmitterShapeStyle.Volume,
		EmissionDirection = DIRECTIONS[settings.Direction] or Enum.NormalId.Top,
		SpreadAngle = Vector2.new(spread, spread),

		Speed = around(settings.Speed, randomness),
		Lifetime = around(settings.Lifetime, randomness),
		GravityInfluence = settings.Gravity,
		Acceleration = settings.Acceleration,
		Drag = settings.Drag,
		RotSpeed = { NumberRange.new(-spin, spin), NumberRange.new(-spin, spin), NumberRange.new(-spin, spin) },
		Rotation = rotation,
		FaceVelocity = settings.FaceMovement,
		LockedToPart = settings.MoveWithPart,

		Size = sizeOverLife(settings.ParticleSize, settings.EndSize),
		Color = settings.ParticleColor,
		Transparency = transparencyOverLife(settings.ParticleTransparency, settings.FadeOut),

		CollisionsEnabled = settings.Collide,
		Elasticity = settings.Bounce,
		Friction = settings.Friction,

		MaxEmissionDistance = settings.MaxDistance,
	}
end

-- The part every particle is a copy of.
local function makeTemplate(settings: Settings.Values): BasePart
	local template = Common.newEffectPart(
		"Particle",
		settings.ParticleSize,
		settings.ParticleColor.Keypoints[1].Value,
		settings.ParticleMaterial,
		settings.ParticleTransparency
	)
	template.Shape = PART_SHAPES[settings.ParticleShape] or Enum.PartType.Block
	Common.applyLook(template, {
		Color = settings.ParticleColor.Keypoints[1].Value,
		Material = settings.ParticleMaterial,
		Texture = settings.ParticleTexture,
		TextureImage = settings.ParticleTextureImage,
		TextureTile = settings.ParticleTextureTile,
		TextureSides = settings.ParticleTextureSides,
		Transparency = settings.ParticleTransparency,
	})
	return template
end

---------------------------------------------------------------------------
-- Creating and destroying
---------------------------------------------------------------------------

function Emitter.new(part: BasePart): Emitter
	local folder = Instance.new("Folder")
	folder.Name = "Emitter_" .. part.Name
	folder.Parent = Common.getLocalFolder()

	-- Colliding particles pass through effect parts, the emitter box and players.
	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude

	local settings = Settings.read(part, Settings.Emitter)
	local self: Emitter = setmetatable({
		Part = part,
		Settings = settings,
		Folder = folder,
		Prisma = nil,
		RaycastParams = raycastParams,
		Connections = {},
		LastRate = -1,
		LastBurstAt = 0,
		LastBurstCount = 0,
		FilterTimer = 0,
		TimeScale = 1,
	}, Emitter) :: any

	local config = Emitter.toPrisma(settings)
	config.Adornee = part
	config.Directory = folder
	config.Template = makeTemplate(settings)
	config.Rate = 0 -- set every frame by update()
	config.CollisionParams = raycastParams
	self.Prisma = Prisma.newEmitter(config :: any)

	Common.refreshRaycastFilter(raycastParams, { part })
	Common.setParticleBudget(self, settings.MaxParticles)

	table.insert(self.Connections, part.AttributeChanged:Connect(function(name)
		self:onAttributeChanged(name)
	end))

	-- A burst asked for just before this player got the part (a script made the
	-- part and burst it straight away, like VisualizedEffects.burst does).
	self:checkBurst()

	return self
end

function Emitter.destroy(self: Emitter): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	self.Prisma:Destroy()
	Common.setParticleBudget(self, nil)
	self.Folder:Destroy()
end

---------------------------------------------------------------------------
-- Changes
---------------------------------------------------------------------------

function Emitter.onAttributeChanged(self: Emitter, name: string): ()
	if name == "Burst" then
		self:checkBurst()
		return
	end

	local settings = Settings.read(self.Part, Settings.Emitter)
	self.Settings = settings

	for key, value in Emitter.toPrisma(settings) do
		self.Prisma[key] = value
	end
	if TEMPLATE_SETTINGS[name] or name == "ParticleSize" or name == "ParticleColor" or name == "ParticleTransparency" then
		self.Prisma:SetTemplate(makeTemplate(settings))
	end
	Common.setParticleBudget(self, settings.MaxParticles)
end

-- Reads the Burst attribute ("time|count"). Returns nil if it's empty or not valid.
function Emitter.parseBurst(text: any): (number?, number?)
	if typeof(text) ~= "string" then
		return nil, nil
	end
	local atText, countText = string.match(text, "^([%d%.]+)|(%d+)$")
	local at, count = tonumber(atText), tonumber(countText)
	if not (at and count) then
		return nil, nil
	end
	return at, count
end

-- Emits a burst if a new, recent one was asked for.
function Emitter.checkBurst(self: Emitter): ()
	local at, count = Emitter.parseBurst(self.Part:GetAttribute("Burst"))
	if not (at and count) then
		return
	end

	local new: number
	if at == self.LastBurstAt then
		new = count - self.LastBurstCount -- the same burst grew (more Emit calls that frame)
	else
		new = count
		if Weather.now() - at > BURST_MAX_AGE then
			new = 0 -- an old burst: don't replay it
		end
	end
	self.LastBurstAt = at
	self.LastBurstCount = count
	if new > 0 then
		self:emit(new)
	end
end

-- Emits `count` particles right now (on this computer only).
function Emitter.emit(self: Emitter, count: number): ()
	count = math.clamp(math.floor(count), 0, 1000)
	if count > 0 and Settings.isEnabled(self.Part) then
		self.Prisma:Emit(count)
	end
end

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------

function Emitter.update(self: Emitter, deltaTime: number): ()
	if self.Settings.Collide then
		self.FilterTimer += deltaTime
		if self.FilterTimer >= FILTER_REFRESH_INTERVAL then
			self.FilterTimer = 0
			Common.refreshRaycastFilter(self.RaycastParams, { self.Part })
		end
	end

	-- Phones and slow computers make fewer particles (see Quality).
	local rate = math.floor(self.Settings.Rate * Quality.level() * 10 + 0.5) / 10

	-- Prisma restarts its spawn timer whenever Rate changes, so only touch it when it really changes.
	if rate ~= self.LastRate then
		self.Prisma.Rate = rate
		self.LastRate = rate
	end
end

-- Handy numbers for testing.
function Emitter.getStats(self: Emitter): { [string]: number }
	return { Particles = #self.Prisma:GetParticles(), Rate = self.LastRate }
end

return Emitter
