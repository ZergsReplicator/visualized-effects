--!strict
--[[
	RainZone
	========
	Runs ONE rain (and thunderstorm) zone on a player's computer.

	A rain zone is a box part tagged "VisualizedRainZone". Its attributes hold
	the settings (see Settings.Rain).

	Rain:
	  • Drops spawn above the camera, slanted by the wind, and fall fast.
	  • When a drop is born we already know where it will land (one raycast), so
	    its splash is scheduled for that exact moment: little orbs jump up, and on
	    water a ring spreads out.

	Lightning (if turned on):
	  • Time is cut into slots of StrikeEvery seconds. Each slot's strike (when,
	    where, and the bolt's shape) comes from the zone's Seed and the slot
	    number, using the server's clock. So every player sees the SAME bolt at
	    the same moment, with no RemoteEvents at all.
	  • A strike grows, flashes, flickers and fades (see Lightning/Bolt), the
	    screen brightens, a light flares where it hits, and thunder follows.

	Everything here is visual and only exists on this player's computer.
]]

local RunService = game:GetService("RunService")

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local FastParticles = require(script.Parent.Parent.FastParticles)
local Bolt = require(script.Parent.Parent.Lightning.Bolt)
local Weather = require(script.Parent.Parent.Weather)
local Quality = require(script.Parent.Parent.Quality)
local RainAmbience = require(script.Parent.RainAmbience)

local ZONE_TAG = Common.TAGS.Rain
local FILTER_REFRESH_INTERVAL = 5
local MAX_SPAWNS_PER_FRAME = 120 -- after a long frame, don't dump a burst of drops all at once
local MAX_RIPPLES = 60
local FLAT_CYLINDER = CFrame.Angles(0, 0, math.pi / 2) -- a cylinder lies along X; this stands it up
local THUNDER_SPEED = 1100 -- studs per second (roughly the speed of sound)
local FLASH_NAME = "VisualizedEffects_SkyFlash"

type Strike = {
	Start: number, -- clock time the bolt starts growing
	Timing: Bolt.Timing,
	Position: Vector3,
	Falloff: number, -- 1 = right here, smaller = far away
	Shown: boolean,
}

export type RainZone = {
	Part: BasePart,
	Settings: Settings.Values,
	Folder: Folder,
	Drops: FastParticles.FastParticles,
	Splashes: FastParticles.FastParticles,
	Ripples: FastParticles.FastParticles,
	LastRate: number, -- drops per second right now
	DropDebt: number, -- drops owed (fractions carry over between frames)
	Level: number, -- how hard it's raining right now, 0..1 (eases toward Intensity x weather)
	Ambience: RainAmbience.RainAmbience, -- sound and puddles
	Random: Random,
	RaycastParams: RaycastParams,
	Pending: { Common.Event },
	Due: { Common.Event },
	Connections: { RBXScriptConnection },
	FilterTimer: number,
	Clock: number,
	TimeScale: number,

	Bolt: Bolt.Renderer,
	Flash: ColorCorrectionEffect,
	Light: Part,
	PointLight: PointLight,
	Thunder: Sound,
	StormClock: number, -- the preview's storm time (speeds up with time-lapse)
	LastSlot: number,
	Strike: Strike?,
	StrikeCount: number,
}

local RainZone = {}
RainZone.__index = RainZone
RainZone.TAG = ZONE_TAG

---------------------------------------------------------------------------
-- Creating and destroying
---------------------------------------------------------------------------

function RainZone.new(zonePart: BasePart): RainZone
	local folder = Instance.new("Folder")
	folder.Name = "Rain_" .. zonePart.Name
	folder.Parent = Common.getLocalFolder()

	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	raycastParams.IgnoreWater = false -- rain lands on water (and ripples)

	local flash = Instance.new("ColorCorrectionEffect")
	flash.Name = FLASH_NAME
	flash.Archivable = false -- never saved, even in Studio's preview
	flash.Enabled = false

	local light = Common.newEffectPart("StrikeLight", Vector3.one, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 1)
	local pointLight = Instance.new("PointLight")
	pointLight.Brightness = 0
	pointLight.Shadows = false
	pointLight.Parent = light
	light.Parent = folder

	local thunder = Instance.new("Sound")
	thunder.Name = "Thunder"
	thunder.RollOffMaxDistance = 100000
	thunder.Parent = light

	local boltFolder = Instance.new("Folder")
	boltFolder.Name = "Bolt"
	boltFolder.Parent = folder

	local self: RainZone = setmetatable({
		Part = zonePart,
		Settings = Settings.read(zonePart, Settings.Rain),
		Folder = folder,
		Drops = nil :: any, -- made in createEmitters
		Splashes = nil :: any,
		Ripples = nil :: any,
		LastRate = 0,
		DropDebt = 0,
		Level = 0,
		Ambience = nil :: any,
		Random = Random.new(),
		RaycastParams = raycastParams,
		Pending = {},
		Due = {},
		Connections = {},
		FilterTimer = math.huge,
		Clock = 0,
		TimeScale = 1,

		Bolt = Bolt.newRenderer(boltFolder),
		Flash = flash,
		Light = light,
		PointLight = pointLight,
		Thunder = thunder,
		StormClock = 0,
		LastSlot = -1,
		Strike = nil,
		StrikeCount = 0,
	}, RainZone) :: any

	self:createEmitters()
	self.Ambience = RainAmbience.new(self)

	table.insert(self.Connections, zonePart.AttributeChanged:Connect(function()
		self.Settings = Settings.read(zonePart, Settings.Rain)
		self:applySettings()
		self.Ambience:applySettings()
	end))

	return self
end

function RainZone.destroy(self: RainZone): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	self.Drops:destroy()
	self.Splashes:destroy()
	self.Ripples:destroy()
	self.Bolt:destroy()
	self.Flash:Destroy()
	self.Ambience:destroy()
	Weather.forgetRain(self.Part)
	self.Folder:Destroy()
end

---------------------------------------------------------------------------
-- Rain
---------------------------------------------------------------------------

function RainZone.createEmitters(self: RainZone): ()
	local placeholder = Common.newEffectPart("Drop", Vector3.one, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 0)
	self.Drops = FastParticles.new(self.Folder, placeholder, 0)
	self.Splashes = FastParticles.new(self.Folder, placeholder, 0)

	-- Rings that spread on water: a flat cylinder that grows while it fades.
	self.Ripples = FastParticles.new(self.Folder, placeholder, 0)
	self.Ripples.Scale = NumberSequence.new(0.15, 1)
	self.Ripples.Transparency = NumberSequence.new(0.4, 1)

	self:applySettings()
end

function RainZone.applySettings(self: RainZone): ()
	local settings = self.Settings

	local drop = Common.newEffectPart("Drop", settings.DropSize, settings.DropColor, settings.DropMaterial, settings.DropTransparency)
	self.Drops:setTemplate(drop)
	self.Drops:setCapacity(settings.MaxDrops)

	local orb = Common.newEffectPart("SplashOrb", Vector3.one * settings.SplashSize, settings.SplashColor, Enum.Material.SmoothPlastic, 0.2)
	orb.Shape = Enum.PartType.Ball
	self.Splashes:setTemplate(orb)
	self.Splashes:setCapacity(settings.MaxSplashes)

	local ring = Common.newEffectPart("Ripple", Vector3.new(0.04, 1, 1), settings.SplashColor, Enum.Material.SmoothPlastic, 0.4)
	ring.Shape = Enum.PartType.Cylinder
	local width = settings.RippleSize
	ring.Size = Vector3.new(0.04 / 0.15, width, width) -- stays about 0.04 thick while it grows
	self.Ripples:setTemplate(ring)
	self.Ripples:setCapacity(MAX_RIPPLES)

	self.PointLight.Color = settings.FlashColor
	self.PointLight.Range = settings.FlashLightRange
	self.Thunder.SoundId = settings.ThunderSound
end

-- Starts one drop at `origin`: slanted by the wind, and we already know where
-- (and when) it lands, so its splash is scheduled for that exact moment.
function RainZone.spawnDrop(self: RainZone, origin: Vector3, wind: Vector3): ()
	local settings = self.Settings
	if not Common.keepAtEdge(self.Part, origin, settings.EdgeFade, self.Random) then
		return -- fewer drops near the zone's sides: soft edges
	end
	local velocity = Vector3.new(wind.X, -settings.DropFallSpeed, wind.Z)
	local zoneMin = Common.worldBounds(self.Part.CFrame, self.Part.Size)
	local fallTime = math.max(origin.Y - zoneMin.Y, 0.1) / settings.DropFallSpeed
	local result = workspace:Raycast(origin, velocity * fallTime, self.RaycastParams)

	local lifetime = fallTime
	if result then
		lifetime = result.Distance / velocity.Magnitude
		local onWater = result.Instance:HasTag(Common.TAGS.Water)
		local wantsRipple = onWater and settings.Ripples
		local wantsOrbs = settings.SplashOrbs > 0 and self.Random:NextNumber() < settings.SplashChance
		if wantsRipple or wantsOrbs then
			table.insert(self.Pending, {
				Time = self.Clock + lifetime,
				Position = result.Position,
				Normal = result.Normal,
				OnWater = onWater,
			})
		end
	end
	self.Drops:spawn(self.Clock, origin, velocity, 0, lifetime, true)
end

-- A drop landed: orbs jump up (in a cone around the surface's normal), and on water a ring spreads.
function RainZone.splash(self: RainZone, event: Common.Event): ()
	local settings = self.Settings
	local random = self.Random
	if event.OnWater and settings.Ripples then
		self.Ripples:emit(self.Clock, {
			Origin = event.Position + event.Normal * 0.05,
			Velocity = Vector3.zero,
			Life = 0.6,
			-- A cylinder lies along X; this stands it flat on the surface.
			Rotation = Common.upFrame(Vector3.zero, event.Normal) * FLAT_CYLINDER,
		})
	end
	local orbs = math.floor(settings.SplashOrbs)
	if orbs <= 0 then
		return
	end
	local frame = Common.upFrame(event.Position + event.Normal * (settings.SplashSize * 0.5), event.Normal)
	local gravity = workspace.Gravity * settings.SplashGravity
	for _ = 1, orbs do
		-- Up to 45 degrees off the normal, in a random direction.
		local tilt = math.rad(random:NextNumber(0, 45))
		local turn = random:NextNumber() * 2 * math.pi
		local direction = frame:VectorToWorldSpace(Vector3.new(math.sin(tilt) * math.cos(turn), math.cos(tilt), math.sin(tilt) * math.sin(turn)))
		local speed = settings.SplashSpeed * random:NextNumber(0.5, 1)
		local lifetime = settings.SplashLifetime * random:NextNumber(0.6, 1)
		self.Splashes:spawn(self.Clock, frame.Position, direction * speed, gravity, lifetime, false)
	end
end

function RainZone.updateRain(self: RainZone, cameraFrame: CFrame, deltaTime: number): ()
	local settings = self.Settings
	local cameraPosition = cameraFrame.Position
	local radius = settings.DropSpawnRadius
	local height = settings.DropSpawnHeight

	-- How hard it's raining: Intensity x the weather, eased so it never pops.
	self.Level = Common.approach(self.Level, Common.zoneLevel(settings, "Rain"), deltaTime, 3)
	Weather.reportRain(self.Part, self.Level)

	-- Drops drift with the wind (this zone's own plus the shared wind), so spawn them upwind.
	local wind = settings.Wind + Common.zoneWind(settings)
	local shift = -Vector3.new(wind.X, 0, wind.Z) * (height / settings.DropFallSpeed)
	local cframe, size, share = Common.spawnArea(self.Part, cameraPosition, radius, height, shift)

	local perSecond = 0
	if cframe then
		local area = share * 4 * radius * radius
		perSecond = settings.RainRate * self.Level * area / 10000 * self.TimeScale * Quality.level()
	end
	self.LastRate = perSecond

	-- New drops: random spots on the spawn area (fractions of a drop carry over).
	self.DropDebt = math.min(self.DropDebt + perSecond * deltaTime, MAX_SPAWNS_PER_FRAME)
	if cframe then
		local random = self.Random
		while self.DropDebt >= 1 do
			self.DropDebt -= 1
			local offset = Vector3.new(random:NextNumber(-0.5, 0.5) * size.X, 0, random:NextNumber(-0.5, 0.5) * size.Z)
			self:spawnDrop(cframe:PointToWorldSpace(offset), wind)
		end
	end

	Common.takeDue(self.Pending, self.Clock, self.Due)
	for _, event in self.Due do
		self:splash(event)
	end
	table.clear(self.Due)

	self.Drops:update(self.Clock, cameraFrame)
	self.Splashes:update(self.Clock, cameraFrame)
	self.Ripples:update(self.Clock, cameraFrame)
end

---------------------------------------------------------------------------
-- Lightning
---------------------------------------------------------------------------

-- The storm's clock: the server's time in-game (the same for every player),
-- or the preview's own clock in Studio.
function RainZone.stormTime(self: RainZone): number
	if RunService:IsRunning() then
		return workspace:GetServerTimeNow()
	end
	return self.StormClock
end

-- Decides this time slot's strike, from the seed and slot number alone.
function RainZone.planStrike(self: RainZone, slot: number): ()
	local settings = self.Settings
	local every = settings.StrikeEvery
	local random = Random.new(math.floor(settings.Seed) * 7919 + slot)
	-- Following the weather, lightning only strikes in stormy weather.
	local stormy = if settings.FollowWeather then Weather.levels().Lightning else 1
	if random:NextNumber() >= settings.StrikeChance * stormy then
		self.Strike = nil
		return
	end

	local start = slot * every + random:NextNumber(0.1, 0.9) * every
	local half = self.Part.Size / 2
	local spot = self.Part.CFrame:PointToWorldSpace(Vector3.new(
		random:NextNumber(-half.X, half.X),
		half.Y,
		random:NextNumber(-half.Z, half.Z)
	))
	local boltSeed = random:NextInteger(1, 2 ^ 30)

	-- Find the ground under the spot (anything solid in the zone).
	local ground = workspace:Raycast(spot, Vector3.new(0, -self.Part.Size.Y - 2000, 0), self.RaycastParams)
	local target = if ground then ground.Position else spot - Vector3.new(0, self.Part.Size.Y, 0)
	local lean = Vector3.new(random:NextNumber(-0.15, 0.15), 1, random:NextNumber(-0.15, 0.15))
	local from = target + lean * settings.BoltHeight

	local timing = Bolt.timing(settings :: any)
	local shape = Bolt.generate(settings :: any, boltSeed, from, target)
	self.Bolt:draw(shape, timing, { Color = settings.BoltColor, Material = settings.BoltMaterial })

	self.Strike = {
		Start = start,
		Timing = timing,
		Position = target,
		Falloff = 1,
		Shown = false,
	}
end

function RainZone.updateLightning(self: RainZone, cameraPosition: Vector3): ()
	local settings = self.Settings
	if not settings.Lightning then
		if self.Strike then
			self.Bolt:hide()
			self.Strike = nil
		end
		self.Flash.Enabled = false
		self.PointLight.Brightness = 0
		return
	end

	local now = self:stormTime()
	local slot = math.floor(now / settings.StrikeEvery)
	if slot ~= self.LastSlot then
		-- Don't cut off a bolt that is still fading from the previous slot.
		local current = self.Strike
		if not (current and current.Shown and now - current.Start < current.Timing.Total) then
			self.LastSlot = slot
			self:planStrike(slot)
		end
	end

	local strike = self.Strike
	if not strike then
		return
	end
	local time = now - strike.Start
	if time < 0 then
		return
	end
	if not strike.Shown and time > strike.Timing.Total then
		-- Already over (e.g. this player joined after it): skip it quietly.
		self.Bolt:hide()
		self.Strike = nil
		return
	end

	if not strike.Shown then
		strike.Shown = true
		self.StrikeCount += 1
		local distance = (strike.Position - cameraPosition).Magnitude
		strike.Falloff = math.clamp(1 - distance / (settings.BoltHeight * 8), 0.25, 1)
		self.Light.CFrame = CFrame.new(strike.Position + Vector3.new(0, 4, 0))

		-- Thunder: later and quieter the farther away it is. Not in Studio's editor.
		if settings.ThunderSound ~= "" and RunService:IsRunning() then
			local volume = settings.ThunderVolume * strike.Falloff
			task.delay(distance / THUNDER_SPEED, function()
				if self.Thunder.Parent then
					self.Thunder.Volume = volume
					self.Thunder.PlaybackSpeed = 0.9 + 0.2 * self.Random:NextNumber()
					self.Thunder:Play()
				end
			end)
		end
	end

	local alive = self.Bolt:update(time)
	local brightness = if alive then Bolt.brightnessAt(strike.Timing, time) * strike.Falloff else 0

	-- Sky flash: the whole screen brightens for a moment.
	local camera = workspace.CurrentCamera
	if camera and self.Flash.Parent ~= camera then
		self.Flash.Parent = camera
	end
	local flash = brightness * settings.SkyFlash
	Weather.reportFlash(brightness) -- fog lights up with it
	self.Flash.Enabled = flash > 0.001
	self.Flash.Brightness = flash * 0.35
	self.Flash.Contrast = -flash * 0.15
	self.Flash.TintColor = Color3.new(1, 1, 1):Lerp(settings.FlashColor, math.clamp(flash, 0, 1))
	self.PointLight.Brightness = if settings.FlashLightRange > 0 then brightness * 8 else 0

	if not alive then
		self.Strike = nil
	end
end

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------

function RainZone.update(self: RainZone, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	self.Clock += deltaTime
	self.StormClock += deltaTime * self.TimeScale

	self.FilterTimer += deltaTime
	if self.FilterTimer >= FILTER_REFRESH_INTERVAL then
		self.FilterTimer = 0
		Common.refreshRaycastFilter(self.RaycastParams)
	end

	local cameraPosition = camera.CFrame.Position
	self:updateRain(camera.CFrame, deltaTime)
	self:updateLightning(cameraPosition)
	self.Ambience:update(deltaTime, self.Level, camera.CFrame)
end

-- Handy numbers for testing.
function RainZone.getStats(self: RainZone): { [string]: number }
	return {
		Drops = self.Drops:count(),
		Splashes = self.Splashes:count() + self.Ripples:count(),
		PendingSplashes = #self.Pending,
		Rate = self.LastRate,
		Strikes = self.StrikeCount,
		BoltParts = self.Bolt.Used,
	}
end

return RainZone
