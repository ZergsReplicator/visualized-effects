--!strict
--[[
	BuildShapes
	===========
	Every shape Building mode can make. Each one is described by:

	  Id, Name, Category, Description
	  Params    the numbers you can change (sizes are in blocks)
	  Size(p)   how many blocks wide/tall/deep it is for those numbers
	  Inside(x, y, z, c)
	            is this block part of the shape? x, y, z run from -1 to 1
	            across the shape's box (y = up); c has the box size in blocks
	            (c.sx, c.sy, c.sz), the block's own index (c.i, c.j, c.k) and
	            the params (c.p). Returns 0/false (empty), 1/true (main
	            material) or 2 (second material: leaves, snow caps...).
	  Build(grid, c)
	            instead of Inside: draws into the block grid directly
	            (for curves like helixes and knots).
	  Smooth(add, S, p, c)
	            optional: builds the shape out of real Roblox parts (balls,
	            cylinders, wedges) instead of blocks. S = the box size in
	            studs, centred on 0. add(kind, cframe, size, slot).
	            Returns false when it can't (then blocks are used).
	  Suggest   materials that suit it (used when "Suggested materials" is on)

	Fitting a shape to the selection just gives it the selection's size, so
	every shape works both ways.
]]

export type Param = {
	Key: string,
	Label: string,
	Default: number,
	Min: number,
	Max: number,
	Step: number?,
	Hint: string?,
}

export type Context = {
	sx: number, sy: number, sz: number,
	i: number, j: number, k: number,
	p: { [string]: number },
	[string]: any,
}

export type AddPart = (kind: string, cframe: CFrame, size: Vector3, slot: number?) -> ()

export type Shape = {
	Id: string,
	Name: string,
	Category: string,
	Description: string,
	Params: { Param },
	Size: (p: { [string]: number }) -> (number, number, number),
	Inside: ((x: number, y: number, z: number, c: Context) -> any)?,
	Build: ((grid: any, c: Context) -> ())?,
	Prepare: ((c: Context) -> ())?,
	Smooth: ((add: AddPart, S: Vector3, p: { [string]: number }, c: Context) -> boolean?)?,
	Suggest: { string }?,
	Aliases: { string }?,
	Turnable: boolean?,
	Expression: boolean?,
}

local BuildShapes = {}

local TAU = math.pi * 2
local sqrt, abs, max, min, floor, sin, cos, atan2 = math.sqrt, math.abs, math.max, math.min, math.floor, math.sin, math.cos, math.atan2
local noise = math.noise

BuildShapes.Categories = { "Basic", "Prisms", "Building", "Nature", "Math & Fun" }

local list: { Shape } = {}

local function P(key: string, label: string, default: number, lo: number, hi: number, hint: string?): Param
	return { Key = key, Label = label, Default = default, Min = lo, Max = hi, Hint = hint }
end

local function add(shape: Shape): Shape
	table.insert(list, shape)
	return shape
end

-- Cell-space position of the current block, measured from the box's centre (x, z) and floor (y).
local function cellXZ(c: Context): (number, number)
	return c.i + 0.5 - c.sx / 2, c.k + 0.5 - c.sz / 2
end

-- Height of the current block as 0..1 (bottom block centre ~0, top ~1).
local function frac(c: Context): number
	return (c.j + 0.5) / c.sy
end

-- Radius of a circle filling the box's footprint (in blocks).
local function footRadius(c: Context): number
	return min(c.sx, c.sz) / 2
end

-- Round shapes stretch into ovals when their box isn't square. For the current block:
--   d     its distance from the middle (in blocks)
--   edge  how far the oval's edge is in that same direction (in blocks)
-- so "inside" is d <= edge, and a wall T blocks thick is edge - T < d <= edge.
-- Signed distance (in blocks) from a point to the edge of an oval with half-widths rx, rz:
-- negative inside, 0 on the edge. Measured square to the edge, so a wall keeps its
-- thickness all the way round even on a long, thin oval.
local function edgeDistance(px: number, pz: number, rx: number, rz: number): number
	rx, rz = max(rx, 0.25), max(rz, 0.25)
	local f = (px / rx) ^ 2 + (pz / rz) ^ 2 - 1
	local gx, gz = 2 * px / (rx * rx), 2 * pz / (rz * rz)
	local slope = sqrt(gx * gx + gz * gz)
	if slope < 1e-6 then
		return -min(rx, rz)
	end
	return f / slope
end

-- Is a block part of an oval wall (half-widths rx, rz, wall t blocks thick)? It is when
-- it's inside the oval and an outside block is within t steps of it (side by side, not
-- diagonally). That's how voxel walls are made: the wall is always closed and
-- connected, so long thin ovals never break into slivers or leak at the corners.
local function ovalWall(px: number, pz: number, rx: number, rz: number, t: number): boolean
	rx, rz = max(rx, 0.25), max(rz, 0.25)
	local function inside(x: number, z: number): boolean
		return (x / rx) ^ 2 + (z / rz) ^ 2 <= 1
	end
	if not inside(px, pz) then
		return false
	end
	local reach = max(1, floor(t + 0.5))
	for dx = -reach, reach do
		local rest = reach - abs(dx)
		for dz = -rest, rest do
			if (dx ~= 0 or dz ~= 0) and not inside(px + dx, pz + dz) then
				return true
			end
		end
	end
	return false
end

local function oval(c: Context, shrinkX: number?, shrinkZ: number?): (number, number)
	local px, pz = cellXZ(c)
	local rx = max(c.sx / 2 - (shrinkX or 0), 0.25)
	local rz = max(c.sz / 2 - (shrinkZ or shrinkX or 0), 0.25)
	local d = sqrt(px * px + pz * pz)
	local n = sqrt((px / rx) ^ 2 + (pz / rz) ^ 2)
	local edge = if n > 1e-9 then d / n else min(rx, rz)
	return d, edge
end

---------------------------------------------------------------------------
-- Helpers for Smooth builds
---------------------------------------------------------------------------

-- A cylinder from a to b (Roblox cylinders run along their X axis).
local function cylinderBetween(addPart: AddPart, a: Vector3, b: Vector3, diameter: number, slot: number?): ()
	local mid = (a + b) / 2
	local length = (b - a).Magnitude
	if length < 1e-3 then
		return
	end
	local dir = (b - a).Unit
	local up = if abs(dir.Y) > 0.98 then Vector3.xAxis else Vector3.yAxis
	local cf = CFrame.lookAt(mid, b, up) * CFrame.Angles(0, math.rad(90), 0)
	addPart("Cylinder", cf, Vector3.new(length, diameter, diameter), slot)
end

local function verticalCylinder(addPart: AddPart, center: Vector3, height: number, diameter: number, slot: number?): ()
	addPart("Cylinder", CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(height, diameter, diameter), slot)
end

-- A box from a to b with the given cross-section (width across, height up).
local function boxBetween(addPart: AddPart, a: Vector3, b: Vector3, width: number, height: number, slot: number?, up: Vector3?): ()
	local mid = (a + b) / 2
	local length = (b - a).Magnitude
	if length < 1e-3 then
		return
	end
	local dir = (b - a).Unit
	local upVector = up or (if abs(dir.Y) > 0.98 then Vector3.xAxis else Vector3.yAxis)
	addPart("Block", CFrame.lookAt(mid, b, upVector), Vector3.new(width, height, length), slot)
end

-- Boxes around a ring (radius to the middle of the wall), for rings, tubes and towers.
local function ringOfBoxes(addPart: AddPart, radius: number, wall: number, height: number, y: number, slot: number?): ()
	local segments = math.clamp(math.round(TAU * radius / max(wall, 1) * 0.9), 12, 64)
	local chord = 2 * (radius + wall / 2) * math.tan(math.pi / segments) * 1.02
	for s = 0, segments - 1 do
		local angle = s / segments * TAU
		local cf = CFrame.new(0, y, 0) * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -radius)
		addPart("Block", cf, Vector3.new(chord, height, wall), slot)
	end
end

---------------------------------------------------------------------------
-- Basic
---------------------------------------------------------------------------

add({
	Id = "block", Name = "Block", Category = "Basic",
	Description = "A solid box. Hollow it for a room.",
	Params = { P("W", "Width", 6, 1, 512), P("H", "Height", 4, 1, 512), P("D", "Depth", 6, 1, 512) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function() return true end,
	Smooth = function(addPart, S)
		addPart("Block", CFrame.new(), S)
		return true
	end,
	Aliases = { "box", "cube", "cuboid" },
})

add({
	Id = "sphere", Name = "Sphere", Category = "Basic",
	Description = "A ball. Fit it to a selection for an ellipsoid.",
	Params = { P("R", "Radius", 6, 1, 128) },
	Size = function(p) return p.R * 2, p.R * 2, p.R * 2 end,
	Inside = function(x, y, z) return x * x + y * y + z * z <= 1 end,
	Smooth = function(addPart, S)
		if abs(S.X - S.Y) > 0.01 or abs(S.X - S.Z) > 0.01 then
			return false
		end
		addPart("Ball", CFrame.new(), S)
		return true
	end,
	Aliases = { "ball", "orb" },
})

add({
	Id = "hemisphere", Name = "Hemisphere", Category = "Basic",
	Description = "The top half of a ball, flat side down.",
	Params = { P("R", "Radius", 6, 1, 128) },
	Size = function(p) return p.R * 2, p.R, p.R * 2 end,
	Inside = function(x, _y, z, c)
		local u = frac(c)
		return x * x + u * u + z * z <= 1
	end,
	Aliases = { "halfsphere", "hsphere2" },
})

add({
	Id = "ellipsoid", Name = "Ellipsoid", Category = "Basic",
	Description = "A stretched ball with its own width, height and depth.",
	Params = { P("W", "Width", 12, 1, 256), P("H", "Height", 8, 1, 256), P("D", "Depth", 8, 1, 256) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(x, y, z) return x * x + y * y + z * z <= 1 end,
	Aliases = { "egg", "oval" },
})

add({
	Id = "cylinder", Name = "Cylinder", Category = "Basic",
	Description = "A round pillar standing up.",
	Params = { P("R", "Radius", 5, 1, 128), P("H", "Height", 8, 1, 512) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(x, _y, z) return x * x + z * z <= 1 end,
	Smooth = function(addPart, S)
		if abs(S.X - S.Z) > 0.01 then
			return false
		end
		verticalCylinder(addPart, Vector3.zero, S.Y, S.X)
		return true
	end,
	Aliases = { "cyl", "pillar", "disc", "disk" },
})

add({
	Id = "cone", Name = "Cone", Category = "Basic",
	Description = "Round at the bottom, a point at the top.",
	Params = { P("R", "Radius", 6, 1, 128), P("H", "Height", 12, 1, 512) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(x, _y, z, c)
		local r = 1 - c.j / c.sy
		return x * x + z * z <= r * r
	end,
	Smooth = function(addPart, S)
		if abs(S.X - S.Z) > 0.01 then
			return false
		end
		local slices = math.clamp(math.round(S.Y / 0.6), 6, 40)
		local h = S.Y / slices
		for s = 0, slices - 1 do
			local r = 1 - (s + 0.5) / slices
			verticalCylinder(addPart, Vector3.new(0, -S.Y / 2 + h * (s + 0.5), 0), h, max(S.X * r, 0.05))
		end
		return true
	end,
	Aliases = { "spike" },
})

add({
	Id = "pyramid", Name = "Pyramid", Category = "Basic",
	Description = "A square base that steps up to a point.",
	Params = { P("B", "Base", 11, 1, 256), P("H", "Height", 6, 1, 256) },
	Size = function(p) return p.B, p.H, p.B end,
	Inside = function(x, _y, z, c)
		local r = 1 - c.j / c.sy
		return max(abs(x), abs(z)) <= r + 0.0001
	end,
	Smooth = function(addPart, S)
		-- Four corner wedges, one per quarter, peaks meeting in the middle.
		-- (PyramidCorner = a corner wedge whose peak is over its local +X, -Z corner.)
		local q = Vector3.new(S.X / 2, S.Y, S.Z / 2)
		for turn = 0, 3 do
			local qs = if turn % 2 == 0 then q else Vector3.new(q.Z, q.Y, q.X)
			local cf = CFrame.Angles(0, turn * math.pi / 2, 0) * CFrame.new(-qs.X / 2, 0, qs.Z / 2)
			addPart("PyramidCorner", cf, qs)
		end
		return true
	end,
})

add({
	Id = "wedge", Name = "Ramp", Category = "Basic",
	Description = "A slope rising towards the back. Turn it to face any way.",
	Params = { P("W", "Width", 6, 1, 256), P("H", "Height", 4, 1, 256), P("D", "Length", 8, 1, 256) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(_x, _y, _z, c)
		return (c.j + 0.5) / c.sy <= (c.k + 1) / c.sz
	end,
	Smooth = function(addPart, S)
		addPart("RampWedge", CFrame.new(), S)
		return true
	end,
	Turnable = true,
	Aliases = { "ramp", "slope" },
})

add({
	Id = "cornerwedge", Name = "Corner Wedge", Category = "Basic",
	Description = "Slopes down on two sides from one high corner.",
	Params = { P("W", "Width", 6, 1, 256), P("H", "Height", 6, 1, 256), P("D", "Depth", 6, 1, 256) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(_x, _y, _z, c)
		local u = (c.j + 0.5) / c.sy
		return u <= min((c.i + 1) / c.sx, (c.k + 1) / c.sz)
	end,
	Smooth = function(addPart, S)
		-- Roblox's corner wedge peaks over its +X, -Z corner; turned -90° it peaks over +X, +Z.
		addPart("PyramidCorner", CFrame.Angles(0, math.rad(-90), 0), Vector3.new(S.Z, S.Y, S.X))
		return true
	end,
	Turnable = true,
	Aliases = { "corner" },
})

add({
	Id = "tetrahedron", Name = "Tetrahedron", Category = "Basic",
	Description = "A triangle base rising to a point.",
	Params = { P("S", "Size", 10, 2, 256) },
	Size = function(p) return p.S, math.max(1, math.round(p.S * 0.82)), p.S end,
	Inside = function(x, _y, z, c)
		local s = 1 - c.j / c.sy
		local px = x * 0.8660254
		local pz = -0.5 + (z + 1) * 0.75
		return pz >= -0.5 * s and pz <= s - 1.7320508 * abs(px)
	end,
	Turnable = true,
	Aliases = { "tetra" },
})

add({
	Id = "octahedron", Name = "Diamond", Category = "Basic",
	Description = "Two pyramids base to base: a gem shape.",
	Params = { P("R", "Radius", 6, 1, 128) },
	Size = function(p) return p.R * 2, p.R * 2, p.R * 2 end,
	Inside = function(x, y, z) return abs(x) + abs(y) + abs(z) <= 1.0001 end,
	Aliases = { "diamond", "gem", "octa" },
})

add({
	Id = "capsule", Name = "Capsule", Category = "Basic",
	Description = "A pillar with round ends.",
	Params = { P("R", "Radius", 3, 1, 64), P("H", "Height", 12, 2, 512) },
	Size = function(p) return p.R * 2, max(p.H, p.R * 2), p.R * 2 end,
	Inside = function(x, _y, z, c)
		local rad = footRadius(c)
		local py = c.j + 0.5 - c.sy / 2
		local core = max(c.sy / 2 - rad, 0)
		local dy = max(abs(py) - core, 0) / rad
		return x * x + z * z + dy * dy <= 1
	end,
	Smooth = function(addPart, S)
		if abs(S.X - S.Z) > 0.01 then
			return false
		end
		local d = S.X
		local core = max(S.Y - d, 0)
		if core > 0 then
			verticalCylinder(addPart, Vector3.zero, core, d)
		end
		addPart("Ball", CFrame.new(0, core / 2, 0), Vector3.new(d, d, d))
		addPart("Ball", CFrame.new(0, -core / 2, 0), Vector3.new(d, d, d))
		return true
	end,
	Aliases = { "pill" },
})

add({
	Id = "torus", Name = "Torus", Category = "Basic",
	Description = "A doughnut lying flat.",
	Params = { P("R", "Ring radius", 8, 2, 128), P("T", "Tube radius", 2, 1, 64) },
	Size = function(p) return (p.R + p.T) * 2, p.T * 2, (p.R + p.T) * 2 end,
	Inside = function(_x, _y, _z, c)
		local tube = c.sy / 2
		local py = c.j + 0.5 - c.sy / 2
		-- Distance from the oval the tube follows (its centre line).
		local px, pz = cellXZ(c)
		local off = edgeDistance(px, pz, c.sx / 2 - tube, c.sz / 2 - tube)
		return off * off + py * py <= tube * tube
	end,
	Smooth = function(addPart, S)
		if abs(S.X - S.Z) > 0.01 then
			return false
		end
		local tube = S.Y
		local ring = S.X / 2 - tube / 2
		local segments = math.clamp(math.round(TAU * ring / (tube * 0.7)), 12, 64)
		local length = TAU * ring / segments * 1.08
		for s = 0, segments - 1 do
			local angle = (s + 0.5) / segments * TAU
			local cf = CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -ring)
			addPart("Cylinder", cf, Vector3.new(length, tube, tube))
		end
		return true
	end,
	Aliases = { "donut", "doughnut" },
})

local function ringInside(_x: number, _y: number, _z: number, c: Context): boolean
	local px, pz = cellXZ(c)
	return ovalWall(px, pz, c.sx / 2, c.sz / 2, c.p.T)
end

local function ringSmooth(addPart: AddPart, S: Vector3, p: { [string]: number }, c: Context): boolean?
	if abs(S.X - S.Z) > 0.01 then
		return false
	end
	local wall = p.T * c.grid
	ringOfBoxes(addPart, S.X / 2 - wall / 2, wall, S.Y, 0)
	return true
end

add({
	Id = "ring", Name = "Ring", Category = "Basic",
	Description = "A flat circle with a hole: a halo, a fountain edge, a track.",
	Params = { P("R", "Radius", 8, 2, 256), P("T", "Thickness", 2, 1, 64), P("H", "Height", 1, 1, 64) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = ringInside,
	Smooth = ringSmooth,
	Aliases = { "halo", "annulus" },
})

add({
	Id = "tube", Name = "Tube", Category = "Basic",
	Description = "A hollow round pipe standing up: wells, chimneys, silos.",
	Params = { P("R", "Radius", 5, 2, 256), P("T", "Wall", 1, 1, 64), P("H", "Height", 10, 1, 512) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = ringInside,
	Smooth = ringSmooth,
	Aliases = { "pipe", "hcyl2", "well" },
})

---------------------------------------------------------------------------
-- Prisms
---------------------------------------------------------------------------

add({
	Id = "triprism", Name = "Triangle Prism", Category = "Prisms",
	Description = "A long triangle: a tent or a roof ridge.",
	Params = { P("W", "Width", 8, 2, 256), P("H", "Height", 4, 1, 256), P("D", "Length", 12, 1, 512) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(x, _y, _z, c)
		return abs(x) <= 1 - c.j / c.sy + 0.0001
	end,
	Smooth = function(addPart, S)
		local half = Vector3.new(S.Z, S.Y, S.X / 2)
		addPart("RampWedge", CFrame.new(-S.X / 4, 0, 0) * CFrame.Angles(0, math.rad(90), 0), half)
		addPart("RampWedge", CFrame.new(S.X / 4, 0, 0) * CFrame.Angles(0, math.rad(-90), 0), half)
		return true
	end,
	Turnable = true,
	Aliases = { "tent", "prism" },
})

-- Distance limit of a regular polygon (circumradius 1) at angle a.
local function polygonLimit(a: number, sides: number, spin: number): number
	local sector = TAU / sides
	local local_ = (a - spin) % sector
	return cos(math.pi / sides) / cos(local_ - math.pi / sides)
end

local function polygonInside(sides: number?)
	return function(x: number, _y: number, z: number, c: Context): boolean
		local n = sides or math.clamp(math.round(c.p.N), 3, 32)
		local d = sqrt(x * x + z * z)
		if d < 1e-6 then
			return true
		end
		return d <= polygonLimit(atan2(z, x), n, -math.pi / 2) + 0.0001
	end
end

-- Even-sided prisms are a union of rectangles turned around the middle.
local function polygonSmooth(sides: number?)
	return function(addPart: AddPart, S: Vector3, p: { [string]: number }): boolean?
		local n = sides or math.clamp(math.round(p.N), 3, 32)
		if n % 2 == 1 or abs(S.X - S.Z) > 0.01 then
			return false
		end
		local R = S.X / 2
		local side = 2 * R * sin(math.pi / n)
		local across = 2 * R * cos(math.pi / n)
		for s = 0, n / 2 - 1 do
			local angle = s * TAU / n + math.pi / n
			addPart("Block", CFrame.Angles(0, angle, 0), Vector3.new(side, S.Y, across))
		end
		return true
	end
end

add({
	Id = "polygon", Name = "Polygon Prism", Category = "Prisms",
	Description = "A column with any number of flat sides (3 to 32).",
	Params = { P("N", "Sides", 5, 3, 32), P("R", "Radius", 6, 1, 128), P("H", "Height", 6, 1, 512) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = polygonInside(nil),
	Smooth = polygonSmooth(nil),
	Aliases = { "ngon", "poly" },
})

add({
	Id = "hexprism", Name = "Hexagon Prism", Category = "Prisms",
	Description = "Six flat sides: tiles, pillars, crystal bases.",
	Params = { P("R", "Radius", 6, 1, 128), P("H", "Height", 4, 1, 512) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = polygonInside(6),
	Smooth = polygonSmooth(6),
	Aliases = { "hexagon", "hex" },
})

add({
	Id = "octprism", Name = "Octagon Prism", Category = "Prisms",
	Description = "Eight flat sides: towers, fountains, gazebos.",
	Params = { P("R", "Radius", 6, 1, 128), P("H", "Height", 4, 1, 512) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = polygonInside(8),
	Smooth = polygonSmooth(8),
	Aliases = { "octagon", "oct" },
})

add({
	Id = "star", Name = "Star Prism", Category = "Prisms",
	Description = "A star with any number of points.",
	Params = { P("N", "Points", 5, 3, 24), P("R", "Radius", 8, 2, 128), P("I", "Inner %", 45, 10, 95), P("H", "Height", 2, 1, 256) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(x, _y, z, c)
		local n = math.clamp(math.round(c.p.N), 3, 24)
		local inner = math.clamp(c.p.I, 10, 95) / 100
		local d = sqrt(x * x + z * z)
		if d < 1e-6 then
			return true
		end
		local sector = TAU / n
		local half = sector / 2
		local phi = (atan2(z, x) + math.pi / 2) % sector
		if phi > half then
			phi = sector - phi
		end
		-- Outer point O = (1, 0); inner corner I at angle `half`.
		local ix, iz = inner * cos(half), inner * sin(half)
		local px, pz = d * cos(phi), d * sin(phi)
		local ex, ez = ix - 1, iz
		local cross = ex * (pz - 0) - ez * (px - 1)
		return cross >= -0.0001
	end,
	Aliases = { "starprism" },
})

add({
	Id = "cross", Name = "Cross", Category = "Prisms",
	Description = "A plus sign standing up: paths, signs, crossroads.",
	Params = { P("S", "Size", 9, 3, 256), P("A", "Arm width", 3, 1, 128), P("H", "Height", 1, 1, 256) },
	Size = function(p) return p.S, p.H, p.S end,
	Inside = function(_x, _y, _z, c)
		local px, pz = cellXZ(c)
		local a = c.p.A / 2
		return abs(px) <= a or abs(pz) <= a
	end,
	Smooth = function(addPart, S, p, c)
		local a = p.A * c.grid
		addPart("Block", CFrame.new(), Vector3.new(S.X, S.Y, a))
		addPart("Block", CFrame.new(), Vector3.new(a, S.Y, S.Z))
		return true
	end,
	Aliases = { "plus" },
})

add({
	Id = "heartprism", Name = "Heart", Category = "Prisms",
	Description = "A flat heart shape.",
	Params = { P("S", "Size", 12, 4, 256), P("H", "Height", 2, 1, 128) },
	Size = function(p) return p.S, p.H, p.S end,
	Inside = function(x, _y, z)
		local hx, hz = x * 1.25, -z * 1.25 + 0.15
		local a = hx * hx + hz * hz - 1
		return a * a * a - hx * hx * hz * hz * hz <= 0
	end,
	Turnable = true,
	Aliases = { "love" },
})

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------

add({
	Id = "stairs", Name = "Stairs", Category = "Building",
	Description = "A straight staircase climbing towards the back.",
	Params = { P("W", "Width", 4, 1, 128), P("H", "Steps", 8, 1, 256), P("T", "Step depth", 1, 1, 16), P("F", "Solid (1/0)", 1, 0, 1) },
	Size = function(p) return p.W, p.H, p.H * p.T end,
	Inside = function(_x, _y, _z, c)
		local depth = max(1, math.round(c.sz / c.sy))
		local step = floor(c.k / depth)
		if c.p.F >= 1 then
			return c.j <= step
		end
		return c.j == step
	end,
	Turnable = true,
	Aliases = { "staircase", "steps" },
})

add({
	Id = "spiralstairs", Name = "Spiral Staircase", Category = "Building",
	Description = "Steps winding around a centre post.",
	Params = { P("R", "Radius", 5, 2, 64), P("H", "Height", 16, 2, 512), P("N", "Steps per turn", 16, 4, 64), P("C", "Post radius", 1, 0, 16) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(_x, _y, _z, c)
		local px, pz = cellXZ(c)
		local d, outer = oval(c)
		if d <= c.p.C + 0.5 and c.p.C > 0 then
			return true
		end
		if d > outer then
			return false
		end
		local n = max(4, math.round(c.p.N))
		local a = (atan2(pz, px) + TAU) % TAU
		local step = floor(a / TAU * n)
		return c.j % n == step
	end,
	Smooth = function(addPart, S, p, c)
		if abs(S.X - S.Z) > 0.01 then
			return false
		end
		local g = c.grid
		local n = max(4, math.round(p.N))
		local rise = g
		local outer = S.X / 2
		local post = p.C * g
		local steps = floor(S.Y / rise)
		for s = 0, steps - 1 do
			local angle = ((s % n) + 0.5) / n * TAU
			local width = TAU * outer / n * 1.1
			local length = outer - post * 0.5
			local cf = CFrame.new(0, -S.Y / 2 + rise * (s + 0.5), 0) * CFrame.Angles(0, -angle + math.pi / 2, 0) * CFrame.new(0, 0, -(post * 0.5 + length / 2))
			addPart("Block", cf, Vector3.new(width, rise, length))
		end
		if post > 0 then
			verticalCylinder(addPart, Vector3.zero, S.Y, post * 2 + g)
		end
		return true
	end,
	Aliases = { "spiral_stairs", "winding" },
})

local function archInside(_x: number, _y: number, _z: number, c: Context): boolean
	local half = c.sx / 2
	local t = c.p.T
	local px = c.i + 0.5 - half
	local py = c.j + 0.5
	local ox, oy = px / half, py / c.sy
	if ox * ox + oy * oy > 1 then
		return false
	end
	local ih, iv = half - t, c.sy - t
	if ih <= 0 or iv <= 0 then
		return true
	end
	local ix, iy = px / ih, py / iv
	return ix * ix + iy * iy > 1
end

local function archSmooth(addPart: AddPart, S: Vector3, p: { [string]: number }, c: Context): boolean?
	local t = p.T * c.grid
	local a, b = S.X / 2 - t / 2, S.Y - t / 2
	local segments = math.clamp(math.round((a + b) * 1.6 / max(t, 0.5)), 8, 48)
	local base = -S.Y / 2
	local last: Vector3? = nil
	for s = 0, segments do
		local angle = s / segments * math.pi
		local point = Vector3.new(-cos(angle) * a, base + sin(angle) * b, 0)
		if last then
			local dir = (point - last).Unit
			local outward = Vector3.new(-dir.Y, dir.X, 0)
			local extra = t * 0.15
			boxBetween(addPart, last - dir * extra, point + dir * extra, S.Z, t, nil, outward)
		end
		last = point
	end
	return true
end

add({
	Id = "arch", Name = "Arch", Category = "Building",
	Description = "A rounded arch: doorways, gates, bridges.",
	Params = { P("W", "Span", 10, 3, 256), P("H", "Height", 6, 2, 256), P("D", "Depth", 2, 1, 128), P("T", "Thickness", 2, 1, 32) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = archInside,
	Smooth = archSmooth,
	Turnable = true,
	Aliases = { "gate", "doorway" },
})

add({
	Id = "vault", Name = "Tunnel Vault", Category = "Building",
	Description = "A long arched roof: tunnels, halls, mine shafts.",
	Params = { P("W", "Span", 10, 3, 256), P("H", "Height", 6, 2, 256), P("D", "Length", 20, 1, 512), P("T", "Thickness", 1, 1, 32) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = archInside,
	Smooth = archSmooth,
	Turnable = true,
	Aliases = { "tunnel", "barrel" },
})

add({
	Id = "dome", Name = "Dome", Category = "Building",
	Description = "A hollow half ball: roofs, igloos, observatories.",
	Params = { P("R", "Radius", 8, 2, 128), P("T", "Thickness", 1, 1, 32) },
	Size = function(p) return p.R * 2, p.R, p.R * 2 end,
	Inside = function(_x, _y, _z, c)
		local rx, rz = c.sx / 2, c.sz / 2
		local px, pz = cellXZ(c)
		local py = c.j + 0.5
		local nx, ny, nz = px / rx, py / c.sy, pz / rz
		local outer = nx * nx + ny * ny + nz * nz
		if outer > 1 then
			return false
		end
		local t = c.p.T
		local ix0, iz0, iv = rx - t, rz - t, c.sy - t
		if ix0 <= 0 or iz0 <= 0 or iv <= 0 then
			return true
		end
		local ix, iy, iz = px / ix0, py / iv, pz / iz0
		return ix * ix + iy * iy + iz * iz > 1
	end,
	Aliases = { "igloo", "cupola" },
})

local function onionRadius(u: number): number
	if u <= 0.35 then
		return 0.72 + 0.28 * sin((u / 0.35) * math.pi / 2)
	end
	local t = (u - 0.35) / 0.65
	return cos(t * math.pi / 2) ^ 1.6
end

add({
	Id = "onion", Name = "Onion Dome", Category = "Building",
	Description = "A bulb that swells and narrows to a point, like a palace roof.",
	Params = { P("R", "Radius", 6, 2, 128), P("H", "Height", 14, 3, 256) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(x, _y, z, c)
		local r = onionRadius(frac(c))
		return x * x + z * z <= r * r
	end,
	Aliases = { "bulb", "palace" },
})

add({
	Id = "tower", Name = "Castle Tower", Category = "Building",
	Description = "A round hollow tower with a floor and battlements on top.",
	Params = { P("R", "Radius", 5, 2, 64), P("H", "Height", 14, 3, 512), P("T", "Wall", 1, 1, 16) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(_x, _y, _z, c)
		local px, pz = cellXZ(c)
		local d, outer = oval(c)
		if d > outer then
			return false
		end
		if c.j == 0 then
			return true
		end
		if not ovalWall(px, pz, c.sx / 2, c.sz / 2, c.p.T) then
			return false
		end
		if c.j == c.sy - 1 then
			local count = max(4, math.round(TAU * outer / 2.5 / 2) * 2)
			local a = (atan2(pz, px) + TAU) % TAU
			return floor(a / TAU * count) % 2 == 0
		end
		return true
	end,
	Smooth = function(addPart, S, p, c)
		if abs(S.X - S.Z) > 0.01 then
			return false
		end
		local g = c.grid
		local wall = p.T * g
		local radius = S.X / 2 - wall / 2
		verticalCylinder(addPart, Vector3.new(0, -S.Y / 2 + g / 2, 0), g, S.X)
		ringOfBoxes(addPart, radius, wall, S.Y - 2 * g, 0)
		local count = max(4, math.round(TAU * S.X / 2 / (2.5 * g) / 2) * 2)
		for s = 0, count - 1, 2 do
			local angle = (s + 0.5) / count * TAU
			local cf = CFrame.new(0, S.Y / 2 - g / 2, 0) * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -radius)
			addPart("Block", cf, Vector3.new(TAU * S.X / 2 / count, g, wall))
		end
		return true
	end,
	Aliases = { "turret", "keep" },
})

add({
	Id = "battlement", Name = "Castle Wall", Category = "Building",
	Description = "A straight wall with notched battlements along the top.",
	Params = { P("L", "Length", 16, 2, 512), P("H", "Height", 6, 2, 256), P("T", "Thickness", 2, 1, 32), P("M", "Notch width", 1, 1, 16) },
	Size = function(p) return p.L, p.H, p.T end,
	Inside = function(_x, _y, _z, c)
		if c.j < c.sy - 1 then
			return true
		end
		return floor(c.i / max(1, c.p.M)) % 2 == 0
	end,
	Turnable = true,
	Aliases = { "castlewall", "rampart", "crenel" },
})

add({
	Id = "column", Name = "Column", Category = "Building",
	Description = "A classical column with a square base and top. Fluting optional.",
	Params = { P("R", "Radius", 2, 1, 32), P("H", "Height", 12, 5, 512), P("F", "Fluted (1/0)", 1, 0, 1) },
	Size = function(p) return p.R * 2 + 2, p.H, p.R * 2 + 2 end,
	Inside = function(_x, _y, _z, c)
		local px, pz = cellXZ(c)
		local d, shaft = oval(c, 1)
		if c.j == 0 or c.j == c.sy - 1 then
			return true
		end
		if c.j == 1 or c.j == c.sy - 2 then
			return d <= shaft + 0.7
		end
		if d > shaft then
			return false
		end
		if c.p.F >= 1 and shaft >= 2 and ovalWall(px, pz, c.sx / 2 - 1, c.sz / 2 - 1, 0.9) then
			local flutes = max(8, math.round(TAU * shaft / 1.5 / 2) * 2)
			local a = (atan2(pz, px) + TAU) % TAU
			return floor(a / TAU * flutes) % 2 == 0
		end
		return true
	end,
	Smooth = function(addPart, S, _p, c)
		local g = c.grid
		if abs(S.X - S.Z) > 0.01 then
			return false
		end
		local shaft = S.X - 2 * g
		addPart("Block", CFrame.new(0, -S.Y / 2 + g / 2, 0), Vector3.new(S.X, g, S.Z))
		addPart("Block", CFrame.new(0, S.Y / 2 - g / 2, 0), Vector3.new(S.X, g, S.Z))
		verticalCylinder(addPart, Vector3.new(0, -S.Y / 2 + g * 1.5, 0), g, shaft + 1.2 * g)
		verticalCylinder(addPart, Vector3.new(0, S.Y / 2 - g * 1.5, 0), g, shaft + 1.2 * g)
		verticalCylinder(addPart, Vector3.zero, S.Y - 4 * g, shaft)
		return true
	end,
	Aliases = { "pillar2", "doric" },
})

add({
	Id = "gableroof", Name = "Gable Roof", Category = "Building",
	Description = "Two sloped sides meeting at a ridge: a house roof shell.",
	Params = { P("W", "Width", 10, 2, 256), P("H", "Height", 5, 1, 256), P("D", "Length", 12, 1, 512), P("T", "Thickness", 1, 1, 16) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(x, _y, _z, c)
		local top = 1 - c.j / c.sy
		if abs(x) > top + 0.0001 then
			return false
		end
		local t = c.p.T * 2 / c.sx
		return abs(x) >= top - t * 1.5 or c.j >= c.sy - c.p.T
	end,
	Smooth = function(addPart, S)
		local half = Vector3.new(S.Z, S.Y, S.X / 2)
		addPart("RampWedge", CFrame.new(-S.X / 4, 0, 0) * CFrame.Angles(0, math.rad(90), 0), half)
		addPart("RampWedge", CFrame.new(S.X / 4, 0, 0) * CFrame.Angles(0, math.rad(-90), 0), half)
		return true
	end,
	Turnable = true,
	Aliases = { "roof", "gable" },
	Suggest = { "ClayRoofTiles", "Wood" },
})

add({
	Id = "hiproof", Name = "Hip Roof", Category = "Building",
	Description = "Slopes down on all four sides to a short ridge.",
	Params = { P("W", "Width", 12, 2, 256), P("H", "Height", 5, 1, 256), P("D", "Length", 16, 2, 512) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(_x, _y, _z, c)
		local px, pz = cellXZ(c)
		local toEdge = min(c.sx / 2 - abs(px), c.sz / 2 - abs(pz)) + 0.5
		local rise = c.sy / (min(c.sx, c.sz) / 2)
		return c.j + 0.5 <= toEdge * rise + 0.0001
	end,
	Aliases = { "hip" },
	Suggest = { "RoofShingles", "Wood" },
})

add({
	Id = "bridge", Name = "Arch Bridge", Category = "Building",
	Description = "A curved deck with railings along both sides.",
	Params = { P("L", "Span", 24, 4, 512), P("W", "Width", 5, 3, 64), P("H", "Rise", 4, 1, 64) },
	Size = function(p) return p.L, p.H + 2, p.W end,
	Inside = function(x, _y, _z, c)
		local rise = c.sy - 2
		local deck = floor(rise * (1 - x * x) + 0.5)
		if c.j == deck then
			return 1
		end
		if c.j == deck + 1 and (c.k == 0 or c.k == c.sz - 1) then
			return 2
		end
		return false
	end,
	Turnable = true,
	Aliases = { "footbridge" },
	Suggest = { "WoodPlanks", "Wood" },
})

add({
	Id = "fence", Name = "Fence", Category = "Building",
	Description = "Posts with two rails between them.",
	Params = { P("L", "Length", 13, 2, 512), P("H", "Height", 3, 2, 32), P("S", "Post gap", 3, 1, 32) },
	Size = function(p) return p.L, p.H, 1 end,
	Inside = function(_x, _y, _z, c)
		local gap = max(1, c.p.S + 1)
		if c.i % gap == 0 or c.i == c.sx - 1 then
			return 1
		end
		return (c.j == c.sy - 1 or c.j == floor((c.sy - 1) / 2)) and 2 or false
	end,
	Turnable = true,
	Aliases = { "railing" },
	Suggest = { "Wood", "WoodPlanks" },
})

add({
	Id = "windowwall", Name = "Windowed Wall", Category = "Building",
	Description = "A wall with a grid of window holes.",
	Params = { P("L", "Length", 16, 3, 512), P("H", "Height", 9, 3, 256), P("A", "Window width", 2, 1, 32), P("B", "Window height", 3, 1, 32), P("G", "Gap", 2, 1, 32) },
	Size = function(p) return p.L, p.H, 1 end,
	Inside = function(_x, _y, _z, c)
		local a, b, g = c.p.A, c.p.B, c.p.G
		local ix, iy = c.i - g, c.j - g
		if ix < 0 or iy < 0 or c.i >= c.sx - g or c.j >= c.sy - 1 then
			return true
		end
		local inX = ix % (a + g) < a
		local inY = iy % (b + g) < b
		return not (inX and inY)
	end,
	Turnable = true,
	Aliases = { "windows", "facade" },
})

---------------------------------------------------------------------------
-- Nature
---------------------------------------------------------------------------

add({
	Id = "tree", Name = "Tree", Category = "Nature",
	Description = "A trunk with a round, leafy top. Second material = leaves.",
	Params = { P("T", "Trunk height", 6, 1, 128), P("R", "Canopy radius", 4, 1, 64), P("S", "Seed", 1, 0, 999) },
	Size = function(p) return p.R * 2 + 1, p.T + p.R * 2, p.R * 2 + 1 end,
	Inside = function(_x, _y, _z, c)
		local rad = (min(c.sx, c.sz) - 1) / 2
		local rx, rz = max((c.sx - 1) / 2, 0.5), max((c.sz - 1) / 2, 0.5)
		local px, pz = cellXZ(c)
		local cy = c.sy - rad
		local py = c.j + 0.5 - cy
		-- An oval canopy when the tree is stretched sideways.
		local n2 = (px / rx) ^ 2 + (py / max(rad, 0.5)) ^ 2 + (pz / rz) ^ 2
		if n2 <= 1 then
			local wobble = noise(c.i * 0.45 + c.p.S * 7.1, c.j * 0.45, c.k * 0.45)
			local core = max(rad - 1, 0) / max(rad, 0.5)
			if n2 <= core * core or wobble > -0.18 then
				return 2
			end
		end
		if abs(px) < 0.6 and abs(pz) < 0.6 and c.j < cy then
			return 1
		end
		return false
	end,
	Smooth = function(addPart, S)
		local rad = min(S.X, S.Z) / 2
		local trunk = S.Y - rad
		verticalCylinder(addPart, Vector3.new(0, -S.Y / 2 + trunk / 2, 0), trunk, max(rad * 0.3, 0.6), 1)
		addPart("Ball", CFrame.new(0, S.Y / 2 - rad, 0), Vector3.new(rad * 2, rad * 2, rad * 2), 2)
		return true
	end,
	Suggest = { "Wood", "LeafyGrass" },
	Aliases = { "oak" },
})

add({
	Id = "pine", Name = "Pine Tree", Category = "Nature",
	Description = "A trunk with stacked cone layers. Second material = needles.",
	Params = { P("H", "Height", 16, 5, 256), P("R", "Radius", 5, 2, 64), P("L", "Layers", 3, 1, 12) },
	Size = function(p) return p.R * 2 + 1, p.H, p.R * 2 + 1 end,
	Inside = function(_x, _y, _z, c)
		local px, pz = cellXZ(c)
		local d, rad = oval(c, 0.5)
		local trunkTop = c.sy * 0.25
		if c.j >= trunkTop then
			local layers = max(1, math.round(c.p.L))
			local u = (c.j - trunkTop) / max(c.sy - trunkTop, 1)
			local layerU = (u * layers) % 1
			local shrink = 1 - u * 0.75
			local r = rad * shrink * (1 - layerU * 0.65)
			if d <= r + 0.3 then
				return 2
			end
		end
		if abs(px) < 0.6 and abs(pz) < 0.6 and c.j < c.sy - 1 then
			return 1
		end
		return false
	end,
	Suggest = { "Wood", "Grass#2f5d3a" },
	Aliases = { "fir", "conifer" },
})

add({
	Id = "mushroom", Name = "Mushroom", Category = "Nature",
	Description = "A stem with a rounded cap. Second material = cap.",
	Params = { P("R", "Cap radius", 5, 2, 64), P("H", "Height", 8, 3, 128) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(_x, _y, _z, c)
		local rad = footRadius(c)
		local d, edge = oval(c)
		local capH = max(2, math.round(rad * 0.8))
		local capBase = c.sy - capH
		if c.j >= capBase then
			local u = (c.j + 0.5 - capBase) / capH
			local r = edge * sqrt(max(1 - u * u, 0))
			return d <= r + 0.3 and 2 or false
		end
		return d <= max(edge * 0.3, 0.7) and 1 or false
	end,
	Suggest = { "Plaster", "SmoothPlastic(Really red)" },
	Aliases = { "toadstool" },
})

add({
	Id = "cactus", Name = "Cactus", Category = "Nature",
	Description = "A desert cactus with two arms.",
	Params = { P("H", "Height", 12, 5, 128), P("W", "Spread", 7, 5, 64) },
	Size = function(p) return p.W, p.H, 1 end,
	Inside = function(_x, _y, _z, c)
		local mid = floor(c.sx / 2)
		if c.i == mid then
			return true
		end
		local leftArmY = floor(c.sy * 0.35)
		local rightArmY = floor(c.sy * 0.5)
		if c.i == 0 and c.j >= leftArmY and c.j <= leftArmY + floor(c.sy * 0.3) then
			return true
		end
		if c.i == c.sx - 1 and c.j >= rightArmY and c.j <= rightArmY + floor(c.sy * 0.28) then
			return true
		end
		if c.j == leftArmY and c.i < mid then
			return true
		end
		if c.j == rightArmY and c.i > mid then
			return true
		end
		return false
	end,
	Turnable = true,
	Suggest = { "Grass#5b8a3c" },
})

add({
	Id = "boulder", Name = "Boulder", Category = "Nature",
	Description = "A lumpy rock. Change the seed for a different one.",
	Params = { P("R", "Radius", 5, 2, 64), P("B", "Bumpiness %", 35, 0, 90), P("S", "Seed", 1, 0, 999) },
	Size = function(p) return p.R * 2, math.max(2, math.round(p.R * 1.5)), p.R * 2 end,
	Inside = function(x, y, z, c)
		local amp = c.p.B / 100
		local s = c.p.S * 3.17
		local n = noise(x * 1.7 + s, y * 1.7 + s * 0.5, z * 1.7 - s)
		return x * x + y * y + z * z <= (1 + amp * n * 1.6) ^ 2 * 0.92
	end,
	Suggest = { "Rock" },
	Aliases = { "rock", "stone" },
})

add({
	Id = "hill", Name = "Hill", Category = "Nature",
	Description = "A gentle mound with a grassy top layer (second material).",
	Params = { P("W", "Width", 24, 4, 512), P("H", "Height", 7, 2, 256), P("D", "Depth", 24, 4, 512), P("S", "Seed", 1, 0, 999) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(x, _y, z, c)
		local r = sqrt(x * x + z * z)
		if r >= 1 then
			return false
		end
		local s = c.p.S * 5.3
		local h = (cos(r * math.pi) + 1) / 2 * (0.82 + 0.25 * noise(x * 2 + s, z * 2 - s, s))
		local u = (c.j + 0.5) / c.sy
		if u > h then
			return false
		end
		return if u > h - 1.2 / c.sy then 2 else 1
	end,
	Suggest = { "Ground", "Grass" },
	Aliases = { "mound" },
})

add({
	Id = "mountain", Name = "Mountain", Category = "Nature",
	Description = "A craggy peak with a snow cap (second material).",
	Params = { P("W", "Width", 40, 6, 512), P("H", "Height", 24, 4, 512), P("D", "Depth", 40, 6, 512), P("S", "Seed", 1, 0, 999) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(x, _y, z, c)
		local s = c.p.S * 2.9
		local r = sqrt(x * x + z * z)
		local ridge = 1 - abs(noise(x * 2.5 + s, z * 2.5 + s, s * 0.3))
		local detail = noise(x * 6 - s, z * 6 + s, s)
		local h = max(1 - r, 0) ^ 1.3 * (0.75 + 0.3 * ridge) + detail * 0.05
		local u = (c.j + 0.5) / c.sy
		if u > h then
			return false
		end
		return if u > 0.72 then 2 else 1
	end,
	Suggest = { "Rock", "Snow" },
	Aliases = { "peak" },
})

add({
	Id = "crater", Name = "Crater", Category = "Nature",
	Description = "A bowl in the ground with a raised rim.",
	Params = { P("W", "Width", 30, 6, 512), P("H", "Height", 6, 2, 128), P("D", "Depth", 30, 6, 512) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(x, _y, z, c)
		local r = sqrt(x * x + z * z)
		if r > 1 then
			return false
		end
		local h
		if r < 0.7 then
			h = 0.12 + 0.55 * (r / 0.7) ^ 2
		else
			h = 0.12 + 0.88 * math.exp(-((r - 0.78) / 0.12) ^ 2)
		end
		return (c.j + 0.5) / c.sy <= h
	end,
	Suggest = { "Basalt" },
})

add({
	Id = "island", Name = "Floating Island", Category = "Nature",
	Description = "A grassy top (second material) over a rocky underside that tapers away.",
	Params = { P("R", "Radius", 10, 3, 256), P("H", "Height", 12, 3, 256), P("S", "Seed", 1, 0, 999) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(x, _y, z, c)
		local s = c.p.S * 4.1
		local u = (c.j + 0.5) / c.sy
		local d = sqrt(x * x + z * z)
		local wobble = 1 + 0.18 * noise(x * 2 + s, z * 2 - s, u * 2)
		local topBand = 0.78
		local r
		if u >= topBand then
			r = 1 - ((u - topBand) / (1 - topBand)) ^ 3 * 0.4
		else
			r = (u / topBand) ^ 0.85
		end
		if d > r * wobble then
			return false
		end
		return if c.j >= c.sy - 1 then 2 else 1
	end,
	Suggest = { "Rock", "Grass" },
	Aliases = { "skyisland" },
})

---------------------------------------------------------------------------
-- Math & Fun
---------------------------------------------------------------------------

-- Draws a tube along a curve: point(t) returns a position in cell space for t in 0..1.
local function strokeCurve(grid: any, samples: number, radius: number, point: (number) -> (number, number, number), value: number)
	for s = 0, samples do
		local x, y, z = point(s / samples)
		grid:stampBall(x, y, z, radius, value)
		if s % 64 == 0 then
			(grid :: any).yield()
		end
	end
end

local function curveSmooth(addPart: AddPart, samples: number, diameter: number, point: (number) -> Vector3, slot: number?)
	local last = point(0)
	for s = 1, samples do
		local nextPoint = point(s / samples)
		local dir = nextPoint - last
		if dir.Magnitude > 1e-3 then
			local extra = dir.Unit * diameter * 0.2
			cylinderBetween(addPart, last - extra, nextPoint + extra, diameter, slot)
		end
		last = nextPoint
	end
end

add({
	Id = "helix", Name = "Helix", Category = "Math & Fun",
	Description = "A spring-like coil winding upwards.",
	Params = { P("R", "Radius", 6, 2, 128), P("H", "Height", 16, 2, 512), P("N", "Turns", 3, 0.5, 40), P("T", "Tube radius", 1, 0.5, 16) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Build = function(grid, c)
		local tube = c.p.T
		local rx, rz = max(c.sx / 2 - tube, 0.5), max(c.sz / 2 - tube, 0.5)
		local turns = c.p.N
		local samples = math.ceil(TAU * max(rx, rz) * turns * 2 + c.sy * 2)
		strokeCurve(grid, samples, tube, function(t)
			local a = t * TAU * turns
			return c.sx / 2 + cos(a) * rx, tube + t * (c.sy - 2 * tube), c.sz / 2 + sin(a) * rz
		end, 1)
	end,
	Smooth = function(addPart, S, p, c)
		local tube = p.T * 2 * c.grid
		local rx, rz = S.X / 2 - tube / 2, S.Z / 2 - tube / 2
		local samples = math.clamp(math.ceil(p.N * 24), 12, 600)
		curveSmooth(addPart, samples, tube, function(t)
			local a = t * TAU * p.N
			return Vector3.new(cos(a) * rx, -S.Y / 2 + tube / 2 + t * (S.Y - tube), sin(a) * rz)
		end)
		return true
	end,
	Aliases = { "coil", "spring" },
})

add({
	Id = "dna", Name = "Double Helix", Category = "Math & Fun",
	Description = "Two coils with rungs between them. Second material = rungs.",
	Params = { P("R", "Radius", 5, 2, 64), P("H", "Height", 24, 4, 512), P("N", "Turns", 2, 0.5, 20), P("G", "Rung every", 3, 1, 32) },
	Size = function(p) return p.R * 2 + 1, p.H, p.R * 2 + 1 end,
	Build = function(grid, c)
		local rx, rz = max((c.sx - 1) / 2 - 0.5, 0.5), max((c.sz - 1) / 2 - 0.5, 0.5)
		local ring = min(rx, rz)
		local turns = c.p.N
		local samples = math.ceil(TAU * max(rx, rz) * turns * 2 + c.sy * 2)
		for strand = 0, 1 do
			strokeCurve(grid, samples, 0.75, function(t)
				local a = t * TAU * turns + strand * math.pi
				return c.sx / 2 + cos(a) * rx, 0.5 + t * (c.sy - 1), c.sz / 2 + sin(a) * rz
			end, 1)
		end
		local every = max(1, math.round(c.p.G))
		for y = 1, c.sy - 2, every do
			local t = (y - 0.5) / (c.sy - 1)
			local a = t * TAU * turns
			local steps = math.ceil(ring * 4)
			for s = 1, steps - 1 do
				local f = s / steps * 2 - 1
				local x, z = c.sx / 2 + cos(a) * rx * f, c.sz / 2 + sin(a) * rz * f
				local i, k = floor(x), floor(z)
				if grid:get(i, y, k) == 0 then
					grid:set(i, y, k, 2)
				end
			end
		end
	end,
	Suggest = { "Neon(Electric blue)", "Neon(Hot pink)" },
	Aliases = { "doublehelix" },
})

add({
	Id = "spiral", Name = "Flat Spiral", Category = "Math & Fun",
	Description = "A path that winds outwards from the middle.",
	Params = { P("R", "Radius", 12, 3, 256), P("N", "Turns", 3, 1, 30), P("T", "Path width", 1, 0.5, 16) },
	Size = function(p) return p.R * 2, 1, p.R * 2 end,
	Build = function(grid, c)
		local rx, rz = max(c.sx / 2 - c.p.T, 0.5), max(c.sz / 2 - c.p.T, 0.5)
		local turns = c.p.N
		local samples = math.ceil(TAU * max(rx, rz) * turns * 1.5)
		for s = 0, samples do
			local t = s / samples
			local a = t * TAU * turns
			local x, z = c.sx / 2 + cos(a) * t * rx, c.sz / 2 + sin(a) * t * rz
			local w = c.p.T
			for i = floor(x - w), floor(x + w) do
				for k = floor(z - w), floor(z + w) do
					local dx, dz = i + 0.5 - x, k + 0.5 - z
					if dx * dx + dz * dz <= w * w then
						for j = 0, c.sy - 1 do
							grid:set(i, j, k, 1)
						end
					end
				end
			end
		end
	end,
	Aliases = { "swirl", "maze" },
})

add({
	Id = "hyperboloid", Name = "Cooling Tower", Category = "Math & Fun",
	Description = "A curved hollow tower, narrow in the middle.",
	Params = { P("R", "Radius", 8, 3, 128), P("H", "Height", 20, 3, 512), P("W", "Waist %", 60, 10, 100), P("T", "Wall", 1, 1, 16) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(_x, _y, _z, c)
		local px, pz = cellXZ(c)
		local waist = c.p.W / 100
		local u = frac(c) * 2 - 1
		local s = sqrt(waist * waist + (1 - waist * waist) * u * u)
		return ovalWall(px, pz, c.sx / 2 * s, c.sz / 2 * s, c.p.T)
	end,
	Aliases = { "coolingtower", "hourglass" },
})

add({
	Id = "bowl", Name = "Bowl", Category = "Math & Fun",
	Description = "A curved dish open at the top: fountains, satellite dishes.",
	Params = { P("R", "Radius", 8, 2, 128), P("H", "Height", 5, 1, 128), P("T", "Thickness", 1, 1, 16) },
	Size = function(p) return p.R * 2, p.H, p.R * 2 end,
	Inside = function(x, _y, z, c)
		local d2 = x * x + z * z
		if d2 > 1 then
			return false
		end
		local surface = d2 * c.sy
		return c.j + 0.5 >= surface - 0.5 and c.j + 0.5 <= surface + c.p.T + 0.5
	end,
	Aliases = { "dish", "paraboloid" },
})

add({
	Id = "twist", Name = "Twisted Tower", Category = "Math & Fun",
	Description = "A square tower that turns as it rises.",
	Params = { P("W", "Width", 8, 2, 128), P("H", "Height", 24, 2, 512), P("A", "Twist degrees", 90, 0, 720) },
	Size = function(p) return p.W, p.H, p.W end,
	Inside = function(x, _y, z, c)
		local a = math.rad(c.p.A) * frac(c)
		local ca, sa = cos(a), sin(a)
		local rx, rz = x * ca - z * sa, x * sa + z * ca
		return max(abs(rx), abs(rz)) <= 0.7072
	end,
	Aliases = { "twisted", "skyscraper" },
})

add({
	Id = "wave", Name = "Wave Wall", Category = "Math & Fun",
	Description = "A wall that snakes from side to side.",
	Params = { P("L", "Length", 24, 4, 512), P("H", "Height", 4, 1, 256), P("A", "Sway", 3, 1, 64), P("W", "Wave length", 12, 2, 256) },
	Size = function(p) return p.L, p.H, p.A * 2 + 1 end,
	Inside = function(_x, _y, _z, c)
		local amp = (c.sz - 1) / 2
		local z = c.sz / 2 + amp * sin((c.i + 0.5) / max(c.p.W, 1) * TAU)
		return abs(c.k + 0.5 - z) <= 0.75
	end,
	Turnable = true,
	Aliases = { "snake", "sine" },
})

add({
	Id = "gyroid", Name = "Gyroid", Category = "Math & Fun",
	Description = "A wild sponge-like lattice of tunnels.",
	Params = { P("S", "Size", 16, 4, 256), P("F", "Tightness", 3, 1, 12), P("T", "Wall %", 35, 5, 150) },
	Size = function(p) return p.S, p.S, p.S end,
	Inside = function(x, y, z, c)
		local f = c.p.F * math.pi
		local X, Y, Z = x * f, y * f, z * f
		local v = sin(X) * cos(Y) + sin(Y) * cos(Z) + sin(Z) * cos(X)
		return abs(v) <= c.p.T / 100
	end,
	Aliases = { "sponge2" },
})

add({
	Id = "menger", Name = "Menger Sponge", Category = "Math & Fun",
	Description = "A cube with holes, and holes in the holes.",
	Params = { P("L", "Level", 2, 1, 4) },
	Size = function(p)
		local s = 3 ^ math.clamp(math.round(p.L), 1, 4)
		return s, s, s
	end,
	Inside = function(_x, _y, _z, c)
		local level = math.clamp(math.round(c.p.L), 1, 4)
		local n = 3 ^ level
		local a = floor((c.i + 0.5) / c.sx * n)
		local b = floor((c.j + 0.5) / c.sy * n)
		local d = floor((c.k + 0.5) / c.sz * n)
		for _ = 1, level do
			local ones = (if a % 3 == 1 then 1 else 0) + (if b % 3 == 1 then 1 else 0) + (if d % 3 == 1 then 1 else 0)
			if ones >= 2 then
				return false
			end
			a, b, d = a // 3, b // 3, d // 3
		end
		return true
	end,
	Aliases = { "sponge", "fractal" },
})

add({
	Id = "lattice", Name = "Lattice Frame", Category = "Math & Fun",
	Description = "A 3D grid of beams: scaffolding, cages, space frames.",
	Params = { P("W", "Width", 13, 2, 256), P("H", "Height", 13, 2, 256), P("D", "Depth", 13, 2, 256), P("G", "Spacing", 4, 2, 64) },
	Size = function(p) return p.W, p.H, p.D end,
	Inside = function(_x, _y, _z, c)
		local g = max(2, math.round(c.p.G))
		local function on(v: number, size: number): boolean
			return v % g == 0 or v == size - 1
		end
		local n = (if on(c.i, c.sx) then 1 else 0) + (if on(c.j, c.sy) then 1 else 0) + (if on(c.k, c.sz) then 1 else 0)
		return n >= 2
	end,
	Aliases = { "scaffold", "grid", "frame", "cage" },
})

add({
	Id = "knot", Name = "Trefoil Knot", Category = "Math & Fun",
	Description = "A tube tied in the simplest knot.",
	Params = { P("S", "Size", 20, 6, 256), P("T", "Tube radius", 1.5, 0.5, 16) },
	Size = function(p) return p.S, math.max(2, math.round(p.S * 0.55)), p.S end,
	Build = function(grid, c)
		local tube = c.p.T
		local hx, hy, hz = c.sx / 2 - tube, c.sy / 2 - tube, c.sz / 2 - tube
		local samples = math.ceil((c.sx + c.sz) * 6)
		strokeCurve(grid, samples, tube, function(t)
			local a = t * TAU
			local x = (sin(a) + 2 * sin(2 * a)) / 3
			local z = (cos(a) - 2 * cos(2 * a)) / 3
			local y = -sin(3 * a)
			return c.sx / 2 + x * hx, c.sy / 2 + y * hy, c.sz / 2 + z * hz
		end, 1)
	end,
	Smooth = function(addPart, S, p, c)
		local tube = p.T * 2 * c.grid
		local hx, hy, hz = S.X / 2 - tube / 2, S.Y / 2 - tube / 2, S.Z / 2 - tube / 2
		curveSmooth(addPart, 180, tube, function(t)
			local a = t * TAU
			return Vector3.new((sin(a) + 2 * sin(2 * a)) / 3 * hx, -sin(3 * a) * hy, (cos(a) - 2 * cos(2 * a)) / 3 * hz)
		end)
		return true
	end,
	Aliases = { "trefoil" },
})

add({
	Id = "heart3d", Name = "3D Heart", Category = "Math & Fun",
	Description = "A puffy heart, standing up.",
	Params = { P("S", "Size", 14, 4, 256) },
	Size = function(p) return p.S, p.S, math.max(2, math.round(p.S * 0.7)) end,
	Inside = function(x, y, z)
		local X, Y, Z = x * 1.3, z * 1.0, y * 1.3 + 0.1
		local a = X * X + 2.25 * Y * Y + Z * Z - 1
		return a * a * a - X * X * Z * Z * Z - 0.1125 * Y * Y * Z * Z * Z <= 0
	end,
	Turnable = true,
	Aliases = { "puffyheart" },
})

add({
	Id = "expression", Name = "Formula", Category = "Math & Fun",
	Description = "Your own shape from a formula in x, y, z (each -1 to 1). A block is filled where the formula is true or above 0.",
	Params = { P("W", "Width", 16, 1, 256), P("H", "Height", 16, 1, 256), P("D", "Depth", 16, 1, 256) },
	Size = function(p) return p.W, p.H, p.D end,
	Expression = true,
	Inside = function(x, y, z, c)
		local f = c.formula
		if not f then
			return false
		end
		return f(x, y, z, c.i, c.j, c.k)
	end,
	Aliases = { "gen", "generate", "formula", "math" },
})

---------------------------------------------------------------------------

BuildShapes.List = list

local byId: { [string]: Shape } = {}
for _, shape in list do
	byId[shape.Id] = shape
	for _, alias in shape.Aliases or {} do
		if byId[alias] == nil then
			byId[alias] = shape
		end
	end
end

-- Finds a shape by id, alias or name ("Spiral Staircase", "spiralstairs", "winding").
function BuildShapes.find(name: string): Shape?
	local key = string.lower((string.gsub(name, "[%s_%-]", "")))
	local found = byId[key]
	if found then
		return found
	end
	for _, shape in list do
		if string.lower((string.gsub(shape.Name, "[%s_%-]", ""))) == key then
			return shape
		end
	end
	return nil
end

-- Is this setting a length (typed in studs, turned into blocks by the plugin)? Counts,
-- percentages, angles, seeds and on/off switches aren't.
local NOT_LENGTH = { "%%", "Seed", "Turns", "Sides", "Points", "Layers", "Level", "degrees", "%(1/0%)", "per turn", "Tightness", "^Steps$" }
function BuildShapes.isLength(param: Param): boolean
	for _, pattern in NOT_LENGTH do
		if string.find(param.Label, pattern) then
			return false
		end
	end
	return true
end

-- Converts settings typed in studs into the block counts the shape works with.
function BuildShapes.toCells(shape: Shape, studs: { [string]: number }, grid: number): { [string]: number }
	local cells = {}
	for _, param in shape.Params do
		local value = studs[param.Key] or param.Default
		if BuildShapes.isLength(param) then
			cells[param.Key] = math.max(value / grid, 0.5)
		else
			cells[param.Key] = math.clamp(value, param.Min, param.Max)
		end
	end
	return cells
end

-- Default settings in studs for a block size (lengths = default blocks × block size).
function BuildShapes.defaultStuds(shape: Shape, grid: number): { [string]: number }
	local p = {}
	for _, param in shape.Params do
		p[param.Key] = if BuildShapes.isLength(param) then param.Default * grid else param.Default
	end
	return p
end

-- The shape's default params.
function BuildShapes.defaults(shape: Shape): { [string]: number }
	local p = {}
	for _, param in shape.Params do
		p[param.Key] = param.Default
	end
	return p
end

return BuildShapes
