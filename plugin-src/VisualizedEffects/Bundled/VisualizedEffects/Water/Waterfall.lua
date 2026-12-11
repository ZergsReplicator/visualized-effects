--!strict
--[[
	Waterfall
	=========
	Runs ONE waterfall on a player's computer.

	A waterfall is a part tagged "VisualizedWaterfall" (usually an invisible
	box at the lip of a cliff). Water pours out of its FRONT face (the side the
	part looks toward). Its attributes hold the settings (see Settings.Waterfall).

	  • Curtain: a smooth sheet of water follows the stream's arc from the lip
	    down to where it lands (a handful of parts), with a texture that pours
	    downward. This is what makes it read as one falling stream.
	  • Spray: water blocks (or droplets) shoot out of the front face and arc
	    down around the curtain. When one is born we trace its arc in a few
	    raycast steps, so we know exactly where and when it lands.
	  • Landing: splash pieces jump up (Blocks, Orbs or Droplets) and shrink as
	    they fade, mist swells as it rises, and on a pool (a Water part) white
	    foam spreads and rings ripple out.
	  • Far from the camera (DrawDistance) the waterfall stops pouring.

	Everything runs on FastParticles (no Prisma), and everything here is
	visual and only exists on this player's computer.
]]

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local FastParticles = require(script.Parent.Parent.FastParticles)
local Quality = require(script.Parent.Parent.Quality)

local ZONE_TAG = Common.TAGS.Waterfall
local FILTER_REFRESH_INTERVAL = 5
local ARC_STEP = 0.12 -- seconds per raycast when tracing an arc
local MAX_FALL_TIME = 8 -- seconds; water that hasn't landed by then just vanishes
local LANDING_MEMORY = 16 -- recent landing spots remembered for mist and foam
local MAX_SPAWNS_PER_FRAME = 60
local CURTAIN_CHECK = 0.5 -- seconds between checks whether the curtain must be rebuilt
local MAX_CURTAIN_PIECES = 24
local MAX_MIST = 60
local MAX_FOAM = 60
local MAX_RIPPLES = 30
local FLAT_CYLINDER = CFrame.Angles(0, 0, math.pi / 2) -- a cylinder lies along X; this stands it up
local TAU = 2 * math.pi

export type Waterfall = {
	Part: BasePart,
	Settings: Settings.Values,
	Folder: Folder,
	Blocks: FastParticles.FastParticles,
	Splashes: FastParticles.FastParticles,
	Mist: FastParticles.FastParticles,
	Foam: FastParticles.FastParticles,
	Ripples: FastParticles.FastParticles,
	LastRate: number,
	BlockDebt: number,
	MistDebt: number,
	FoamDebt: number,
	Random: Random,
	RaycastParams: RaycastParams,
	Pending: { Common.Event },
	Due: { Common.Event },
	Landings: { Vector3 }, -- recent landing spots (mist rises here)
	LandingIndex: number,
	PoolLandings: { CFrame }, -- recent landings on water (foam forms here)
	PoolIndex: number,
	Curtain: { BasePart },
	CurtainTextures: { Texture },
	CurtainKey: string,
	CurtainTimer: number,
	Connections: { RBXScriptConnection },
	FilterTimer: number,
	Clock: number,
	TimeScale: number,
	Speaker: Part, -- carries the rushing-water sound, kept where the water lands
	Sound: Sound,
	SoundTimer: number,
}

local Waterfall = {}
Waterfall.__index = Waterfall
Waterfall.TAG = ZONE_TAG

function Waterfall.new(sourcePart: BasePart): Waterfall
	local folder = Instance.new("Folder")
	folder.Name = "Waterfall_" .. sourcePart.Name
	folder.Parent = Common.getLocalFolder()

	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	raycastParams.IgnoreWater = false

	local placeholder = Common.newEffectPart("Water", Vector3.one, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 0)
	local function system(): FastParticles.FastParticles
		return FastParticles.new(folder, placeholder, 0)
	end

	local self: Waterfall = setmetatable({
		Part = sourcePart,
		Settings = Settings.read(sourcePart, Settings.Waterfall),
		Folder = folder,
		Blocks = system(),
		Splashes = system(),
		Mist = system(),
		Foam = system(),
		Ripples = system(),
		LastRate = 0,
		BlockDebt = 0,
		MistDebt = 0,
		FoamDebt = 0,
		Random = Random.new(),
		RaycastParams = raycastParams,
		Pending = {},
		Due = {},
		Landings = {},
		LandingIndex = 0,
		PoolLandings = {},
		PoolIndex = 0,
		Curtain = {},
		CurtainTextures = {},
		CurtainKey = "",
		CurtainTimer = math.huge,
		Connections = {},
		FilterTimer = math.huge,
		Clock = 0,
		TimeScale = 1,
		Speaker = nil :: any,
		Sound = nil :: any,
		SoundTimer = math.huge,
	}, Waterfall) :: any

	-- The rushing-water sound: 3D, so it's loud close by and fades with distance.
	local speaker = Common.newEffectPart("FallSound", Vector3.one, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 1)
	speaker.CFrame = sourcePart.CFrame
	speaker.Parent = folder
	local sound = Instance.new("Sound")
	sound.Looped = true
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.Parent = speaker
	self.Speaker = speaker
	self.Sound = sound

	-- How each kind of piece changes over its life.
	self.Mist.Scale = NumberSequence.new(0.6, 1.8) -- swells as it rises
	self.Foam.Scale = NumberSequence.new(0.5, 1.6) -- spreads out
	self.Foam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(0.2, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	self.Ripples.Scale = NumberSequence.new(0.2, 1)
	self.Ripples.Transparency = NumberSequence.new(0.35, 1)

	self:applySettings()

	table.insert(self.Connections, sourcePart.AttributeChanged:Connect(function()
		self.Settings = Settings.read(sourcePart, Settings.Waterfall)
		self:applySettings()
	end))

	return self
end

function Waterfall.destroy(self: Waterfall): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	for _, particles in { self.Blocks, self.Splashes, self.Mist, self.Foam, self.Ripples } do
		particles:destroy()
	end
	self.Folder:Destroy()
end

function Waterfall.applySettings(self: Waterfall): ()
	local settings = self.Settings
	local droplets = settings.SprayShape == "Droplets"

	-- Spray: blocks, or droplets stretched along the way they fall.
	local blockSize = settings.BlockSize
	if droplets then
		blockSize = Vector3.new(blockSize.X * 0.5, blockSize.Y * 0.5, blockSize.Z * 2)
	end
	local block = Common.newEffectPart("WaterBlock", blockSize, settings.WaterColor, settings.WaterMaterial, settings.WaterTransparency)
	Common.applyLook(block, {
		Color = settings.WaterColor,
		Material = settings.WaterMaterial,
		Texture = settings.FallTexture,
		TextureImage = settings.FallTextureImage,
		TextureTile = settings.FallTextureTile,
		TextureSides = "All Sides",
		Transparency = settings.WaterTransparency,
	})
	self.Blocks:setTemplate(block)
	self.Blocks:setCapacity(settings.MaxBlocks)

	-- Splash pieces: they all shrink and fade; blocks also tumble.
	local style = settings.SplashStyle
	local size = settings.SplashSize
	local pieceSize = if style == "Droplets" then Vector3.new(size * 0.5, size * 0.5, size * 2.5) else Vector3.one * size
	local piece = Common.newEffectPart("Splash", pieceSize, settings.SplashColor, Enum.Material.SmoothPlastic, 0.2)
	if style == "Orbs" then
		piece.Shape = Enum.PartType.Ball
	end
	self.Splashes:setTemplate(piece)
	self.Splashes:setCapacity(math.floor(settings.MaxBlocks / 2))
	self.Splashes.Transparency = NumberSequence.new(0.15, 1)
	self.Splashes.Scale = if style == "Blocks" then NumberSequence.new(1, 0.3) else NumberSequence.new(1, 0.6)

	local mist = Common.newEffectPart("Mist", Vector3.one * settings.MistSize, settings.MistColor, Enum.Material.SmoothPlastic, 1)
	Common.makeRounded(mist, mist.Size) -- soft puffs, no hard corners
	self.Mist:setTemplate(mist)
	self.Mist:setCapacity(MAX_MIST)
	self.Mist.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.2, settings.MistTransparency),
		NumberSequenceKeypoint.new(1, 1),
	})

	local foam = Common.newEffectPart("Foam", Vector3.new(settings.FoamSize, 0.1, settings.FoamSize), settings.FoamColor, Enum.Material.SmoothPlastic, 0.3)
	self.Foam:setTemplate(foam)
	self.Foam:setCapacity(MAX_FOAM)

	local ring = Common.newEffectPart("Ripple", Vector3.new(0.2, 1, 1), settings.SplashColor, Enum.Material.SmoothPlastic, 0.35)
	ring.Shape = Enum.PartType.Cylinder
	local width = math.max(settings.BlockSize.X, settings.BlockSize.Z) * 3
	ring.Size = Vector3.new(0.2, width, width)
	self.Ripples:setTemplate(ring)
	self.Ripples:setCapacity(MAX_RIPPLES)

	if self.Sound.SoundId ~= settings.FallSound then
		self.Sound.SoundId = settings.FallSound
	end
	self.Sound.Volume = settings.FallVolume
	self.Sound.RollOffMinDistance = math.min(10, settings.FallSoundRange / 4)
	self.Sound.RollOffMaxDistance = settings.FallSoundRange

	self.CurtainKey = "" -- rebuild the curtain with the new look
	self.CurtainTimer = math.huge
end

---------------------------------------------------------------------------
-- Arcs and spray
---------------------------------------------------------------------------

-- Follows water thrown from `position` at `velocity` until it hits something.
-- Returns the points along the way, the hit (or nil) and when it hits.
function Waterfall.traceArc(self: Waterfall, position: Vector3, velocity: Vector3): ({ Vector3 }, RaycastResult?, number)
	local gravity = Vector3.new(0, -workspace.Gravity * self.Settings.Gravity, 0)
	local points = { position }
	local time = 0
	while time < MAX_FALL_TIME do
		local nextPosition = position + velocity * ARC_STEP + gravity * (0.5 * ARC_STEP * ARC_STEP)
		local result = workspace:Raycast(position, nextPosition - position, self.RaycastParams)
		if result then
			local fraction = result.Distance / math.max((nextPosition - position).Magnitude, 1e-3)
			table.insert(points, result.Position)
			return points, result, time + ARC_STEP * fraction
		end
		position = nextPosition
		velocity += gravity * ARC_STEP
		time += ARC_STEP
		table.insert(points, position)
	end
	return points, nil, MAX_FALL_TIME
end

-- A random direction inside the stream's spread.
function Waterfall.aim(self: Waterfall): Vector3
	local spread = self.Settings.Spread
	local random = self.Random
	local tilt = CFrame.Angles(math.rad(random:NextNumber(-spread, spread)), math.rad(random:NextNumber(-spread, spread)), 0)
	return (self.Part.CFrame.Rotation * tilt).LookVector
end

-- A random tumble, up to `maxDegrees` per second around each axis.
function Waterfall.randomSpin(self: Waterfall, maxDegrees: number): Vector3?
	if maxDegrees <= 0 then
		return nil
	end
	local random = self.Random
	local most = math.rad(maxDegrees)
	return Vector3.new(random:NextNumber(-most, most), random:NextNumber(-most, most), random:NextNumber(-most, most))
end

function Waterfall.spawnBlock(self: Waterfall): ()
	local settings = self.Settings
	local part = self.Part
	local random = self.Random
	local half = part.Size / 2
	local origin = part.CFrame:PointToWorldSpace(Vector3.new(
		random:NextNumber(-half.X, half.X),
		random:NextNumber(-half.Y, half.Y),
		-half.Z
	))
	local velocity = self:aim() * settings.FlowSpeed * random:NextNumber(0.85, 1.15)
	local _, result, landTime = self:traceArc(origin, velocity)
	if result then
		table.insert(self.Pending, {
			Time = self.Clock + landTime,
			Position = result.Position,
			Normal = result.Normal,
			OnWater = result.Instance:HasTag(Common.TAGS.Water),
		})
	end
	local droplets = settings.SprayShape == "Droplets"
	self.Blocks:emit(self.Clock, {
		Origin = origin,
		Velocity = velocity,
		Gravity = workspace.Gravity * settings.Gravity,
		Life = landTime,
		FaceVelocity = droplets,
		Spin = if droplets then nil else self:randomSpin(settings.BlockSpin),
	})
end

---------------------------------------------------------------------------
-- Landing: splash, mist, foam, ripples
---------------------------------------------------------------------------

function Waterfall.land(self: Waterfall, event: Common.Event): ()
	local settings = self.Settings
	local random = self.Random
	local frame = Common.upFrame(event.Position + event.Normal * 0.1, event.Normal)
	local style = settings.SplashStyle
	local spread = math.rad(settings.SplashSpread)
	local gravity = workspace.Gravity * 0.35

	for _ = 1, math.floor(settings.SplashCount) do
		local tilt = random:NextNumber(0, spread)
		local turn = random:NextNumber() * TAU
		local direction = frame:VectorToWorldSpace(Vector3.new(math.sin(tilt) * math.cos(turn), math.cos(tilt), math.sin(tilt) * math.sin(turn)))
		self.Splashes:emit(self.Clock, {
			Origin = frame.Position,
			Velocity = direction * settings.SplashSpeed * random:NextNumber(0.5, 1),
			Gravity = gravity,
			Life = settings.SplashLifetime * random:NextNumber(0.6, 1),
			FaceVelocity = style == "Droplets",
			Spin = if style == "Blocks" then self:randomSpin(540) else nil,
		})
	end

	self.LandingIndex = self.LandingIndex % LANDING_MEMORY + 1
	self.Landings[self.LandingIndex] = event.Position

	if event.OnWater then
		self.PoolIndex = self.PoolIndex % LANDING_MEMORY + 1
		self.PoolLandings[self.PoolIndex] = frame
		if random:NextNumber() < 0.3 then
			self.Ripples:emit(self.Clock, {
				Origin = frame.Position,
				Velocity = Vector3.zero,
				Life = 0.8,
				Rotation = frame.Rotation * FLAT_CYLINDER,
			})
		end
	end
end

-- Mist rises from recent landing spots; foam spreads on the pool.
function Waterfall.updateMistAndFoam(self: Waterfall, deltaTime: number): ()
	local settings = self.Settings
	local random = self.Random

	if #self.Landings > 0 and settings.MistRate > 0 then
		self.MistDebt = math.min(self.MistDebt + settings.MistRate * deltaTime * self.TimeScale, 10)
		while self.MistDebt >= 1 do
			self.MistDebt -= 1
			local spot = self.Landings[random:NextInteger(1, #self.Landings)]
			local jitter = Vector3.new(random:NextNumber(-1, 1), 0, random:NextNumber(-1, 1)) * (settings.MistSize * 0.5)
			local rise = settings.MistRise * random:NextNumber(0.5, 1)
			-- A little random spread, plus the shared wind carrying the mist away.
			local sideways = Vector3.new(random:NextNumber(-1, 1), 0, random:NextNumber(-1, 1)) * (rise * 0.4)
				+ Common.zoneWind(settings) * 0.6
			self.Mist:emit(self.Clock, {
				Origin = spot + jitter,
				Velocity = Vector3.new(0, rise * 2, 0) + sideways, -- starts quick, drag slows it
				Drag = 1.2,
				Life = random:NextNumber(1.5, 2.5),
				Spin = self:randomSpin(25),
			})
		end
	else
		self.MistDebt = 0
	end

	if #self.PoolLandings > 0 and settings.FoamRate > 0 then
		self.FoamDebt = math.min(self.FoamDebt + settings.FoamRate * deltaTime * self.TimeScale, 10)
		while self.FoamDebt >= 1 do
			self.FoamDebt -= 1
			local frame = self.PoolLandings[random:NextInteger(1, #self.PoolLandings)]
			local angle = random:NextNumber() * TAU
			local outward = frame:VectorToWorldSpace(Vector3.new(math.cos(angle), 0, math.sin(angle)))
			self.Foam:emit(self.Clock, {
				Origin = frame.Position + frame.UpVector * 0.05 + outward * random:NextNumber(0, settings.FoamSize),
				Velocity = outward * settings.FoamDrift * random:NextNumber(0.5, 1.5),
				Drag = 0.8,
				Life = random:NextNumber(1.4, 2.4),
				Rotation = frame.Rotation * CFrame.Angles(0, random:NextNumber() * TAU, 0),
			})
		end
	else
		self.FoamDebt = 0
	end
end

---------------------------------------------------------------------------
-- Curtain
---------------------------------------------------------------------------

function Waterfall.clearCurtain(self: Waterfall): ()
	for _, piece in self.Curtain do
		piece:Destroy()
	end
	table.clear(self.Curtain)
	table.clear(self.CurtainTextures)
end

-- Rebuilds the curtain along the stream's middle arc (only when something changed).
function Waterfall.updateCurtain(self: Waterfall): ()
	local settings = self.Settings
	local part = self.Part
	local key = `{part.CFrame}|{part.Size}|{settings.Curtain}`
	if key == self.CurtainKey then
		return
	end
	self.CurtainKey = key
	self:clearCurtain()
	if not settings.Curtain then
		return
	end

	local half = part.Size / 2
	local origin = part.CFrame:PointToWorldSpace(Vector3.new(0, 0, -half.Z))
	local points = self:traceArc(origin, part.CFrame.LookVector * settings.FlowSpeed)

	-- Fewer, longer pieces where the stream is nearly straight.
	local step = math.max(1, math.ceil(#points / MAX_CURTAIN_PIECES))
	local width = part.Size.X
	local thickness = settings.CurtainThickness
	local image = settings.FallTextureImage
	local hasTexture = settings.FallTexture ~= "" and image ~= ""
	local tile = if settings.FallTextureTile > 0 then settings.FallTextureTile else 4

	local index = 1
	while index < #points do
		local a = points[index]
		local b = points[math.min(index + step, #points)]
		local along = b - a
		local length = along.Magnitude
		if length > 0.05 then
			local piece = Common.newEffectPart(
				"Curtain",
				Vector3.new(width, thickness, length + thickness),
				settings.WaterColor,
				settings.WaterMaterial,
				math.min(settings.WaterTransparency + 0.1, 1)
			)
			-- Lie along the arc (Z), as wide as the source (X); the flat sides face out and in.
			local direction = along / length
			local right = part.CFrame.RightVector
			piece.CFrame = CFrame.fromMatrix((a + b) / 2, right, (-direction):Cross(right))
			if hasTexture then
				for _, face in { Enum.NormalId.Top, Enum.NormalId.Bottom } do
					local texture = Instance.new("Texture")
					texture.Face = face
					texture.Texture = image
					texture.StudsPerTileU = tile
					texture.StudsPerTileV = tile
					texture.Color3 = settings.WaterColor:Lerp(Color3.new(1, 1, 1), 0.6)
					texture.Transparency = 0.3
					texture.Parent = piece
					table.insert(self.CurtainTextures, texture)
				end
			end
			piece.Parent = self.Folder
			table.insert(self.Curtain, piece)
		end
		index += step
	end
end

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------

function Waterfall.update(self: Waterfall, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local settings = self.Settings
	local part = self.Part
	self.Clock += deltaTime

	self.FilterTimer += deltaTime
	if self.FilterTimer >= FILTER_REFRESH_INTERVAL then
		self.FilterTimer = 0
		Common.refreshRaycastFilter(self.RaycastParams, { part })
	end

	self.CurtainTimer += deltaTime
	if self.CurtainTimer >= CURTAIN_CHECK then
		self.CurtainTimer = 0
		self:updateCurtain()
	end

	-- Pour from the front face, unless the camera is too far away to see it.
	local cameraFrame = camera.CFrame
	local near = (cameraFrame.Position - part.Position).Magnitude <= settings.DrawDistance
	local perSecond = if near then settings.FlowRate * part.Size.X * self.TimeScale * Quality.level() else 0
	self.LastRate = perSecond
	self.BlockDebt = math.min(self.BlockDebt + perSecond * deltaTime, MAX_SPAWNS_PER_FRAME)
	while self.BlockDebt >= 1 do
		self.BlockDebt -= 1
		self:spawnBlock()
	end

	Common.takeDue(self.Pending, self.Clock, self.Due)
	for _, event in self.Due do
		self:land(event)
	end
	table.clear(self.Due)

	if near then
		self:updateMistAndFoam(deltaTime)
		-- The curtain's texture pours downward.
		local scroll = settings.CurtainScroll * deltaTime * self.TimeScale
		for _, texture in self.CurtainTextures do
			texture.OffsetStudsV = (texture.OffsetStudsV - scroll) % texture.StudsPerTileV
		end
	end

	for _, particles in { self.Blocks, self.Splashes, self.Mist, self.Foam, self.Ripples } do
		particles:update(self.Clock, cameraFrame)
	end

	self:updateSound(deltaTime, cameraFrame.Position)
end

-- Keeps the sound where the water lands (or at the lip, before anything has landed),
-- and only plays it when the camera is close enough to hear it.
function Waterfall.updateSound(self: Waterfall, deltaTime: number, cameraPosition: Vector3): ()
	self.SoundTimer += deltaTime
	if self.SoundTimer < 1 then
		return
	end
	self.SoundTimer = 0
	local settings = self.Settings
	local spot = self.Part.Position
	if #self.Landings > 0 then
		local sum = Vector3.zero
		for _, landing in self.Landings do
			sum += landing
		end
		spot = sum / #self.Landings
	end
	self.Speaker.CFrame = CFrame.new(spot)
	local audible = settings.FallSound ~= "" and (cameraPosition - spot).Magnitude < settings.FallSoundRange * 1.2
	if audible and not self.Sound.IsPlaying then
		self.Sound:Play()
	elseif not audible and self.Sound.IsPlaying then
		self.Sound:Stop()
	end
end

function Waterfall.getStats(self: Waterfall): { [string]: number }
	return {
		Blocks = self.Blocks:count(),
		Splashes = self.Splashes:count(),
		Mist = self.Mist:count(),
		Foam = self.Foam:count(),
		Ripples = self.Ripples:count(),
		Curtain = #self.Curtain,
		PendingLandings = #self.Pending,
		Rate = self.LastRate,
	}
end

return Waterfall
