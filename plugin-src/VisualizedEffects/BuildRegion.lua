--!strict
--[[
	BuildRegion
	===========
	The selection box (two corners, picked with the wand) and everything
	you can do to what's inside it:

	  fill · walls · faces · clear · replace · overlay · line · formula
	  move · stack · copy · cut · paste · rotate · flip · naturalize (terrain)

	Corners are cells on a grid of `Grid` studs (cell n covers studs
	n*Grid .. (n+1)*Grid). Every action is one Ctrl+Z step. "Parts inside"
	means parts whose centre is inside the box; locked parts are left alone.
]]

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local CoreGui = game:GetService("CoreGui")

local BuildGrid = require(script.Parent.BuildGrid)
local BuildPattern = require(script.Parent.BuildPattern)
local BuildEngine = require(script.Parent.BuildEngine)

local Yield = BuildGrid.Yield

local POS1_COLOR = Color3.fromRGB(80, 220, 170)
local POS2_COLOR = Color3.fromRGB(255, 150, 70)
local REGION_COLOR = Color3.fromRGB(120, 190, 255)

export type Clipboard = {
	Parts: { BasePart }, -- clones, CFrames relative to the clipboard's centre
	Size: Vector3, -- in cells
	Grid: number,
	Terrain: TerrainRegion?, -- only usable while not turned or flipped
	TerrainOffset: Vector3, -- studs from the clipboard's min corner to the terrain copy's min corner
	Changed: boolean, -- turned or flipped since copying
}

local BuildRegion = {}
BuildRegion.__index = BuildRegion

export type Region = typeof(setmetatable({} :: {
	Pos1: Vector3?,
	Pos2: Vector3?,
	Grid: number,
	Clipboard: Clipboard?,
	Folder: Folder,
	Visible: boolean,
	Changed: BindableEvent,
}, BuildRegion))

-- Runs `action` as one Ctrl+Z step. Errors cancel the step and are passed on.
function BuildRegion.record(name: string, action: () -> ()): ()
	local recording = ChangeHistoryService:TryBeginRecording(name)
	local ok, problem = pcall(action)
	if recording then
		ChangeHistoryService:FinishRecording(recording, if ok then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel)
	end
	if not ok then
		error(problem, 0)
	end
end

function BuildRegion.new(): Region
	local folder = Instance.new("Folder")
	folder.Name = "VisualizedEffectsBuildRegion"
	folder.Archivable = false
	folder.Parent = CoreGui
	local changed = Instance.new("BindableEvent")
	local self = setmetatable({
		Pos1 = nil,
		Pos2 = nil,
		Grid = 4,
		Clipboard = nil,
		Folder = folder,
		Visible = true,
		Changed = changed,
	}, BuildRegion)
	return self
end

---------------------------------------------------------------------------
-- Cells and studs
---------------------------------------------------------------------------

-- The cell a world point is in.
function BuildRegion.cellAt(self: Region, point: Vector3): Vector3
	local g = self.Grid
	return Vector3.new(math.floor(point.X / g), math.floor(point.Y / g), math.floor(point.Z / g))
end

-- The centre of a cell, in studs.
function BuildRegion.cellCenter(self: Region, cell: Vector3): Vector3
	return (cell + Vector3.new(0.5, 0.5, 0.5)) * self.Grid
end

function BuildRegion.hasRegion(self: Region): boolean
	return self.Pos1 ~= nil and self.Pos2 ~= nil
end

-- Min and max cells (inclusive).
function BuildRegion.bounds(self: Region): (Vector3, Vector3)
	local a = self.Pos1 or self.Pos2
	local b = self.Pos2 or self.Pos1
	if not a or not b then
		error("Pick two corners first: left-click for corner 1, right-click for corner 2 (with the Select tool).", 0)
	end
	return a:Min(b), a:Max(b)
end

function BuildRegion.size(self: Region): Vector3
	local lo, hi = self:bounds()
	return hi - lo + Vector3.one
end

function BuildRegion.volume(self: Region): number
	local s = self:size()
	return s.X * s.Y * s.Z
end

-- The region's box in studs: centre CFrame and size.
function BuildRegion.studBox(self: Region): (CFrame, Vector3)
	local lo, hi = self:bounds()
	local g = self.Grid
	local min, max = lo * g, (hi + Vector3.one) * g
	return CFrame.new((min + max) / 2), max - min
end

function BuildRegion.setGrid(self: Region, grid: number): ()
	if grid == self.Grid then
		return
	end
	local old = self.Grid
	local function convert(cell: Vector3?): Vector3?
		if not cell then
			return nil
		end
		local center = (cell + Vector3.new(0.5, 0.5, 0.5)) * old
		return Vector3.new(math.floor(center.X / grid), math.floor(center.Y / grid), math.floor(center.Z / grid))
	end
	self.Pos1 = convert(self.Pos1)
	self.Pos2 = convert(self.Pos2)
	self.Grid = grid
	self:redraw()
end

function BuildRegion.setPos(self: Region, which: number, cell: Vector3): ()
	if which == 1 then
		self.Pos1 = cell
	else
		self.Pos2 = cell
	end
	self:redraw()
end

function BuildRegion.clear(self: Region): ()
	self.Pos1 = nil
	self.Pos2 = nil
	self:redraw()
end

-- Grows the region. dir = a unit axis vector; amount in cells. "Both ways" if dir is nil.
function BuildRegion.expand(self: Region, amount: number, dir: Vector3?): ()
	local lo, hi = self:bounds()
	if dir then
		if dir.X + dir.Y + dir.Z > 0 then
			hi += dir * amount
		else
			lo += dir * amount
		end
	else
		lo -= Vector3.one * amount
		hi += Vector3.one * amount
	end
	if (hi - lo).X < 0 or (hi - lo).Y < 0 or (hi - lo).Z < 0 then
		error("That would shrink the selection to nothing.", 0)
	end
	self.Pos1, self.Pos2 = lo, hi
	self:redraw()
end

function BuildRegion.shift(self: Region, amount: number, dir: Vector3): ()
	local lo, hi = self:bounds()
	self.Pos1, self.Pos2 = lo + dir * amount, hi + dir * amount
	self:redraw()
end

-- Fits the region around parts and models (e.g. Studio's selection).
function BuildRegion.fitTo(self: Region, instances: { Instance }): boolean
	local min: Vector3? = nil
	local max: Vector3? = nil
	local function include(cf: CFrame, size: Vector3)
		local half = size / 2
		for _, sx in { -1, 1 } do
			for _, sy in { -1, 1 } do
				for _, sz in { -1, 1 } do
					local p = cf * Vector3.new(half.X * sx, half.Y * sy, half.Z * sz)
					min = if min then min:Min(p) else p
					max = if max then max:Max(p) else p
				end
			end
		end
	end
	for _, instance in instances do
		if instance:IsA("BasePart") and not instance:IsA("Terrain") then
			include(instance.CFrame, instance.Size)
		elseif instance:IsA("Model") then
			local cf, size = instance:GetBoundingBox()
			include(cf, size)
		end
	end
	if not min or not max then
		return false
	end
	local g = self.Grid
	local lo = Vector3.new(math.floor(min.X / g + 0.001), math.floor(min.Y / g + 0.001), math.floor(min.Z / g + 0.001))
	local hi = Vector3.new(math.ceil(max.X / g - 0.001) - 1, math.ceil(max.Y / g - 0.001) - 1, math.ceil(max.Z / g - 0.001) - 1)
	self.Pos1, self.Pos2 = lo, hi:Max(lo)
	self:redraw()
	return true
end

---------------------------------------------------------------------------
-- Drawing the region in the 3D view
---------------------------------------------------------------------------

local function wireBox(parent: Instance, cf: CFrame, size: Vector3, color: Color3, thickness: number, onTop: boolean): ()
	local wire = Instance.new("WireframeHandleAdornment")
	wire.Adornee = workspace.Terrain
	wire.Color3 = color
	wire.Thickness = thickness
	wire.AlwaysOnTop = onTop
	wire.ZIndex = 2
	local x, y, z = size.X / 2, size.Y / 2, size.Z / 2
	local c = {
		Vector3.new(-x, -y, -z), Vector3.new(x, -y, -z), Vector3.new(x, -y, z), Vector3.new(-x, -y, z),
		Vector3.new(-x, y, -z), Vector3.new(x, y, -z), Vector3.new(x, y, z), Vector3.new(-x, y, z),
	}
	local points = {}
	for _, index in { 1, 2, 2, 3, 3, 4, 4, 1, 5, 6, 6, 7, 7, 8, 8, 5, 1, 5, 2, 6, 3, 7, 4, 8 } do
		table.insert(points, cf * c[index]) -- (wireframes ignore their CFrame: the position is baked into the lines)
	end
	wire:AddLines(points)
	wire.Parent = parent
end

local function tag(parent: Instance, position: Vector3, text: string, color: Color3): ()
	local gui = Instance.new("BillboardGui")
	gui.Adornee = workspace.Terrain
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromOffset(220, 22)
	gui.StudsOffsetWorldSpace = position
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.fromOffset(0, 20)
	label.BackgroundColor3 = Color3.fromRGB(28, 32, 40)
	label.BackgroundTransparency = 0.2
	label.BorderSizePixel = 0
	label.FontFace = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
	label.TextSize = 13
	label.TextColor3 = color
	label.Text = text
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 6)
	padding.PaddingRight = UDim.new(0, 6)
	padding.Parent = label
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = label
	label.Parent = gui
	gui.Parent = parent
end

function BuildRegion.setVisible(self: Region, visible: boolean): ()
	self.Visible = visible
	self:redraw()
end

function BuildRegion.redraw(self: Region): ()
	self.Folder:ClearAllChildren()
	if self.Visible then
		local g = self.Grid
		local cellSize = Vector3.one * g
		if self.Pos1 then
			local center = self:cellCenter(self.Pos1)
			wireBox(self.Folder, CFrame.new(center), cellSize * 1.04, POS1_COLOR, 3, true)
			tag(self.Folder, center + Vector3.new(0, g * 0.9, 0), "1", POS1_COLOR)
		end
		if self.Pos2 then
			local center = self:cellCenter(self.Pos2)
			wireBox(self.Folder, CFrame.new(center), cellSize * 1.04, POS2_COLOR, 3, true)
			tag(self.Folder, center + Vector3.new(0, g * 0.9, 0), "2", POS2_COLOR)
		end
		if self.Pos1 and self.Pos2 then
			local cf, size = self:studBox()
			wireBox(self.Folder, cf, size, REGION_COLOR, 2, false)
			local fill = Instance.new("BoxHandleAdornment")
			fill.Adornee = workspace.Terrain
			fill.CFrame = cf
			fill.Size = size + Vector3.one * 0.05
			fill.Color3 = REGION_COLOR
			fill.Transparency = 0.9
			fill.ZIndex = 0
			fill.Parent = self.Folder
			local cells = self:size()
			tag(self.Folder, cf.Position + Vector3.new(0, size.Y / 2 + g * 0.8, 0), `{cells.X} × {cells.Y} × {cells.Z}  ·  {self:volume()} blocks`, REGION_COLOR)
		end
	end
	self.Changed:Fire()
end

---------------------------------------------------------------------------
-- Finding what's in the region
---------------------------------------------------------------------------

local function isBuildable(part: BasePart): boolean
	if part.Locked or part:IsA("Terrain") then
		return false
	end
	local camera = workspace.CurrentCamera
	if camera and part:IsDescendantOf(camera) then
		return false
	end
	return part:IsDescendantOf(workspace)
end

-- Parts whose centre is inside the region (or touching it, if `touching`).
function BuildRegion.partsInside(self: Region, touching: boolean?): { BasePart }
	local cf, size = self:studBox()
	local params = OverlapParams.new()
	params.RespectCanCollide = false
	local found = workspace:GetPartBoundsInBox(cf, size - Vector3.one * 0.02, params)
	local half = size / 2 + Vector3.one * 0.001
	local result: { BasePart } = {}
	for _, part in found do
		if not isBuildable(part) then
			continue
		end
		if not touching then
			local offset = part.Position - cf.Position
			if math.abs(offset.X) > half.X or math.abs(offset.Y) > half.Y or math.abs(offset.Z) > half.Z then
				continue
			end
		end
		table.insert(result, part)
	end
	return result
end

-- After deleting parts, removes Models/Folders our builds left empty.
local function pruneEmpty(parents: { [Instance]: boolean }): ()
	for parent in parents do
		local current: Instance? = parent
		while current and current ~= workspace and (current:IsA("Model") or current:IsA("Folder")) and #current:GetChildren() == 0 do
			local up = current.Parent
			current:Destroy()
			current = up
		end
	end
end

local function region3(self: Region): Region3
	local cf, size = self:studBox()
	return Region3.new(cf.Position - size / 2, cf.Position + size / 2)
end

-- The region in terrain voxels (4 studs), for CopyRegion.
local function voxelRegion(self: Region): (Region3int16, Vector3)
	local r = region3(self):ExpandToGrid(4)
	local lo = r.CFrame.Position - r.Size / 2
	local hi = r.CFrame.Position + r.Size / 2
	local a = Vector3int16.new(math.floor(lo.X / 4 + 0.5), math.floor(lo.Y / 4 + 0.5), math.floor(lo.Z / 4 + 0.5))
	local b = Vector3int16.new(math.floor(hi.X / 4 + 0.5) - 1, math.floor(hi.Y / 4 + 0.5) - 1, math.floor(hi.Z / 4 + 0.5) - 1)
	return Region3int16.new(a, b), lo
end

---------------------------------------------------------------------------
-- Region actions
---------------------------------------------------------------------------

export type Patterns = { [number]: BuildPattern.Pattern }

-- Builds a grid the size of the region where inside(i, j, k, sx, sy, sz) says so.
function BuildRegion.buildInside(self: Region, name: string, patterns: Patterns, target: string, inside: (number, number, number, number, number, number) -> boolean): number
	local lo = self:bounds()
	local s = self:size()
	local grid = BuildGrid.new(s.X, s.Y, s.Z)
	for k = 0, s.Z - 1 do
		for j = 0, s.Y - 1 do
			for i = 0, s.X - 1 do
				if inside(i, j, k, s.X, s.Y, s.Z) then
					grid:set(i, j, k, 1)
				end
			end
		end
		Yield.step()
	end
	local plan = BuildEngine.planFromGrid(name, grid)
	local count = 0
	BuildRegion.record(`Build: {name}`, function()
		local _, made = BuildEngine.build(plan, BuildEngine.placement(lo, 0, self.Grid), patterns, target, { Name = name })
		count = made
	end)
	return count
end

-- One material: the boxes can be worked out directly, so even huge regions are instant.
local function single(patterns: Patterns): boolean
	return #patterns[1].Entries == 1
end

-- Builds ready-made boxes (cell ranges inside the region) as one Ctrl+Z step.
function BuildRegion.buildBoxes(self: Region, name: string, patterns: Patterns, target: string, boxes: { BuildGrid.Box }): number
	local lo = self:bounds()
	local s = self:size()
	local plan = BuildEngine.planFromBoxes(name, s.X, s.Y, s.Z, boxes)
	local count = 0
	BuildRegion.record(`Build: {name}`, function()
		local _, made = BuildEngine.build(plan, BuildEngine.placement(lo, 0, self.Grid), patterns, target, { Name = name })
		count = made
	end)
	return count
end

-- The four side walls of an sx × sy × sz box, t thick (cell ranges, slot 1).
local function wallBoxes(sx: number, sy: number, sz: number, t: number, y0: number, y1: number): { BuildGrid.Box }
	if sx <= 2 * t or sz <= 2 * t then
		return { { 0, y0, 0, sx - 1, y1, sz - 1, 1 } }
	end
	return {
		{ 0, y0, 0, t - 1, y1, sz - 1, 1 },
		{ sx - t, y0, 0, sx - 1, y1, sz - 1, 1 },
		{ t, y0, 0, sx - t - 1, y1, t - 1, 1 },
		{ t, y0, sz - t, sx - t - 1, y1, sz - 1, 1 },
	}
end

function BuildRegion.fill(self: Region, patterns: Patterns, target: string): string
	if single(patterns) and patterns[1].Entries[1].Air then
		return self:clearInside(target)
	end
	local s = self:size()
	local n
	if single(patterns) then
		n = self:buildBoxes("Fill", patterns, target, { { 0, 0, 0, s.X - 1, s.Y - 1, s.Z - 1, 1 } })
	else
		n = self:buildInside("Fill", patterns, target, function()
			return true
		end)
	end
	return `Filled {self:volume()} blocks ({n} {if target == "Terrain" then "terrain fills" else "parts"}).`
end

function BuildRegion.walls(self: Region, patterns: Patterns, target: string, thickness: number?): string
	local t = math.max(1, thickness or 1)
	local s = self:size()
	local n
	if single(patterns) then
		n = self:buildBoxes("Walls", patterns, target, wallBoxes(s.X, s.Y, s.Z, t, 0, s.Y - 1))
	else
		n = self:buildInside("Walls", patterns, target, function(i, _j, k, sx, _sy, sz)
			return i < t or k < t or i >= sx - t or k >= sz - t
		end)
	end
	return `Built walls around the selection ({n} {if target == "Terrain" then "fills" else "parts"}).`
end

function BuildRegion.faces(self: Region, patterns: Patterns, target: string, thickness: number?): string
	local t = math.max(1, thickness or 1)
	local s = self:size()
	local n
	if single(patterns) then
		local boxes
		if s.Y <= 2 * t then
			boxes = { { 0, 0, 0, s.X - 1, s.Y - 1, s.Z - 1, 1 } }
		else
			boxes = wallBoxes(s.X, s.Y, s.Z, t, 0, s.Y - 1)
			table.insert(boxes, { t, 0, t, s.X - t - 1, t - 1, s.Z - t - 1, 1 }) -- floor
			table.insert(boxes, { t, s.Y - t, t, s.X - t - 1, s.Y - 1, s.Z - t - 1, 1 }) -- ceiling
		end
		n = self:buildBoxes("Box", patterns, target, boxes)
	else
		n = self:buildInside("Box", patterns, target, function(i, j, k, sx, sy, sz)
			return i < t or j < t or k < t or i >= sx - t or j >= sy - t or k >= sz - t
		end)
	end
	return `Built a hollow box: walls, floor and ceiling ({n} {if target == "Terrain" then "fills" else "parts"}).`
end

function BuildRegion.formula(self: Region, patterns: Patterns, target: string, fn: (number, number, number, number, number, number) -> boolean): string
	local count = 0
	local n = self:buildInside("Formula", patterns, target, function(i, j, k, sx, sy, sz)
		local hit = fn((i + 0.5) / sx * 2 - 1, (j + 0.5) / sy * 2 - 1, (k + 0.5) / sz * 2 - 1, i, j, k)
		if hit then
			count += 1
		end
		return hit
	end)
	return `Formula filled {count} of {self:volume()} blocks ({n} parts).`
end

function BuildRegion.clearInside(self: Region, target: string): string
	if target == "Terrain" then
		local cf, size = self:studBox()
		BuildRegion.record("Build: Clear terrain", function()
			workspace.Terrain:FillBlock(cf, size, Enum.Material.Air)
		end)
		return "Cleared the terrain in the selection."
	end
	local parts = self:partsInside()
	local parents: { [Instance]: boolean } = {}
	BuildRegion.record("Build: Clear", function()
		for index, part in parts do
			if part.Parent then
				parents[part.Parent] = true
			end
			part:Destroy()
			if index % 200 == 0 then
				Yield.step()
			end
		end
		pruneEmpty(parents)
	end)
	return `Removed {#parts} part{if #parts == 1 then "" else "s"}. Ctrl+Z brings them back.`
end

-- Replace: parts (or terrain) matching `from` get the look of `to`. from = nil means everything.
function BuildRegion.replace(self: Region, from: BuildPattern.Pattern?, to: BuildPattern.Pattern, target: string): string
	if target == "Terrain" then
		local r = region3(self):ExpandToGrid(4)
		local targetMaterial = BuildPattern.terrainMaterial(to.Entries[1])
		local sources: { Enum.Material } = {}
		if from then
			for _, entry in from.Entries do
				table.insert(sources, BuildPattern.terrainMaterial(entry))
			end
		else
			for _, name in { "Grass", "Rock", "Ground", "Sand", "Mud", "Slate", "Concrete", "Snow", "Ice", "Glacier", "Basalt", "Sandstone", "LeafyGrass", "Limestone", "Pavement", "Asphalt", "Brick", "Cobblestone", "CrackedLava", "Salt", "WoodPlanks", "Water" } do
				table.insert(sources, (Enum.Material :: any)[name])
			end
		end
		BuildRegion.record("Build: Replace terrain", function()
			for _, source in sources do
				if source ~= targetMaterial then
					workspace.Terrain:ReplaceMaterial(r, 4, source, targetMaterial)
				end
			end
		end)
		return `Replaced terrain with {targetMaterial.Name}.`
	end

	local count = 0
	BuildRegion.record("Build: Replace", function()
		for _, part in self:partsInside() do
			local match = from == nil
			if from then
				for _, entry in from.Entries do
					if BuildPattern.matches(entry, part) then
						match = true
						break
					end
				end
			end
			if match then
				local cell = self:cellAt(part.Position)
				local entry = to.Entries[BuildPattern.pick(to, cell.X, cell.Y, cell.Z, 1)]
				if entry.Air then
					part:Destroy()
				else
					part.Material = entry.Material
					part.MaterialVariant = entry.Variant
					part.Color = BuildPattern.colorOf(entry)
				end
				count += 1
			end
		end
	end)
	return `Replaced {count} part{if count == 1 then "" else "s"}.`
end

-- Overlay: puts one layer of the pattern on top of whatever is in each column of the region.
function BuildRegion.overlay(self: Region, patterns: Patterns, target: string, depth: number?): string
	local lo, hi = self:bounds()
	local s = self:size()
	local g = self.Grid
	local layers = math.max(1, depth or 1)
	local grid = BuildGrid.new(s.X, s.Y, s.Z)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local camera = workspace.CurrentCamera
	params.FilterDescendantsInstances = if camera then { camera } else {}
	local top = (hi.Y + 1) * g
	local bottom = lo.Y * g
	local columns = 0
	for k = 0, s.Z - 1 do
		for i = 0, s.X - 1 do
			local x, z = (lo.X + i + 0.5) * g, (lo.Z + k + 0.5) * g
			local hit = workspace:Raycast(Vector3.new(x, top, z), Vector3.new(0, bottom - top - 0.01, 0), params)
			if hit then
				local j = math.floor(hit.Position.Y / g + 0.001) - lo.Y
				if j >= 0 and j < s.Y then
					for layer = 0, layers - 1 do
						grid:set(i, j + layer, k, 1)
					end
					columns += 1
				end
			end
		end
		Yield.step()
	end
	if columns == 0 then
		return "Nothing to put a layer on: no surfaces inside the selection."
	end
	local plan = BuildEngine.planFromGrid("Overlay", grid)
	BuildRegion.record("Build: Overlay", function()
		BuildEngine.build(plan, BuildEngine.placement(lo, 0, g), patterns, target, { Name = "Overlay" })
	end)
	return `Covered {columns} spots with a layer.`
end

-- Line from corner 1 to corner 2, `thickness` cells across.
function BuildRegion.line(self: Region, patterns: Patterns, target: string, thickness: number?, smooth: boolean?): string
	if not (self.Pos1 and self.Pos2) then
		error("A line goes from corner 1 to corner 2: pick both first.", 0)
	end
	local a, b = self.Pos1 :: Vector3, self.Pos2 :: Vector3
	local t = math.max(0.5, thickness or 1)
	local g = self.Grid
	if smooth then
		local pa, pb = self:cellCenter(a), self:cellCenter(b)
		local length = (pb - pa).Magnitude + t * g
		local mid = (pa + pb) / 2
		local size = Vector3.new(t * g, t * g, length)
		local cf = if (pb - pa).Magnitude < 1e-3 then CFrame.new(mid) else CFrame.lookAt(mid, pb, if math.abs((pb - pa).Unit.Y) > 0.98 then Vector3.xAxis else Vector3.yAxis)
		local plan = BuildEngine.planFromPieces("Line", 1, 1, 1, { { Kind = "Block", CFrame = CFrame.new(), Size = size, Slot = 1 } })
		BuildRegion.record("Build: Line", function()
			-- A one-cell plan placed at the line's middle, then turned to point along it.
			local pieces = plan.Pieces :: { any }
			pieces[1].CFrame = CFrame.new(mid - self:cellCenter(self:cellAt(mid))) * (cf - cf.Position)
			BuildEngine.build(plan, BuildEngine.placement(self:cellAt(mid), 0, g), patterns, target, { Name = "Line" })
		end)
		return `Drew a smooth line {math.round((pb - pa).Magnitude)} studs long.`
	end
	local pad = math.ceil(t)
	local lo = a:Min(b) - Vector3.one * pad
	local hi = a:Max(b) + Vector3.one * pad
	local s = hi - lo + Vector3.one
	local grid = BuildGrid.new(s.X, s.Y, s.Z)
	local from = a - lo + Vector3.new(0.5, 0.5, 0.5)
	local to = b - lo + Vector3.new(0.5, 0.5, 0.5)
	local steps = math.max(1, math.ceil((to - from).Magnitude * 2))
	for step = 0, steps do
		local p = from:Lerp(to, step / steps)
		if t <= 1 then
			grid:set(math.floor(p.X), math.floor(p.Y), math.floor(p.Z), 1)
		else
			grid:stampBall(p.X, p.Y, p.Z, t / 2, 1)
		end
	end
	local plan = BuildEngine.planFromGrid("Line", grid)
	BuildRegion.record("Build: Line", function()
		BuildEngine.build(plan, BuildEngine.placement(lo, 0, g), patterns, target, { Name = "Line" })
	end)
	return `Drew a line {math.round((to - from).Magnitude)} blocks long.`
end

-- Move what's inside by `amount` cells along `dir`; the selection moves with it.
function BuildRegion.move(self: Region, amount: number, dir: Vector3, target: string): string
	local offset = dir * amount * self.Grid
	if target == "Terrain" then
		local r, corner = voxelRegion(self)
		local cf, size = self:studBox()
		BuildRegion.record("Build: Move terrain", function()
			local copy = workspace.Terrain:CopyRegion(r)
			workspace.Terrain:FillBlock(cf, size, Enum.Material.Air)
			local dest = corner + offset
			workspace.Terrain:PasteRegion(copy, Vector3int16.new(math.floor(dest.X / 4 + 0.5), math.floor(dest.Y / 4 + 0.5), math.floor(dest.Z / 4 + 0.5)), false)
		end)
		self:shift(amount, dir)
		return "Moved the terrain (terrain moves in 4-stud steps)."
	end
	local parts = self:partsInside()
	BuildRegion.record("Build: Move", function()
		for _, part in parts do
			part.CFrame += offset
		end
	end)
	self:shift(amount, dir)
	return `Moved {#parts} part{if #parts == 1 then "" else "s"} {amount} block{if amount == 1 then "" else "s"}.`
end

-- Repeats what's inside `count` times along `dir`, each copy right after the last.
function BuildRegion.stack(self: Region, count: number, dir: Vector3, target: string): string
	local s = self:size()
	local step = math.abs(dir.X) * s.X + math.abs(dir.Y) * s.Y + math.abs(dir.Z) * s.Z
	local g = self.Grid
	if target == "Terrain" then
		local r, corner = voxelRegion(self)
		BuildRegion.record("Build: Stack terrain", function()
			local copy = workspace.Terrain:CopyRegion(r)
			for n = 1, count do
				local dest = corner + dir * step * g * n
				workspace.Terrain:PasteRegion(copy, Vector3int16.new(math.floor(dest.X / 4 + 0.5), math.floor(dest.Y / 4 + 0.5), math.floor(dest.Z / 4 + 0.5)), false)
				Yield.step()
			end
		end)
		return `Stacked the terrain {count} time{if count == 1 then "" else "s"}.`
	end
	local parts = self:partsInside()
	if #parts == 0 then
		return "Nothing to stack: no parts inside the selection."
	end
	if #parts * count > BuildEngine.MAX_PARTS then
		error(`That would make {#parts * count} parts (the limit is {BuildEngine.MAX_PARTS}).`, 0)
	end
	BuildRegion.record("Build: Stack", function()
		local model = Instance.new("Model")
		model.Name = "Stack"
		model.Parent = workspace
		for n = 1, count do
			local offset = dir * step * g * n
			for _, part in parts do
				local copy = part:Clone()
				copy.CFrame += offset
				copy.Parent = model
			end
			Yield.step()
		end
	end)
	return `Stacked {#parts} part{if #parts == 1 then "" else "s"} {count} time{if count == 1 then "" else "s"}.`
end

---------------------------------------------------------------------------
-- Clipboard
---------------------------------------------------------------------------

function BuildRegion.copy(self: Region, includeTerrain: boolean): string
	local cf, size = self:studBox()
	local parts = self:partsInside()
	local clones: { BasePart } = {}
	for _, part in parts do
		local ok, copy = pcall(function()
			return part:Clone()
		end)
		if ok and copy then
			copy.CFrame = cf:ToObjectSpace(part.CFrame)
			table.insert(clones, copy)
		end
	end
	local terrainCopy: TerrainRegion? = nil
	local terrainOffset = Vector3.zero
	if includeTerrain then
		local r, corner = voxelRegion(self)
		terrainCopy = workspace.Terrain:CopyRegion(r)
		terrainOffset = corner - (cf.Position - size / 2)
	end
	if self.Clipboard then
		for _, old in self.Clipboard.Parts do
			old:Destroy()
		end
	end
	self.Clipboard = {
		Parts = clones,
		Size = self:size(),
		Grid = self.Grid,
		Terrain = terrainCopy,
		TerrainOffset = terrainOffset,
		Changed = false,
	}
	return `Copied {#clones} part{if #clones == 1 then "" else "s"}{if includeTerrain then " and the terrain" else ""}. Paste puts it at corner 1 (or use the Paste tool to stamp it with a click).`
end

function BuildRegion.cut(self: Region, target: string): string
	local message = self:copy(target == "Terrain")
	self:clearInside(target)
	return string.gsub(message, "^Copied", "Cut") :: string
end

-- Turns the clipboard a quarter turn (clockwise seen from above) `times` times.
function BuildRegion.rotateClipboard(self: Region, times: number): string
	local clip = self.Clipboard
	if not clip then
		error("The clipboard is empty: Copy something first.", 0)
	end
	times = times % 4
	if times == 0 then
		return "Turned the clipboard a full circle (no change)."
	end
	local turn = CFrame.Angles(0, -times * math.pi / 2, 0)
	for _, part in clip.Parts do
		part.CFrame = turn * part.CFrame
	end
	if times % 2 == 1 then
		clip.Size = Vector3.new(clip.Size.Z, clip.Size.Y, clip.Size.X)
	end
	clip.Changed = true
	return `Turned the clipboard {times * 90}°.` .. (if clip.Terrain then " (Copied terrain can't be turned: only the parts will paste.)" else "")
end

-- Mirrors the clipboard along an axis ("x", "y" or "z").
function BuildRegion.flipClipboard(self: Region, axis: string): string
	local clip = self.Clipboard
	if not clip then
		error("The clipboard is empty: Copy something first.", 0)
	end
	local m = Vector3.new(if axis == "x" then -1 else 1, if axis == "y" then -1 else 1, if axis == "z" then -1 else 1)
	for _, part in clip.Parts do
		local cf = part.CFrame
		local p = cf.Position * m
		local rx, ry, rz = cf.RightVector * m, cf.UpVector * m, cf.LookVector * m
		-- A mirror flips handedness; flipping the part's own X axis back keeps it a real rotation.
		rx = -rx
		part.CFrame = CFrame.fromMatrix(p, rx, ry, -rz)
	end
	clip.Changed = true
	return `Flipped the clipboard along {string.upper(axis)}.` .. (if clip.Terrain then " (Copied terrain can't be flipped: only the parts will paste.)" else "")
end

-- Pastes with the clipboard's min corner at `cell`.
function BuildRegion.paste(self: Region, cell: Vector3): string
	local clip = self.Clipboard
	if not clip then
		error("The clipboard is empty: Copy something first.", 0)
	end
	local g = self.Grid
	local sizeStuds = clip.Size * clip.Grid
	local min = cell * g
	local center = CFrame.new(min + sizeStuds / 2)
	BuildRegion.record("Build: Paste", function()
		if #clip.Parts > 0 then
			local model = Instance.new("Model")
			model.Name = "Paste"
			for index, part in clip.Parts do
				local copy = part:Clone()
				copy.CFrame = center * part.CFrame
				copy.Parent = model
				if index % 200 == 0 then
					Yield.step()
				end
			end
			model.Parent = workspace
		end
		if clip.Terrain and not clip.Changed then
			local dest = min + clip.TerrainOffset
			workspace.Terrain:PasteRegion(clip.Terrain, Vector3int16.new(math.floor(dest.X / 4 + 0.5), math.floor(dest.Y / 4 + 0.5), math.floor(dest.Z / 4 + 0.5)), false)
		end
	end)
	return `Pasted {#clip.Parts} part{if #clip.Parts == 1 then "" else "s"}{if clip.Terrain and not clip.Changed then " and terrain" else ""}.`
end

-- Where a paste at `cell` would land (for the Paste tool's preview).
function BuildRegion.clipboardBox(self: Region, cell: Vector3): (CFrame?, Vector3?)
	local clip = self.Clipboard
	if not clip then
		return nil, nil
	end
	local size = clip.Size * clip.Grid
	return CFrame.new(cell * self.Grid + size / 2), size
end

---------------------------------------------------------------------------
-- Terrain: naturalize
---------------------------------------------------------------------------

-- Gives solid terrain a natural look: grass on top, then a few layers of ground, then rock.
function BuildRegion.naturalize(self: Region, topMaterial: Enum.Material?, depth: number?): string
	local r = region3(self):ExpandToGrid(4)
	local terrain = workspace.Terrain
	local materials, occupancy = terrain:ReadVoxels(r, 4)
	local size = materials.Size
	local top = topMaterial or Enum.Material.Grass
	local soil = math.max(1, depth or 3)
	local changed = 0
	for x = 1, size.X do
		for z = 1, size.Z do
			local below = 0
			for y = size.Y, 1, -1 do
				local material = materials[x][y][z]
				if material == Enum.Material.Air or material == Enum.Material.Water or occupancy[x][y][z] <= 0 then
					below = 0
				else
					local new = if below == 0 then top elseif below <= soil then Enum.Material.Ground else Enum.Material.Rock
					if new ~= material then
						materials[x][y][z] = new
						changed += 1
					end
					below += 1
				end
			end
		end
		Yield.step()
	end
	BuildRegion.record("Build: Naturalize", function()
		terrain:WriteVoxels(r, 4, materials, occupancy)
	end)
	return `Naturalized the terrain ({changed} voxels changed).`
end

function BuildRegion.destroy(self: Region): ()
	if self.Clipboard then
		for _, part in self.Clipboard.Parts do
			part:Destroy()
		end
	end
	self.Folder:Destroy()
	self.Changed:Destroy()
end

return BuildRegion
