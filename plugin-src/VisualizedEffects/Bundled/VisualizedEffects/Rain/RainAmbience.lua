--!strict
--[[
	RainAmbience
	============
	The parts of a rain zone that aren't drops: its sound and its puddles.

	Sound
	  • Out in the rain you hear RainSound; under a roof (anything solid
	    above the camera) it crossfades to RoofSound, rain drumming overhead.
	  • Volume follows how hard it's raining, and fades out as you walk away
	    from the zone.

	Puddles
	  • The zone gets "wetter" while it rains (full after WetTime seconds of
	    full rain) and dries at half that speed once it stops.
	  • Puddles sit on flat, open ground near the camera (found with a few
	    raycasts) and grow and shrink with the wetness. They're picked again
	    once everything has dried up.
]]

local Common = require(script.Parent.Parent.Common)

local COVER_CHECK = 0.25 -- seconds between "is there a roof over me?" checks
local ROOF_HEIGHT = 80 -- how far up to look for a roof
local HEAR_DISTANCE = 40 -- outside the zone, the rain fades out over this many studs
local PUDDLE_RADIUS = 50 -- puddles form within this many studs of the camera
local PLACE_TRIES = 6 -- raycasts per frame while looking for puddle spots
local SHRINK_STEPS = 12 -- a puddle's size is only updated in this many steps

type Puddle = { Part: Part, Size: number, Step: number }

export type RainAmbience = {
	Zone: any, -- the RainZone this belongs to
	Folder: Folder,
	RainSound: Sound,
	RoofSound: Sound,
	Muffle: EqualizerSoundEffect,
	Covered: number, -- 0 = open sky, 1 = under a roof (eased)
	CoverTimer: number,
	CoverTarget: number,
	Wetness: number, -- 0..1
	Puddles: { Puddle },
	update: (self: RainAmbience, deltaTime: number, level: number, camera: CFrame) -> (),
	applySettings: (self: RainAmbience) -> (),
	destroy: (self: RainAmbience) -> (),
}

local RainAmbience = {}
RainAmbience.__index = RainAmbience

local function newLoop(name: string, parent: Instance): Sound
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.Looped = true
	sound.Volume = 0
	sound.Parent = parent -- not under a part: heard everywhere, faded by us
	return sound
end

function RainAmbience.new(zone: any): RainAmbience
	local folder = Instance.new("Folder")
	folder.Name = "Ambience"
	folder.Parent = zone.Folder

	local rainSound = newLoop("Rain", folder)
	local muffle = Instance.new("EqualizerSoundEffect")
	muffle.HighGain = 0
	muffle.MidGain = 0
	muffle.LowGain = 0
	muffle.Parent = rainSound

	local self: RainAmbience = setmetatable({
		Zone = zone,
		Folder = folder,
		RainSound = rainSound,
		RoofSound = newLoop("Roof", folder),
		Muffle = muffle,
		Covered = 0,
		CoverTimer = math.huge,
		CoverTarget = 0,
		Wetness = 0,
		Puddles = {},
	}, RainAmbience) :: any
	self:applySettings()
	return self
end

function RainAmbience.applySettings(self: RainAmbience): ()
	local settings = self.Zone.Settings
	if self.RainSound.SoundId ~= settings.RainSound then
		self.RainSound.SoundId = settings.RainSound
	end
	if self.RoofSound.SoundId ~= settings.RoofSound then
		self.RoofSound.SoundId = settings.RoofSound
	end
	for _, puddle in self.Puddles do
		puddle.Part.Color = settings.PuddleColor
	end
end

function RainAmbience.destroy(self: RainAmbience): ()
	self.Folder:Destroy()
end

-- Starts or stops a loop depending on whether it should be heard.
local function drive(sound: Sound, volume: number): ()
	sound.Volume = volume
	if volume > 0.01 and sound.SoundId ~= "" then
		if not sound.IsPlaying then
			sound:Play()
		end
	elseif sound.IsPlaying then
		sound:Stop()
	end
end

function RainAmbience.updateSound(self: RainAmbience, deltaTime: number, level: number, camera: CFrame): ()
	local settings = self.Zone.Settings
	local zonePart: BasePart = self.Zone.Part

	-- Is there a roof over the camera? (A raycast straight up, a few times a second.)
	self.CoverTimer += deltaTime
	if self.CoverTimer >= COVER_CHECK then
		self.CoverTimer = 0
		local hit = workspace:Raycast(camera.Position, Vector3.new(0, ROOF_HEIGHT, 0), self.Zone.RaycastParams)
		self.CoverTarget = if hit then 1 else 0
	end
	self.Covered = Common.approach(self.Covered, self.CoverTarget, deltaTime, 0.4)

	-- How close is the camera to the rain? (1 inside the zone, fading outside it.)
	local localPoint = zonePart.CFrame:PointToObjectSpace(camera.Position)
	local half = zonePart.Size / 2
	local outside = math.max(math.abs(localPoint.X) - half.X, math.abs(localPoint.Z) - half.Z, 0)
	local nearness = math.clamp(1 - outside / HEAR_DISTANCE, 0, 1)

	local volume = settings.RainVolume * level * nearness
	if settings.RoofSound ~= "" then
		drive(self.RainSound, volume * (1 - self.Covered))
		drive(self.RoofSound, volume * self.Covered)
	else
		-- No roof sound: muffle the rain sound instead (high notes drop away indoors).
		self.Muffle.HighGain = -25 * self.Covered
		self.Muffle.MidGain = -8 * self.Covered
		drive(self.RainSound, volume)
		drive(self.RoofSound, 0)
	end
end

-- Looks for a flat, open spot on the ground near the camera, inside the zone.
function RainAmbience.findSpot(self: RainAmbience, camera: CFrame): RaycastResult?
	local zonePart: BasePart = self.Zone.Part
	local random: Random = self.Zone.Random
	local angle = random:NextNumber() * 2 * math.pi
	local distance = math.sqrt(random:NextNumber()) * PUDDLE_RADIUS
	local x = camera.Position.X + math.cos(angle) * distance
	local z = camera.Position.Z + math.sin(angle) * distance
	local top = Vector3.new(x, zonePart.Position.Y + zonePart.Size.Y / 2, z)
	if Common.edgeFactor(zonePart, top, 1) <= 0 then
		return nil -- outside the zone
	end
	local result = workspace:Raycast(top, Vector3.new(0, -zonePart.Size.Y, 0), self.Zone.RaycastParams)
	if result and result.Normal.Y > 0.97 and not result.Instance:HasTag(Common.TAGS.Water) then
		return result
	end
	return nil
end

function RainAmbience.updatePuddles(self: RainAmbience, deltaTime: number, level: number, camera: CFrame): ()
	local settings = self.Zone.Settings
	local wetTime = math.max(settings.WetTime, 1)
	if level > 0.05 then
		self.Wetness = math.min(self.Wetness + deltaTime * level / wetTime, 1)
	else
		self.Wetness = math.max(self.Wetness - deltaTime / (wetTime * 2), 0)
	end

	local wanted = if settings.Puddles then math.floor(settings.MaxPuddles) else 0
	if self.Wetness <= 0 or wanted == 0 then
		-- All dry: remove the puddles (new spots are picked next time it rains).
		for _, puddle in self.Puddles do
			puddle.Part:Destroy()
		end
		table.clear(self.Puddles)
		return
	end

	-- Puddles left far behind are cleared, so new ones form where you are.
	for index = #self.Puddles, 1, -1 do
		local offset = self.Puddles[index].Part.Position - camera.Position
		if Vector3.new(offset.X, 0, offset.Z).Magnitude > PUDDLE_RADIUS * 1.6 then
			self.Puddles[index].Part:Destroy()
			table.remove(self.Puddles, index)
		end
	end

	-- Find spots for missing puddles, a few raycasts per frame.
	local tries = 0
	while #self.Puddles < wanted and tries < PLACE_TRIES do
		tries += 1
		local spot = self:findSpot(camera)
		if spot then
			local part = Common.newEffectPart("Puddle", Vector3.new(0.05, 1, 1), settings.PuddleColor, Enum.Material.Glass, 0.45)
			part.Shape = Enum.PartType.Cylinder
			part.Reflectance = 0.15
			part.CFrame = CFrame.new(spot.Position + Vector3.new(0, 0.03, 0)) * CFrame.Angles(0, 0, math.pi / 2)
			part.Parent = self.Folder
			local random: Random = self.Zone.Random
			table.insert(self.Puddles, { Part = part, Size = settings.PuddleSize * random:NextNumber(0.5, 1.2), Step = -1 })
		end
	end

	-- Puddles grow with the wetness (resized in a few steps, not every frame).
	local step = math.floor(self.Wetness * SHRINK_STEPS)
	for _, puddle in self.Puddles do
		if puddle.Step ~= step then
			puddle.Step = step
			local width = puddle.Size * step / SHRINK_STEPS
			puddle.Part.Size = Vector3.new(0.05, math.max(width, 0.05), math.max(width, 0.05))
			puddle.Part.Transparency = if step == 0 then 1 else 0.45
		end
	end
end

function RainAmbience.update(self: RainAmbience, deltaTime: number, level: number, camera: CFrame): ()
	self:updateSound(deltaTime, level, camera)
	self:updatePuddles(deltaTime, level, camera)
end

return RainAmbience
