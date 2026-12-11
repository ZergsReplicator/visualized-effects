--!strict
--[[
	Visualized Effects  (runtime)
	=============================
	This module runs the effects you build with the Visualized Effects plugin,
	and lets your own scripts make and control effects too.

	Starting (the plugin adds these two scripts for you):
	    Client (a LocalScript):   require(ReplicatedStorage.VisualizedEffects).startClient()
	    Server (a Script):        require(ReplicatedStorage.VisualizedEffects).startServer()

	Scripting (from a Script = everyone sees it, a LocalScript = only that player):
	    local VisualizedEffects = require(game.ReplicatedStorage.VisualizedEffects)

	    local rain = VisualizedEffects.create("Rain", { Position = Vector3.new(0, 40, 0), Preset = "Thunderstorm" })
	    rain:Set("Intensity", 50)          -- any setting the plugin shows
	    rain:Disable()  rain:Enable()      -- switch it off and on
	    rain:Destroy()

	    local sparks = VisualizedEffects.create("Emitter", { Position = Vector3.new(0, 3, 0), Preset = "Sparks" })
	    sparks:Emit(40)                    -- a burst, right now
	    VisualizedEffects.burst(Vector3.new(0, 5, 0), "Confetti burst", 80)  -- one-off, cleans itself up

	    VisualizedEffects.find("SnowZone"):Set("Intensity", 0)   -- effects made in the plugin
	    VisualizedEffects.setWeather("Blizzard")
	    print(VisualizedEffects.describe("Emitter"))             -- every setting, explained

	    Full list: create, burst, get, find, getAll, setWeather, getWeather,
	    setWind, getWind, getWeatherDirector, kinds, presets, describe.
	    Each effect: Set, Get, ApplyPreset, Enable, Disable, IsEnabled, Emit, Destroy, .Part, .Kind.
	    (Details and examples: see the Scripting module.)

	Inside:
	    Settings   every setting, its default, its limits and its tooltip text
	    Common     small helpers every effect shares
	    Snow       falling flakes + snow that piles up in a grid
	    Leaves     falling, fluttering leaves
	    Rain       rain with splashes and ripples, plus thunderstorms
	    Lightning  builds and animates lightning bolts (also used by the plugin's Lightning Lab)
	    Fog        drifting fog banks, and distance fog when you walk in
	    Water      flowing water surfaces and waterfalls
	    Particles  the Particle Emitter: general 3D particles (sparks, smoke, magic, confetti...)
	    Weather    the shared weather (presets, forecast, wind) and the Weather Director
	    Scripting  everything your scripts can call (create, find, setWeather...)
	    Quality    automatic quality: phones and slow computers show fewer particles
	    FastParticles  our own lightweight particle system
	    Prisma     the 3D particle engine underneath (MIT License, (c) 2026 spectralwiz;
	               the full license text is in Prisma.LICENSE)

	Security: nothing here listens to players. There are no RemoteEvents, so a
	cheater can only change what THEY see, never what anyone else sees.
]]

local RunService = game:GetService("RunService")

local VisualizedEffects = {}

-- Failsafe: if some of these files are missing or broken (a damaged or
-- half-updated copy), each effect that still works starts anyway, and ONE
-- clear message in the Output says what's wrong and how to fix it, instead of
-- a pile of errors. The plugin's "Repair" button puts the files back.
local problems: { string } = {}

local function tryStart(label: string, start: () -> ()): ()
	local ok, message = pcall(start)
	if not ok then
		table.insert(problems, `{label}: {message}`)
	end
end

local function reportProblems(): ()
	if #problems > 0 then
		warn(
			"[Visualized Effects] Some effects couldn't start because this game's effects code is damaged or out of date. "
				.. "Open the Visualized Effects plugin in Studio and click Repair (or Update). Details:\n  "
				.. table.concat(problems, "\n  ")
		)
	end
end

local settingsOk, settingsModule = pcall(require, script:FindFirstChild("Settings") :: ModuleScript)
VisualizedEffects.Settings = if settingsOk then settingsModule else nil

-- Starts a tagged effect from its module (e.g. "Rain", "RainZone").
local function startTagged(label: string, folder: string, moduleName: string): ()
	tryStart(label, function()
		local Common = require(script.Common) :: any
		local class = require((script :: any)[folder][moduleName]) :: any
		Common.runTagged(class.TAG, label, class.new)
	end)
end

-- Starts every effect on this player's computer. Call once, from a LocalScript.
function VisualizedEffects.startClient(): ()
	assert(RunService:IsClient(), "startClient() must be called from a LocalScript")
	if not settingsOk then
		table.insert(problems, `Settings: {settingsModule}`)
	end
	tryStart("Snow", function()
		require((script :: any).Snow.SnowClient).start()
	end)
	tryStart("Leaves", function()
		require((script :: any).Leaves.LeafClient).start()
	end)
	startTagged("Rain", "Rain", "RainZone")
	startTagged("Fog", "Fog", "FogZone")
	startTagged("Water", "Water", "WaterBody")
	startTagged("Waterfall", "Water", "Waterfall")
	startTagged("Weather", "Weather", "Director")
	startTagged("Particle Emitter", "Particles", "Emitter")
	reportProblems()
end

-- Starts the server side (weather sync). Call once, from a Script.
function VisualizedEffects.startServer(): ()
	assert(RunService:IsServer(), "startServer() must be called from a Script")
	tryStart("Snow (server)", function()
		require((script :: any).Snow.SnowServer).start()
	end)
	reportProblems()
end

---------------------------------------------------------------------------
-- Scripting (see the Scripting module for every detail)
---------------------------------------------------------------------------

-- Loaded inside a safety net like Settings: a damaged copy still starts the
-- effects that work, and a script that calls these gets one clear message.
type ScriptingModule = typeof(require(script.Scripting))
local scriptingOk, scriptingResult = pcall(require, script:FindFirstChild("Scripting") :: ModuleScript)
local Scripting: ScriptingModule = if scriptingOk
	then scriptingResult
	else setmetatable({}, {
		__index = function(_, name)
			return function()
				error(`[VisualizedEffects] {name}() isn't available: this game's effects code is damaged or out of date. `
					.. `Open the Visualized Effects plugin in Studio and click Repair (or Update). Details: {scriptingResult}`, 2)
			end
		end,
	}) :: any

-- Making effects
VisualizedEffects.create = Scripting.create -- create("Rain", { Position = ..., Preset = ..., Settings = { ... } })
VisualizedEffects.burst = Scripting.burst -- burst(position, "Sparks" or { settings }, count): one-off particles

-- Finding effects (the plugin's too)
VisualizedEffects.get = Scripting.get -- get(part)
VisualizedEffects.find = Scripting.find -- find("SnowZone")
VisualizedEffects.getAll = Scripting.getAll -- getAll() or getAll("Rain")

-- Weather everywhere
VisualizedEffects.setWeather = Scripting.setWeather -- setWeather("Thunderstorm", transitionSeconds?)
VisualizedEffects.getWeather = Scripting.getWeather
VisualizedEffects.setWind = Scripting.setWind -- setWind(compassDegrees, strength?)
VisualizedEffects.getWind = Scripting.getWind
VisualizedEffects.getWeatherDirector = Scripting.getWeatherDirector

-- Learning what's there
VisualizedEffects.kinds = Scripting.kinds
VisualizedEffects.presets = Scripting.presets
VisualizedEffects.describe = Scripting.describe

return VisualizedEffects
