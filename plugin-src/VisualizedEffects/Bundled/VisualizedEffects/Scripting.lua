--!strict
--[[
	Scripting
	=========
	Make and control effects from your own scripts. Everything the plugin can
	do by hand, a script can do too. (You use these through the main module:
	require(ReplicatedStorage.VisualizedEffects).create(...) and so on.)

	Where you call it decides who sees it:
	  • a Script (server)       -> every player sees it
	  • a LocalScript (client)  -> only that player sees it
	No RemoteEvents are needed or used.

	Quick tour:

	    local VisualizedEffects = require(game.ReplicatedStorage.VisualizedEffects)

	    -- Make effects
	    local rain = VisualizedEffects.create("Rain", { Position = Vector3.new(0, 40, 0), Preset = "Thunderstorm" })
	    local fire = VisualizedEffects.create("Emitter", { Position = Vector3.new(10, 3, 0), Preset = "Sparks" })

	    -- Change them (any setting the plugin shows; hover a setting in the plugin to see its name)
	    rain:Set("Intensity", 40)
	    fire:Set({ Rate = 80, Speed = 30, ParticleColor = Color3.fromRGB(255, 120, 0) })

	    -- Switch them on and off, burst, remove
	    rain:Disable()
	    rain:Enable()
	    fire:Emit(50)          -- 50 particles right now
	    fire:Destroy()

	    -- One-off bursts (the emitter cleans itself up)
	    VisualizedEffects.burst(Vector3.new(0, 5, 0), "Confetti burst", 80)

	    -- Effects made in the plugin
	    local snow = VisualizedEffects.find("SnowZone")       -- by name
	    local same = VisualizedEffects.get(workspace.SnowZone) -- by part

	    -- Weather everywhere
	    VisualizedEffects.setWeather("Blizzard")
	    VisualizedEffects.setWind(90, 1.5)                      -- toward +X, 1.5x as strong

	    -- Not sure what a setting is called? Print them all:
	    print(VisualizedEffects.describe("Emitter"))

	Mistakes (a setting name that doesn't exist, a number where a color goes,
	a preset that isn't there) stop with a message that says what's wrong and
	what would work, instead of failing quietly.
]]

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Settings = require(script.Parent.Settings)
local Weather = require(script.Parent.Weather)

local Scripting = {}

---------------------------------------------------------------------------
-- The kinds of effect
---------------------------------------------------------------------------

export type Kind = "Snow" | "Leaves" | "Rain" | "Fog" | "Water" | "Waterfall" | "Weather" | "Emitter"

type KindInfo = {
	Tag: string,
	Name: string, -- what a new one is called
	Size: Vector3, -- size of a new one
	Description: string,
}

local KINDS: { [string]: KindInfo } = {
	Snow = {
		Tag = "VisualizedSnowZone", Name = "SnowZone", Size = Vector3.new(120, 60, 120),
		Description = "Snow falls inside the box and piles up where it lands.",
	},
	Leaves = {
		Tag = "VisualizedLeavesZone", Name = "LeavesZone", Size = Vector3.new(120, 60, 120),
		Description = "Leaves tumble down inside the box, land, and fade away.",
	},
	Rain = {
		Tag = "VisualizedRainZone", Name = "RainZone", Size = Vector3.new(160, 80, 160),
		Description = "Rain with splashes and ripples, plus lightning.",
	},
	Fog = {
		Tag = "VisualizedFogZone", Name = "FogZone", Size = Vector3.new(160, 40, 160),
		Description = "Drifting fog banks near the ground.",
	},
	Water = {
		Tag = "VisualizedWater", Name = "Water", Size = Vector3.new(24, 4, 24),
		Description = "The part itself becomes moving water (flowing texture, waves, ripples).",
	},
	Waterfall = {
		Tag = "VisualizedWaterfall", Name = "Waterfall", Size = Vector3.new(8, 1, 1),
		Description = "Water pours out of the box's front face.",
	},
	Weather = {
		Tag = "VisualizedWeather", Name = "WeatherDirector", Size = Vector3.new(6, 6, 6),
		Description = "One per place: the weather, wind and sky every zone follows.",
	},
	Emitter = {
		Tag = "VisualizedEmitter", Name = "ParticleEmitter", Size = Vector3.new(2, 2, 2),
		Description = "3D particles (real parts) fly out of the box.",
	},
}

local KIND_ORDER = { "Snow", "Leaves", "Rain", "Fog", "Water", "Waterfall", "Weather", "Emitter" }

-- How many particles one Emit or burst may ask for.
local MAX_BURST = 1000

-- A burst emitter is removed this many seconds after its last particle is gone.
local BURST_CLEANUP_MARGIN = 2

local WATER_COLOR = Color3.fromRGB(13, 105, 172)

---------------------------------------------------------------------------
-- Helpful errors
---------------------------------------------------------------------------

-- "Snow" from "snow" / "SNOW"; nil if there's no such name.
local function matchName(names: { string }, wanted: string): string?
	local lower = string.lower(wanted)
	for _, name in names do
		if string.lower(name) == lower then
			return name
		end
	end
	return nil
end

-- Up to 3 names that look like `wanted` (same start, or one contains the other).
local function suggestions(names: { string }, wanted: string): { string }
	local lower = string.lower(wanted)
	local found: { string } = {}
	for _, name in names do
		local other = string.lower(name)
		if string.find(other, lower, 1, true) or string.find(lower, other, 1, true)
			or string.sub(other, 1, 3) == string.sub(lower, 1, 3)
		then
			table.insert(found, name)
			if #found == 3 then
				break
			end
		end
	end
	return found
end

local function quoteList(names: { string }): string
	local quoted = {}
	for _, name in names do
		table.insert(quoted, `"{name}"`)
	end
	return table.concat(quoted, ", ")
end

-- Stops the calling script with a clear message (pointing at the caller's line).
local function fail(message: string): never
	error("[VisualizedEffects] " .. message, 3)
end

local function kindName(kind: any): Kind
	if typeof(kind) ~= "string" then
		fail(`The kind of effect must be text, one of: {quoteList(KIND_ORDER)}.`)
	end
	local name = matchName(KIND_ORDER, kind)
	if not name then
		fail(`There's no effect called "{kind}". Pick one of: {quoteList(KIND_ORDER)}.`)
	end
	return name :: Kind
end

local function settingsList(kind: Kind): { Settings.Setting }
	return (Settings :: any)[kind] :: { Settings.Setting }
end

-- Every setting a script may set (the hidden ones are the plugin's own bookkeeping).
local function publicNames(list: { Settings.Setting }): { string }
	local names: { string } = {}
	for _, setting in list do
		if not setting.Hidden then
			table.insert(names, setting.Name)
		end
	end
	return names
end

local function findSetting(kind: Kind, name: any): Settings.Setting
	local list = settingsList(kind)
	if typeof(name) ~= "string" then
		fail(`Setting names are text, like "{publicNames(list)[1]}". Got a {typeof(name)}.`)
	end
	local exact = Settings.find(list, name)
	if exact then
		return exact
	end
	local names = publicNames(list)
	local fixedCase = matchName(names, name)
	if fixedCase then
		fail(`{kind} has no setting "{name}". Did you mean "{fixedCase}"? (Names are case-sensitive.)`)
	end
	local close = suggestions(names, name)
	local hint = if #close > 0 then ` Did you mean {quoteList(close)}?` else ""
	fail(`{kind} has no setting "{name}".{hint} Print VisualizedEffects.describe("{kind}") to see them all.`)
end

-- A short example of a value of this type, for error messages.
local function example(value: any): string
	local kind = typeof(value)
	if kind == "Vector3" then
		return "Vector3.new(1, 2, 3)"
	elseif kind == "Color3" then
		return "Color3.fromRGB(255, 120, 0)"
	elseif kind == "ColorSequence" then
		return "Color3.fromRGB(255, 120, 0) or a ColorSequence"
	elseif kind == "EnumItem" then
		return `{tostring(value)} or "{value.Name}"`
	elseif kind == "boolean" then
		return "true or false"
	elseif kind == "string" then
		return "\"some text\""
	end
	return tostring(value)
end

-- Checks a value for a setting and turns handy shortcuts into the real type:
--   Color3 -> ColorSequence, a number -> Vector3 (all three sides), "Neon" -> Enum.Material.Neon.
-- Numbers outside the allowed range are clamped, with a warning.
local function checkValue(kind: Kind, setting: Settings.Setting, value: any): any
	local default = setting.Default
	local wantType = typeof(default)

	if wantType == "ColorSequence" and typeof(value) == "Color3" then
		value = ColorSequence.new(value)
	elseif wantType == "Vector3" and typeof(value) == "number" then
		value = Vector3.new(value, value, value)
	elseif wantType == "EnumItem" and typeof(value) == "string" then
		for _, item in (default :: EnumItem).EnumType:GetEnumItems() do
			if string.lower(item.Name) == string.lower(value) then
				value = item
				break
			end
		end
	end

	if typeof(value) ~= wantType then
		fail(`{kind} setting "{setting.Name}" needs a {wantType} (like {example(default)}), but got a {typeof(value)}.`)
	end
	if wantType == "EnumItem" and (value :: EnumItem).EnumType ~= (default :: EnumItem).EnumType then
		fail(`{kind} setting "{setting.Name}" needs a {tostring((default :: EnumItem).EnumType)} value, like {example(default)}.`)
	end

	if setting.Options then
		local option = matchName(setting.Options, value)
		if not option then
			fail(`{kind} setting "{setting.Name}" can't be "{value}". Pick one of: {quoteList(setting.Options)}.`)
		end
		value = option
	end

	local low, high = setting.Min or -math.huge, setting.Max or math.huge
	if wantType == "number" then
		if value ~= value then
			fail(`{kind} setting "{setting.Name}" got NaN (not a number).`)
		end
		local clamped = math.clamp(value, low, high)
		if clamped ~= value then
			warn(`[VisualizedEffects] {kind} {setting.Name} = {value} is outside {low} to {high}, so {clamped} is used.`)
			value = clamped
		end
	elseif wantType == "Vector3" then
		local v = value :: Vector3
		local clamped = Vector3.new(math.clamp(v.X, low, high), math.clamp(v.Y, low, high), math.clamp(v.Z, low, high))
		if clamped ~= v then
			warn(`[VisualizedEffects] {kind} {setting.Name} = {v} has sides outside {low} to {high}, so {clamped} is used.`)
			value = clamped
		end
	end

	return value
end

-- Checks a whole table of settings first, so a mistake changes nothing.
local function checkValues(kind: Kind, values: any): { [string]: any }
	if typeof(values) ~= "table" then
		fail(`Settings must be a table, like \{ {publicNames(settingsList(kind))[1]} = ... }. Got a {typeof(values)}.`)
	end
	local checked: { [string]: any } = {}
	for name, value in values do
		local setting = findSetting(kind, name)
		checked[setting.Name] = checkValue(kind, setting, value)
	end
	return checked
end

local function presetValues(kind: Kind, presetName: any): { [string]: any }
	local presets = (Settings.Presets :: any)[kind] :: { Settings.Preset }?
	local names: { string } = {}
	for _, preset in presets or {} do
		table.insert(names, preset.Name)
	end
	if #names == 0 then
		fail(`{kind} has no presets.`)
	end
	local name = if typeof(presetName) == "string" then matchName(names, presetName) else nil
	if not name then
		fail(`{kind} has no preset "{tostring(presetName)}". Pick one of: {quoteList(names)}.`)
	end
	for _, preset in presets :: { Settings.Preset } do
		if preset.Name == name then
			return preset.Values
		end
	end
	return {}
end

---------------------------------------------------------------------------
-- Effect: one effect in the world, wrapped for scripts
---------------------------------------------------------------------------

export type Effect = {
	Part: BasePart, -- the effect's part: move it, resize it, parent it like any part
	Kind: Kind,

	Set: (self: Effect, nameOrValues: string | { [string]: any }, value: any?) -> Effect,
	Get: (self: Effect, name: string) -> any,
	ApplyPreset: (self: Effect, presetName: string) -> Effect,
	Enable: (self: Effect) -> Effect,
	Disable: (self: Effect) -> Effect,
	IsEnabled: (self: Effect) -> boolean,
	Emit: (self: Effect, count: number?) -> Effect,
	Destroy: (self: Effect) -> (),
}

local EffectClass = {}
EffectClass.__index = EffectClass
EffectClass.__tostring = function(self: any): string
	return `{self.Kind} effect ({self.Part:GetFullName()})`
end

-- One wrapper per part, so get() and find() hand back the same object.
local wrappers: { [BasePart]: Effect } = setmetatable({}, { __mode = "k" }) :: any

local function wrap(part: BasePart, kind: Kind): Effect
	local existing = wrappers[part]
	if existing then
		return existing
	end
	local effect = setmetatable({ Part = part, Kind = kind }, EffectClass) :: any
	wrappers[part] = effect
	return effect
end

local function checkAlive(self: Effect): ()
	if not self.Part.Parent then
		fail(`This {self.Kind} effect was destroyed.`)
	end
end

-- Changes settings. Either one:   effect:Set("Intensity", 50)
--                   or several:  effect:Set({ Intensity = 50, RainRate = 300 })
-- Returns the effect, so calls can be chained.
function EffectClass.Set(self: Effect, nameOrValues: any, value: any?): Effect
	checkAlive(self)
	local values: { [string]: any }
	if typeof(nameOrValues) == "table" then
		values = checkValues(self.Kind, nameOrValues)
	else
		local setting = findSetting(self.Kind, nameOrValues)
		values = { [setting.Name] = checkValue(self.Kind, setting, value) }
	end
	for name, newValue in values do
		self.Part:SetAttribute(name, newValue)
	end
	return self
end

-- Reads a setting (the value the effect really uses, after its limits).
function EffectClass.Get(self: Effect, name: string): any
	local setting = findSetting(self.Kind, name)
	return Settings.read(self.Part, { setting })[setting.Name]
end

-- Applies one of the plugin's ready-made looks, e.g. effect:ApplyPreset("Thunderstorm").
function EffectClass.ApplyPreset(self: Effect, presetName: string): Effect
	checkAlive(self)
	return self:Set(presetValues(self.Kind, presetName))
end

-- Switches the effect on.
function EffectClass.Enable(self: Effect): Effect
	checkAlive(self)
	self.Part:SetAttribute("Enabled", true)
	return self
end

-- Switches the effect off right away. (For a gentle fade, lower its Intensity instead.)
function EffectClass.Disable(self: Effect): Effect
	checkAlive(self)
	self.Part:SetAttribute("Enabled", false)
	return self
end

function EffectClass.IsEnabled(self: Effect): boolean
	return Settings.isEnabled(self.Part)
end

-- Bursts in the same frame add up (see Particles/Emitter).
local pendingBursts: { [BasePart]: { At: number, Count: number } } = {}

-- Particle Emitters only: sends out `count` particles right now (default 10).
function EffectClass.Emit(self: Effect, count: number?): Effect
	checkAlive(self)
	if self.Kind ~= "Emitter" then
		fail(`Only Particle Emitters can Emit; this is a {self.Kind} effect.`)
	end
	local amount = count or 10
	if typeof(amount) ~= "number" or amount ~= amount then
		fail(`Emit needs a number of particles, like effect:Emit(20). Got a {typeof(amount)}.`)
	end
	amount = math.clamp(math.floor(amount), 0, MAX_BURST)

	local part = self.Part
	local pending = pendingBursts[part]
	if pending then
		pending.Count = math.min(pending.Count + amount, MAX_BURST)
	else
		pending = { At = Weather.now(), Count = amount }
		pendingBursts[part] = pending
		task.defer(function()
			pendingBursts[part] = nil
		end)
	end
	part:SetAttribute("Burst", string.format("%.3f|%d", pending.At, pending.Count))
	return self
end

-- Removes the effect. Water is usually your own build (a pond, a river), so for
-- Water only the effect is taken off and the part stays. Every other effect's
-- part is destroyed.
function EffectClass.Destroy(self: Effect): ()
	local part = self.Part
	wrappers[part] = nil
	if self.Kind == "Water" then
		part:RemoveTag(KINDS.Water.Tag)
		for _, setting in settingsList("Water") do
			part:SetAttribute(setting.Name, nil)
		end
		return
	end
	part:Destroy()
end

---------------------------------------------------------------------------
-- Making effects
---------------------------------------------------------------------------

export type CreateOptions = {
	Position: Vector3?, -- where the middle of the box goes (default: 0, 0, 0)
	CFrame: CFrame?, -- or a full position + rotation
	Size: Vector3?, -- the box's size (each kind has a sensible default)
	Name: string?,
	Parent: Instance?, -- default: workspace
	Part: BasePart?, -- turn one of YOUR parts into this effect instead (handy for Water)
	Preset: string?, -- start from a ready-made look, e.g. "Thunderstorm"
	Settings: { [string]: any }?, -- any settings, applied after the preset
}

local OPTION_NAMES = { "Position", "CFrame", "Size", "Name", "Parent", "Part", "Preset", "Settings" }

local function isRunningClientOnly(): boolean
	return RunService:IsRunning() and RunService:IsClient() and not RunService:IsServer()
end

local function kindOfPart(part: Instance): Kind?
	for _, name in KIND_ORDER do
		if part:HasTag(KINDS[name].Tag) then
			return name :: Kind
		end
	end
	return nil
end

-- The Weather Director, switched on or not.
local function findDirector(): BasePart?
	for _, instance in CollectionService:GetTagged(KINDS.Weather.Tag) do
		if instance:IsA("BasePart") and instance:IsDescendantOf(workspace) then
			return instance
		end
	end
	return nil
end

--[=[
	Makes a new effect and returns it.

	    VisualizedEffects.create("Rain", { Position = Vector3.new(0, 40, 0), Size = Vector3.new(200, 80, 200) })
	    VisualizedEffects.create("Emitter", { Position = torch.Position, Preset = "Sparks", Settings = { Rate = 30 } })
	    VisualizedEffects.create("Water", { Part = workspace.Pond, Preset = "Still pond" })

	Kinds: "Snow", "Leaves", "Rain", "Fog", "Water", "Waterfall", "Weather", "Emitter".
	There's only one Weather Director per place: asking for another returns it.
]=]
function Scripting.create(kind: Kind, options: CreateOptions?): Effect
	local name = kindName(kind)
	local info = KINDS[name]
	local list = settingsList(name)
	local opts: CreateOptions = options or {}
	if typeof(opts) ~= "table" then
		fail(`Options must be a table, like \{ Position = Vector3.new(0, 10, 0) }. Got a {typeof(opts)}.`)
	end
	for key in opts :: any do
		if typeof(key) ~= "string" or not table.find(OPTION_NAMES, key) then
			fail(`create() has no option "{tostring(key)}". Options: {quoteList(OPTION_NAMES)}. (Effect settings go inside Settings = \{ ... }.)`)
		end
	end

	-- Check everything before making anything, so a mistake leaves nothing behind.
	local values: { [string]: any } = {}
	if opts.Preset ~= nil then
		for key, value in checkValues(name, presetValues(name, opts.Preset)) do
			values[key] = value
		end
	end
	if opts.Settings ~= nil then
		for key, value in checkValues(name, opts.Settings) do
			values[key] = value
		end
	end

	if name == "Weather" then
		local existing = findDirector()
		if existing then
			local director = wrap(existing, "Weather")
			director:Set(values)
			return director
		end
	end

	local part: BasePart
	if opts.Part ~= nil then
		if typeof(opts.Part) ~= "Instance" or not (opts.Part :: Instance):IsA("BasePart") then
			fail("Part must be a BasePart (a Part, MeshPart, ...).")
		end
		part = opts.Part :: BasePart
		local already = kindOfPart(part)
		if already then
			fail(`{part:GetFullName()} is already a {already} effect. Use VisualizedEffects.get(part) to control it.`)
		end
		if opts.Size then
			part.Size = opts.Size
		end
		if opts.CFrame then
			part.CFrame = opts.CFrame
		elseif opts.Position then
			part.Position = opts.Position
		end
		if opts.Name then
			part.Name = opts.Name
		end
	else
		local newPart = Instance.new("Part")
		newPart.Name = opts.Name or info.Name
		newPart.Size = opts.Size or info.Size
		newPart.CFrame = opts.CFrame or CFrame.new(opts.Position or Vector3.zero)
		newPart.Anchored = true
		newPart.CanCollide = false
		newPart.CanTouch = false
		newPart.TopSurface = Enum.SurfaceType.Smooth
		newPart.BottomSurface = Enum.SurfaceType.Smooth
		if name == "Water" then
			-- The part IS the water: see-through blue, and raycasts hit it (rain ripples).
			newPart.Color = WATER_COLOR
			newPart.Material = Enum.Material.SmoothPlastic
			newPart.Transparency = 0.4
			newPart.CanQuery = true
		else
			newPart.Transparency = 1
			newPart.CanQuery = false
		end
		part = newPart
	end

	Settings.fillMissing(part, list)
	if name == "Rain" and values.Seed == nil then
		part:SetAttribute("Seed", Random.new():NextInteger(1, 1e9)) -- each storm gets its own lightning
	end
	for key, value in values do
		part:SetAttribute(key, value)
	end

	-- Tag and settings first, parent last: everyone receives the effect complete.
	part:AddTag(info.Tag)
	if opts.Part == nil or opts.Parent ~= nil then
		part.Parent = opts.Parent or workspace
	end

	-- A snow zone only this player has: the server can't keep its pile ticking, so this computer does.
	if name == "Snow" and isRunningClientOnly() then
		local SnowServer = require(script.Parent.Snow.SnowServer) :: any
		SnowServer.track(part)
	end

	return wrap(part, name)
end

--[=[
	A one-off burst of 3D particles that cleans itself up.

	    VisualizedEffects.burst(Vector3.new(0, 5, 0))                         -- 25 white blocks
	    VisualizedEffects.burst(hit.Position, "Sparks", 40)                   -- a preset
	    VisualizedEffects.burst(chest.CFrame, { ParticleColor = Color3.new(1, 0.8, 0), Speed = 20 }, 60)

	`look` is a Particle Emitter preset name, or a table of emitter settings.
	Returns the (temporary) emitter.
]=]
function Scripting.burst(where: Vector3 | CFrame, look: (string | { [string]: any })?, count: number?): Effect
	local cframe: CFrame
	if typeof(where) == "Vector3" then
		cframe = CFrame.new(where)
	elseif typeof(where) == "CFrame" then
		cframe = where
	else
		fail(`burst() needs a position (Vector3) or CFrame first. Got a {typeof(where)}.`)
	end

	local options: CreateOptions = { CFrame = cframe, Size = Vector3.one, Name = "Burst" }
	if typeof(look) == "string" then
		options.Preset = look
		options.Settings = { Rate = 0 }
	elseif look == nil or typeof(look) == "table" then
		local values = table.clone((look or {}) :: { [string]: any })
		values.Rate = 0
		options.Settings = values
	else
		fail(`burst()'s second value is a preset name or a table of settings. Got a {typeof(look)}.`)
	end

	-- Bursts live in their own folder so they don't clutter the workspace.
	local folder = workspace:FindFirstChild("VisualizedEffects_Bursts")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "VisualizedEffects_Bursts"
		folder.Archivable = false
		folder.Parent = workspace
	end
	options.Parent = folder

	local effect = Scripting.create("Emitter", options)
	effect.Part.Archivable = false
	effect:Emit(count or 25)

	-- Gone once its longest-lived particle is.
	local longest = effect:Get("Lifetime") * (1 + effect:Get("Randomness"))
	local part = effect.Part
	task.delay(longest + BURST_CLEANUP_MARGIN, function()
		if part.Parent then
			part:Destroy()
		end
	end)
	return effect
end

---------------------------------------------------------------------------
-- Finding effects (also the ones made in the plugin)
---------------------------------------------------------------------------

-- The effect a part belongs to, or nil if the part isn't an effect.
function Scripting.get(part: Instance): Effect?
	if typeof(part) ~= "Instance" then
		fail(`get() needs a part. Got a {typeof(part)}.`)
	end
	local kind = kindOfPart(part)
	if kind and part:IsA("BasePart") then
		return wrap(part, kind)
	end
	return nil
end

-- The first effect called `name` in the workspace, or nil.
function Scripting.find(name: string): Effect?
	for _, kind in KIND_ORDER do
		for _, instance in CollectionService:GetTagged(KINDS[kind].Tag) do
			if instance.Name == name and instance:IsA("BasePart") and instance:IsDescendantOf(workspace) then
				return wrap(instance, kind :: Kind)
			end
		end
	end
	return nil
end

-- Every effect in the workspace, or only one kind: getAll("Rain").
function Scripting.getAll(kind: Kind?): { Effect }
	local kinds = if kind then { kindName(kind) :: string } else KIND_ORDER
	local found: { Effect } = {}
	for _, name in kinds do
		for _, instance in CollectionService:GetTagged(KINDS[name].Tag) do
			if instance:IsA("BasePart") and instance:IsDescendantOf(workspace) then
				table.insert(found, wrap(instance, name :: Kind))
			end
		end
	end
	return found
end

---------------------------------------------------------------------------
-- Weather
---------------------------------------------------------------------------

-- The Weather Director (made if the place has none yet).
function Scripting.getWeatherDirector(): Effect
	return Scripting.create("Weather")
end

--[=[
	Changes the weather everywhere: "Clear", "Overcast", "Drizzle", "Rain",
	"Thunderstorm", "Snowfall", "Blizzard", "Misty Morning", "Autumn Breeze".
	Zones that follow the weather blend into it over `transitionSeconds`
	(default: the Director's TransitionTime). Stops a forecast cycle.
]=]
function Scripting.setWeather(preset: string, transitionSeconds: number?): Effect
	local name = if typeof(preset) == "string" then matchName(Weather.PRESET_NAMES, preset) else nil
	if not name then
		fail(`There's no weather called "{tostring(preset)}". Pick one of: {quoteList(Weather.PRESET_NAMES)}.`)
	end
	local values: { [string]: any } = { Preset = name, Cycle = false, Enabled = true }
	if transitionSeconds ~= nil then
		values.TransitionTime = transitionSeconds
	end
	return Scripting.getWeatherDirector():Set(values)
end

-- The weather right now ("Clear", "Rain"...), or nil with no Director (or it's off).
function Scripting.getWeather(): string?
	local director = Weather.director()
	if not director then
		return nil
	end
	return tostring(director:GetAttribute("Preset") or "Clear")
end

-- Sets the shared wind: `direction` is a compass angle in degrees on the map
-- (0 = toward -Z, 90 = toward +X), `strength` multiplies the weather's own wind.
function Scripting.setWind(direction: number, strength: number?): Effect
	local values: { [string]: any } = { WindDirection = direction % 360 }
	if strength ~= nil then
		values.WindStrength = strength
	end
	return Scripting.getWeatherDirector():Set(values)
end

-- The wind right now, in studs per second.
function Scripting.getWind(): Vector3
	return Weather.wind()
end

---------------------------------------------------------------------------
-- Learning what's there
---------------------------------------------------------------------------

-- Every kind of effect: { "Snow", "Leaves", ... }
function Scripting.kinds(): { string }
	return table.clone(KIND_ORDER)
end

-- The preset names of a kind: presets("Emitter") -> { "Sparks", "Magic dust", ... }
function Scripting.presets(kind: Kind): { string }
	local names: { string } = {}
	for _, preset in (Settings.Presets :: any)[kindName(kind)] or {} do
		table.insert(names, preset.Name)
	end
	return names
end

local function describeValue(value: any): string
	local kind = typeof(value)
	if kind == "string" then
		return `"{value}"`
	elseif kind == "ColorSequence" then
		return "a color gradient"
	elseif kind == "Vector3" then
		return `Vector3.new({value.X}, {value.Y}, {value.Z})`
	elseif kind == "Color3" then
		return string.format("Color3.fromRGB(%d, %d, %d)", math.round(value.R * 255), math.round(value.G * 255), math.round(value.B * 255))
	end
	return tostring(value)
end

-- A readable list of every setting of a kind (or of every kind), with its
-- default, limits and what it does: print(VisualizedEffects.describe("Rain"))
function Scripting.describe(kind: Kind?): string
	local kinds = if kind then { kindName(kind) :: string } else KIND_ORDER
	local lines: { string } = {}
	for _, name in kinds do
		local info = KINDS[name]
		table.insert(lines, `\n=== {name} ===  {info.Description}`)
		table.insert(lines, `Make one:  VisualizedEffects.create("{name}", \{ Position = Vector3.new(0, 10, 0) })`)
		local presets = Scripting.presets(name :: Kind)
		if #presets > 0 then
			table.insert(lines, `Presets:   {quoteList(presets)}`)
		end
		local category = ""
		for _, setting in settingsList(name :: Kind) do
			if setting.Hidden then
				continue
			end
			if setting.Category ~= category then
				category = setting.Category
				table.insert(lines, `  -- {category} --`)
			end
			local details = `default {describeValue(setting.Default)}`
			if setting.Min and setting.Max then
				details ..= `, {setting.Min} to {setting.Max}`
			end
			if setting.Options then
				details ..= `, one of {quoteList(setting.Options)}`
			end
			table.insert(lines, `  {setting.Name}  ({details})  {setting.Description}`)
		end
	end
	return table.concat(lines, "\n")
end

return Scripting
