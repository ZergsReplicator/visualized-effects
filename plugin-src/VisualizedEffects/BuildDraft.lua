--!strict
--[[
	BuildDraft
	==========
	A shape that has been placed but not built yet. While it's a draft you
	can shape it freely in the 3D view:

	  • drag the shape itself      moves it across the ground
	  • drag a ball handle         resizes that side (the other side stays put)
	  • drag an arrow handle       moves it along that axis (up/down too)
	  • hover it                   it outlines white
	  • click it                   locks it in (Building mode builds it)

	Everything is snapped to the block grid. Hit-testing is done with plain
	ray maths against the handles and the box, so it doesn't depend on which
	adornment happens to be under the mouse.
]]

local CoreGui = game:GetService("CoreGui")

local BuildDraft = {}
BuildDraft.__index = BuildDraft

local AXIS_COLORS = {
	X = Color3.fromRGB(255, 90, 90),
	Y = Color3.fromRGB(110, 220, 110),
	Z = Color3.fromRGB(90, 150, 255),
}
local IDLE_OUTLINE = Color3.fromRGB(120, 190, 255)
local HOVER_OUTLINE = Color3.fromRGB(255, 255, 255)

export type Handle = {
	Id: string, -- "size+X", "move-Y", ...
	Kind: string, -- "size" | "move"
	Axis: Vector3, -- unit, pointing out of the face
	Center: Vector3, -- world position
	Radius: number, -- for picking
}

export type Draft = typeof(setmetatable({} :: {
	Origin: Vector3, -- min cell (world grid)
	Dims: Vector3, -- size in cells, as placed (already turned)
	Grid: number,
	Folder: Folder,
	Handles: { Handle },
	Hover: string?, -- "body" or a handle id
	Drag: { [string]: any }?,
}, BuildDraft))

function BuildDraft.new(origin: Vector3, dims: Vector3, grid: number): Draft
	local folder = Instance.new("Folder")
	folder.Name = "VisualizedEffectsBuildDraft"
	folder.Archivable = false
	folder.Parent = CoreGui
	local self = setmetatable({
		Origin = origin,
		Dims = dims,
		Grid = grid,
		Folder = folder,
		Handles = {},
		Hover = nil,
		Drag = nil,
	}, BuildDraft)
	self:render()
	return self
end

-- The draft's box in studs.
function BuildDraft.box(self: Draft): (Vector3, Vector3)
	local min = self.Origin * self.Grid
	local size = self.Dims * self.Grid
	return min, size
end

function BuildDraft.setGrid(self: Draft, grid: number): ()
	-- Keep the same size and place in studs, re-snapped to the new grid.
	local min, size = self:box()
	self.Grid = grid
	self.Origin = Vector3.new(math.floor(min.X / grid + 0.5), math.floor(min.Y / grid + 0.5), math.floor(min.Z / grid + 0.5))
	self.Dims = Vector3.new(math.max(1, math.round(size.X / grid)), math.max(1, math.round(size.Y / grid)), math.max(1, math.round(size.Z / grid)))
	self:render()
end

-- Resizes to new dims, keeping the bottom middle where it is.
function BuildDraft.setDims(self: Draft, dims: Vector3): ()
	local old = self.Dims
	local shift = Vector3.new((old.X - dims.X) // 2, 0, (old.Z - dims.Z) // 2)
	self.Origin += shift
	self.Dims = dims
	self:render()
end

-- A quarter turn around the middle: width and depth swap.
function BuildDraft.turn(self: Draft): ()
	self:setDims(Vector3.new(self.Dims.Z, self.Dims.Y, self.Dims.X))
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function wireBox(parent: Instance, cf: CFrame, size: Vector3, color: Color3, thickness: number): WireframeHandleAdornment
	local wire = Instance.new("WireframeHandleAdornment")
	wire.Adornee = workspace.Terrain
	wire.Color3 = color
	wire.Thickness = thickness
	wire.AlwaysOnTop = true
	wire.ZIndex = 3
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
	return wire
end

local function axisName(axis: Vector3): string
	return if math.abs(axis.X) > 0.5 then "X" elseif math.abs(axis.Y) > 0.5 then "Y" else "Z"
end

-- How big handles are: the same size on screen however far away the camera is
-- (like Studio's own move/scale handles), so they're always easy to grab.
local function handleRadius(center: Vector3): number
	local camera = workspace.CurrentCamera
	if not camera then
		return 1
	end
	local distance = (camera.CFrame.Position - center).Magnitude
	local fov = math.tan(math.rad(camera.FieldOfView / 2))
	return math.clamp(distance * fov * 0.032, 0.08, 200)
end

-- Axes pointing (nearly) straight at or away from the camera: their handles would sit in
-- front of the shape and swallow clicks meant for it, so they're hidden (Studio does the same).
local FACING = 0.8
local function facingAxes(center: Vector3): string
	local camera = workspace.CurrentCamera
	if not camera then
		return ""
	end
	local view = (center - camera.CFrame.Position)
	if view.Magnitude < 1e-3 then
		return ""
	end
	view = view.Unit
	local hidden = ""
	for _, name in { "X", "Y", "Z" } do
		if math.abs((view :: any)[name]) > FACING then
			hidden ..= name
		end
	end
	return hidden
end

-- Re-draws the handles if the camera has moved enough to change their size noticeably,
-- or to show or hide a handle pair.
function BuildDraft.rescale(self: Draft): ()
	local min, size = self:box()
	local center = min + size / 2
	local r = handleRadius(center)
	local last = (self :: any).Scale or r
	if math.abs(r - last) / last > 0.08 or facingAxes(center) ~= (self :: any).Hidden then
		self:render()
	end
end

function BuildDraft.render(self: Draft): ()
	self.Folder:ClearAllChildren()
	table.clear(self.Handles)
	local min, size = self:box()
	local center = min + size / 2
	local cf = CFrame.new(center)
	local hoverBody = self.Hover == "body" or (self.Drag ~= nil and self.Drag.Id == "body")

	-- Outline: white while hovered (or being dragged), blue otherwise.
	wireBox(self.Folder, cf, size + Vector3.one * 0.06, if hoverBody then HOVER_OUTLINE else IDLE_OUTLINE, if hoverBody then 4 else 2)
	if hoverBody then
		local glow = Instance.new("BoxHandleAdornment")
		glow.Adornee = workspace.Terrain
		glow.CFrame = cf
		glow.Size = size + Vector3.one * 0.08
		glow.Color3 = HOVER_OUTLINE
		glow.Transparency = 0.88
		glow.ZIndex = 1
		glow.Parent = self.Folder
	end

	local r = handleRadius(center)
	;(self :: any).Scale = r
	local hidden = facingAxes(center)
	;(self :: any).Hidden = hidden
	for _, axis in { Vector3.xAxis, -Vector3.xAxis, Vector3.yAxis, -Vector3.yAxis, Vector3.zAxis, -Vector3.zAxis } do
		local name = axisName(axis)
		local dragged = self.Drag and self.Drag.Handle and axisName(self.Drag.Handle.Axis) == name
		if string.find(hidden, name, 1, true) and not dragged then
			continue -- pointing at the camera: hidden until the camera turns a little
		end
		local sign = if axis.X + axis.Y + axis.Z > 0 then "+" else "-"
		local half = math.abs(axis:Dot(size)) / 2
		local color = AXIS_COLORS[name]

		-- Resize: a ball just outside the face.
		local sizeId = `size{sign}{name}`
		local ballCenter = center + axis * (half + r * 1.2)
		local ball = Instance.new("SphereHandleAdornment")
		ball.Adornee = workspace.Terrain
		ball.CFrame = CFrame.new(ballCenter)
		ball.Radius = if self.Hover == sizeId then r * 1.25 else r
		ball.Color3 = if self.Hover == sizeId or (self.Drag and self.Drag.Id == sizeId) then HOVER_OUTLINE else color
		ball.AlwaysOnTop = true
		ball.ZIndex = 4
		ball.Parent = self.Folder
		table.insert(self.Handles, { Id = sizeId, Kind = "size", Axis = axis, Center = ballCenter, Radius = r * 1.5 })

		-- Move: an arrow further out.
		local moveId = `move{sign}{name}`
		local arrowBase = center + axis * (half + r * 3)
		local cone = Instance.new("ConeHandleAdornment")
		cone.Adornee = workspace.Terrain
		cone.CFrame = CFrame.lookAt(arrowBase, arrowBase + axis, if math.abs(axis.Y) > 0.5 then Vector3.xAxis else Vector3.yAxis)
		cone.Height = r * 2.4
		cone.Radius = if self.Hover == moveId then r * 1.2 else r * 0.9
		cone.Color3 = if self.Hover == moveId or (self.Drag and self.Drag.Id == moveId) then HOVER_OUTLINE else color
		cone.AlwaysOnTop = true
		cone.ZIndex = 4
		cone.Parent = self.Folder
		table.insert(self.Handles, { Id = moveId, Kind = "move", Axis = axis, Center = arrowBase + axis * r * 1.2, Radius = r * 1.6 })
	end

	-- Size tag above it, in studs.
	local gui = Instance.new("BillboardGui")
	gui.Adornee = workspace.Terrain
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromOffset(260, 22)
	gui.StudsOffsetWorldSpace = center + Vector3.new(0, size.Y / 2 + r * 5, 0)
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.fromOffset(0, 20)
	label.BackgroundColor3 = Color3.fromRGB(28, 32, 40)
	label.BackgroundTransparency = 0.15
	label.BorderSizePixel = 0
	label.FontFace = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
	label.TextSize = 13
	label.TextColor3 = Color3.new(1, 1, 1)
	local function fmt(n: number): string
		return string.format("%g", math.round(n * 100) / 100)
	end
	label.Text = `{fmt(size.X)} × {fmt(size.Y)} × {fmt(size.Z)} studs  ·  click it to lock in`
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 7)
	padding.PaddingRight = UDim.new(0, 7)
	padding.Parent = label
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = label
	label.Parent = gui
	gui.Parent = self.Folder
end

---------------------------------------------------------------------------
-- Picking
---------------------------------------------------------------------------

-- Distance along the ray to a sphere, or nil.
local function raySphere(origin: Vector3, dir: Vector3, center: Vector3, radius: number): number?
	local oc = origin - center
	local b = oc:Dot(dir)
	local c = oc:Dot(oc) - radius * radius
	local h = b * b - c
	if h < 0 then
		return nil
	end
	local t = -b - math.sqrt(h)
	return if t > 0 then t else nil
end

-- Distance along the ray to an axis-aligned box, or nil.
local function rayBox(origin: Vector3, dir: Vector3, min: Vector3, max: Vector3): number?
	local tmin, tmax = -math.huge, math.huge
	for _, axis in { "X", "Y", "Z" } do
		local o, d = (origin :: any)[axis], (dir :: any)[axis]
		local lo, hi = (min :: any)[axis], (max :: any)[axis]
		if math.abs(d) < 1e-9 then
			if o < lo or o > hi then
				return nil
			end
		else
			local t1, t2 = (lo - o) / d, (hi - o) / d
			if t1 > t2 then
				t1, t2 = t2, t1
			end
			tmin, tmax = math.max(tmin, t1), math.min(tmax, t2)
			if tmin > tmax then
				return nil
			end
		end
	end
	if tmax < 0 then
		return nil
	end
	return math.max(tmin, 0)
end

-- What the mouse ray points at: a handle id, "body", or nil. Handles win over the body.
function BuildDraft.pick(self: Draft, origin: Vector3, dir: Vector3): string?
	local best: string? = nil
	local bestT = math.huge
	for _, handle in self.Handles do
		local t = raySphere(origin, dir, handle.Center, handle.Radius)
		if t and t < bestT then
			best, bestT = handle.Id, t
		end
	end
	if best then
		return best
	end
	local min, size = self:box()
	if rayBox(origin, dir, min, min + size) then
		return "body"
	end
	return nil
end

function BuildDraft.setHover(self: Draft, hover: string?): ()
	if hover ~= self.Hover then
		self.Hover = hover
		self:render()
	end
end

---------------------------------------------------------------------------
-- Dragging
---------------------------------------------------------------------------

-- How far along `axis` (through `point`) the mouse ray comes closest, in studs.
local function alongAxis(origin: Vector3, dir: Vector3, point: Vector3, axis: Vector3): number?
	local w = origin - point
	local a = axis:Dot(dir)
	local denom = 1 - a * a
	if denom < 1e-4 then
		return nil -- looking straight down the axis
	end
	return (axis:Dot(w) - a * dir:Dot(w)) / denom
end

-- Where the ray meets the horizontal plane at height y.
local function onPlane(origin: Vector3, dir: Vector3, y: number): Vector3?
	if math.abs(dir.Y) < 1e-4 then
		return nil
	end
	local t = (y - origin.Y) / dir.Y
	if t < 0 then
		return nil
	end
	return origin + dir * t
end

function BuildDraft.beginDrag(self: Draft, id: string, origin: Vector3, dir: Vector3): ()
	local drag: { [string]: any } = { Id = id, Origin = self.Origin, Dims = self.Dims }
	if id == "body" then
		local min, size = self:box()
		local y = min.Y + size.Y / 2
		drag.PlaneY = y
		drag.Start = onPlane(origin, dir, y)
	else
		for _, handle in self.Handles do
			if handle.Id == id then
				drag.Handle = handle
				drag.Start = alongAxis(origin, dir, handle.Center, handle.Axis)
			end
		end
	end
	self.Drag = drag
	self:render()
end

-- Follows the mouse. Returns true if the draft's size or place changed.
function BuildDraft.drag(self: Draft, origin: Vector3, dir: Vector3): boolean
	local drag = self.Drag
	if not drag or drag.Start == nil then
		return false
	end
	local g = self.Grid
	local newOrigin, newDims = drag.Origin, drag.Dims
	if drag.Id == "body" then
		local point = onPlane(origin, dir, drag.PlaneY)
		if not point then
			return false
		end
		local delta = point - drag.Start
		newOrigin = drag.Origin + Vector3.new(math.round(delta.X / g), 0, math.round(delta.Z / g))
	else
		local handle = drag.Handle :: Handle
		local s = alongAxis(origin, dir, handle.Center, handle.Axis)
		if not s then
			return false
		end
		local steps = math.round((s - drag.Start) / g)
		local axis = handle.Axis
		local unsigned = Vector3.new(math.abs(axis.X), math.abs(axis.Y), math.abs(axis.Z))
		local outward = axis.X + axis.Y + axis.Z > 0
		if handle.Kind == "move" then
			newOrigin = drag.Origin + axis * steps
		else
			-- Resize: grow (or shrink) this side only, never below one block.
			local length = drag.Dims:Dot(unsigned)
			local newLength = math.max(1, length + steps)
			local grown = newLength - length
			newDims = drag.Dims + unsigned * grown
			if not outward then
				newOrigin = drag.Origin - unsigned * grown
			end
		end
	end
	if newOrigin ~= self.Origin or newDims ~= self.Dims then
		self.Origin, self.Dims = newOrigin, newDims
		self:render()
		return true
	end
	return false
end

function BuildDraft.endDrag(self: Draft): ()
	self.Drag = nil
	self:render()
end

function BuildDraft.destroy(self: Draft): ()
	self.Folder:Destroy()
end

return BuildDraft
