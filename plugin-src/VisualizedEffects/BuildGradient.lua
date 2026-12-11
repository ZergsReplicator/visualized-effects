--!strict
--[[
	BuildGradient
	=============
	Colors a build with a gradient instead of one flat color. The shape is
	cut into bands along the gradient (each band still merged into as few
	parts as possible) and every band gets its color from the gradient.

	  Colors    the gradient itself (a ColorSequence: two or more stops)
	  Apply     which material it colors: Main, Second or Both
	  Yaw/Pitch which way it runs (Pitch 90 = bottom to top, Pitch 0 + Yaw 0 = along +Z)
	  Mode      how it varies across the shape:
	              Linear  from one side to the other
	              Mirror  from the middle out to both sides
	              Radial  from a centre line outwards (Yaw/Pitch = the line)
	              Sphere  from the centre point outwards
	              Noise   cloudy patches (Scale = patch size in studs)
	  Steps     0 = smooth (fine bands); 2 or more = that many hard bands
	  Jitter    0..1: random brightness change per part
	  Reverse   runs it the other way
]]

local BuildGradient = {}

export type Gradient = {
	Enabled: boolean,
	Colors: ColorSequence,
	Apply: string, -- "Main" | "Second" | "Both"
	Mode: string,
	Yaw: number,
	Pitch: number,
	Steps: number,
	Jitter: number,
	Reverse: boolean,
	Scale: number,
}

BuildGradient.Modes = { "Linear", "Mirror", "Radial", "Sphere", "Noise" }
BuildGradient.Applies = { "Main", "Second", "Both" }

local SMOOTH_BANDS = 16

function BuildGradient.default(): Gradient
	return {
		Enabled = false,
		Colors = ColorSequence.new(Color3.fromRGB(255, 170, 60), Color3.fromRGB(120, 60, 210)),
		Apply = "Main",
		Mode = "Linear",
		Yaw = 0,
		Pitch = 90,
		Steps = 0,
		Jitter = 0,
		Reverse = false,
		Scale = 12,
	}
end

-- The direction the gradient runs in.
function BuildGradient.direction(g: Gradient): Vector3
	local yaw, pitch = math.rad(g.Yaw), math.rad(g.Pitch)
	return Vector3.new(math.cos(pitch) * math.sin(yaw), math.sin(pitch), math.cos(pitch) * math.cos(yaw))
end

-- Where a point sits on the gradient (0..1).
--   c     : the point inside the build's box, each axis -0.5..0.5
--   world : the point in studs (for Noise)
function BuildGradient.position(g: Gradient, c: Vector3, world: Vector3): number
	local t: number
	local mode = g.Mode
	if mode == "Sphere" then
		t = c.Magnitude / 0.866
	elseif mode == "Noise" then
		local s = math.max(g.Scale, 0.1)
		t = math.noise(world.X / s + 0.37, world.Y / s + 0.11, world.Z / s + 0.73) * 0.9 + 0.5
	else
		local d = BuildGradient.direction(g)
		local reach = 0.5 * (math.abs(d.X) + math.abs(d.Y) + math.abs(d.Z))
		local along = c:Dot(d) / math.max(reach, 1e-6) -- -1..1 from one side to the other
		if mode == "Mirror" then
			t = math.abs(along)
		elseif mode == "Radial" then
			local away = c - d * c:Dot(d)
			t = away.Magnitude / 0.7072
		else
			t = along * 0.5 + 0.5
		end
	end
	t = math.clamp(t, 0, 1)
	if g.Reverse then
		t = 1 - t
	end
	return t
end

function BuildGradient.bandCount(g: Gradient): number
	return if g.Steps >= 2 then math.min(math.floor(g.Steps), 64) else SMOOTH_BANDS
end

-- Which band (0-based) a gradient position falls in.
function BuildGradient.band(g: Gradient, t: number): number
	local n = BuildGradient.bandCount(g)
	if g.Steps >= 2 then
		return math.min(math.floor(t * n), n - 1)
	end
	return math.round(t * (n - 1))
end

-- The color at a gradient position (0..1).
function BuildGradient.sample(colors: ColorSequence, t: number): Color3
	local points = colors.Keypoints
	if t <= points[1].Time then
		return points[1].Value
	end
	for index = 2, #points do
		local a, b = points[index - 1], points[index]
		if t <= b.Time then
			local span = b.Time - a.Time
			return a.Value:Lerp(b.Value, if span > 0 then (t - a.Time) / span else 0)
		end
	end
	return points[#points].Value
end

-- The color of a band.
function BuildGradient.bandColor(g: Gradient, band: number): Color3
	local n = BuildGradient.bandCount(g)
	local t = if n <= 1 then 0 elseif g.Steps >= 2 then (band + 0.5) / n else band / (n - 1)
	return BuildGradient.sample(g.Colors, t)
end

function BuildGradient.applies(g: Gradient, slot: number): boolean
	return g.Enabled and (g.Apply == "Both" or (g.Apply == "Main" and slot == 1) or (g.Apply == "Second" and slot == 2))
end

-- A little random brightness change for one part (Jitter), the same every time for the same spot.
function BuildGradient.jitter(g: Gradient, color: Color3, at: Vector3): Color3
	if g.Jitter <= 0 then
		return color
	end
	local x, y, z = math.floor(at.X * 2), math.floor(at.Y * 2), math.floor(at.Z * 2)
	local h = bit32.bxor(x * 73856093, y * 19349663, z * 83492791) % 1000
	local f = 1 + g.Jitter * (h / 500 - 1)
	return Color3.new(math.clamp(color.R * f, 0, 1), math.clamp(color.G * f, 0, 1), math.clamp(color.B * f, 0, 1))
end

-- Reads a color: #hex, r,g,b or a BrickColor name.
function BuildGradient.parseColor(text: string): Color3?
	local hex = string.match(text, "^#?(%x%x%x%x%x%x)$")
	if hex then
		return Color3.fromHex(hex)
	end
	local r, g, b = string.match(text, "^(%d+),(%d+),(%d+)$")
	if r then
		return Color3.fromRGB(tonumber(r) :: number, tonumber(g) :: number, tonumber(b) :: number)
	end
	local brick = BrickColor.new((string.gsub(text, "_", " ")))
	if string.lower(brick.Name) == string.lower((string.gsub(text, "_", " "))) then
		return brick.Color
	end
	return nil
end

-- Evenly spaced stops from a list of colors.
function BuildGradient.fromColors(colors: { Color3 }): ColorSequence
	if #colors == 1 then
		return ColorSequence.new(colors[1])
	end
	local points = {}
	for index, color in colors do
		table.insert(points, ColorSequenceKeypoint.new((index - 1) / (#colors - 1), color))
	end
	return ColorSequence.new(points)
end

-- Named directions for the Direction setting / command.
BuildGradient.Directions = {
	up = { 0, 90 }, down = { 0, -90 },
	x = { 90, 0 }, ["+x"] = { 90, 0 }, ["-x"] = { -90, 0 }, east = { 90, 0 }, west = { -90, 0 },
	z = { 0, 0 }, ["+z"] = { 0, 0 }, ["-z"] = { 180, 0 }, south = { 0, 0 }, north = { 180, 0 },
	diagonal = { 45, 35 },
}

function BuildGradient.describe(g: Gradient): string
	local stops = {}
	for _, point in g.Colors.Keypoints do
		table.insert(stops, "#" .. point.Value:ToHex())
	end
	return string.format(
		"Gradient %s: %s, %s on %s, yaw %g° pitch %g°, %s%s%s",
		if g.Enabled then "on" else "off",
		table.concat(stops, " → "),
		g.Mode,
		g.Apply == "Both" and "both materials" or (g.Apply == "Main" and "the main material" or "the second material"),
		g.Yaw,
		g.Pitch,
		if g.Steps >= 2 then `{g.Steps} bands` else "smooth",
		if g.Jitter > 0 then string.format(", jitter %d%%", math.round(g.Jitter * 100)) else "",
		if g.Reverse then ", reversed" else ""
	)
end

return BuildGradient
