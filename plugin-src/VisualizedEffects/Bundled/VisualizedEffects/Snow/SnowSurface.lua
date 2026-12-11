--!strict
--[[
	SnowSurface
	===========
	The snow grid on the top face of ONE part.

	• The grid follows the part's rotation, so a roof tilted 20 degrees gets a grid
	  tilted 20 degrees, and the snow blocks sit flat on the roof.
	• The grid is cut into chunks of 16 x 16 squares. A chunk is the unit we check
	  for roofs, merge, and rebuild, so the work is spread over many frames.
	• Only squares inside the snow zone are used, so a huge baseplate is cheap.

	Words used below:
	  square  = one grid cell (CellSize x CellSize studs)
	  layer   = one LayerHeight-thick snow block on a square (blocks stack)
	  face    = the flat side of the part the snow sits on
]]

local Common = require(script.Parent.Parent.Common)
local SnowMath = require(script.Parent.SnowMath)
local GridMerge = require(script.Parent.GridMerge)

local CHUNK_SQUARES = 16 -- squares along each side of a chunk

-- Tolerance (studs) when checking that a roof-check ray really landed on this face.
local HIT_TOLERANCE = 0.25

-- Snow can't pile higher than this many times the narrow side of a surface.
-- (A 1-stud-wide ledge holds about 1 stud of snow, not a 3-stud tower.)
local NARROW_LEDGE_RATIO = 1

-- The most squares one surface may have (512 x 512). See SnowSurface.new.
local MAX_SQUARES_PER_SURFACE = 512 * 512

-- A slope of exactly SlideAngle still holds snow (avoids rounding surprises at 45.0000001).
local ANGLE_TOLERANCE = 0.01

export type Detail = "Detail" | "Simple" | "Flat" | "Hidden"

-- Everything a surface needs to know about its zone.
export type Context = {
	ZoneCFrame: CFrame,
	ZoneSize: Vector3,
	ZoneTopY: number,
	Settings: { [string]: any },
	Seed: number,
	MaxLayers: number,
	RaycastParams: RaycastParams,
	TakePart: () -> BasePart,
	ReturnPart: (part: BasePart) -> (),
}

-- The flat side of a part that snow lands on.
export type Face = {
	CFrame: CFrame, -- centre of the face; UpVector points out of the face
	Width: number, -- size along the face's X axis
	Depth: number, -- size along the face's Z axis
}

export type Chunk = {
	Surface: Surface,
	FirstColumn: number,
	FirstRow: number,
	Columns: number,
	Rows: number,
	Center: Vector3,
	Radius: number,
	BoundsMin: Vector3,
	BoundsMax: Vector3,

	-- Filled in by scanChunk (once, then again only if something nearby changes)
	IsScanned: boolean,
	Exposed: { boolean }, -- false = under a roof or outside the zone
	-- When each block arrives on each square (see SnowMath.rollArrivals).
	-- Square i's blocks are at [(i - 1) * MaxLayers + 1 .. i * MaxLayers].
	Arrivals: { number },

	-- Blocks per square that SHOULD be there by now.
	Target: { number },
	-- Blocks per square that are still falling as a flake (shown when it lands).
	Pending: { number },
	-- Blocks per square currently shown (Target minus Pending).
	Heights: { number },
	Parts: { BasePart },
	NeedsDraw: boolean,
	ShownDetail: Detail,
	ShownProgress: number,
	ShownAt: number,

	-- Filled in by the zone's scheduler
	Distance: number,
	DistanceDetail: Detail, -- the detail its distance asks for
	WantedDetail: Detail, -- what it gets (lower if the part limit is used up)
	DetailParts: number?, -- parts it used the last time it was drawn in detail
	FlatParts: number?, -- parts it used the last time it was drawn as a flat pile
}

export type Surface = {
	Part: BasePart,
	Face: Face,
	Columns: number,
	Rows: number,
	CellWidth: number,
	CellDepth: number,
	-- Area of one square as seen from above: a slope catches fewer flakes than flat ground.
	CatchArea: number,
	MaxLayers: number, -- the zone's max, lowered for narrow ledges
	Chunks: { Chunk },
}

-- A side of a part, described in the part's own space.
type Side = {
	Normal: Vector3, -- direction the side faces
	Center: Vector3, -- middle of the side
	Across: Vector3, -- a direction lying flat on the side (becomes the grid's X axis)
	Width: number, -- length along Across
	Depth: number, -- length along the other flat direction
}

local SnowSurface = {}

---------------------------------------------------------------------------
-- Finding the top face
---------------------------------------------------------------------------

local AXES = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis }

-- The six sides of a box.
local function boxSides(size: Vector3): { Side }
	local lengths = { size.X, size.Y, size.Z }
	local sides: { Side } = {}

	for axis = 1, 3 do
		local across = axis % 3 + 1 -- the next axis over (X->Y, Y->Z, Z->X)
		local other = across % 3 + 1 -- the remaining axis

		for _, sign in { 1, -1 } do
			table.insert(sides, {
				Normal = AXES[axis] * sign,
				Center = AXES[axis] * sign * lengths[axis] / 2,
				Across = AXES[across],
				Width = lengths[across],
				Depth = lengths[other],
			})
		end
	end

	return sides
end

-- The flat sides of a wedge: its slope, its bottom and its back.
-- (The two triangle sides are skipped; they can't be covered by a square grid.)
local function wedgeSides(size: Vector3): { Side }
	return {
		{
			-- The slope rises from the front-bottom edge to the back-top edge.
			Normal = Vector3.new(0, size.Z, -size.Y).Unit,
			Center = Vector3.zero,
			Across = Vector3.xAxis,
			Width = size.X,
			Depth = math.sqrt(size.Y * size.Y + size.Z * size.Z),
		},
		{
			Normal = -Vector3.yAxis,
			Center = Vector3.new(0, -size.Y / 2, 0),
			Across = Vector3.zAxis,
			Width = size.Z,
			Depth = size.X,
		},
		{
			Normal = Vector3.zAxis,
			Center = Vector3.new(0, 0, size.Z / 2),
			Across = Vector3.xAxis,
			Width = size.X,
			Depth = size.Y,
		},
	}
end

-- Which sides a part has, based on its shape. Returns nil for shapes we don't support yet.
local function sidesOf(part: BasePart): { Side }?
	local size = part.Size

	if part:IsA("WedgePart") then
		return wedgeSides(size)
	elseif part:IsA("Part") then
		if part.Shape == Enum.PartType.Block then
			return boxSides(size)
		elseif part.Shape == Enum.PartType.Wedge then
			return wedgeSides(size)
		end
		return nil -- balls, cylinders and corner wedges: coming later
	elseif part:IsA("MeshPart") or part:IsA("UnionOperation") or part:IsA("IntersectOperation") then
		-- Use the bounding box. The roof check later removes squares that
		-- would float above the real mesh.
		return boxSides(size)
	end

	return nil
end

-- Returns the side of `part` that points most upward, or nil if the shape isn't supported.
function SnowSurface.findTopFace(part: BasePart): Face?
	local sides = sidesOf(part)
	if not sides then
		return nil
	end

	local partCFrame = part.CFrame
	local best: Side? = nil
	local bestUp = -math.huge

	for _, side in sides do
		local up = partCFrame:VectorToWorldSpace(side.Normal).Y
		if up > bestUp then
			bestUp = up
			best = side
		end
	end

	assert(best, "every supported shape has at least one side")

	return {
		-- fromMatrix(position, xAxis, yAxis) builds the CFrame and works out the Z axis for us.
		CFrame = CFrame.fromMatrix(
			partCFrame * best.Center,
			partCFrame:VectorToWorldSpace(best.Across),
			partCFrame:VectorToWorldSpace(best.Normal)
		),
		Width = best.Width,
		Depth = best.Depth,
	}
end

---------------------------------------------------------------------------
-- Building a surface
---------------------------------------------------------------------------

-- World position of the middle of square (column, row), on the face.
local function squarePosition(surface: Surface, column: number, row: number): Vector3
	local face = surface.Face
	local x = -face.Width / 2 + (column - 0.5) * surface.CellWidth
	local z = -face.Depth / 2 + (row - 0.5) * surface.CellDepth
	return face.CFrame * Vector3.new(x, 0, z)
end

-- World position of the top of square `index` in a chunk, with `layers` blocks on it.
function SnowSurface.squarePoint(chunk: Chunk, index: number, layers: number, context: Context): Vector3
	local column = (index - 1) % chunk.Columns + 1
	local row = (index - column) // chunk.Columns + 1
	local surface = chunk.Surface
	local base = squarePosition(surface, chunk.FirstColumn + column - 1, chunk.FirstRow + row - 1)
	return base + surface.Face.CFrame.UpVector * (layers * context.Settings.LayerHeight)
end

local function isInsideBox(boxCFrame: CFrame, halfSize: Vector3, point: Vector3): boolean
	local p = boxCFrame:PointToObjectSpace(point)
	return math.abs(p.X) <= halfSize.X and math.abs(p.Y) <= halfSize.Y and math.abs(p.Z) <= halfSize.Z
end

-- Creates the snow grid for `part`. Returns nil if the part can't hold snow here
-- (unsupported shape, too steep, or its top face isn't inside the zone).
function SnowSurface.new(part: BasePart, context: Context): Surface?
	local face = SnowSurface.findTopFace(part)
	if not face then
		return nil
	end

	-- Too steep? The snow slides off.
	local slopeDegrees = math.deg(math.acos(math.clamp(face.CFrame.UpVector.Y, -1, 1)))
	if slopeDegrees > context.Settings.SlideAngle + ANGLE_TOLERANCE then
		return nil
	end

	-- Only the part of the face inside the zone matters. Look at the zone's 8 corners
	-- from the face's point of view to find which squares could be inside.
	local half = context.ZoneSize / 2
	local minX, maxX, minY, maxY, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge, math.huge, -math.huge

	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local corner = context.ZoneCFrame * Vector3.new(half.X * sx, half.Y * sy, half.Z * sz)
				local p = face.CFrame:PointToObjectSpace(corner)
				minX, maxX = math.min(minX, p.X), math.max(maxX, p.X)
				minY, maxY = math.min(minY, p.Y), math.max(maxY, p.Y)
				minZ, maxZ = math.min(minZ, p.Z), math.max(maxZ, p.Z)
			end
		end
	end

	-- The whole zone is above or below the face: no snow here.
	if minY > 0 or maxY < 0 then
		return nil
	end

	-- Safety limit: a giant baseplate inside a giant zone with tiny squares would need
	-- millions of squares. Past the limit, this surface uses bigger squares instead.
	local cellSize = context.Settings.CellSize
	local insideWidth = math.max(math.min(maxX, face.Width / 2) - math.max(minX, -face.Width / 2), 0)
	local insideDepth = math.max(math.min(maxZ, face.Depth / 2) - math.max(minZ, -face.Depth / 2), 0)
	local insideArea = insideWidth * insideDepth
	if insideArea / (cellSize * cellSize) > MAX_SQUARES_PER_SURFACE then
		cellSize = math.sqrt(insideArea / MAX_SQUARES_PER_SURFACE)
	end

	-- Fit a whole number of squares onto the face, stretching them slightly so the
	-- snow lines up exactly with the part's edges.
	local columns = math.max(1, math.floor(face.Width / cellSize + 0.001))
	local rows = math.max(1, math.floor(face.Depth / cellSize + 0.001))
	local cellWidth = face.Width / columns
	local cellDepth = face.Depth / rows

	local firstColumn = math.max(1, math.floor((minX + face.Width / 2) / cellWidth) + 1)
	local lastColumn = math.min(columns, math.ceil((maxX + face.Width / 2) / cellWidth))
	local firstRow = math.max(1, math.floor((minZ + face.Depth / 2) / cellDepth) + 1)
	local lastRow = math.min(rows, math.ceil((maxZ + face.Depth / 2) / cellDepth))

	if firstColumn > lastColumn or firstRow > lastRow then
		return nil
	end

	local layerHeight = context.Settings.LayerHeight
	local narrowSide = math.min(face.Width, face.Depth)
	local ledgeLayers = math.max(1, math.floor(narrowSide * NARROW_LEDGE_RATIO / layerHeight + 1e-6))

	local surface: Surface = {
		Part = part,
		Face = face,
		Columns = columns,
		Rows = rows,
		CellWidth = cellWidth,
		CellDepth = cellDepth,
		CatchArea = cellWidth * cellDepth * face.CFrame.UpVector.Y,
		MaxLayers = math.min(context.MaxLayers, ledgeLayers),
		Chunks = {},
	}

	local maxHeight = surface.MaxLayers * layerHeight

	for row = firstRow, lastRow, CHUNK_SQUARES do
		for column = firstColumn, lastColumn, CHUNK_SQUARES do
			local chunkColumns = math.min(CHUNK_SQUARES, lastColumn - column + 1)
			local chunkRows = math.min(CHUNK_SQUARES, lastRow - row + 1)

			local firstSquare = squarePosition(surface, column, row)
			local lastSquare = squarePosition(surface, column + chunkColumns - 1, row + chunkRows - 1)
			local center = (firstSquare + lastSquare) / 2
			local radius = math.sqrt((chunkColumns * cellWidth) ^ 2 + (chunkRows * cellDepth) ^ 2) / 2
			local reach = Vector3.one * (radius + maxHeight)

			table.insert(surface.Chunks, {
				Surface = surface,
				FirstColumn = column,
				FirstRow = row,
				Columns = chunkColumns,
				Rows = chunkRows,
				Center = center,
				Radius = radius,
				BoundsMin = center - reach,
				BoundsMax = center + reach,

				IsScanned = false,
				Exposed = {},
				Arrivals = {},

				-- Filled in when the chunk is first scanned, so a huge surface with
				-- thousands of far-away chunks costs almost nothing until they're needed.
				Target = {},
				Pending = {},
				Heights = {},
				Parts = {},
				NeedsDraw = false,
				ShownDetail = "Hidden",
				ShownProgress = -1,
				ShownAt = -math.huge,

				Distance = math.huge,
				DistanceDetail = "Hidden",
				WantedDetail = "Hidden",
				DetailParts = nil,
				FlatParts = nil,
			})
		end
	end

	return surface
end

---------------------------------------------------------------------------
-- Scanning: which squares are open to the sky?
---------------------------------------------------------------------------

-- Checks every square in the chunk for a roof (one downward ray each) and rolls
-- when each open square gets its blocks. Returns how many rays were used.
function SnowSurface.scanChunk(chunk: Chunk, context: Context): number
	local surface = chunk.Surface
	local part = surface.Part
	local zoneHalf = context.ZoneSize / 2
	local seed = context.Seed
	local unevenness = context.Settings.Unevenness
	local stickChance = context.Settings.StickChance
	local clumping = context.Settings.Clumping
	local maxLayers = surface.MaxLayers

	local squareCount = chunk.Columns * chunk.Rows
	local exposed = table.create(squareCount, false)
	local arrivals = table.create(squareCount * maxLayers, math.huge)
	local raysUsed = 0

	for row = 1, chunk.Rows do
		for column = 1, chunk.Columns do
			local index = column + (row - 1) * chunk.Columns
			local position = squarePosition(surface, chunk.FirstColumn + column - 1, chunk.FirstRow + row - 1)

			if isInsideBox(context.ZoneCFrame, zoneHalf, position) then
				-- Drop a ray from the top of the zone. If the first thing it hits is this
				-- face, right at this square, the square is open to the sky.
				local dropHeight = math.max(context.ZoneTopY - position.Y, 0) + 1
				local origin = position + Vector3.new(0, dropHeight, 0)
				local result = workspace:Raycast(origin, Vector3.new(0, -(dropHeight + 0.5), 0), context.RaycastParams)
				raysUsed += 1

				exposed[index] = result ~= nil
					and result.Instance == part
					and math.abs(result.Distance - dropHeight) < HIT_TOLERANCE
			end

			if exposed[index] then
				local catchRate = surface.CatchArea * SnowMath.driftFactor(position, seed, unevenness)
				local dice = SnowMath.squareDice(position, seed)
				SnowMath.rollArrivals(
					dice,
					position,
					seed,
					catchRate,
					stickChance,
					clumping,
					maxLayers,
					arrivals,
					(index - 1) * maxLayers
				)
			end
		end
	end

	chunk.Exposed = exposed
	chunk.Arrivals = arrivals
	chunk.IsScanned = true
	chunk.ShownProgress = -1 -- force the next update to redraw
	chunk.Pending = table.create(squareCount, 0)
	if #chunk.Target ~= squareCount then
		chunk.Target = table.create(squareCount, 0)
	end
	if #chunk.Heights ~= squareCount then
		chunk.Heights = table.create(squareCount, 0)
	end

	return raysUsed
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- Works out how many blocks each square should have at this Progress.
--   Detail : exact
--   Simple : rounded up to steps of 2 layers (fewer different heights = fewer parts)
--   Flat   : every open square gets the chunk's average height (one or two parts per chunk)
--   Hidden : nothing
function SnowSurface.targetHeights(chunk: Chunk, progress: number, detail: Detail): { number }
	local squareCount = chunk.Columns * chunk.Rows
	local heights = table.create(squareCount, 0)

	if detail == "Hidden" or not chunk.IsScanned then
		return heights
	end

	local maxLayers = chunk.Surface.MaxLayers
	local exposed, arrivals = chunk.Exposed, chunk.Arrivals

	if detail == "Flat" then
		local total, openSquares = 0, 0
		for index = 1, squareCount do
			if exposed[index] then
				total += SnowMath.layersAt(arrivals, (index - 1) * maxLayers, maxLayers, progress)
				openSquares += 1
			end
		end

		local average = if openSquares > 0 then math.floor(total / openSquares + 0.5) else 0
		if average == 0 and total > 0 then
			average = 1 -- a thin dusting is still visible from far away
		end

		for index = 1, squareCount do
			if exposed[index] then
				heights[index] = average
			end
		end
	else
		for index = 1, squareCount do
			if exposed[index] then
				local layers = SnowMath.layersAt(arrivals, (index - 1) * maxLayers, maxLayers, progress)
				if detail == "Simple" and layers > 0 then
					layers = math.min(maxLayers, math.ceil(layers / 2) * 2)
				end
				heights[index] = layers
			end
		end
	end

	return heights
end

local function sameHeights(a: { number }, b: { number }): boolean
	if #a ~= #b then
		return false
	end
	for index = 1, #a do
		if a[index] ~= b[index] then
			return false
		end
	end
	return true
end

-- Turns the chunk's heights into merged parts, reusing the parts it already has.
local function drawChunk(chunk: Chunk, context: Context): ()
	local surface = chunk.Surface
	local face = surface.Face
	local layerHeight = context.Settings.LayerHeight
	local rectangles = GridMerge.rectangles(chunk.Heights, chunk.Columns, chunk.Rows)
	local parts = chunk.Parts

	local movedParts: { BasePart } = table.create(#rectangles)
	local movedCFrames: { CFrame } = table.create(#rectangles)

	for index, rectangle in rectangles do
		local part = parts[index]
		if not part then
			part = context.TakePart()
			parts[index] = part
		end

		local width = rectangle.Width * surface.CellWidth
		local depth = rectangle.Depth * surface.CellDepth
		local height = rectangle.Height * layerHeight

		-- Middle of the rectangle, measured from the face's centre.
		local column = chunk.FirstColumn + rectangle.Column - 1
		local row = chunk.FirstRow + rectangle.Row - 1
		local x = -face.Width / 2 + (column - 1) * surface.CellWidth + width / 2
		local z = -face.Depth / 2 + (row - 1) * surface.CellDepth + depth / 2

		local size = Vector3.new(width, height, depth)
		if part.Size ~= size then
			part.Size = size
		end
		Common.alignTexture(part, (column - 1) * surface.CellWidth, (row - 1) * surface.CellDepth)

		table.insert(movedParts, part)
		table.insert(movedCFrames, face.CFrame * CFrame.new(x, height / 2, z))
	end

	-- Hand back parts this chunk no longer needs.
	for index = #parts, #rectangles + 1, -1 do
		context.ReturnPart(parts[index])
		parts[index] = nil
	end

	if #movedParts > 0 then
		-- Moving many parts in one call is much faster than setting CFrame one by one.
		workspace:BulkMoveTo(movedParts, movedCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end

	-- Remembered for the zone's part limit (see SnowZone.sortChunks).
	if chunk.ShownDetail == "Detail" or chunk.ShownDetail == "Simple" then
		chunk.DetailParts = #parts
	elseif chunk.ShownDetail == "Flat" then
		chunk.FlatParts = #parts
	end
end

-- Lines up the textures of every part in the chunk (after the snow texture changed).
function SnowSurface.alignTextures(chunk: Chunk): ()
	local face = chunk.Surface.Face
	for _, part in chunk.Parts do
		local center = face.CFrame:PointToObjectSpace(part.Position)
		local edgeX = center.X - part.Size.X / 2 + face.Width / 2
		local edgeZ = center.Z - part.Size.Z / 2 + face.Depth / 2
		Common.alignTexture(part, edgeX, edgeZ)
	end
end

-- Shows Target minus Pending (blocks whose flake hasn't landed yet).
-- Returns true if parts had to be rebuilt.
function SnowSurface.draw(chunk: Chunk, context: Context): boolean
	chunk.NeedsDraw = false

	local target, pending = chunk.Target, chunk.Pending
	local heights = table.create(#target, 0)
	for index = 1, #target do
		heights[index] = math.max(target[index] - (pending[index] or 0), 0)
	end

	if sameHeights(heights, chunk.Heights) then
		return false
	end

	chunk.Heights = heights
	drawChunk(chunk, context)
	return true
end

-- Removes all snow parts from the chunk (they go back to the zone's pool).
function SnowSurface.clearChunk(chunk: Chunk, context: Context): ()
	for index = #chunk.Parts, 1, -1 do
		context.ReturnPart(chunk.Parts[index])
		chunk.Parts[index] = nil
	end

	for index = 1, chunk.Columns * chunk.Rows do
		chunk.Heights[index] = 0
		chunk.Target[index] = 0
		chunk.Pending[index] = 0
	end

	chunk.NeedsDraw = false
	chunk.ShownDetail = "Hidden"
	chunk.ShownProgress = -1
end

-- Removes all snow from the surface.
function SnowSurface.destroy(surface: Surface, context: Context): ()
	for _, chunk in surface.Chunks do
		SnowSurface.clearChunk(chunk, context)
	end
	table.clear(surface.Chunks)
end

return SnowSurface
