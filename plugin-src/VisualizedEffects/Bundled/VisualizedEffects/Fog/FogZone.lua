--!strict
--[[
	FogZone
	=======
	Runs ONE fog zone on a player's computer.

	A fog zone is a box part tagged "VisualizedFogZone". Its attributes hold the
	settings (see Settings.Fog).

	  • Puffs: big see-through rounded blocks form near the camera, settle just above the
	    ground (one raycast each), drift with the wind, then fade away. Where
	    puffs overlap the fog gets thicker, so it looks patchy and alive.
	  • Camera fog (in-game only): while the camera is inside the zone, Roblox's
	    own distance fog rolls in on this player's screen, and rolls back out
	    when they leave. With several fog zones, the thickest one wins.

	Everything here is visual and only exists on this player's computer.
]]

local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local FastParticles = require(script.Parent.Parent.FastParticles)
local Weather = require(script.Parent.Parent.Weather)
local Quality = require(script.Parent.Parent.Quality)

local ZONE_TAG = Common.TAGS.Fog
local FILTER_REFRESH_INTERVAL = 5
local MAX_SPAWNS_PER_FRAME = 20
local THICKNESS_STEPS = 10 -- the puffs' see-through-ness is updated in this many steps
-- Where rain is measured over the fog in view (fractions of its size).
local RAIN_SAMPLES = {
	Vector3.zero,
	Vector3.new(0.35, 0, 0.35),
	Vector3.new(-0.35, 0, 0.35),
	Vector3.new(0.35, 0, -0.35),
	Vector3.new(-0.35, 0, -0.35),
}
local GLOW_COLOR = Color3.fromRGB(235, 240, 255)

export type FogZone = {
	Part: BasePart,
	Settings: Settings.Values,
	Folder: Folder,
	Puffs: FastParticles.FastParticles,
	LastRate: number, -- puffs per second right now
	PuffDebt: number, -- puffs owed (fractions carry over between frames)
	Clock: number,
	Random: Random,
	RaycastParams: RaycastParams,
	Connections: { RBXScriptConnection },
	FilterTimer: number,
	TimeScale: number,
	Blend: number, -- 0..1: how much this zone's camera fog is showing
	Level: number, -- how thick the fog is right now, 0..1 (Intensity x weather x reactions)
	ThickStep: number, -- which thickness step the puffs were last given
	Glow: number, -- how lit up the puffs are by lightning right now
}

local FogZone = {}
FogZone.__index = FogZone
FogZone.TAG = ZONE_TAG

---------------------------------------------------------------------------
-- Camera fog, shared by every fog zone
---------------------------------------------------------------------------

-- The game's own fog settings, remembered while any zone's fog is showing.
type SavedFog = {
	FogEnd: number,
	FogStart: number,
	FogColor: Color3,
	Density: number?,
	AtmosphereColor: Color3?,
}

local savedFog: SavedFog? = nil
local blends: { [FogZone]: number } = {}

local function atmosphere(): Atmosphere?
	return Lighting:FindFirstChildOfClass("Atmosphere")
end

-- Applies the thickest zone's camera fog (or puts the game's fog back).
local function applyCameraFog(): ()
	local strongest: FogZone? = nil
	local strongestBlend = 0
	for zone, blend in blends do
		if blend > strongestBlend then
			strongest, strongestBlend = zone, blend
		end
	end

	if not strongest then
		if savedFog then
			Lighting.FogEnd = savedFog.FogEnd
			Lighting.FogStart = savedFog.FogStart
			Lighting.FogColor = savedFog.FogColor
			local air = atmosphere()
			if air and savedFog.Density and savedFog.AtmosphereColor then
				air.Density = savedFog.Density
				air.Color = savedFog.AtmosphereColor
			end
			savedFog = nil
		end
		return
	end

	local air = atmosphere()
	if not savedFog then
		savedFog = {
			FogEnd = Lighting.FogEnd,
			FogStart = Lighting.FogStart,
			FogColor = Lighting.FogColor,
			Density = if air then air.Density else nil,
			AtmosphereColor = if air then air.Color else nil,
		}
	end
	local saved = savedFog :: SavedFog
	local settings = strongest.Settings
	local fogEnd = settings.FogEnd
	local t = strongestBlend

	Lighting.FogEnd = saved.FogEnd + (fogEnd - saved.FogEnd) * t
	Lighting.FogStart = saved.FogStart + (fogEnd * 0.1 - saved.FogStart) * t
	Lighting.FogColor = saved.FogColor:Lerp(settings.FogColor, t)

	-- With an Atmosphere, Roblox ignores FogEnd, so thicken the atmosphere instead.
	if air and saved.Density and saved.AtmosphereColor then
		local density = math.clamp(150 / fogEnd, 0.05, 0.95)
		air.Density = saved.Density + (density - saved.Density) * t
		air.Color = saved.AtmosphereColor:Lerp(settings.FogColor, t)
	end
end

---------------------------------------------------------------------------
-- Creating and destroying
---------------------------------------------------------------------------

function FogZone.new(zonePart: BasePart): FogZone
	local folder = Instance.new("Folder")
	folder.Name = "Fog_" .. zonePart.Name
	folder.Parent = Common.getLocalFolder()

	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	raycastParams.IgnoreWater = false

	local placeholder = Common.newEffectPart("FogPuff", Vector3.one, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 1)

	local self: FogZone = setmetatable({
		Part = zonePart,
		Settings = Settings.read(zonePart, Settings.Fog),
		Folder = folder,
		Puffs = FastParticles.new(folder, placeholder, 0),
		LastRate = 0,
		PuffDebt = 0,
		Clock = 0,
		Random = Random.new(),
		RaycastParams = raycastParams,
		Connections = {},
		FilterTimer = math.huge,
		TimeScale = 1,
		Blend = 0,
		Level = 0,
		ThickStep = -1,
		Glow = 0,
	}, FogZone) :: any

	-- Fog drifts slowly: 15 moves a second look the same as 60 and cost a quarter.
	self.Puffs.Interval = 1 / 15
	self.Puffs.Steps = 10
	self:applySettings()

	table.insert(self.Connections, zonePart.AttributeChanged:Connect(function()
		self.Settings = Settings.read(zonePart, Settings.Fog)
		self:applySettings()
	end))

	return self
end

function FogZone.destroy(self: FogZone): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	self.Puffs:destroy()
	blends[self] = nil
	if RunService:IsRunning() then
		applyCameraFog()
	end
	self.Folder:Destroy()
end

---------------------------------------------------------------------------
-- Puffs
---------------------------------------------------------------------------

function FogZone.applySettings(self: FogZone): ()
	local settings = self.Settings
	local puff = Common.newEffectPart("FogPuff", settings.PuffSize, settings.FogColor, settings.FogMaterial, 1)
	if settings.FogShape == "Rounded" then
		Common.makeRounded(puff, settings.PuffSize) -- soft rounded blocks, no hard corners
	end
	self.Puffs:setTemplate(puff)
	self.Puffs:setCapacity(settings.MaxPuffs)

	self.ThickStep = -1 -- rebuild the fade with the new settings
	self.Glow = 0
end

-- Each puff fades in, holds, and fades out. Thinner fog (rain, wind, a light
-- preset) means more see-through puffs, not just fewer of them.
function FogZone.updateThickness(self: FogZone): ()
	local settings = self.Settings
	local step = math.floor(math.clamp(self.Level, 0, 1) * THICKNESS_STEPS + 0.5)
	if step == self.ThickStep then
		return
	end
	self.ThickStep = step
	local strength = 0.35 + 0.65 * step / THICKNESS_STEPS
	local thickest = 1 - (1 - settings.FogTransparency) * strength
	local fade = math.clamp(settings.FadeTime / settings.PuffLifetime, 0.01, 0.49)
	self.Puffs.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(fade, thickest),
		NumberSequenceKeypoint.new(1 - fade, thickest),
		NumberSequenceKeypoint.new(1, 1),
	})
end

-- Lightning lights the fog up for a moment (only the parts' color changes).
function FogZone.updateGlow(self: FogZone): ()
	local settings = self.Settings
	local glow = if settings.LightningGlow then Weather.flash() else 0
	if math.abs(glow - self.Glow) < 0.08 and not (glow == 0 and self.Glow ~= 0) then
		return
	end
	self.Glow = glow
	local color = settings.FogColor:Lerp(GLOW_COLOR, math.clamp(glow * 0.85, 0, 1))
	for _, puff in self.Puffs.Active do
		puff.Part.Color = color
	end
end

-- A new puff at `spawn` (top of the zone): settle it above the ground below,
-- give it its own size, a drift and a random turn.
function FogZone.spawnPuff(self: FogZone, spawn: Vector3): ()
	local settings = self.Settings
	local random = self.Random
	if not Common.keepAtEdge(self.Part, spawn, settings.EdgeFade, random) then
		return -- fewer puffs near the zone's sides: soft edges
	end

	local zoneMin = Common.worldBounds(self.Part.CFrame, self.Part.Size)
	local result = workspace:Raycast(spawn, Vector3.new(0, -(spawn.Y - zoneMin.Y), 0), self.RaycastParams)
	local groundY = if result then result.Position.Y else zoneMin.Y
	local y = groundY + settings.Height + random:NextNumber() * settings.HeightVariation

	local variation = settings.SizeVariation
	local function vary(size: number): number
		return math.max(size * (1 + random:NextNumber(-variation, variation)), 0.1)
	end
	local base = settings.PuffSize

	self.Puffs:emit(self.Clock, {
		Origin = Vector3.new(spawn.X, y, spawn.Z),
		-- Its own drift plus half the shared wind (fog is heavy, it lags the wind).
		Velocity = (settings.Drift + Common.zoneWind(settings) * 0.5) * random:NextNumber(0.7, 1.3),
		Life = settings.PuffLifetime * random:NextNumber(0.85, 1.15),
		Rotation = CFrame.Angles(0, random:NextNumber() * 2 * math.pi, 0),
		Size = Vector3.new(vary(base.X), vary(base.Y), vary(base.Z)),
	})
end

function FogZone.updatePuffs(self: FogZone, cameraFrame: CFrame, deltaTime: number): ()
	local settings = self.Settings
	local radius = settings.SpawnRadius

	-- How thick: Intensity x the weather, thinned by rain (rain washes mist out)
	-- and by strong wind (it blows fog away). Eased, so it changes smoothly.
	-- Spawn from the zone's top: each puff then settles above the ground below it.
	local cframe, size, share = Common.spawnArea(self.Part, cameraFrame.Position, radius, self.Part.Size.Y)

	local target = Common.zoneLevel(settings, "Fog")
	if settings.RainThinsFog and cframe then
		-- How much of the fog in view has rain falling on it: the middle and four
		-- points around it, so rain over part of the fog thins it part way.
		local rain = 0
		for _, offset in RAIN_SAMPLES do
			rain += Weather.rainAt(cframe:PointToWorldSpace(offset * size))
		end
		target *= 1 - 0.75 * rain / #RAIN_SAMPLES
	end
	if settings.WindThinsFog then
		target *= math.clamp(1 - Common.zoneWind(settings).Magnitude / 45, 0.25, 1)
	end
	self.Level = Common.approach(self.Level, target, deltaTime, 4)
	self:updateThickness()
	self:updateGlow()

	local perSecond = 0
	if cframe then
		local area = share * 4 * radius * radius
		perSecond = settings.PuffRate * self.Level * area / 10000 * self.TimeScale * Quality.level()
	end
	self.LastRate = perSecond
	self.PuffDebt = math.min(self.PuffDebt + perSecond * deltaTime, MAX_SPAWNS_PER_FRAME)
	if cframe then
		local random = self.Random
		while self.PuffDebt >= 1 do
			self.PuffDebt -= 1
			self:spawnPuff(cframe:PointToWorldSpace(Vector3.new(
				random:NextNumber(-0.5, 0.5) * size.X,
				0,
				random:NextNumber(-0.5, 0.5) * size.Z
			)))
		end
	end

	self.Puffs:update(self.Clock, cameraFrame)
end

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------

function FogZone.update(self: FogZone, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	self.FilterTimer += deltaTime
	if self.FilterTimer >= FILTER_REFRESH_INTERVAL then
		self.FilterTimer = 0
		Common.refreshRaycastFilter(self.RaycastParams)
	end

	local cameraPosition = camera.CFrame.Position
	self.Clock += deltaTime
	self:updatePuffs(camera.CFrame, deltaTime)

	-- Camera fog only in a running game: in Studio's editor, changing Lighting
	-- would be saved into the place.
	if RunService:IsRunning() then
		local settings = self.Settings
		local inside = self.Part.CFrame:PointToObjectSpace(cameraPosition)
		local half = self.Part.Size / 2
		local isInside = math.abs(inside.X) <= half.X and math.abs(inside.Y) <= half.Y and math.abs(inside.Z) <= half.Z
		local target = if isInside and settings.CameraFog then self.Level else 0
		local step = if settings.BlendTime > 0 then deltaTime / settings.BlendTime else 1
		if self.Blend < target then
			self.Blend = math.min(self.Blend + step, target)
		elseif self.Blend > target then
			self.Blend = math.max(self.Blend - step, target)
		end
		local previous = blends[self]
		blends[self] = if self.Blend > 0 then self.Blend else nil
		if self.Blend > 0 or previous then
			applyCameraFog()
		end
	end
end

function FogZone.getStats(self: FogZone): { [string]: number }
	return { Puffs = self.Puffs:count(), Rate = self.LastRate, CameraFog = self.Blend, Level = self.Level, Glow = self.Glow }
end

return FogZone
