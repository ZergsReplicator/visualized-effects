--!strict
--[[
	Weather
	=======
	The one shared weather state every effect reads, so they all agree:

	  • Preset levels: how much rain, snow, leaves, fog and lightning the
	    current weather has (0..1 each), how dark the sky is, and the wind.
	    Set by a Weather Director (see Weather/Director). With no Director in
	    the place, every level is 1 and there's no wind, so effects just
	    follow their own settings.
	  • Wind: one direction and speed for everything (rain slant, leaves,
	    fog drift, falling snow, spray, mist), with gusts.
	  • Live reports between effects: rain zones say where it's raining, and
	    lightning reports its flash, so fog can thin out under rain and light
	    up when lightning strikes.

	The weather comes from the clock alone (the server's clock in-game), so
	every player and the server see the same weather at the same moment,
	with no RemoteEvents.
]]

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Weather = {}

Weather.TAG = "VisualizedWeather"

export type Levels = {
	Rain: number,
	Snow: number,
	Leaves: number,
	Fog: number,
	Lightning: number,
	Wind: number, -- studs per second
	Gust: number, -- 0..1: how gusty
	Darkness: number, -- 0..1: how much the sky darkens
}

-- The preset weathers. Every level is 0..1 except Wind (studs per second).
Weather.PRESETS = {
	Clear = { Rain = 0, Snow = 0, Leaves = 0.4, Fog = 0, Lightning = 0, Wind = 4, Gust = 0.2, Darkness = 0 },
	Overcast = { Rain = 0, Snow = 0, Leaves = 0.5, Fog = 0.25, Lightning = 0, Wind = 8, Gust = 0.3, Darkness = 0.25 },
	Drizzle = { Rain = 0.3, Snow = 0, Leaves = 0.3, Fog = 0.35, Lightning = 0, Wind = 6, Gust = 0.25, Darkness = 0.3 },
	Rain = { Rain = 0.75, Snow = 0, Leaves = 0.4, Fog = 0.15, Lightning = 0, Wind = 12, Gust = 0.4, Darkness = 0.4 },
	Thunderstorm = { Rain = 1, Snow = 0, Leaves = 0.6, Fog = 0.1, Lightning = 1, Wind = 22, Gust = 0.7, Darkness = 0.6 },
	Snowfall = { Rain = 0, Snow = 0.6, Leaves = 0, Fog = 0.2, Lightning = 0, Wind = 5, Gust = 0.2, Darkness = 0.2 },
	Blizzard = { Rain = 0, Snow = 1, Leaves = 0, Fog = 0.6, Lightning = 0, Wind = 30, Gust = 0.8, Darkness = 0.45 },
	["Misty Morning"] = { Rain = 0, Snow = 0, Leaves = 0.2, Fog = 1, Lightning = 0, Wind = 2, Gust = 0.1, Darkness = 0.1 },
	["Autumn Breeze"] = { Rain = 0, Snow = 0, Leaves = 1, Fog = 0, Lightning = 0, Wind = 10, Gust = 0.5, Darkness = 0.05 },
} :: { [string]: Levels }

Weather.PRESET_NAMES = {
	"Clear", "Overcast", "Drizzle", "Rain", "Thunderstorm",
	"Snowfall", "Blizzard", "Misty Morning", "Autumn Breeze",
}

-- No Director: every effect at its own full strength, no wind.
local NEUTRAL: Levels = { Rain = 1, Snow = 1, Leaves = 1, Fog = 1, Lightning = 1, Wind = 0, Gust = 0, Darkness = 0 }

---------------------------------------------------------------------------
-- Time
---------------------------------------------------------------------------

-- The weather's clock: the server's time in-game (the same for everyone),
-- or the computer's clock in Studio's editor.
function Weather.now(): number
	if RunService:IsRunning() then
		return workspace:GetServerTimeNow()
	end
	return os.clock()
end

---------------------------------------------------------------------------
-- The Director (if there is one)
---------------------------------------------------------------------------

-- The Weather Director part, or nil. A Director that's switched off (Enabled = false)
-- doesn't count: then every zone just follows its own settings.
function Weather.director(): BasePart?
	for _, instance in CollectionService:GetTagged(Weather.TAG) do
		if instance:IsA("BasePart") and instance:IsDescendantOf(workspace) and instance:GetAttribute("Enabled") ~= false then
			return instance
		end
	end
	return nil
end

local function blend(a: Levels, b: Levels, t: number): Levels
	local result = {} :: any
	for key, value in a :: any do
		result[key] = value + ((b :: any)[key] - value) * t
	end
	return result
end

-- Turns "Clear, Rain, Thunderstorm" into a list of known preset names.
local function parseForecast(text: string): { string }
	local names: { string } = {}
	for piece in string.gmatch(text, "[^,]+") do
		local name = string.gsub(string.gsub(piece, "^%s+", ""), "%s+$", "")
		if Weather.PRESETS[name] then
			table.insert(names, name)
		end
	end
	return names
end

-- For a fixed preset that's changed while playing: blend from the old one.
local lastPreset: string? = nil
local lastLevels: Levels = NEUTRAL
local changedAt = -math.huge
local fromLevels: Levels = NEUTRAL

local function smoothstep(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- The weather levels right now.
function Weather.levels(): Levels
	local director = Weather.director()
	if not director then
		return NEUTRAL
	end
	local now = Weather.now()
	local transition = math.max(tonumber(director:GetAttribute("TransitionTime")) or 30, 0.01)

	if director:GetAttribute("Cycle") == true then
		-- A forecast: each preset holds for HoldTime seconds, blending into the next.
		local forecast = parseForecast(tostring(director:GetAttribute("Forecast") or ""))
		if #forecast > 0 then
			local hold = math.max(tonumber(director:GetAttribute("HoldTime")) or 300, 1)
			local slot = math.floor(now / hold)
			local current = Weather.PRESETS[forecast[slot % #forecast + 1]]
			local previous = Weather.PRESETS[forecast[(slot - 1) % #forecast + 1]]
			local into = (now - slot * hold) / math.min(transition, hold)
			return blend(previous, current, smoothstep(into))
		end
	end

	local name = tostring(director:GetAttribute("Preset") or "Clear")
	local target = Weather.PRESETS[name] or Weather.PRESETS.Clear
	if name ~= lastPreset then
		-- Fade from wherever we were to the new preset.
		fromLevels = if lastPreset then lastLevels else target
		lastPreset = name
		changedAt = now
	end
	lastLevels = blend(fromLevels, target, smoothstep((now - changedAt) / transition))
	return lastLevels
end

---------------------------------------------------------------------------
-- Wind
---------------------------------------------------------------------------

-- A smooth wobble between -1 and 1 (sum of slow waves), the same for everyone.
local function wobble(time: number): number
	return (math.sin(time * 0.37) + 0.6 * math.sin(time * 0.91 + 1.3) + 0.3 * math.sin(time * 2.3 + 0.4)) / 1.9
end

-- The wind right now, in studs per second (Vector3, Y is 0).
function Weather.wind(): Vector3
	local director = Weather.director()
	if not director then
		return Vector3.zero
	end
	local levels = Weather.levels()
	local strength = tonumber(director:GetAttribute("WindStrength")) or 1
	local angle = math.rad(tonumber(director:GetAttribute("WindDirection")) or 45)
	local now = Weather.now()

	-- Gusts: the speed surges and the direction swings a little.
	local gust = levels.Gust * (0.5 + 0.5 * wobble(now))
	local swing = levels.Gust * 0.35 * wobble(now * 0.5 + 10)
	local speed = levels.Wind * strength * (1 + gust)
	-- The angle reads like a compass on the map: 0 = toward -Z, 90 = toward +X.
	return Vector3.new(math.sin(angle + swing), 0, -math.cos(angle + swing)) * speed
end

---------------------------------------------------------------------------
-- Live reports between effects
---------------------------------------------------------------------------

type RainReport = { Part: BasePart, Level: number, Time: number }
local rainReports: { [BasePart]: RainReport } = {}
local flash = 0
local flashTime = -math.huge

-- A rain zone says how hard it's raining in it right now (0..1).
function Weather.reportRain(zone: BasePart, level: number): ()
	rainReports[zone] = { Part = zone, Level = level, Time = os.clock() }
end

function Weather.forgetRain(zone: BasePart): ()
	rainReports[zone] = nil
end

-- How hard it's raining at `position` (0..1), from the rain zones around it.
function Weather.rainAt(position: Vector3): number
	local strongest = 0
	local clock = os.clock()
	for zone, report in rainReports do
		if clock - report.Time > 2 or not zone.Parent then
			rainReports[zone] = nil
			continue
		end
		local localPoint = zone.CFrame:PointToObjectSpace(position)
		local half = zone.Size / 2
		if math.abs(localPoint.X) <= half.X and math.abs(localPoint.Z) <= half.Z then
			strongest = math.max(strongest, report.Level)
		end
	end
	return strongest
end

-- Lightning says how bright its flash is right now (0..1).
function Weather.reportFlash(brightness: number): ()
	if brightness >= flash or os.clock() - flashTime > 0.05 then
		flash = brightness
		flashTime = os.clock()
	end
end

-- How bright any lightning flash is right now (0..1).
function Weather.flash(): number
	return if os.clock() - flashTime < 0.1 then flash else 0
end

return Weather
