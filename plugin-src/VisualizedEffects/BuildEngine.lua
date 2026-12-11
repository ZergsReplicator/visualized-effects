--!strict
--[[
	BuildEngine
	===========
	Turns a shape into a "plan", places the plan in the world, and either
	shows it as a see-through preview or builds it for real, as parts or
	as terrain.

	    local plan = BuildEngine.plan(shape, params, sx, sy, sz, options)
	    local placement = BuildEngine.placement(originCell, turn, gridSize)
	    preview:show(plan, placement, patterns)
	    BuildEngine.build(plan, placement, patterns, "Parts", { Name = "Sphere" })

	A plan is either Blocks (a packed grid: few, big parts) or Pieces (real
	Roblox balls, cylinders and wedges for the Smooth style). Cells are in
	grid units; a placement turns them into studs.
]]

local CoreGui = game:GetService("CoreGui")

local BuildGrid = require(script.Parent.BuildGrid)
local BuildPattern = require(script.Parent.BuildPattern)
local BuildShapes = require(script.Parent.BuildShapes)
local BuildGradient = require(script.Parent.BuildGradient)

local Yield = BuildGrid.Yield

export type Piece = { Kind: string, CFrame: CFrame, Size: Vector3, Slot: number }

export type Plan = {
	Name: string,
	SX: number, SY: number, SZ: number,
	Grid: BuildGrid.Grid?,
	Boxes: { BuildGrid.Box }?,
	Pieces: { Piece }?,
	Smooth: boolean,
	Cells: number,
}

export type Placement = {
	Origin: Vector3, -- world cell of the plan's min corner (integers)
	Turn: number, -- 0..3 quarter turns around Y
	Grid: number, -- studs per cell
}

export type Patterns = { [number]: BuildPattern.Pattern }

local BuildEngine = {}

-- More parts than this in one build is refused (a typo like radius 500 shouldn't hang Studio).
BuildEngine.MAX_PARTS = 25000

-- How blocky builds look. Separate: every visible block is its own block-sized part, so
-- stretching a shape adds blocks instead of making long parts. Shading: how much each
-- block's color varies (0 = none, 0.06 = a subtle per-block look).
BuildEngine.Style = { Separate = false, Shading = 0.06, Gradient = BuildGradient.default() }

---------------------------------------------------------------------------
-- Planning
---------------------------------------------------------------------------

export type PlanOptions = {
	Hollow: boolean?,
	Thickness: number?,
	Smooth: boolean?,
	Formula: ((number, number, number, number, number, number) -> boolean)?,
	Grid: number?, -- studs per cell (used by Smooth pieces)
}

local function newContext(sx: number, sy: number, sz: number, params: { [string]: number }, options: PlanOptions): any
	return { sx = sx, sy = sy, sz = sz, i = 0, j = 0, k = 0, p = params, grid = options.Grid or 1, formula = options.Formula }
end

-- Works a shape out into a plan of sx × sy × sz cells.
function BuildEngine.plan(shape: BuildShapes.Shape, params: { [string]: number }, sx: number, sy: number, sz: number, options: PlanOptions?): Plan
	local opts: PlanOptions = options or {}
	sx, sy, sz = math.max(1, math.round(sx)), math.max(1, math.round(sy)), math.max(1, math.round(sz))
	local c = newContext(sx, sy, sz, params, opts)
	if shape.Prepare then
		shape.Prepare(c)
	end

	-- Smooth style: real parts, when the shape knows how (and isn't hollowed).
	if opts.Smooth and shape.Smooth and not opts.Hollow then
		local g = opts.Grid or 1
		local pieces: { Piece } = {}
		local function addPart(kind: string, cframe: CFrame, size: Vector3, slot: number?)
			table.insert(pieces, { Kind = kind, CFrame = cframe, Size = size, Slot = slot or 1 })
		end
		local ok = shape.Smooth(addPart, Vector3.new(sx, sy, sz) * g, params, c)
		if ok ~= false and #pieces > 0 then
			return { Name = shape.Name, SX = sx, SY = sy, SZ = sz, Pieces = pieces, Smooth = true, Cells = #pieces }
		end
	end

	local grid = BuildGrid.new(sx, sy, sz)
	;(grid :: any).yield = Yield.step
	if shape.Build then
		shape.Build(grid, c)
	elseif shape.Inside then
		local inside = shape.Inside
		local cells = grid.Cells
		for k = 0, sz - 1 do
			c.k = k
			local z = (k + 0.5) / sz * 2 - 1
			for j = 0, sy - 1 do
				c.j = j
				local y = (j + 0.5) / sy * 2 - 1
				local base = sx * (j + sy * k)
				for i = 0, sx - 1 do
					c.i = i
					local value = inside((i + 0.5) / sx * 2 - 1, y, z, c)
					if value then
						buffer.writeu8(cells, base + i, if value == 2 then 2 else 1)
					end
				end
				Yield.step()
			end
		end
	end
	if opts.Hollow then
		grid:hollow(opts.Thickness or 1)
	end
	local boxes = grid:pack()
	return { Name = shape.Name, SX = sx, SY = sy, SZ = sz, Grid = grid, Boxes = boxes, Smooth = false, Cells = #boxes }
end

-- A plan straight from a grid someone else filled (region tools, lines, formulas).
function BuildEngine.planFromGrid(name: string, grid: BuildGrid.Grid): Plan
	return { Name = name, SX = grid.SX, SY = grid.SY, SZ = grid.SZ, Grid = grid, Boxes = grid:pack(), Smooth = false, Cells = 0 }
end

-- A plan made of boxes given directly (no grid: any size works, but only one material per slot).
function BuildEngine.planFromBoxes(name: string, sx: number, sy: number, sz: number, boxes: { BuildGrid.Box }): Plan
	local kept: { BuildGrid.Box } = {}
	for _, box in boxes do
		if box[4] >= box[1] and box[5] >= box[2] and box[6] >= box[3] then
			table.insert(kept, box)
		end
	end
	return { Name = name, SX = sx, SY = sy, SZ = sz, Boxes = kept, Smooth = false, Cells = #kept }
end

-- A plan of ready-made pieces in a box of sx × sy × sz cells (pieces relative to the box centre).
function BuildEngine.planFromPieces(name: string, sx: number, sy: number, sz: number, pieces: { Piece }): Plan
	return { Name = name, SX = sx, SY = sy, SZ = sz, Pieces = pieces, Smooth = true, Cells = #pieces }
end

---------------------------------------------------------------------------
-- Placing
---------------------------------------------------------------------------

function BuildEngine.placement(origin: Vector3, turn: number?, grid: number): Placement
	return { Origin = Vector3.new(math.floor(origin.X + 0.5), math.floor(origin.Y + 0.5), math.floor(origin.Z + 0.5)), Turn = (turn or 0) % 4, Grid = grid }
end

-- The plan's size in cells once turned.
function BuildEngine.turnedSize(plan: Plan, turn: number): (number, number, number)
	if turn % 2 == 1 then
		return plan.SZ, plan.SY, plan.SX
	end
	return plan.SX, plan.SY, plan.SZ
end

-- A plan cell -> its cell after turning (still relative to the plan's min corner).
local function turnCell(plan: Plan, turn: number, i: number, j: number, k: number): (number, number, number)
	if turn == 1 then
		return plan.SZ - 1 - k, j, i
	elseif turn == 2 then
		return plan.SX - 1 - i, j, plan.SZ - 1 - k
	elseif turn == 3 then
		return k, j, plan.SX - 1 - i
	end
	return i, j, k
end

-- World studs: the min corner and size of a box of plan cells.
local function boxToWorld(plan: Plan, placement: Placement, box: BuildGrid.Box): (Vector3, Vector3)
	local ax, ay, az = turnCell(plan, placement.Turn, box[1], box[2], box[3])
	local bx, by, bz = turnCell(plan, placement.Turn, box[4], box[5], box[6])
	local g = placement.Grid
	local o = placement.Origin
	local lo = Vector3.new(math.min(ax, bx), math.min(ay, by), math.min(az, bz))
	local hi = Vector3.new(math.max(ax, bx), math.max(ay, by), math.max(az, bz))
	return (o + lo) * g, (hi - lo + Vector3.one) * g
end

-- The whole placed plan's box in studs (centre CFrame and size).
function BuildEngine.bounds(plan: Plan, placement: Placement): (CFrame, Vector3)
	local sx, sy, sz = BuildEngine.turnedSize(plan, placement.Turn)
	local size = Vector3.new(sx, sy, sz) * placement.Grid
	local min = placement.Origin * placement.Grid
	return CFrame.new(min + size / 2), size
end

-- World CFrame of a Smooth piece.
local function pieceToWorld(plan: Plan, placement: Placement, piece: Piece): CFrame
	local center = BuildEngine.bounds(plan, placement)
	return center * CFrame.Angles(0, -placement.Turn * math.pi / 2, 0) * piece.CFrame
end

-- Which pattern entry a box gets, and the key cells are packed by when a pattern mixes materials.
local function mixed(patterns: Patterns): boolean
	for _, pattern in patterns do
		if #pattern.Entries > 1 then
			return true
		end
	end
	return false
end

-- The final list of world boxes: { min, size, slot, entry, color (gradient, or nil) }.
type WorldBox = { Min: Vector3, Size: Vector3, Slot: number, Entry: BuildPattern.Entry, Color: Color3? }

local function plainWorldBoxes(plan: Plan, placement: Placement, patterns: Patterns): { WorldBox }
	local result: { WorldBox } = {}
	local boxes = plan.Boxes or {}
	local primary = patterns[1]

	if mixed(patterns) and plan.Grid then
		-- Re-pack so each cell gets its own pick from the mix (stable per world cell).
		local o = placement.Origin
		local grid = plan.Grid :: BuildGrid.Grid
		boxes = grid:pack(function(i, j, k, value)
			local pattern = patterns[value] or primary
			local wi, wj, wk = turnCell(plan, placement.Turn, i, j, k)
			local entry = BuildPattern.pick(pattern, o.X + wi, o.Y + wj, o.Z + wk, value)
			return value * 256 + entry
		end)
		for _, box in boxes do
			local slot = box[7] // 256
			local pattern = patterns[slot] or primary
			local min, size = boxToWorld(plan, placement, box)
			table.insert(result, { Min = min, Size = size, Slot = slot, Entry = pattern.Entries[box[7] % 256] })
		end
		return result
	end

	for _, box in boxes do
		local slot = box[7]
		local pattern = patterns[slot] or primary
		local min, size = boxToWorld(plan, placement, box)
		table.insert(result, { Min = min, Size = size, Slot = slot, Entry = pattern.Entries[1] })
	end
	return result
end

-- The gradient color at a world point of a placed plan (nil if the gradient doesn't color this slot).
local function gradientColorAt(plan: Plan, placement: Placement, world: Vector3, slot: number): Color3?
	local g = BuildEngine.Style.Gradient
	if not BuildGradient.applies(g, slot) then
		return nil
	end
	local center, size = BuildEngine.bounds(plan, placement)
	local c = (world - center.Position) / size
	return BuildGradient.bandColor(g, BuildGradient.band(g, BuildGradient.position(g, c, world)))
end

-- Like plainWorldBoxes, but with a gradient on, the shape is cut into bands along it
-- (each band merged on its own) and every box carries its band's color.
local function worldBoxes(plan: Plan, placement: Placement, patterns: Patterns): { WorldBox }
	local g = BuildEngine.Style.Gradient
	if not g.Enabled then
		return plainWorldBoxes(plan, placement, patterns)
	end
	local grid = plan.Grid
	if not grid then
		-- Boxes given directly (region fills): turn them into a grid so they can be banded.
		if not plan.Boxes or plan.SX * plan.SY * plan.SZ > BuildGrid.MAX_CELLS then
			return plainWorldBoxes(plan, placement, patterns)
		end
		local built = BuildGrid.new(plan.SX, plan.SY, plan.SZ)
		for _, box in plan.Boxes do
			built:fillBox(box[1], box[2], box[3], box[4], box[5], box[6], box[7])
		end
		grid = built
	end
	local o = placement.Origin
	local studs = placement.Grid
	local tsx, tsy, tsz = BuildEngine.turnedSize(plan, placement.Turn)
	local size = Vector3.new(tsx, tsy, tsz)
	local half = Vector3.new(0.5, 0.5, 0.5)
	local primary = patterns[1]
	local boxes = (grid :: BuildGrid.Grid):pack(function(i, j, k, value)
		local wi, wj, wk = turnCell(plan, placement.Turn, i, j, k)
		local pattern = patterns[value] or primary
		local entry = BuildPattern.pick(pattern, o.X + wi, o.Y + wj, o.Z + wk, value)
		local band = 0
		if BuildGradient.applies(g, value) then
			local local_ = Vector3.new(wi, wj, wk) + half
			local c = local_ / size - half
			band = BuildGradient.band(g, BuildGradient.position(g, c, (o + local_) * studs)) + 1
		end
		return (band * 3 + value) * 64 + entry
	end)
	local result: { WorldBox } = {}
	for _, box in boxes do
		local key = box[7]
		local entryIndex = key % 64
		local rest = key // 64
		local slot = rest % 3
		local band = rest // 3
		local pattern = patterns[slot] or primary
		local min, boxSize = boxToWorld(plan, placement, box)
		table.insert(result, {
			Min = min,
			Size = boxSize,
			Slot = slot,
			Entry = pattern.Entries[entryIndex] or pattern.Entries[1],
			Color = if band > 0 then BuildGradient.bandColor(g, band - 1) else nil,
		})
	end
	return result
end

---------------------------------------------------------------------------
-- Building for real
---------------------------------------------------------------------------

local PART_SHAPES = {
	Block = Enum.PartType.Block,
	Ball = Enum.PartType.Ball,
	Cylinder = Enum.PartType.Cylinder,
	RampWedge = Enum.PartType.Wedge, -- rises towards +Z
	PyramidCorner = Enum.PartType.CornerWedge, -- peaks over +X, -Z
}

local function stylePart(part: Part, entry: BuildPattern.Entry): ()
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = entry.Material
	part.MaterialVariant = entry.Variant
	part.Color = BuildPattern.colorOf(entry)
	if entry.Material == Enum.Material.Glass then
		part.Transparency = 0.4
	elseif entry.Material == Enum.Material.ForceField then
		part.Transparency = 0.2
	end
end

export type BuildOptions = {
	Name: string?,
	Parent: Instance?,
	Group: boolean?, -- put the parts in a Model (default true)
}

-- Builds the plan. Returns the new Model (parts) or nil (terrain), and how many parts/fills were made.
function BuildEngine.build(plan: Plan, placement: Placement, patterns: Patterns, target: string, options: BuildOptions?): (Instance?, number)
	local opts: BuildOptions = options or {}
	Yield.reset()

	if target == "Terrain" then
		local terrain = workspace.Terrain
		local count = 0
		if plan.Pieces then
			for _, piece in plan.Pieces do
				local pattern = patterns[piece.Slot] or patterns[1]
				local cf = pieceToWorld(plan, placement, piece)
				local p = cf.Position
				local entry = pattern.Entries[BuildPattern.pick(pattern, math.floor(p.X), math.floor(p.Y), math.floor(p.Z), piece.Slot)]
				local material = BuildPattern.terrainMaterial(entry)
				if piece.Kind == "Ball" then
					terrain:FillBall(p, piece.Size.X / 2, material)
				elseif piece.Kind == "Cylinder" then
					terrain:FillCylinder(cf * CFrame.Angles(0, 0, math.rad(90)), piece.Size.X, piece.Size.Y / 2, material)
				elseif piece.Kind == "RampWedge" then
					terrain:FillWedge(cf, piece.Size, material)
				else
					terrain:FillBlock(cf, piece.Size, material)
				end
				count += 1
				Yield.step()
			end
			return nil, count
		end
		for _, box in worldBoxes(plan, placement, patterns) do
			terrain:FillBlock(CFrame.new(box.Min + box.Size / 2), box.Size, BuildPattern.terrainMaterial(box.Entry))
			count += 1
			Yield.step()
		end
		return nil, count
	end

	-- Parts.
	local items: { { any } } = {}
	if plan.Pieces then
		for _, piece in plan.Pieces do
			local pattern = patterns[piece.Slot] or patterns[1]
			local cf = pieceToWorld(plan, placement, piece)
			local p = cf.Position
			local entry = pattern.Entries[BuildPattern.pick(pattern, math.floor(p.X), math.floor(p.Y), math.floor(p.Z), piece.Slot)]
			if not entry.Air then
				table.insert(items, { PART_SHAPES[piece.Kind] or Enum.PartType.Block, cf, piece.Size, entry, gradientColorAt(plan, placement, p, piece.Slot) })
			end
		end
	elseif BuildEngine.Style.Separate and plan.Grid then
		-- Every visible block is its own block-sized part (slightly shaded, so blocks read as
		-- blocks); the hidden inside is merged into big parts to keep the part count down.
		local grid = plan.Grid :: BuildGrid.Grid
		local sx, sy, sz = grid.SX, grid.SY, grid.SZ
		local g, o = placement.Grid, placement.Origin
		local shade = BuildEngine.Style.Shading
		local interior = BuildGrid.new(sx, sy, sz)
		local cube = Vector3.one * g
		for k = 0, sz - 1 do
			for j = 0, sy - 1 do
				for i = 0, sx - 1 do
					local v = grid:get(i, j, k)
					if v == 0 then
						continue
					end
					local exposed = grid:get(i - 1, j, k) == 0 or grid:get(i + 1, j, k) == 0 or grid:get(i, j - 1, k) == 0
						or grid:get(i, j + 1, k) == 0 or grid:get(i, j, k - 1) == 0 or grid:get(i, j, k + 1) == 0
					if exposed then
						local wi, wj, wk = turnCell(plan, placement.Turn, i, j, k)
						local wx, wy, wz = o.X + wi, o.Y + wj, o.Z + wk
						local pattern = patterns[v] or patterns[1]
						local entry = pattern.Entries[BuildPattern.pick(pattern, wx, wy, wz, v)]
						if not entry.Air then
							local h = bit32.bxor(wx * 73856093, wy * 19349663, wz * 83492791) % 1000
							local factor = 1 + shade * (h / 500 - 1)
							local pos = (Vector3.new(wx, wy, wz) + Vector3.new(0.5, 0.5, 0.5)) * g
							local base = gradientColorAt(plan, placement, pos, v) or BuildPattern.colorOf(entry)
							local color = Color3.new(math.clamp(base.R * factor, 0, 1), math.clamp(base.G * factor, 0, 1), math.clamp(base.B * factor, 0, 1))
							table.insert(items, { Enum.PartType.Block, CFrame.new(pos), cube, entry, color })
						end
					else
						interior:set(i, j, k, v)
					end
				end
			end
			Yield.step()
		end
		local inside: Plan = { Name = plan.Name, SX = sx, SY = sy, SZ = sz, Grid = interior, Boxes = interior:pack(), Smooth = false, Cells = 0 }
		for _, box in worldBoxes(inside, placement, patterns) do
			if not box.Entry.Air then
				table.insert(items, { Enum.PartType.Block, CFrame.new(box.Min + box.Size / 2), box.Size, box.Entry, box.Color })
			end
		end
	else
		for _, box in worldBoxes(plan, placement, patterns) do
			if not box.Entry.Air then
				table.insert(items, { Enum.PartType.Block, CFrame.new(box.Min + box.Size / 2), box.Size, box.Entry, box.Color })
			end
		end
	end

	if #items > BuildEngine.MAX_PARTS then
		error(`That would make {#items} parts (the limit is {BuildEngine.MAX_PARTS}). Use a bigger grid size, the Smooth style, or a smaller shape.`, 0)
	end
	if #items == 0 then
		return nil, 0
	end

	local group = opts.Group ~= false
	local parent: Instance = opts.Parent or workspace
	local container: Instance = parent
	local model: Model? = nil
	if group then
		model = Instance.new("Model")
		local m = model :: Model
		m.Name = opts.Name or plan.Name
		container = m
	end

	-- Parts go in by batches: each batch is built off-screen, then parented in one go.
	local batch: { Part } = {}
	local function flush()
		for _, part in batch do
			part.Parent = container
		end
		table.clear(batch)
	end
	if model then
		(model :: Model).Parent = parent
	end
	for index, item in items do
		local part = Instance.new("Part")
		part.Shape = item[1]
		part.Size = item[3]
		part.CFrame = item[2]
		stylePart(part, item[4])
		if item[5] then
			-- A gradient (or shaded) color, plus the gradient's jitter.
			part.Color = BuildGradient.jitter(BuildEngine.Style.Gradient, item[5], item[2].Position)
		end
		part.Name = if item[1] == Enum.PartType.Block then "Block" else item[1].Name
		table.insert(batch, part)
		if #batch >= 250 then
			flush()
			Yield.step()
		end
		if index % 50 == 0 then
			Yield.step()
		end
	end
	flush()
	return model, #items
end

---------------------------------------------------------------------------
-- Preview: see-through boxes drawn with adornments (never saved, never undone)
---------------------------------------------------------------------------

BuildEngine.PREVIEW_LIMIT = 2500

export type Preview = {
	Folder: Folder,
	show: (self: Preview, plan: Plan, placement: Placement, patterns: Patterns, tint: Color3?, plainColors: boolean?) -> (),
	showBounds: (self: Preview, cframe: CFrame, size: Vector3, color: Color3) -> (),
	clear: (self: Preview) -> (),
	destroy: (self: Preview) -> (),
}

local Preview = {}
Preview.__index = Preview

function BuildEngine.newPreview(name: string): Preview
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Archivable = false
	folder.Parent = CoreGui
	return setmetatable({ Folder = folder, Pool = {}, Used = {} }, Preview) :: any
end

local function wedgeLines(size: Vector3, corner: boolean): { Vector3 }
	local x, y, z = size.X / 2, size.Y / 2, size.Z / 2
	if corner then
		-- Peak over +X, -Z.
		local peak = Vector3.new(x, y, -z)
		local b = { Vector3.new(-x, -y, -z), Vector3.new(x, -y, -z), Vector3.new(x, -y, z), Vector3.new(-x, -y, z) }
		return { b[1], b[2], b[2], b[3], b[3], b[4], b[4], b[1], peak, b[1], peak, b[2], peak, b[3], peak, b[4] }
	end
	-- Rises towards +Z.
	local b = { Vector3.new(-x, -y, -z), Vector3.new(x, -y, -z), Vector3.new(x, -y, z), Vector3.new(-x, -y, z) }
	local t1, t2 = Vector3.new(-x, y, z), Vector3.new(x, y, z)
	return { b[1], b[2], b[2], b[3], b[3], b[4], b[4], b[1], t1, t2, b[1], t1, b[2], t2, b[4], t1, b[3], t2 }
end

function Preview.clear(self: any): ()
	self.Folder:ClearAllChildren()
end

function Preview.showBounds(self: any, cframe: CFrame, size: Vector3, color: Color3): ()
	local wire = Instance.new("WireframeHandleAdornment")
	wire.Adornee = workspace.Terrain
	wire.Color3 = color
	wire.Thickness = 2
	wire.AlwaysOnTop = true
	wire.Transparency = 0.2
	wire.ZIndex = 1
	local x, y, z = size.X / 2, size.Y / 2, size.Z / 2
	local c = {
		Vector3.new(-x, -y, -z), Vector3.new(x, -y, -z), Vector3.new(x, -y, z), Vector3.new(-x, -y, z),
		Vector3.new(-x, y, -z), Vector3.new(x, y, -z), Vector3.new(x, y, z), Vector3.new(-x, y, z),
	}
	local edges = { 1, 2, 2, 3, 3, 4, 4, 1, 5, 6, 6, 7, 7, 8, 8, 5, 1, 5, 2, 6, 3, 7, 4, 8 }
	local points = {}
	for _, index in edges do
		table.insert(points, cframe * c[index]) -- (wireframes ignore their CFrame: the position is baked into the lines)
	end
	wire:AddLines(points)
	wire.Parent = self.Folder
end

-- Draws the plan where it would be built.
function Preview.show(self: any, plan: Plan, placement: Placement, patterns: Patterns, tint: Color3?, plainColors: boolean?): ()
	local useGradient = BuildEngine.Style.Gradient.Enabled and not plainColors
	self.Folder:ClearAllChildren()
	local terrain = workspace.Terrain
	local center, size = BuildEngine.bounds(plan, placement)
	local outline = tint or Color3.fromRGB(120, 190, 255)
	self:showBounds(center, size, outline)

	local function colorFor(slot: number): Color3
		local pattern = patterns[slot] or patterns[1]
		local entry = pattern.Entries[1]
		if entry.Air then
			return Color3.fromRGB(255, 90, 90)
		end
		return BuildPattern.colorOf(entry)
	end

	local count = 0
	if plan.Pieces then
		for _, piece in plan.Pieces do
			count += 1
			if count > BuildEngine.PREVIEW_LIMIT then
				break
			end
			local cf = pieceToWorld(plan, placement, piece)
			local color = (useGradient and gradientColorAt(plan, placement, cf.Position, piece.Slot)) or colorFor(piece.Slot)
			local adorn: HandleAdornment
			if piece.Kind == "Ball" then
				local ball = Instance.new("SphereHandleAdornment")
				ball.Radius = piece.Size.X / 2
				adorn = ball
			elseif piece.Kind == "Cylinder" then
				local cyl = Instance.new("CylinderHandleAdornment")
				cyl.Height = piece.Size.X
				cyl.Radius = piece.Size.Y / 2
				cf = cf * CFrame.Angles(0, math.rad(90), 0)
				adorn = cyl
			elseif piece.Kind == "RampWedge" or piece.Kind == "PyramidCorner" then
				-- Adornments have no wedge: draw it as a few solid steps, plus its true outline.
				local corner = piece.Kind == "PyramidCorner"
				local s = piece.Size
				local steps = 6
				for step = 0, steps - 1 do
					local t0 = step / steps
					local h = s.Y / steps
					local y = -s.Y / 2 + h * (step + 0.5)
					local slice = Instance.new("BoxHandleAdornment")
					local zMin = -s.Z / 2 + t0 * s.Z -- a ramp's footprint shrinks towards +Z as it rises
					if corner then
						local xMin = -s.X / 2 + t0 * s.X
						local zMax = s.Z / 2 - t0 * s.Z
						slice.Size = Vector3.new(s.X / 2 - xMin, h, zMax + s.Z / 2)
						slice.CFrame = cf * CFrame.new((xMin + s.X / 2) / 2, y, (zMax - s.Z / 2) / 2)
					else
						slice.Size = Vector3.new(s.X, h, s.Z / 2 - zMin)
						slice.CFrame = cf * CFrame.new(0, y, (zMin + s.Z / 2) / 2)
					end
					slice.Adornee = terrain
					slice.Color3 = color
					slice.Transparency = 0.35
					slice.ZIndex = 0
					slice.Parent = self.Folder
				end
				local wire = Instance.new("WireframeHandleAdornment")
				wire.Thickness = 2
				local lines = {}
				for _, point in wedgeLines(s, corner) do
					table.insert(lines, cf * point) -- baked in: wireframes ignore their CFrame
				end
				wire:AddLines(lines)
				adorn = wire
			else
				local box = Instance.new("BoxHandleAdornment")
				box.Size = piece.Size
				adorn = box
			end
			adorn.Adornee = terrain
			if not adorn:IsA("WireframeHandleAdornment") then
				adorn.CFrame = cf
			end
			adorn.Color3 = color
			adorn.Transparency = 0.35
			adorn.ZIndex = 0
			adorn.Parent = self.Folder
		end
		return
	end

	if useGradient then
		-- Shows the gradient's bands, just as they will be built.
		for _, box in worldBoxes(plan, placement, patterns) do
			count += 1
			if count > BuildEngine.PREVIEW_LIMIT then
				break
			end
			local adorn = Instance.new("BoxHandleAdornment")
			adorn.Adornee = terrain
			adorn.CFrame = CFrame.new(box.Min + box.Size / 2)
			adorn.Size = box.Size
			adorn.Color3 = if box.Entry.Air then Color3.fromRGB(255, 90, 90) else (box.Color or BuildPattern.colorOf(box.Entry))
			adorn.Transparency = 0.35
			adorn.ZIndex = 0
			adorn.Parent = self.Folder
		end
		return
	end

	for _, box in plan.Boxes or {} do
		count += 1
		if count > BuildEngine.PREVIEW_LIMIT then
			break
		end
		local min, boxSize = boxToWorld(plan, placement, box)
		local adorn = Instance.new("BoxHandleAdornment")
		adorn.Adornee = terrain
		adorn.CFrame = CFrame.new(min + boxSize / 2)
		adorn.Size = boxSize
		adorn.Color3 = colorFor(box[7])
		adorn.Transparency = 0.35
		adorn.ZIndex = 0
		adorn.Parent = self.Folder
	end
end

function Preview.destroy(self: any): ()
	self.Folder:Destroy()
end

---------------------------------------------------------------------------
-- Little tiles: a plan as real parts, for the shape picker's 3D thumbnails
---------------------------------------------------------------------------

function BuildEngine.thumbnail(plan: Plan, parent: Instance, color: Color3, color2: Color3): Vector3
	local g = 1
	local placement = BuildEngine.placement(Vector3.zero, 0, g)
	local _, size = BuildEngine.bounds(plan, placement)
	local offset = -size / 2
	if plan.Pieces then
		for _, piece in plan.Pieces do
			local part = Instance.new("Part")
			part.Shape = PART_SHAPES[piece.Kind] or Enum.PartType.Block
			part.Size = piece.Size
			part.CFrame = CFrame.new(offset) * pieceToWorld(plan, placement, piece)
			part.Color = if piece.Slot == 2 then color2 else color
			part.Parent = parent
		end
	else
		for _, box in plan.Boxes or {} do
			local min, boxSize = boxToWorld(plan, placement, box)
			local part = Instance.new("Part")
			part.Size = boxSize
			part.CFrame = CFrame.new(min + boxSize / 2 + offset)
			part.Color = if box[7] == 2 then color2 else color
			part.TopSurface = Enum.SurfaceType.Smooth
			part.BottomSurface = Enum.SurfaceType.Smooth
			part.Parent = parent
		end
	end
	return size
end

return BuildEngine
