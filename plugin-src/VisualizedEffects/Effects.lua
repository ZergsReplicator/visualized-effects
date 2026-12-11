--!strict
--[[
	Effects
	=======
	Finds the effects in the open place, and creates new ones.

	An effect is a normal part with a tag ("VisualizedSnowZone") and its
	settings stored as attributes. The runtime (see Runtime.luau) is what
	makes it work in-game.
]]

local CollectionService = game:GetService("CollectionService")

local Runtime = require(script.Parent.Runtime)
local Icons = require(script.Parent.Icons)

local Effects = {}

Effects.SNOW_TAG = "VisualizedSnowZone"
Effects.LEAVES_TAG = "VisualizedLeavesZone"
Effects.RAIN_TAG = "VisualizedRainZone"
Effects.FOG_TAG = "VisualizedFogZone"
Effects.WATER_TAG = "VisualizedWater"
Effects.WATERFALL_TAG = "VisualizedWaterfall"
Effects.WEATHER_TAG = "VisualizedWeather"
Effects.EMITTER_TAG = "VisualizedEmitter"

-- How "+ Add" makes a new effect of this kind:
--   Zone   = an invisible box; the effect happens inside it
--   Water  = a visible see-through blue block that IS the water
--   Source = a small invisible box; water pours out of its front face
--   Director = a small invisible box that controls the weather everywhere (one per place)
--   Emitter  = a small invisible box just above the ground; particles fly out of it
export type Shape = "Zone" | "Water" | "Source" | "Director" | "Emitter"

export type Kind = {
	Tag: string,
	DisplayName: string,
	BaseName: string, -- new zones are named this, then this2, this3...
	Icon: string, -- an image (see Icons)
	SettingsKey: string, -- which list in the runtime's Settings module
	RuntimePath: { string }, -- where its zone module is inside the runtime
	Description: string, -- shown when you hover "+ Add"
	Shape: Shape,
	Size: Vector3, -- size of a new one
}

-- Every kind of effect the plugin knows about. Wind goes here later.
Effects.Kinds = {
	{
		Tag = Effects.SNOW_TAG,
		DisplayName = "Snow Zone",
		BaseName = "SnowZone",
		Icon = Icons.Snow,
		SettingsKey = "Snow",
		RuntimePath = { "Snow", "SnowZone" },
		Description = "Snow falls inside the box and piles up in blocks where it lands.",
		Shape = "Zone",
		Size = Vector3.new(120, 60, 120),
	},
	{
		Tag = Effects.LEAVES_TAG,
		DisplayName = "Leaves Zone",
		BaseName = "LeavesZone",
		Icon = Icons.Leaves,
		SettingsKey = "Leaves",
		RuntimePath = { "Leaves", "LeafZone" },
		Description = "Leaves tumble down inside the box, land, and fade away.",
		Shape = "Zone",
		Size = Vector3.new(120, 60, 120),
	},
	{
		Tag = Effects.RAIN_TAG,
		DisplayName = "Rain & Storm Zone",
		BaseName = "RainZone",
		Icon = Icons.Lightning,
		SettingsKey = "Rain",
		RuntimePath = { "Rain", "RainZone" },
		Description = "Rain with splashing drops and ripples on water, plus lightning that every player sees at the same moment.",
		Shape = "Zone",
		Size = Vector3.new(160, 80, 160),
	},
	{
		Tag = Effects.FOG_TAG,
		DisplayName = "Fog Zone",
		BaseName = "FogZone",
		Icon = Icons.Fog,
		SettingsKey = "Fog",
		RuntimePath = { "Fog", "FogZone" },
		Description = "Drifting banks of fog that hug the ground. In-game the distance fogs over when you walk in.",
		Shape = "Zone",
		Size = Vector3.new(160, 40, 160),
	},
	{
		Tag = Effects.WATER_TAG,
		DisplayName = "Water",
		BaseName = "Water",
		Icon = Icons.WaterDrop,
		SettingsKey = "Water",
		RuntimePath = { "Water", "WaterBody" },
		Description = "A block of water with flowing textures, gentle waves and ripples. Resize it into a pond, a river or a waterfall sheet.",
		Shape = "Water",
		Size = Vector3.new(24, 4, 24),
	},
	{
		Tag = Effects.WATERFALL_TAG,
		DisplayName = "Waterfall",
		BaseName = "Waterfall",
		Icon = Icons.WaterDrop,
		SettingsKey = "Waterfall",
		RuntimePath = { "Water", "Waterfall" },
		Description = "Water pours out of the box's front face, arcs down, splashes and sends up mist. Put it at the lip of a cliff.",
		Shape = "Source",
		Size = Vector3.new(8, 1, 1),
	},
	{
		Tag = Effects.WEATHER_TAG,
		DisplayName = "Weather Director",
		BaseName = "WeatherDirector",
		Icon = Icons.Wind,
		SettingsKey = "Weather",
		RuntimePath = { "Weather", "Director" },
		Description = "One per place: picks the weather (Clear, Rain, Thunderstorm, Blizzard...), the shared wind and the sky's mood. Every zone follows it, and it can change the weather on a schedule.",
		Shape = "Director",
		Size = Vector3.new(6, 6, 6),
	},
	{
		Tag = Effects.EMITTER_TAG,
		DisplayName = "Particle Emitter",
		BaseName = "ParticleEmitter",
		Icon = Icons.Particles,
		SettingsKey = "Emitter",
		RuntimePath = { "Particles", "Emitter" },
		Description = "3D particles (real parts) fly out of the box: sparks, smoke, magic dust, confetti, fountains... Pick a Preset to start. Scripts can burst it: effect:Emit(30).",
		Shape = "Emitter",
		Size = Vector3.new(2, 2, 2),
	},
} :: { Kind }
local WATER_COLOR = Color3.fromRGB(13, 105, 172)

local loadedSettings: any = nil

-- The runtime's Settings module (every setting, default and tooltip).
-- Always the plugin's own bundled copy: the plugin never runs the place's code.
function Effects.getSettings(): any
	if not loadedSettings then
		loadedSettings = require(Runtime.bundled():FindFirstChild("Settings") :: ModuleScript) :: any
	end
	return loadedSettings
end

-- Which kind an instance is, or nil if it isn't an effect.
function Effects.kindOf(instance: Instance): Kind?
	for _, kind in Effects.Kinds do
		if instance:HasTag(kind.Tag) then
			return kind
		end
	end
	return nil
end

-- Every effect in the place, sorted by name.
function Effects.list(): { BasePart }
	local found: { BasePart } = {}
	for _, kind in Effects.Kinds do
		for _, instance in CollectionService:GetTagged(kind.Tag) do
			if instance:IsA("BasePart") and instance:IsDescendantOf(workspace) then
				table.insert(found, instance)
			end
		end
	end
	table.sort(found, function(a, b)
		return a.Name < b.Name
	end)
	return found
end

-- A name that isn't used yet: "SnowZone", "SnowZone2", ...
local function uniqueName(base: string): string
	local name = base
	local number = 1
	while workspace:FindFirstChild(name, true) do
		number += 1
		name = base .. number
	end
	return name
end

-- The Weather Director in this place, if there is one (there should only be one).
function Effects.findDirector(): BasePart?
	for _, instance in CollectionService:GetTagged(Effects.WEATHER_TAG) do
		if instance:IsA("BasePart") and instance:IsDescendantOf(workspace) then
			return instance
		end
	end
	return nil
end

-- A brand-new game gets the runtime so the effect works in-game. An existing
-- copy is left alone here; the editor offers "Update" when it differs.
local function ensureRuntime(): ()
	if Runtime.status() == "Missing" then
		Runtime.install()
	end
end

-- Creates a zone of this kind on the ground in front of the camera. Returns the new zone.
function Effects.createZone(kind: Kind): BasePart
	local settingsModule = Effects.getSettings()
	local settingsList = settingsModule[kind.SettingsKey]
	assert(settingsList, `The runtime has no {kind.SettingsKey} settings.`)

	local camera = workspace.CurrentCamera
	local ground = camera.Focus.Position

	-- Find the ground straight ahead of the camera.
	local hit = workspace:Raycast(camera.CFrame.Position, camera.CFrame.LookVector * 2000)
	if hit then
		ground = hit.Position
	end

	local size = kind.Size
	local zone = Instance.new("Part")
	zone.Name = uniqueName(kind.BaseName)
	zone.Size = size
	zone.Anchored = true
	zone.CanCollide = false
	zone.CanTouch = false
	zone.TopSurface = Enum.SurfaceType.Smooth
	zone.BottomSurface = Enum.SurfaceType.Smooth

	-- Facing the same way as the camera (flattened), so a waterfall pours away from you.
	local look = camera.CFrame.LookVector * Vector3.new(1, 0, 1)
	local facing = if look.Magnitude > 1e-3 then CFrame.lookAlong(Vector3.zero, look.Unit) else CFrame.new()

	if kind.Shape == "Water" then
		-- The part IS the water: see-through blue, sunk halfway into the ground.
		-- Raycasts can hit it, so rain makes ripples on it.
		zone.CFrame = CFrame.new(ground + Vector3.new(0, size.Y / 2 - 2, 0))
		zone.Color = WATER_COLOR
		zone.Material = Enum.Material.SmoothPlastic
		zone.Transparency = 0.4
		zone.CanQuery = true
	elseif kind.Shape == "Director" then
		-- A small invisible box above the ground (where it is doesn't matter).
		zone.CFrame = CFrame.new(ground + Vector3.new(0, 15, 0))
		zone.Transparency = 1
		zone.CanQuery = false
	elseif kind.Shape == "Emitter" then
		-- A small invisible box just above the ground: particles come out of it.
		zone.CFrame = CFrame.new(ground + Vector3.new(0, size.Y / 2 + 1, 0)) * facing
		zone.Transparency = 1
		zone.CanQuery = false
	elseif kind.Shape == "Source" then
		-- A small invisible box 20 studs up: water pours from its front face.
		zone.CFrame = CFrame.new(ground + Vector3.new(0, 20, 0)) * facing
		zone.Transparency = 1
		zone.CanQuery = false
	else
		-- The bottom sits a little below the ground, so the ground is inside the zone.
		zone.CFrame = CFrame.new(ground + Vector3.new(0, size.Y / 2 - 2, 0))
		zone.Transparency = 1
		zone.CanQuery = false
	end

	zone:AddTag(kind.Tag)
	settingsModule.fillMissing(zone, settingsList)
	if kind.Tag == Effects.RAIN_TAG then
		-- Each storm gets its own lightning pattern.
		zone:SetAttribute("Seed", Random.new():NextInteger(1, 1e9))
	end
	zone.Parent = workspace

	ensureRuntime()
	return zone
end

-- Removes an effect. Call inside Session.record so it can be undone.
-- A Water effect is usually your own build (a pond, a river), so only the
-- effect is taken off and the part stays. Every other effect is an invisible
-- box made by the plugin, so the box itself is removed.
-- Returns true if the part itself was removed.
function Effects.remove(effect: BasePart): boolean
	local kind = Effects.kindOf(effect)
	if kind and kind.Shape == "Water" then
		effect:RemoveTag(kind.Tag)
		local settingsList = Effects.getSettings()[kind.SettingsKey]
		for _, setting in settingsList do
			effect:SetAttribute(setting.Name, nil)
		end
		return false
	end
	effect.Parent = nil -- (not Destroy, so Ctrl+Z can bring it back)
	return true
end

-- Turns the selected parts into water (for water you've already built, like a
-- river or a waterfall sheet). Returns how many parts were changed.
function Effects.makeWater(parts: { Instance }): number
	local settingsModule = Effects.getSettings()
	local count = 0
	for _, instance in parts do
		if instance:IsA("BasePart") and not Effects.kindOf(instance) then
			instance:AddTag(Effects.WATER_TAG)
			settingsModule.fillMissing(instance, settingsModule.Water)
			count += 1
		end
	end
	if count > 0 then
		ensureRuntime()
	end
	return count
end

return Effects
