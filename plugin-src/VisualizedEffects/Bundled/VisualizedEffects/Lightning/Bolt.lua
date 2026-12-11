--!strict
--[[
	Bolt
	====
	Builds and animates one lightning bolt. Used in-game by rain zones AND by the
	plugin's Lightning Lab, so the lab shows exactly what players will see.

	  Bolt.generate(settings, seed, from, to)  -> a Shape (segments + stats)
	  Bolt.timing(settings)                    -> how long each phase lasts
	  Bolt.brightnessAt(timing, time)          -> overall flash brightness 0..1
	  Bolt.Renderer                            -> draws a Shape with pooled parts

	How a bolt is made:
	  1. The main channel runs from the sky to the ground. It starts as one line,
	     then each piece is split in two and its middle pushed sideways, again
	     and again (BoltDetail times). Jaggedness = how far the middles move.
	  2. At each bend there is a chance (BranchChance) a branch forks off,
	     angled outward and downward. Branches can fork again (BranchDepth).
	  3. Over time: the bolt GROWS from the sky down (GrowTime), FLASHES, flickers
	     (Restrikes), then FADES. Branches fade first, like real lightning.
]]

local Bolt = {}

export type Segment = {
	A: Vector3,
	B: Vector3,
	Width: number,
	Level: number, -- 0 = main channel, 1 = branch, 2 = branch of a branch...
	Start: number, -- 0..1: when the growing tip reaches A
	Finish: number, -- 0..1: when it reaches B
}

export type Shape = {
	Segments: { Segment },
	Branches: number,
	Length: number, -- total length of every segment, in studs
	Strike: Vector3, -- where it hits the ground
}

export type Timing = {
	Grow: number,
	Restrikes: number,
	Gap: number,
	Fade: number,
	Total: number,
}

-- The settings a bolt needs (a rain zone's settings have all of these).
export type Settings = {
	BoltWidth: number,
	BoltDetail: number,
	Jaggedness: number,
	BranchChance: number,
	BranchDepth: number,
	BranchLength: number,
	GrowTime: number,
	Restrikes: number,
	RestrikeGap: number,
	FadeTime: number,
	[string]: any,
}

local MAX_SEGMENTS = 400 -- hard cap, so extreme settings can't flood a phone with parts

-- A random direction at a right angle to `direction`.
local function sideways(direction: Vector3, random: Random): Vector3
	local helper = if math.abs(direction.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
	local u = direction:Cross(helper).Unit
	local v = direction:Cross(u).Unit
	local angle = random:NextNumber() * 2 * math.pi
	return u * math.cos(angle) + v * math.sin(angle)
end

-- Splits a line into a jagged path of points (midpoint displacement).
local function jaggedPath(from: Vector3, to: Vector3, detail: number, jaggedness: number, random: Random): { Vector3 }
	local points = { from, to }
	for _ = 1, detail do
		local nextPoints = { points[1] }
		for index = 1, #points - 1 do
			local a, b = points[index], points[index + 1]
			local offset = b - a
			local length = offset.Magnitude
			local middle = (a + b) / 2
			if length > 1e-3 then
				middle += sideways(offset / length, random) * (length * jaggedness * 0.5 * random:NextNumber(0.3, 1))
			end
			table.insert(nextPoints, middle)
			table.insert(nextPoints, b)
		end
		points = nextPoints
	end
	return points
end

-- Builds a bolt from `from` (in the sky) to `to` (the ground). The same seed and
-- settings always give the same bolt, so every player sees the same strike.
function Bolt.generate(settings: Settings, seed: number, from: Vector3, to: Vector3): Shape
	local random = Random.new(seed)
	local segments: { Segment } = {}
	local branches = 0
	local totalLength = 0
	local mainLength = math.max((to - from).Magnitude, 1)
	local detail = math.clamp(math.floor(settings.BoltDetail), 1, 8)
	local maxDepth = math.clamp(math.floor(settings.BranchDepth), 0, 4)

	-- Adds one channel (main or branch) and, recursively, its branches.
	local function channel(a: Vector3, b: Vector3, level: number, width: number, startTime: number, steps: number)
		local points = jaggedPath(a, b, steps, settings.Jaggedness, random)
		local travelled = 0
		-- BranchChance is per 8 bends, so a more detailed bolt doesn't sprout more
		-- branches; branches of branches fork half as often again.
		local chancePerBend = settings.BranchChance * 8 / #points / (level + 1)
		for index = 1, #points - 1 do
			if #segments >= MAX_SEGMENTS then
				return
			end
			local p, q = points[index], points[index + 1]
			local length = (q - p).Magnitude
			local segmentStart = startTime + travelled / mainLength
			travelled += length
			totalLength += length
			table.insert(segments, {
				A = p,
				B = q,
				-- Channels taper a little towards their tip.
				Width = width * (1 - 0.35 * (index / #points)),
				Level = level,
				Start = math.min(segmentStart, 1),
				Finish = math.min(startTime + travelled / mainLength, 1),
			})

			-- Maybe fork a branch at this bend.
			local isLast = index == #points - 1
			if level < maxDepth and not isLast and random:NextNumber() < chancePerBend then
				local direction = (q - p).Unit
				local out = sideways(direction, random)
				-- Mostly keeps going down, tilted outward by 25..60 degrees.
				local tilt = math.rad(random:NextNumber(25, 60))
				local branchDirection = (direction * math.cos(tilt) + out * math.sin(tilt)).Unit
				local remaining = (b - q).Magnitude
				local branchLength = remaining * settings.BranchLength * random:NextNumber(0.5, 1.2)
				if branchLength > width * 4 then
					branches += 1
					channel(q, q + branchDirection * branchLength, level + 1, width * 0.55, segmentStart, math.max(steps - 2, 1))
				end
			end
		end
	end

	channel(from, to, 0, settings.BoltWidth, 0, detail)

	return {
		Segments = segments,
		Branches = branches,
		Length = totalLength,
		Strike = to,
	}
end

function Bolt.timing(settings: Settings): Timing
	local grow = math.max(settings.GrowTime, 0)
	local restrikes = math.clamp(math.floor(settings.Restrikes), 0, 10)
	local gap = math.max(settings.RestrikeGap, 0.01)
	local fade = math.max(settings.FadeTime, 0.01)
	return {
		Grow = grow,
		Restrikes = restrikes,
		Gap = gap,
		Fade = fade,
		Total = grow + restrikes * gap + fade,
	}
end

-- How bright the flash is at `time` seconds after the bolt starts (0..1).
-- Dim while the leader grows, full at the strike, a dip and a pop for each
-- restrike, then a smooth fade.
function Bolt.brightnessAt(timing: Timing, time: number): number
	if time < 0 or time > timing.Total then
		return 0
	end
	if time < timing.Grow then
		return 0.25
	end
	local sinceStrike = time - timing.Grow
	local flickerEnd = timing.Restrikes * timing.Gap
	if sinceStrike < flickerEnd then
		local phase = (sinceStrike % timing.Gap) / timing.Gap
		return if phase < 0.5 then 1 else 0.45 -- on / off flicker
	end
	local fade = (sinceStrike - flickerEnd) / timing.Fade
	return (1 - math.clamp(fade, 0, 1)) ^ 2
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

export type Look = {
	Color: Color3,
	Material: Enum.Material,
}

export type Renderer = {
	Parent: Instance,
	Pool: { BasePart },
	Used: number,
	Shape: Shape?,
	Timing: Timing?,
	Look: Look,
	draw: (self: Renderer, shape: Shape, timing: Timing, look: Look) -> (),
	update: (self: Renderer, time: number) -> boolean,
	hide: (self: Renderer) -> (),
	destroy: (self: Renderer) -> (),
}

local Renderer = {}
Renderer.__index = Renderer

-- Parts are reused between strikes, so a storm never creates new parts after its first bolt.
function Bolt.newRenderer(parent: Instance): Renderer
	return setmetatable({
		Parent = parent,
		Pool = {},
		Used = 0,
		Shape = nil,
		Timing = nil,
		Look = { Color = Color3.new(1, 1, 1), Material = Enum.Material.Neon },
	}, Renderer) :: any
end

local function newSegmentPart(parent: Instance): BasePart
	local part = Instance.new("Part")
	part.Name = "BoltSegment"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Locked = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Transparency = 1
	part.Parent = parent
	return part
end

function Renderer.draw(self: Renderer, shape: Shape, timing: Timing, look: Look): ()
	self.Shape = shape
	self.Timing = timing
	self.Look = look
	local segments = shape.Segments

	while #self.Pool < #segments do
		table.insert(self.Pool, newSegmentPart(self.Parent))
	end

	for index, segment in segments do
		local part = self.Pool[index]
		local length = (segment.B - segment.A).Magnitude
		part.Size = Vector3.new(segment.Width, segment.Width, length + segment.Width * 0.5)
		part.CFrame = CFrame.lookAt((segment.A + segment.B) / 2, segment.B)
		part.Color = look.Color
		part.Material = look.Material
		part.Transparency = 1
	end
	for index = #segments + 1, self.Used do
		self.Pool[index].Transparency = 1
	end
	self.Used = #segments
end

-- Shows the bolt as it looks `time` seconds after it started.
-- Returns false once the bolt has completely faded.
function Renderer.update(self: Renderer, time: number): boolean
	local shape, timing = self.Shape, self.Timing
	if not shape or not timing then
		return false
	end
	if time > timing.Total then
		self:hide()
		return false
	end

	local brightness = Bolt.brightnessAt(timing, time)
	local tip = if timing.Grow > 0 then time / timing.Grow else 1
	local sinceStrike = time - timing.Grow
	-- Branches are gone by the time the main channel starts its final fade.
	local branchLife = timing.Restrikes * timing.Gap + timing.Fade * 0.4

	for index, segment in shape.Segments do
		local part = self.Pool[index]
		local visible: number
		if tip < 1 then
			visible = if segment.Start <= tip then 0.55 else 0 -- the leader creeping down
		elseif segment.Level == 0 then
			visible = brightness
		else
			local branchFade = 1 - math.clamp(sinceStrike / math.max(branchLife, 0.01), 0, 1)
			visible = brightness * branchFade / (1 + segment.Level * 0.4)
		end
		local transparency = 1 - math.clamp(visible, 0, 1)
		if part.Transparency ~= transparency then
			part.Transparency = transparency
		end
	end
	return true
end

function Renderer.hide(self: Renderer): ()
	for index = 1, self.Used do
		self.Pool[index].Transparency = 1
	end
	self.Shape = nil
end

function Renderer.destroy(self: Renderer): ()
	for _, part in self.Pool do
		part:Destroy()
	end
	table.clear(self.Pool)
	self.Used = 0
end

return Bolt
