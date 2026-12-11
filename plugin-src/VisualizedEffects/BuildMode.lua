--!strict
--[[
	BuildMode
	=========
	The Building window, laid out like Studio's Explorer and Properties
	(the same look as the Effects window):

	    ┌──────────────────────────────────────┐
	    │ [Select] [Brush] [Paste]  Undo Redo  │  3D tools
	    │ > /sphere granite 24                 │  command bar (type /help)
	    │ EXPLORER                             │
	    │  ▼ Shapes                            │  every shape, by category,
	    │     ▼ Basic   ◼ Block  ● Sphere ...  │  with tiny 3D icons
	    │  ▶ Region Tools   ▶ Transform        │  actions: ▶ (or double-click) runs
	    │  ▶ Selection                         │
	    │ PROPERTIES                           │
	    │  ▼ Shape      Radius    | 12         │  settings of what's selected
	    │  ▼ Material   Main Mat. | Granite ▼  │  above, Studio-style
	    │  ▼ Gradient   ...                    │
	    │ messages              [Cancel][Place]│
	    └──────────────────────────────────────┘

	  Brush tool (on when the window opens): click to place the shape, drag it
	    or its handles to move and resize it, click it to lock it in.
	  Select tool: left-click = corner 1, right-click = corner 2.
	  Paste tool:  click to stamp the clipboard. R turns things.
]]

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local CoreGui = game:GetService("CoreGui")
local Selection = game:GetService("Selection")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Tooltip = require(script.Parent.Tooltip)
local Sounds = require(script.Parent.Sounds)
local ToolOwner = require(script.Parent.ToolOwner)
local BuildPattern = require(script.Parent.BuildPattern)
local BuildShapes = require(script.Parent.BuildShapes)
local BuildEngine = require(script.Parent.BuildEngine)
local BuildRegion = require(script.Parent.BuildRegion)
local BuildCommands = require(script.Parent.BuildCommands)
local BuildExpr = require(script.Parent.BuildExpr)
local BuildDraft = require(script.Parent.BuildDraft)
local BuildGradient = require(script.Parent.BuildGradient)
local BuildPanels = require(script.Parent.BuildPanels)

local C = Theme.Color

local TOOLBAR_HEIGHT = 34
local COMMAND_HEIGHT = 32
local HEADER_HEIGHT = 22
local FOOTER_HEIGHT = 46
local HOVER_COLOR = Color3.fromRGB(255, 230, 120)
local ERASE_COLOR = Color3.fromRGB(255, 90, 90)
local PAINT_COLOR = Color3.fromRGB(200, 140, 255)
local BRUSH_PREVIEW_LIMIT = 900

local SETTING = "VisualizedEffectsBuild_"

local DIRECTIONS = { "Forward", "Back", "Left", "Right", "Up", "Down", "North", "South", "East", "West", "All sides" }
local TURNS = { "0°", "90°", "180°", "270°" }

export type BuildMode = {
	Widget: DockWidgetPluginGui,
	destroy: (self: BuildMode) -> (),
}

local BuildMode = {}

function BuildMode.new(plugin: Plugin, toolbarButton: PluginToolbarButton, openHelp: (() -> ())?): BuildMode
	local widget = plugin:CreateDockWidgetPluginGui(
		"VisualizedEffectsBuilding",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 340, 680, 280, 420)
	)
	widget.Name = "VisualizedEffectsBuilding"
	widget.Title = "Building"
	widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local connections: { RBXScriptConnection } = {}
	local function connect(signal: RBXScriptSignal, fn: (...any) -> ())
		table.insert(connections, signal:Connect(fn))
	end

	---------------------------------------------------------------------------
	-- State (remembered between Studio sessions where it makes sense)
	---------------------------------------------------------------------------

	local function setting(name: string, default: any): any
		local value = plugin:GetSetting(SETTING .. name)
		if value == nil then
			return default
		end
		return value
	end
	local function save(name: string, value: any): ()
		plugin:SetSetting(SETTING .. name, value)
	end

	local state = {
		Tool = "None", -- None | Select | Brush | Paste
		BrushMode = "Place", -- Place | Erase | Paint
		Target = setting("Target", "Parts") :: string, -- Parts | Terrain
		Smooth = setting("Smooth", false) :: boolean,
		Grid = setting("Grid", 4) :: number,
		Suggest = setting("Suggest", true) :: boolean,
		Shape = (BuildShapes.find(setting("Shape", "sphere")) or BuildShapes.List[1]) :: BuildShapes.Shape,
		Params = {} :: { [string]: { [string]: number } }, -- per shape id
		Hollow = false,
		Thickness = 1,
		Placement = "Point", -- Point (at corner 1) | Fit (fill the selection)
		Anchor = "Bottom", -- Bottom | Centre
		Turn = 0,
		Formula = setting("Formula", "x^2 + z^2 < (1 - y) / 2") :: string,
		DirWord = "forward",
		Amount = 1,
		ReplaceFrom = "any",
		OverlayDepth = 1,
		Selected = "", -- explorer id: "shape:<id>" or "action:<id>"
	}

	local patterns: { [number]: BuildPattern.Pattern } = {
		[1] = BuildPattern.parse(setting("Pattern1", "Granite")) or BuildPattern.single(Enum.Material.Granite),
		[2] = BuildPattern.parse(setting("Pattern2", "LeafyGrass")) or BuildPattern.single(Enum.Material.LeafyGrass),
	}

	-- Restore the saved block style and gradient (see saveStyle).
	pcall(function()
		local saved = setting("Style", nil)
		if type(saved) ~= "table" then
			return
		end
		local style = BuildEngine.Style
		style.Separate = saved.Separate == true
		style.Shading = tonumber(saved.Shading) or style.Shading
		local sg = saved.Gradient
		if type(sg) == "table" then
			local g = style.Gradient
			g.Enabled = sg.Enabled == true
			if type(sg.Stops) == "table" and #sg.Stops >= 2 then
				local points = {}
				for _, stop in sg.Stops do
					table.insert(points, ColorSequenceKeypoint.new(stop[1], Color3.fromHex(stop[2])))
				end
				g.Colors = ColorSequence.new(points)
			end
			g.Apply = sg.Apply or g.Apply
			g.Mode = sg.Mode or g.Mode
			g.Yaw = tonumber(sg.Yaw) or g.Yaw
			g.Pitch = tonumber(sg.Pitch) or g.Pitch
			g.Steps = tonumber(sg.Steps) or g.Steps
			g.Jitter = tonumber(sg.Jitter) or g.Jitter
			g.Reverse = sg.Reverse == true
			g.Scale = tonumber(sg.Scale) or g.Scale
		end
	end)

	-- The gradient and block style are remembered between Studio sessions.
	local function saveStyle(): ()
		local g = BuildEngine.Style.Gradient
		local stops = {}
		for _, point in g.Colors.Keypoints do
			table.insert(stops, { point.Time, point.Value:ToHex() })
		end
		save("Style", {
			Separate = BuildEngine.Style.Separate,
			Shading = BuildEngine.Style.Shading,
			Gradient = {
				Enabled = g.Enabled, Stops = stops, Apply = g.Apply, Mode = g.Mode, Yaw = g.Yaw, Pitch = g.Pitch,
				Steps = g.Steps, Jitter = g.Jitter, Reverse = g.Reverse, Scale = g.Scale,
			},
		})
	end

	local region = BuildRegion.new()
	region.Grid = state.Grid
	local preview = BuildEngine.newPreview("VisualizedEffectsBuildPreview")
	local hover = BuildEngine.newPreview("VisualizedEffectsBuildHover")

	-- A shape's settings as typed: lengths in studs, counts as plain numbers.
	local function paramsOf(shape: BuildShapes.Shape): { [string]: number }
		local p = state.Params[shape.Id]
		if not p then
			p = BuildShapes.defaultStuds(shape, state.Grid)
			state.Params[shape.Id] = p
		end
		return p
	end

	-- The same settings worked out in blocks for the current block size.
	local function cellsOf(shape: BuildShapes.Shape, studs: { [string]: number }?): { [string]: number }
		return BuildShapes.toCells(shape, studs or paramsOf(shape), state.Grid)
	end

	local draft: any = nil -- the placed-but-not-built shape (BuildDraft), if any

	---------------------------------------------------------------------------
	-- Window skeleton
	---------------------------------------------------------------------------

	local root = Ui.new("Frame", { Name = "Root", Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = widget })
	Theme.bind(root, "BackgroundColor3", C.MainBackground)
	local layer = Ui.new("Frame", { Name = "Layer", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 50, Parent = widget })
	local tooltip = Tooltip.new(widget, layer)

	local refreshers: { () -> boolean? } = {}
	-- Every refresher runs on refreshAll; one that returns false (its UI is gone) is dropped.
	local function refreshAll(): ()
		for index = #refreshers, 1, -1 do
			if refreshers[index]() == false then
				table.remove(refreshers, index)
			end
		end
	end

	local function help(target: GuiObject, text: string): ()
		tooltip:attach(target, function()
			return text
		end)
	end

	-- Toolbar.
	local toolbarFrame = Ui.new("Frame", {
		Name = "Toolbar",
		Size = UDim2.new(1, 0, 0, TOOLBAR_HEIGHT),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
	})
	Theme.bind(toolbarFrame, "BackgroundColor3", C.MainBackground)

	-- Command bar.
	local commandFrame = Ui.new("Frame", {
		Name = "CommandBar",
		Position = UDim2.fromOffset(0, TOOLBAR_HEIGHT),
		Size = UDim2.new(1, 0, 0, COMMAND_HEIGHT),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 5) }),
	})
	Theme.bind(commandFrame, "BackgroundColor3", C.MainBackground)
	local commandBox = Ui.new("TextBox", {
		Name = "Command",
		Text = "",
		PlaceholderText = "Type a command:  /sphere granite 24   /help",
		ClearTextOnFocus = false,
		FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json"),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Parent = commandFrame,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	}) :: TextBox
	Theme.bind(commandBox, "BackgroundColor3", C.InputFieldBackground)
	Theme.bind(commandBox, "TextColor3", C.MainText)
	Theme.bind(commandBox, "PlaceholderColor3", C.DimmedText)
	local commandStroke = Ui.new("UIStroke", { Thickness = 1, Parent = commandBox })
	Theme.bind(commandStroke, "Color", C.Border)

	local suggestFrame = Ui.new("Frame", {
		Name = "Suggestions",
		Visible = false,
		Position = UDim2.fromOffset(8, TOOLBAR_HEIGHT + COMMAND_HEIGHT - 2),
		Size = UDim2.new(1, -16, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BorderSizePixel = 0,
		ZIndex = 60,
		Parent = layer,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
		Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }),
	})
	Theme.bind(suggestFrame, "BackgroundColor3", C.Tooltip)
	local suggestStroke = Ui.new("UIStroke", { Thickness = 1, Parent = suggestFrame })
	Theme.bind(suggestStroke, "Color", C.Border)

	-- EXPLORER and PROPERTIES, like Studio's.
	local explorerHeader = Ui.header("EXPLORER")
	explorerHeader.Parent = root
	local explorerArea = Ui.new("Frame", { Name = "ExplorerArea", BackgroundTransparency = 1, Parent = root })
	local propertiesHeader = Ui.header("PROPERTIES")
	propertiesHeader.Parent = root
	local propertiesArea = Ui.new("Frame", { Name = "PropertiesArea", BackgroundTransparency = 1, Parent = root })

	-- Footer: messages, Cancel, and the main button (Place / Lock in / the selected tool).
	local footer = Ui.new("Frame", {
		Name = "Footer",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, FOOTER_HEIGHT),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	})
	Theme.bind(footer, "BackgroundColor3", C.Titlebar)
	Ui.line({ Size = UDim2.new(1, 16, 0, 1), Position = UDim2.fromOffset(-8, 0), Parent = footer })
	local status = Ui.label({
		Name = "Status",
		TextSize = 12,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
		Size = UDim2.new(1, -150, 1, 0),
		Parent = footer,
	})
	Theme.bind(status, "TextColor3", C.DimmedText)
	local footerButtons = Ui.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(146, 26),
		Parent = footer,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	-- Explorer gets ~40% of the space between the command bar and the footer.
	local function layout(): ()
		local height = root.AbsoluteSize.Y
		local top = TOOLBAR_HEIGHT + COMMAND_HEIGHT
		local available = math.max(height - top - HEADER_HEIGHT * 2 - FOOTER_HEIGHT, 120)
		local explorerHeight = math.clamp(math.floor(available * 0.4), 90, available - 80)
		explorerHeader.Position = UDim2.fromOffset(0, top)
		explorerArea.Position = UDim2.fromOffset(0, top + HEADER_HEIGHT)
		explorerArea.Size = UDim2.new(1, 0, 0, explorerHeight)
		local propertiesTop = top + HEADER_HEIGHT + explorerHeight
		propertiesHeader.Position = UDim2.fromOffset(0, propertiesTop)
		propertiesArea.Position = UDim2.fromOffset(0, propertiesTop + HEADER_HEIGHT)
		propertiesArea.Size = UDim2.new(1, 0, 1, -(propertiesTop + HEADER_HEIGHT + FOOTER_HEIGHT))
	end
	connect(root:GetPropertyChangedSignal("AbsoluteSize"), layout)
	layout()

	local messageToken = 0
	local function flash(text: string, isError: boolean?): ()
		messageToken += 1
		status.Text = text
		Theme.bind(status, "TextColor3", if isError then C.ErrorText else C.MainText)
		local token = messageToken
		task.delay(10, function()
			if token == messageToken then
				Theme.bind(status, "TextColor3", C.DimmedText)
			end
		end)
	end

	-- Runs an action, showing its message (or what went wrong) in the footer.
	local function run(action: () -> string?): ()
		local ok, result = pcall(action)
		if ok then
			if result then
				flash(result)
			end
		else
			flash(tostring(result), true)
		end
		refreshAll()
	end

	---------------------------------------------------------------------------
	-- Directions, cells under the mouse, camera
	---------------------------------------------------------------------------

	-- Snaps a vector to its strongest axis.
	local function snapAxis(v: Vector3, allowY: boolean): Vector3
		local ax, ay, az = math.abs(v.X), math.abs(v.Y), math.abs(v.Z)
		if allowY and ay >= ax and ay >= az then
			return Vector3.new(0, math.sign(v.Y), 0)
		end
		if ax >= az then
			return Vector3.new(math.sign(v.X), 0, 0)
		end
		return Vector3.new(0, 0, math.sign(v.Z))
	end

	local function direction(word: string?): Vector3?
		local camera = workspace.CurrentCamera
		local look = if camera then camera.CFrame.LookVector else Vector3.new(0, 0, -1)
		local right = if camera then camera.CFrame.RightVector else Vector3.xAxis
		local w = string.lower(word or "forward")
		if w == "forward" or w == "f" or w == "me" or w == "ahead" then
			return snapAxis(look, true)
		elseif w == "back" or w == "b" or w == "backward" or w == "backwards" then
			return -snapAxis(look, true)
		elseif w == "left" or w == "l" then
			return -snapAxis(right, false)
		elseif w == "right" or w == "r" then
			return snapAxis(right, false)
		elseif w == "up" or w == "u" or w == "+y" or w == "y" then
			return Vector3.yAxis
		elseif w == "down" or w == "d" or w == "-y" then
			return -Vector3.yAxis
		elseif w == "north" or w == "n" or w == "-z" then
			return Vector3.new(0, 0, -1)
		elseif w == "south" or w == "s" or w == "+z" or w == "z" then
			return Vector3.zAxis
		elseif w == "east" or w == "e" or w == "+x" or w == "x" then
			return Vector3.xAxis
		elseif w == "west" or w == "w" or w == "-x" then
			return Vector3.new(-1, 0, 0)
		end
		return nil
	end

	-- The chosen direction for Move/Stack/Expand... (nil = all sides).
	local function dirVector(): Vector3?
		if state.DirWord == "all sides" then
			return nil
		end
		return direction(state.DirWord)
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude

	local function castFrom(origin: Vector3, dir: Vector3): RaycastResult?
		local camera = workspace.CurrentCamera
		rayParams.FilterDescendantsInstances = if camera then { camera } else {}
		return workspace:Raycast(origin, dir.Unit * 4000, rayParams)
	end

	-- A cell along a ray: the one just behind the surface hit (inward) or just in front of it.
	local function cellFromRay(origin: Vector3, dir: Vector3, outward: boolean): (Vector3, RaycastResult?)
		local hit = castFrom(origin, dir)
		if hit then
			local nudge = hit.Normal * math.min(0.01, region.Grid * 0.01)
			return region:cellAt(hit.Position + (if outward then nudge else -nudge)), hit
		end
		-- Nothing hit: use the ground plane (y = 0), or a point straight ahead.
		local unit = dir.Unit
		if unit.Y < -0.01 then
			local t = -origin.Y / unit.Y
			if t > 0 and t < 4000 then
				return region:cellAt(origin + unit * t + Vector3.new(0, if outward then 0.01 else -0.01, 0)), nil
			end
		end
		return region:cellAt(origin + unit * 60), nil
	end

	local function cameraCell(): Vector3
		local camera = workspace.CurrentCamera
		if not camera then
			return Vector3.zero
		end
		return (cellFromRay(camera.CFrame.Position, camera.CFrame.LookVector, false))
	end

	---------------------------------------------------------------------------
	-- Plans: working a shape out, with a small cache so previews stay quick
	---------------------------------------------------------------------------

	local cachedKey = ""
	local cachedPlan: BuildEngine.Plan? = nil

	local function compileFormula(text: string?): ((number, number, number, number, number, number) -> boolean)?
		local fn, problem = BuildExpr.compile(text or state.Formula)
		if not fn then
			error(problem, 0)
		end
		return fn
	end

	local function planFor(shape: BuildShapes.Shape, params: { [string]: number }, dims: Vector3, options: { [string]: any }?): BuildEngine.Plan
		local opts = options or {}
		local hollow = if opts.Hollow ~= nil then opts.Hollow else state.Hollow
		local smooth = if opts.Smooth ~= nil then opts.Smooth else state.Smooth
		local formulaText = opts.FormulaText or state.Formula
		local parts = { shape.Id, dims.X, dims.Y, dims.Z, tostring(hollow), state.Thickness, tostring(smooth), state.Grid, if shape.Expression then formulaText else "" }
		for _, param in shape.Params do
			table.insert(parts, params[param.Key])
		end
		local key = table.concat(parts :: { any }, "|")
		if key == cachedKey and cachedPlan then
			return cachedPlan
		end
		local plan = BuildEngine.plan(shape, params, dims.X, dims.Y, dims.Z, {
			Hollow = hollow,
			Thickness = state.Thickness,
			Smooth = smooth,
			Grid = state.Grid,
			Formula = if shape.Expression then compileFormula(formulaText) else nil,
		})
		cachedKey, cachedPlan = key, plan
		return plan
	end

	-- The shape's size in cells (before turning).
	local function shapeDims(shape: BuildShapes.Shape, params: { [string]: number }, fit: boolean): Vector3
		if fit then
			local s = region:size()
			if state.Turn % 2 == 1 then
				return Vector3.new(s.Z, s.Y, s.X)
			end
			return s
		end
		local sx, sy, sz = shape.Size(params)
		return Vector3.new(math.max(1, math.round(sx)), math.max(1, math.round(sy)), math.max(1, math.round(sz)))
	end

	-- Where the shape's min corner goes so it sits on (or is centred on) `cell`.
	local function originAround(plan: BuildEngine.Plan, cell: Vector3, turn: number): Vector3
		local sx, sy, sz = BuildEngine.turnedSize(plan, turn)
		local y = if state.Anchor == "Centre" then cell.Y - sy // 2 else cell.Y
		return Vector3.new(cell.X - sx // 2, y, cell.Z - sz // 2)
	end

	local function currentPatterns(primary: BuildPattern.Pattern?): { [number]: BuildPattern.Pattern }
		return { [1] = primary or patterns[1], [2] = patterns[2] }
	end

	local function allAir(pattern: BuildPattern.Pattern): boolean
		for _, entry in pattern.Entries do
			if not entry.Air then
				return false
			end
		end
		return true
	end

	-- Is world cell `w` one of the plan's filled cells at this placement? (for Erase / Paint)
	local function planHasCell(plan: BuildEngine.Plan, placement: BuildEngine.Placement, w: Vector3): boolean
		local t = w - placement.Origin
		local sx, sy, sz = BuildEngine.turnedSize(plan, placement.Turn)
		if t.X < 0 or t.Y < 0 or t.Z < 0 or t.X >= sx or t.Y >= sy or t.Z >= sz then
			return false
		end
		local grid = plan.Grid
		if not grid then
			return true -- smooth plans: the whole box counts
		end
		local i, j, k = t.X, t.Y, t.Z
		local turn = placement.Turn
		if turn == 1 then
			i, k = t.Z, plan.SZ - 1 - t.X
		elseif turn == 2 then
			i, k = plan.SX - 1 - t.X, plan.SZ - 1 - t.Z
		elseif turn == 3 then
			i, k = plan.SX - 1 - t.Z, t.X
		end
		return grid:get(i, j, k) ~= 0
	end

	-- Parts whose centre falls in the plan's filled cells.
	local function partsInPlan(plan: BuildEngine.Plan, placement: BuildEngine.Placement): { BasePart }
		local cf, size = BuildEngine.bounds(plan, placement)
		local params = OverlapParams.new()
		params.RespectCanCollide = false
		local result: { BasePart } = {}
		local camera = workspace.CurrentCamera
		for _, part in workspace:GetPartBoundsInBox(cf, size - Vector3.one * 0.02, params) do
			if part.Locked or part:IsA("Terrain") or (camera and part:IsDescendantOf(camera)) then
				continue
			end
			if planHasCell(plan, placement, region:cellAt(part.Position)) then
				table.insert(result, part)
			end
		end
		return result
	end

	local function erasePlan(plan: BuildEngine.Plan, placement: BuildEngine.Placement): string
		if state.Target == "Terrain" then
			local air = BuildPattern.single(Enum.Material.Air)
			BuildRegion.record(`Build: Erase {plan.Name}`, function()
				BuildEngine.build(plan, placement, { [1] = air, [2] = air }, "Terrain")
			end)
			return `Carved a {plan.Name} out of the terrain.`
		end
		local parts = partsInPlan(plan, placement)
		BuildRegion.record(`Build: Erase {plan.Name}`, function()
			for _, part in parts do
				part:Destroy()
			end
		end)
		return `Erased {#parts} part{if #parts == 1 then "" else "s"}.`
	end

	local function paintPlan(plan: BuildEngine.Plan, placement: BuildEngine.Placement): string
		local pattern = patterns[1]
		if state.Target == "Terrain" then
			local cf, size = BuildEngine.bounds(plan, placement)
			local r = Region3.new(cf.Position - size / 2, cf.Position + size / 2):ExpandToGrid(4)
			local material = BuildPattern.terrainMaterial(pattern.Entries[1])
			BuildRegion.record("Build: Paint terrain", function()
				for _, name in { "Grass", "Rock", "Ground", "Sand", "Mud", "Slate", "Concrete", "Snow", "Ice", "Glacier", "Basalt", "Sandstone", "LeafyGrass", "Limestone", "Pavement", "Asphalt", "Brick", "Cobblestone", "CrackedLava", "Salt", "WoodPlanks" } do
					local from = (Enum.Material :: any)[name]
					if from ~= material then
						workspace.Terrain:ReplaceMaterial(r, 4, from, material)
					end
				end
			end)
			return `Painted the terrain {material.Name}.`
		end
		local parts = partsInPlan(plan, placement)
		BuildRegion.record("Build: Paint", function()
			for _, part in parts do
				local cell = region:cellAt(part.Position)
				local entry = pattern.Entries[BuildPattern.pick(pattern, cell.X, cell.Y, cell.Z, 1)]
				if not entry.Air then
					part.Material = entry.Material
					part.MaterialVariant = entry.Variant
					part.Color = BuildPattern.colorOf(entry)
				end
			end
		end)
		return `Painted {#parts} part{if #parts == 1 then "" else "s"}.`
	end

	-- Builds (or carves, with air) a shape right away. options: Fit, Hollow, Smooth, Pattern, FormulaText, At (cell), Mode.
	local function placeShape(shape: BuildShapes.Shape, studs: { [string]: number }, options: { [string]: any }): string
		local params = cellsOf(shape, studs)
		local fit = if options.Fit ~= nil then options.Fit else (state.Placement == "Fit" and options.At == nil)
		if fit and not region:hasRegion() then
			error("To fit a shape, pick two corners first (Select tool: left-click and right-click).", 0)
		end
		local dims = shapeDims(shape, params, fit)
		local plan = planFor(shape, params, dims, options)
		local origin: Vector3
		if fit then
			origin = (region:bounds())
		else
			local at = options.At or (if options.AtCamera then cameraCell() else region.Pos1 or cameraCell())
			origin = originAround(plan, at, state.Turn)
		end
		local placement = BuildEngine.placement(origin, state.Turn, state.Grid)
		local mode = options.Mode or "Place"
		local primary = options.Pattern or patterns[1]
		if mode == "Erase" or allAir(primary) then
			return erasePlan(plan, placement)
		elseif mode == "Paint" then
			return paintPlan(plan, placement)
		end
		local count = 0
		BuildRegion.record(`Build: {shape.Name}`, function()
			local _, made = BuildEngine.build(plan, placement, currentPatterns(primary), state.Target, { Name = shape.Name })
			count = made
		end)
		if state.Target == "Terrain" then
			return `Built a terrain {shape.Name} ({count} fill{if count == 1 then "" else "s"}).`
		end
		local style = if plan.Smooth then "smooth " elseif state.Smooth and not shape.Smooth then "(no smooth version: blocks) " else ""
		return `Built a {style}{shape.Name}: {count} part{if count == 1 then "" else "s"}. Ctrl+Z undoes it.`
	end

	---------------------------------------------------------------------------
	-- The draft: placed, shaped, then locked in
	---------------------------------------------------------------------------

	local previewToken = 0

	-- The draft's plan: the current shape stretched to the draft's box.
	local function draftPlan(): (BuildEngine.Plan, BuildEngine.Placement)
		local shape = state.Shape
		local dims = draft.Dims
		local unturned = if state.Turn % 2 == 1 then Vector3.new(dims.Z, dims.Y, dims.X) else dims
		local plan = planFor(shape, cellsOf(shape), unturned)
		return plan, BuildEngine.placement(draft.Origin, state.Turn, state.Grid)
	end

	-- Shows the draft as a see-through copy of what will be built.
	local function refreshPreview(): ()
		previewToken += 1
		local token = previewToken
		task.defer(function()
			if token ~= previewToken then
				return
			end
			if not widget.Enabled or not draft then
				preview:clear()
				return
			end
			local ok, problem = pcall(function()
				local plan, placement = draftPlan()
				if token == previewToken then
					preview:show(plan, placement, currentPatterns(), Color3.fromRGB(120, 190, 255))
				end
			end)
			if not ok then
				preview:clear()
				flash(tostring(problem), true)
			end
		end)
	end
	table.insert(refreshers, function()
		refreshPreview()
		return nil
	end)

	-- The shape's box in placed (turned) blocks, from its settings.
	local function placedDims(): Vector3
		local shape = state.Shape
		local dims = shapeDims(shape, cellsOf(shape), false)
		return if state.Turn % 2 == 1 then Vector3.new(dims.Z, dims.Y, dims.X) else dims
	end

	-- Where a box of `dims` goes so it sits on (or is centred on) `cell`.
	local function originFor(dims: Vector3, cell: Vector3): Vector3
		local y = if state.Anchor == "Centre" then cell.Y - dims.Y // 2 else cell.Y
		return Vector3.new(cell.X - dims.X // 2, y, cell.Z - dims.Z // 2)
	end

	local function cancelDraft(): ()
		if draft then
			draft:destroy()
			draft = nil
		end
		preview:clear()
	end

	-- Places a new draft (replacing any old one).
	local function startDraft(origin: Vector3, dims: Vector3): ()
		cancelDraft()
		draft = BuildDraft.new(origin, dims, state.Grid)
		refreshPreview()
	end

	-- Settings that change the shape's size reset the draft's box to match them.
	local function syncDraftSize(): ()
		if draft then
			draft:setDims(placedDims())
			refreshPreview()
		end
	end

	local function turnShape(): ()
		state.Turn = (state.Turn + 1) % 4
		if draft then
			draft:turn()
			refreshPreview()
		end
	end

	-- The lock-in effect: the new build glows white, then fades away in about a second.
	local function glow(model: Instance?, plan: BuildEngine.Plan, placement: BuildEngine.Placement): ()
		local tweenInfo = TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		if model then
			local highlight = Instance.new("Highlight")
			highlight.Name = "VisualizedEffectsBuildGlow"
			highlight.Archivable = false
			highlight.Adornee = model
			highlight.FillColor = Color3.new(1, 1, 1)
			highlight.OutlineColor = Color3.new(1, 1, 1)
			highlight.FillTransparency = 0
			highlight.OutlineTransparency = 0
			highlight.DepthMode = Enum.HighlightDepthMode.Occluded
			highlight.Parent = CoreGui
			local tween = TweenService:Create(highlight, tweenInfo, { FillTransparency = 1, OutlineTransparency = 1 })
			tween.Completed:Connect(function()
				highlight:Destroy()
			end)
			task.delay(0.15, function()
				tween:Play()
			end)
			return
		end
		-- Terrain has nothing to highlight: flash white boxes over it instead.
		local flashPreview = BuildEngine.newPreview("VisualizedEffectsBuildGlow")
		local white = BuildPattern.parse("#ffffff") :: BuildPattern.Pattern
		flashPreview:show(plan, placement, { [1] = white, [2] = white }, Color3.new(1, 1, 1), true)
		for _, adorn in flashPreview.Folder:GetChildren() do
			if adorn:IsA("HandleAdornment") then
				adorn.Transparency = 0.1
				TweenService:Create(adorn, tweenInfo, { Transparency = 1 }):Play()
			end
		end
		task.delay(1.1, function()
			flashPreview:destroy()
		end)
	end

	-- Builds the draft for real.
	local function lockIn(): string
		if not draft then
			return "Nothing to lock in: click in the 3D view to place a shape first."
		end
		local shape = state.Shape
		local plan, placement = draftPlan()
		local primary = patterns[1]
		if allAir(primary) then
			local message = erasePlan(plan, placement)
			cancelDraft()
			return message
		end
		local model: Instance? = nil
		local count = 0
		BuildRegion.record(`Build: {shape.Name}`, function()
			local made, n = BuildEngine.build(plan, placement, currentPatterns(primary), state.Target, { Name = shape.Name })
			model, count = made, n
		end)
		cancelDraft()
		glow(model, plan, placement)
		Sounds.click()
		if state.Target == "Terrain" then
			return `Locked in a terrain {shape.Name}. Ctrl+Z undoes it.`
		end
		return `Locked in a {if plan.Smooth then "smooth " else ""}{shape.Name}: {count} part{if count == 1 then "" else "s"}. Ctrl+Z undoes it.`
	end

	-- Puts a draft at corner 1 (or filling the selection), for the Place button.
	local function placeDraftFromPanel(): string
		if state.Placement == "Fit" then
			if not region:hasRegion() then
				error("To fill the selection, pick two corners first (Select tool: left-click and right-click).", 0)
			end
			startDraft((region:bounds()), region:size())
		else
			local dims = placedDims()
			startDraft(originFor(dims, region.Pos1 or cameraCell()), dims)
		end
		return "Placed. Drag it, resize it with the balls, then click it to lock it in."
	end

	---------------------------------------------------------------------------
	-- Settings that more than one place changes
	---------------------------------------------------------------------------

	local function setPattern(slot: number, pattern: BuildPattern.Pattern): ()
		patterns[slot] = pattern
		save("Pattern" .. slot, BuildPattern.toText(pattern))
	end

	-- A pattern with every entry recolored (nil = back to natural colors).
	local function recolor(pattern: BuildPattern.Pattern, color: Color3?): BuildPattern.Pattern
		local pieces = {}
		for _, e in pattern.Entries do
			local name = if e.Air then "air" elseif e.Variant ~= "" then e.Variant else e.Material.Name
			local piece = if #pattern.Entries == 1 then name else string.format("%g%%%s", e.Weight / pattern.Total * 100, name)
			if color and not e.Air then
				piece ..= "#" .. color:ToHex()
			end
			table.insert(pieces, piece)
		end
		return BuildPattern.parse(table.concat(pieces, ",")) or pattern
	end

	local function setGrid(studs: number): ()
		studs = math.clamp(math.round(studs * 1000) / 1000, 0.05, 64)
		if studs == state.Grid then
			return
		end
		state.Grid = studs
		save("Grid", studs)
		region:setGrid(studs)
		cachedKey = ""
		if draft then
			draft:setGrid(studs)
			refreshPreview()
		end
	end

	local function setTarget(target: string): ()
		state.Target = target
		save("Target", target)
	end

	local function setSmooth(on: boolean): ()
		state.Smooth = on
		save("Smooth", on)
		cachedKey = ""
	end

	local function undoRedo(redo: boolean, times: number): string
		local done: { string } = {}
		for _ = 1, times do
			local can, name = if redo then ChangeHistoryService:GetCanRedo() else ChangeHistoryService:GetCanUndo()
			if not can then
				break
			end
			if redo then
				ChangeHistoryService:Redo()
			else
				ChangeHistoryService:Undo()
			end
			if name and name ~= "" then
				table.insert(done, (string.gsub(name, "^Build: ", "")))
			else
				table.insert(done, "a step")
			end
		end
		if #done == 0 then
			return if redo then "Nothing to redo." else "Nothing to undo."
		end
		return `{if redo then "Redid" else "Undid"}: {table.concat(done, ", ")}`
	end

	---------------------------------------------------------------------------
	-- Toolbar: the 3D tools, undo, redo
	---------------------------------------------------------------------------

	local setTool: (string) -> ()

	local toolButtons: { [string]: TextButton } = {}
	for order, name in { "Select", "Brush", "Paste" } do
		local button = Ui.new("TextButton", {
			Text = name,
			AutoButtonColor = false,
			FontFace = Theme.Font,
			TextSize = 13,
			LayoutOrder = order,
			BorderSizePixel = 0,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 24),
			Parent = toolbarFrame,
		}, {
			Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
			Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 9), PaddingRight = UDim.new(0, 9) }),
		}) :: TextButton
		button.MouseEnter:Connect(function()
			Sounds.hover()
		end)
		button.Activated:Connect(function()
			Sounds.click()
			setTool(if state.Tool == name then "None" else name)
		end)
		toolButtons[name] = button
	end
	table.insert(refreshers, function()
		for name, button in toolButtons do
			local on = state.Tool == name
			Theme.bind(button, "BackgroundColor3", if on then C.MainButton else C.Button)
			Theme.bind(button, "TextColor3", if on then C.BrightText else C.ButtonText)
		end
		return nil
	end)
	help(toolButtons.Select, "<b>Select tool</b>\nIn the 3D view: <b>left-click</b> sets corner 1, <b>right-click</b> sets corner 2. Hold <b>Shift</b> to pick the empty block in front of the surface. Region tools work inside the selection.")
	help(toolButtons.Brush, "<b>Brush tool</b>\nClick to place the selected shape, drag it or its handles to move and resize it, click it to lock it in. (Brush Mode in Properties switches to Erase or Paint.)\n<b>R</b> turns it, <b>[</b> and <b>]</b> resize it, <b>Enter</b> locks it in, <b>Delete</b> throws it away.")
	help(toolButtons.Paste, "<b>Paste tool</b>\nClick in the 3D view to stamp the clipboard there (Copy something first). <b>R</b> turns the clipboard.")

	Ui.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(4, 1), LayoutOrder = 10, Parent = toolbarFrame })
	local undoButton = Ui.button("Undo", "Flat", function()
		run(function()
			return undoRedo(false, 1)
		end)
	end)
	undoButton.LayoutOrder = 11
	undoButton.Parent = toolbarFrame
	help(undoButton, "<b>Undo</b>\nTakes back the last step (same as Ctrl+Z).")
	local redoButton = Ui.button("Redo", "Flat", function()
		run(function()
			return undoRedo(true, 1)
		end)
	end)
	redoButton.LayoutOrder = 12
	redoButton.Parent = toolbarFrame
	help(redoButton, "<b>Redo</b>\nPuts back what Undo took away (same as Ctrl+Y).")
	if openHelp then
		local helpButton = Ui.button("?", "Flat", openHelp)
		helpButton.LayoutOrder = 13
		helpButton.Parent = toolbarFrame
		help(helpButton, "<b>Help & FAQ</b>\nAnswers to common questions, the source code on GitHub, and where to report bugs.")
	end

	---------------------------------------------------------------------------
	-- Actions (Region Tools, Transform, Selection)
	---------------------------------------------------------------------------

	type Action = {
		Id: string,
		Name: string,
		Folder: string,
		Verb: string,
		Icon: string,
		Tooltip: string,
		Uses: { string }, -- which tool settings it shows: Amount, Direction, Thickness, From, Depth, Formula
		Builds: boolean?, -- builds with the materials (shows Material, Gradient, Build)
		Run: () -> string,
	}

	local function selectionSizeText(): string
		local s = region:size()
		return `Selection is now {s.X} × {s.Y} × {s.Z} blocks.`
	end

	local actions: { Action } = {
		-- Region Tools
		{ Id = "fill", Name = "Fill", Folder = "region", Verb = "Fill", Icon = "Part", Builds = true, Uses = {},
			Tooltip = "Fills the whole selection with the main material (air empties it).",
			Run = function() return region:fill(currentPatterns(), state.Target) end },
		{ Id = "walls", Name = "Walls", Folder = "region", Verb = "Build walls", Icon = "UnionOperation", Builds = true, Uses = { "Thickness" },
			Tooltip = "Builds the four side walls of the selection.",
			Run = function() return region:walls(currentPatterns(), state.Target, state.Thickness) end },
		{ Id = "box", Name = "Hollow Box", Folder = "region", Verb = "Build box", Icon = "Model", Builds = true, Uses = { "Thickness" },
			Tooltip = "Builds walls, floor and ceiling: a hollow room.",
			Run = function() return region:faces(currentPatterns(), state.Target, state.Thickness) end },
		{ Id = "clear", Name = "Clear", Folder = "region", Verb = "Clear", Icon = "Terrain", Uses = {},
			Tooltip = "Removes every part inside the selection (or the terrain, when building with terrain).",
			Run = function() return region:clearInside(state.Target) end },
		{ Id = "replace", Name = "Replace", Folder = "region", Verb = "Replace", Icon = "Texture", Builds = true, Uses = { "From" },
			Tooltip = "Changes parts inside the selection to the main material. Replace From picks which ones (any = all).",
			Run = function()
				local from = string.lower(state.ReplaceFrom)
				local pattern = nil
				if from ~= "" and from ~= "any" and from ~= "*" and from ~= "all" then
					local parsed, problem = BuildPattern.parse(state.ReplaceFrom)
					if not parsed then
						error(problem, 0)
					end
					pattern = parsed
				end
				return region:replace(pattern, patterns[1], state.Target)
			end },
		{ Id = "overlay", Name = "Overlay", Folder = "region", Verb = "Overlay", Icon = "Decal", Builds = true, Uses = { "Depth" },
			Tooltip = "Lays the main material on top of every surface in the selection (grass on a hill, snow on roofs).",
			Run = function() return region:overlay(currentPatterns(), state.Target, state.OverlayDepth) end },
		{ Id = "line", Name = "Line", Folder = "region", Verb = "Draw line", Icon = "Beam", Builds = true, Uses = { "Thickness" },
			Tooltip = "Draws a line from corner 1 to corner 2.",
			Run = function() return region:line(currentPatterns(), state.Target, state.Thickness, state.Smooth) end },
		{ Id = "formula", Name = "Formula Fill", Folder = "region", Verb = "Fill formula", Icon = "ModuleScript", Builds = true, Uses = { "Formula" },
			Tooltip = "Fills the selection where a formula in x, y, z (each -1 to 1) is true.",
			Run = function() return region:formula(currentPatterns(), state.Target, compileFormula(state.Formula) :: any) end },
		{ Id = "naturalize", Name = "Naturalize", Folder = "region", Verb = "Naturalize", Icon = "Terrain", Uses = {},
			Tooltip = "Terrain only: grass on top, then ground, then rock.",
			Run = function() return region:naturalize() end },
		-- Transform
		{ Id = "move", Name = "Move", Folder = "transform", Verb = "Move", Icon = "Model", Uses = { "Amount", "Direction" },
			Tooltip = "Moves everything inside the selection. The selection follows.",
			Run = function() return region:move(state.Amount, dirVector() or Vector3.yAxis, state.Target) end },
		{ Id = "stack", Name = "Stack", Folder = "transform", Verb = "Stack", Icon = "Model", Uses = { "Amount", "Direction" },
			Tooltip = "Repeats what's inside Amount times, each copy right after the last.",
			Run = function() return region:stack(state.Amount, dirVector() or Vector3.yAxis, state.Target) end },
		{ Id = "copy", Name = "Copy", Folder = "transform", Verb = "Copy", Icon = "Model", Uses = {},
			Tooltip = "Copies the parts inside the selection (and terrain, when building with terrain).",
			Run = function() return region:copy(state.Target == "Terrain") end },
		{ Id = "cut", Name = "Cut", Folder = "transform", Verb = "Cut", Icon = "Model", Uses = {},
			Tooltip = "Copies, then clears the selection.",
			Run = function() return region:cut(state.Target) end },
		{ Id = "paste", Name = "Paste", Folder = "transform", Verb = "Paste", Icon = "Model", Uses = {},
			Tooltip = "Pastes the clipboard at corner 1. (Or use the Paste tool to click where it goes.)",
			Run = function() return region:paste(region.Pos1 or cameraCell()) end },
		{ Id = "turnclip", Name = "Turn Clipboard", Folder = "transform", Verb = "Turn", Icon = "Model", Uses = {},
			Tooltip = "Turns the clipboard 90°.",
			Run = function() return region:rotateClipboard(1) end },
		{ Id = "flipclip", Name = "Flip Clipboard", Folder = "transform", Verb = "Flip", Icon = "Model", Uses = { "Direction" },
			Tooltip = "Mirrors the clipboard along the chosen direction.",
			Run = function()
				local dir = dirVector() or Vector3.xAxis
				return region:flipClipboard(if math.abs(dir.X) > 0.5 then "x" elseif math.abs(dir.Y) > 0.5 then "y" else "z")
			end },
		-- Selection
		{ Id = "fitparts", Name = "Fit Around Parts", Folder = "selection", Verb = "Fit", Icon = "SelectionBox", Uses = {},
			Tooltip = "Sets both corners so the selection wraps the parts or models selected in Studio.",
			Run = function()
				if region:fitTo(Selection:Get()) then
					return "Selection fitted around the parts selected in Studio."
				end
				return "Select some parts or models in Studio first (Explorer or the 3D view)."
			end },
		{ Id = "here1", Name = "Corner 1 Here", Folder = "selection", Verb = "Set corner 1", Icon = "SelectionBox", Uses = {},
			Tooltip = "Puts corner 1 where the middle of the 3D view is pointing.",
			Run = function() region:setPos(1, cameraCell()); return "Corner 1 set where the camera is looking." end },
		{ Id = "here2", Name = "Corner 2 Here", Folder = "selection", Verb = "Set corner 2", Icon = "SelectionBox", Uses = {},
			Tooltip = "Puts corner 2 where the middle of the 3D view is pointing.",
			Run = function() region:setPos(2, cameraCell()); return "Corner 2 set where the camera is looking." end },
		{ Id = "expand", Name = "Expand", Folder = "selection", Verb = "Expand", Icon = "SelectionBox", Uses = { "Amount", "Direction" },
			Tooltip = "Grows the selection by Amount in the chosen direction (or on all sides).",
			Run = function() region:expand(state.Amount, dirVector()); return selectionSizeText() end },
		{ Id = "contract", Name = "Contract", Folder = "selection", Verb = "Contract", Icon = "SelectionBox", Uses = { "Amount", "Direction" },
			Tooltip = "Shrinks the selection by Amount from the chosen side (or all sides).",
			Run = function() region:expand(-state.Amount, dirVector()); return selectionSizeText() end },
		{ Id = "shift", Name = "Shift", Folder = "selection", Verb = "Shift", Icon = "SelectionBox", Uses = { "Amount", "Direction" },
			Tooltip = "Moves the selection box itself (not what's inside) by Amount.",
			Run = function() region:shift(state.Amount, dirVector() or Vector3.yAxis); return "Selection moved." end },
		{ Id = "deselect", Name = "Clear Selection", Folder = "selection", Verb = "Clear", Icon = "SelectionBox", Uses = {},
			Tooltip = "Forgets both corners.",
			Run = function() region:clear(); return "Selection cleared." end },
	}
	local actionById: { [string]: Action } = {}
	for _, action in actions do
		actionById[action.Id] = action
	end

	local function runAction(id: string): ()
		local action = actionById[id]
		if action then
			run(action.Run)
		end
	end

	---------------------------------------------------------------------------
	-- PROPERTIES
	---------------------------------------------------------------------------

	local properties: BuildPanels.Properties
	local showProperties: () -> ()
	local selectShape: (shape: BuildShapes.Shape, params: { [string]: number }?) -> ()

	local function shapeCategory(): BuildPanels.Category
		local shape = state.Shape
		local params = paramsOf(shape)
		local defaults = BuildShapes.defaultStuds(shape, state.Grid)
		local rows: { BuildPanels.Property } = {}
		for _, param in shape.Params do
			local isLength = BuildShapes.isLength(param)
			table.insert(rows, {
				Name = param.Label,
				Default = defaults[param.Key],
				Min = if isLength then 0.05 else param.Min,
				Max = if isLength then 4096 else param.Max,
				Description = if isLength
					then "In studs. Type any number: the plugin works out how many blocks that is at the current block size."
					else (param.Hint or "A plain number (not a size)."),
				get = function()
					return params[param.Key]
				end,
				set = function(value: number)
					params[param.Key] = if isLength then math.round(value * 100) / 100 else value
					if isLength then
						syncDraftSize()
					end
				end,
			})
		end
		if shape.Expression then
			table.insert(rows, {
				Name = "Formula",
				Default = "x^2 + z^2 < (1 - y) / 2",
				Description = "A block is filled where this is true. x, y, z go from -1 to 1 across the shape (y is up); also i j k (block number), r (distance from the middle), pi, sin cos sqrt abs min max noise(x,y,z)...",
				get = function()
					return state.Formula
				end,
				set = function(text: string)
					local fn, problem = BuildExpr.compile(text)
					if fn then
						state.Formula = text
						save("Formula", text)
						cachedKey = ""
					else
						flash(problem or "That formula doesn't work.", true)
					end
				end,
			})
		end
		table.insert(rows, {
			Name = "Hollow",
			Default = false,
			Description = "Keeps only the outer skin of the shape, Wall Thickness blocks thick: a hollow sphere, a tower you can walk into.",
			get = function()
				return state.Hollow
			end,
			set = function(on: boolean)
				state.Hollow = on
				cachedKey = ""
			end,
		})
		table.insert(rows, {
			Name = "Wall Thickness",
			Default = 1,
			Min = 1,
			Max = 64,
			Description = "In blocks: how thick hollow shapes, walls, boxes and lines are.",
			get = function()
				return state.Thickness
			end,
			set = function(value: number)
				state.Thickness = math.floor(value)
				cachedKey = ""
			end,
		})
		table.insert(rows, {
			Name = "Turn",
			Default = "0°",
			Options = TURNS,
			Description = "Turns the shape around (R in the 3D view does it too). Matters for ramps, stairs, walls, arches...",
			get = function()
				return TURNS[state.Turn + 1]
			end,
			set = function(text: string)
				local wanted = (table.find(TURNS, text) or 1) - 1
				while state.Turn ~= wanted do
					turnShape()
				end
			end,
		})
		table.insert(rows, {
			Name = "Anchor",
			Default = "Sits on point",
			Options = { "Sits on point", "Centred on point" },
			Description = "Where the shape goes when you click: its bottom middle on the point, or its centre on it.",
			get = function()
				return if state.Anchor == "Centre" then "Centred on point" else "Sits on point"
			end,
			set = function(text: string)
				state.Anchor = if text == "Centred on point" then "Centre" else "Bottom"
			end,
		})
		table.insert(rows, {
			Name = "Place Button",
			Default = "At corner 1",
			Options = { "At corner 1", "Fill selection" },
			Description = "What the Place button (bottom right) does: put the shape at corner 1, or stretch it to fill the selection. Either way you can still move and resize it before locking it in.",
			get = function()
				return if state.Placement == "Fit" then "Fill selection" else "At corner 1"
			end,
			set = function(text: string)
				state.Placement = if text == "Fill selection" then "Fit" else "Point"
			end,
		})
		return { Name = "Shape", Rows = rows }
	end

	local function materialRows(slot: number, title: string): { BuildPanels.Property }
		local function entry(): BuildPattern.Entry
			return patterns[slot].Entries[1]
		end
		local default = if slot == 1 then Enum.Material.Granite else Enum.Material.LeafyGrass
		return {
			{
				Name = `{title} Material`,
				Default = default,
				Description = if slot == 1
					then "What shapes and region tools build with."
					else "Shapes with two parts use it: tree leaves, snow caps, mushroom caps, bridge railings, helix rungs.",
				get = function()
					return entry().Material
				end,
				set = function(material: EnumItem)
					local color = if #patterns[slot].Entries == 1 then entry().Color else nil
					setPattern(slot, BuildPattern.single(material :: any, color))
				end,
			},
			{
				Name = `{title} Color`,
				Default = BuildPattern.colorOf(BuildPattern.single(default).Entries[1]),
				Plain = true,
				Description = "The color it's built in. Setting it overrides the material's natural color; pick a material again to go back to natural.",
				get = function()
					return BuildPattern.colorOf(entry())
				end,
				set = function(color: Color3)
					setPattern(slot, recolor(patterns[slot], color))
				end,
			},
			{
				Name = `{title} Texture`,
				Default = "",
				Choices = "Texture",
				Description = "A texture (MaterialVariant) from MaterialService, or None.",
				get = function()
					return entry().Variant
				end,
				set = function(name: string)
					if name == "" then
						setPattern(slot, BuildPattern.single(entry().Material, entry().Color))
					else
						local parsed = BuildPattern.parse(name)
						if parsed then
							setPattern(slot, parsed)
						end
					end
				end,
			},
			{
				Name = `{title} Mix`,
				Default = if slot == 1 then "Granite" else "LeafyGrass",
				Plain = true,
				Description = "The full pattern as text: one material, or a weighted mix like 60%grass,40%leafygrass. Colors with #hex (brick#a0522d) or (BrickColor name). air carves things out.",
				get = function()
					return BuildPattern.toText(patterns[slot])
				end,
				set = function(text: string)
					local parsed, problem = BuildPattern.parse(text)
					if parsed then
						setPattern(slot, parsed)
					else
						flash(problem or "That isn't a material.", true)
					end
				end,
			},
		}
	end

	-- Shapes use both materials; region tools only build with the main one.
	local function materialCategory(mainOnly: boolean?): BuildPanels.Category
		local rows = materialRows(1, "Main")
		if mainOnly then
			return { Name = "Material", Rows = rows }
		end
		for _, row in materialRows(2, "Second") do
			table.insert(rows, row)
		end
		table.insert(rows, {
			Name = "Suggested Materials",
			Default = true,
			Description = "When on, picking a nature or roof shape loads materials that suit it (wood + leaves for a tree, rock + snow for a mountain).",
			get = function()
				return state.Suggest
			end,
			set = function(on: boolean)
				state.Suggest = on
				save("Suggest", on)
			end,
		})
		return { Name = "Material", Rows = rows }
	end

	local function gradientCategory(): BuildPanels.Category
		local g = BuildEngine.Style.Gradient
		local defaults = BuildGradient.default()
		local function changed()
			pcall(saveStyle)
		end
		return {
			Name = "Gradient",
			Rows = {
				{ Name = "Gradient", Default = false, Description = "Colors the build with a gradient instead of one flat color. The shape is cut into bands along it (each band still merged into few parts).",
					get = function() return g.Enabled end, set = function(on: boolean) g.Enabled = on; changed() end },
				{ Name = "Colors", Default = defaults.Colors, Description = "The gradient. Click to edit its color stops.",
					get = function() return g.Colors end, set = function(colors: ColorSequence) g.Colors = colors; g.Enabled = true; changed() end },
				{ Name = "Applies To", Default = "Main", Options = BuildGradient.Applies, Description = "Which material the gradient colors: the main one, the second one (leaves, caps, railings...), or both.",
					get = function() return g.Apply end, set = function(text: string) g.Apply = text; changed() end },
				{ Name = "Mode", Default = "Linear", Options = BuildGradient.Modes, Description = "How it varies: Linear = side to side, Mirror = middle out to both sides, Radial = out from a centre line, Sphere = out from the centre, Noise = cloudy patches.",
					get = function() return g.Mode end, set = function(text: string) g.Mode = text; changed() end },
				{ Name = "Yaw", Default = 0, Min = 0, Max = 360, Description = "Which way the gradient turns around (degrees). 0 = along +Z, 90 = along +X.",
					get = function() return g.Yaw end, set = function(value: number) g.Yaw = value % 360; changed() end },
				{ Name = "Pitch", Default = 90, Min = -90, Max = 90, Description = "How steeply it tilts (degrees). 90 = bottom to top, 0 = flat, -90 = top to bottom.",
					get = function() return g.Pitch end, set = function(value: number) g.Pitch = value; changed() end },
				{ Name = "Steps", Default = 0, Min = 0, Max = 64, Description = "0 = smooth. 2 or more = that many hard bands of color.",
					get = function() return g.Steps end, set = function(value: number) g.Steps = if value < 2 then 0 else math.floor(value); changed() end },
				{ Name = "Jitter %", Default = 0, Min = 0, Max = 50, Description = "Random brightness change per part, for a weathered, hand-built look.",
					get = function() return math.round(g.Jitter * 100) end, set = function(value: number) g.Jitter = value / 100; changed() end },
				{ Name = "Reverse", Default = false, Description = "Runs the gradient the other way.",
					get = function() return g.Reverse end, set = function(on: boolean) g.Reverse = on; changed() end },
				{ Name = "Noise Scale", Default = 12, Min = 0.5, Max = 500, Description = "Noise mode: how big the patches are, in studs.",
					get = function() return g.Scale end, set = function(value: number) g.Scale = value; changed() end },
			},
		}
	end

	local function buildCategory(): BuildPanels.Category
		return {
			Name = "Build",
			Rows = {
				{ Name = "Build With", Default = "Parts", Options = { "Parts", "Terrain" },
					Description = "Parts, or Roblox terrain (shapes fill or carve terrain; terrain has its own set of materials).",
					get = function() return state.Target end, set = function(text: string) setTarget(text) end },
				{ Name = "Block Size", Default = 4, Min = 0.05, Max = 64,
					Description = "How big one block is, in studs. Shape sizes stay the same in studs; smaller blocks = smoother shapes, more parts.",
					get = function() return state.Grid end, set = function(value: number) setGrid(value) end },
				{ Name = "Style", Default = "Blocky", Options = { "Blocky", "Smooth" },
					Description = "Blocky = grid blocks merged into few parts. Smooth = real balls, cylinders and wedges where the shape allows.",
					get = function() return if state.Smooth then "Smooth" else "Blocky" end, set = function(text: string) setSmooth(text == "Smooth") end },
				{ Name = "Separate Blocks", Default = false,
					Description = "Every visible block becomes its own block-sized part (many more parts). Off = blocks merge into as few parts as possible.",
					get = function() return BuildEngine.Style.Separate end, set = function(on: boolean) BuildEngine.Style.Separate = on; pcall(saveStyle) end },
				{ Name = "Block Shading %", Default = 6, Min = 0, Max = 30,
					Description = "With Separate Blocks: how much each block's color varies.",
					get = function() return math.round(BuildEngine.Style.Shading * 100) end, set = function(value: number) BuildEngine.Style.Shading = value / 100; pcall(saveStyle) end },
			},
		}
	end

	local function brushCategory(): BuildPanels.Category
		return {
			Name = "Brush",
			Rows = {
				{ Name = "Brush Mode", Default = "Place", Options = { "Place", "Erase", "Paint" },
					Description = "Place = click to place the shape and shape it. Erase = clicking removes whatever is inside the shape. Paint = clicking repaints it with the main material.",
					get = function() return state.BrushMode end,
					set = function(text: string)
						state.BrushMode = text
						if text ~= "Place" then
							cancelDraft()
						end
						if state.Tool ~= "Brush" then
							setTool("Brush")
						end
					end },
			},
		}
	end

	local function selectionCategory(): BuildPanels.Category
		local function studsOf(cell: Vector3?): Vector3
			return if cell then region:cellCenter(cell) else Vector3.zero
		end
		return {
			Name = "Selection",
			Rows = {
				{ Name = "Corner 1", Default = Vector3.zero, Plain = true,
					Description = "Where corner 1 is, in studs (left-click with the Select tool to set it). Type a position to move it.",
					get = function() return studsOf(region.Pos1) end, set = function(value: Vector3) region:setPos(1, region:cellAt(value)) end },
				{ Name = "Corner 2", Default = Vector3.zero, Plain = true,
					Description = "Where corner 2 is, in studs (right-click with the Select tool to set it).",
					get = function() return studsOf(region.Pos2) end, set = function(value: Vector3) region:setPos(2, region:cellAt(value)) end },
				{ Name = "Size", Default = Vector3.zero, Plain = true,
					Description = "The selection's size in studs. Type a size to resize it from corner 1.",
					get = function()
						return if region:hasRegion() then region:size() * state.Grid else Vector3.zero
					end,
					set = function(value: Vector3)
						if not region:hasRegion() then
							return
						end
						local lo = region:bounds()
						local cells = Vector3.new(math.max(1, math.round(value.X / state.Grid)), math.max(1, math.round(value.Y / state.Grid)), math.max(1, math.round(value.Z / state.Grid)))
						region.Pos1, region.Pos2 = lo, lo + cells - Vector3.one
						region:redraw()
					end },
				{ Name = "Blocks", Default = "", Plain = true,
					Description = "How many blocks the selection holds.",
					get = function() return if region:hasRegion() then tostring(region:volume()) else "pick two corners" end, set = function() end },
			},
		}
	end

	local function toolCategory(action: Action): BuildPanels.Category?
		local rows: { BuildPanels.Property } = {}
		for _, use in action.Uses do
			if use == "Amount" then
				table.insert(rows, { Name = "Amount", Default = 1, Min = 1, Max = 500,
					Description = "How many blocks to move, grow or shrink by (Stack: how many copies).",
					get = function() return state.Amount end, set = function(value: number) state.Amount = math.floor(value) end })
			elseif use == "Direction" then
				table.insert(rows, { Name = "Direction", Default = "Forward", Options = DIRECTIONS,
					Description = "Forward, back, left and right follow the camera (snapped to the nearest axis). North = -Z, east = +X. All sides = Expand/Contract every side.",
					get = function()
						for _, name in DIRECTIONS do
							if string.lower(name) == state.DirWord then
								return name
							end
						end
						return "Forward"
					end,
					set = function(text: string) state.DirWord = string.lower(text) end })
			elseif use == "Thickness" then
				table.insert(rows, { Name = "Thickness", Default = 1, Min = 1, Max = 64,
					Description = "In blocks.",
					get = function() return state.Thickness end, set = function(value: number) state.Thickness = math.floor(value); cachedKey = "" end })
			elseif use == "From" then
				table.insert(rows, { Name = "Replace From", Default = "any",
					Description = "Which parts get replaced: any (all of them), or a material / pattern like brick or brick#a0522d.",
					get = function() return state.ReplaceFrom end, set = function(text: string) state.ReplaceFrom = if text == "" then "any" else text end })
			elseif use == "Depth" then
				table.insert(rows, { Name = "Layer Depth", Default = 1, Min = 1, Max = 64,
					Description = "How many blocks thick the layer is.",
					get = function() return state.OverlayDepth end, set = function(value: number) state.OverlayDepth = math.floor(value) end })
			elseif use == "Formula" then
				table.insert(rows, { Name = "Formula", Default = "x^2 + z^2 < (1 - y) / 2",
					Description = "Filled where true. x, y, z go from -1 to 1 across the selection (y is up).",
					get = function() return state.Formula end,
					set = function(text: string)
						local fn, problem = BuildExpr.compile(text)
						if fn then
							state.Formula = text
							save("Formula", text)
						else
							flash(problem or "That formula doesn't work.", true)
						end
					end })
			end
		end
		if #rows == 0 then
			return nil
		end
		return { Name = action.Name, Rows = rows }
	end

	showProperties = function(): ()
		local categories: { BuildPanels.Category } = {}
		local id = state.Selected
		if string.sub(id, 1, 6) == "shape:" then
			propertiesHeader.Title.Text = `PROPERTIES  -  {state.Shape.Name}`
			table.insert(categories, shapeCategory())
			table.insert(categories, materialCategory())
			table.insert(categories, gradientCategory())
			table.insert(categories, buildCategory())
			table.insert(categories, brushCategory())
		else
			local action = actionById[string.sub(id, 8)]
			if action then
				propertiesHeader.Title.Text = `PROPERTIES  -  {action.Name}`
				local tool = toolCategory(action)
				if tool then
					table.insert(categories, tool)
				end
				table.insert(categories, selectionCategory())
				if action.Builds then
					table.insert(categories, materialCategory(true))
					table.insert(categories, gradientCategory())
					table.insert(categories, buildCategory())
				end
			else
				propertiesHeader.Title.Text = "PROPERTIES"
			end
		end
		properties:show(categories)
	end

	properties = BuildPanels.newProperties(propertiesArea, layer, widget, tooltip, function()
		refreshAll()
	end)
	table.insert(refreshers, function()
		properties:refresh()
		return nil
	end)

	---------------------------------------------------------------------------
	-- EXPLORER
	---------------------------------------------------------------------------

	local explorer: BuildPanels.Explorer

	local function onExplorerSelect(id: string): ()
		state.Selected = id
		if string.sub(id, 1, 6) == "shape:" then
			local shape = BuildShapes.find(string.sub(id, 7))
			if shape then
				selectShape(shape)
			end
		end
		showProperties()
		refreshAll()
	end

	explorer = BuildPanels.newExplorer(explorerArea, tooltip, onExplorerSelect, function(id: string)
		if string.sub(id, 1, 7) == "action:" then
			runAction(string.sub(id, 8))
		elseif string.sub(id, 1, 6) == "shape:" then
			run(function()
				return if draft then lockIn() else placeDraftFromPanel()
			end)
		end
	end)

	-- A shape's tiny 3D icon.
	local function thumbnailFor(shape: BuildShapes.Shape): (ViewportFrame) -> ()
		return function(view: ViewportFrame)
			local params = BuildShapes.defaults(shape)
			local sx, sy, sz = shape.Size(params)
			local scale = math.min(1, 10 / math.max(sx, sy, sz))
			local dims = Vector3.new(math.max(1, math.round(sx * scale)), math.max(1, math.round(sy * scale)), math.max(1, math.round(sz * scale)))
			local formula = if shape.Expression then BuildExpr.compile(state.Formula) else nil
			local plan = BuildEngine.plan(shape, params, dims.X, dims.Y, dims.Z, { Formula = formula, Grid = 1 })
			local model = Instance.new("Model")
			local size = BuildEngine.thumbnail(plan, model, Color3.fromRGB(160, 185, 215), Color3.fromRGB(120, 200, 130))
			model.Parent = view
			local camera = Instance.new("Camera")
			camera.FieldOfView = 30
			local distance = (size.Magnitude / 2) / math.tan(math.rad(15)) * 1.05
			camera.CFrame = CFrame.lookAt(Vector3.new(0.75, 0.6, 1).Unit * distance, Vector3.zero)
			camera.Parent = view
			view.CurrentCamera = camera
		end
	end

	explorer:add({ Id = "shapes", Name = "Shapes", Folder = true, ClassIcon = "Folder", Tooltip = "<b>Shapes</b>\nPick one, then click in the 3D view to place it (Brush tool)." })
	for _, category in BuildShapes.Categories do
		explorer:add({ Id = "cat:" .. category, Name = category, Parent = "shapes", Folder = true, ClassIcon = "Folder" })
	end
	for _, shape in BuildShapes.List do
		explorer:add({
			Id = "shape:" .. shape.Id,
			Name = shape.Name,
			Parent = "cat:" .. shape.Category,
			Runnable = true,
			Keywords = shape.Id .. " " .. table.concat(shape.Aliases or {}, " ") .. " " .. shape.Category,
			Tooltip = `<b>{shape.Name}</b>\n{shape.Description}\nClick in the 3D view to place it. ▶ / double-click places it at corner 1.\nCommand: /{shape.Id}` .. (if shape.Smooth then "\nHas a Smooth version." else ""),
			Thumbnail = thumbnailFor(shape),
		})
	end
	local folders = {
		{ "region", "Region Tools", "Work on everything inside the selection (pick corners with the Select tool)." },
		{ "transform", "Transform", "Move, repeat, copy and paste what's inside the selection." },
		{ "selection", "Selection", "Set, fit, grow and move the selection box." },
	}
	for _, folder in folders do
		explorer:add({ Id = folder[1], Name = folder[2], Folder = true, ClassIcon = "Folder", Tooltip = `<b>{folder[2]}</b>\n{folder[3]}` })
		for _, action in actions do
			if action.Folder == folder[1] then
				explorer:add({
					Id = "action:" .. action.Id,
					Name = action.Name,
					Parent = folder[1],
					Runnable = true,
					ClassIcon = action.Icon,
					Tooltip = `<b>{action.Name}</b>\n{action.Tooltip}\n▶ or double-click runs it (or the button at the bottom right).`,
				})
			end
		end
	end
	explorer.Expanded["shapes"] = true
	explorer.Expanded["cat:" .. state.Shape.Category] = true

	---------------------------------------------------------------------------
	-- Footer buttons
	---------------------------------------------------------------------------

	local cancelButton = Ui.button("Cancel", "Normal", function()
		cancelDraft()
		flash("Draft removed. Nothing was built.")
		refreshAll()
	end)
	cancelButton.LayoutOrder = 1
	cancelButton.Size = UDim2.fromOffset(0, 26)
	cancelButton.Parent = footerButtons
	help(cancelButton, "Throws the placed shape away without building it (Delete does it too).")

	local primaryButton = Ui.button("Place", "Main", function()
		local id = state.Selected
		if string.sub(id, 1, 7) == "action:" then
			runAction(string.sub(id, 8))
			return
		end
		run(function()
			return if draft then lockIn() else placeDraftFromPanel()
		end)
	end)
	primaryButton.LayoutOrder = 2
	primaryButton.Size = UDim2.fromOffset(0, 26)
	primaryButton.Parent = footerButtons
	help(primaryButton, "<b>Place / Lock in / Run</b>\nFor a shape: Place puts it at corner 1 (or fills the selection) so you can shape it; Lock in builds it. For a tool: runs it. One Ctrl+Z undoes each build.")

	table.insert(refreshers, function()
		local id = state.Selected
		local action = if string.sub(id, 1, 7) == "action:" then actionById[string.sub(id, 8)] else nil
		if action then
			Ui.setButton(primaryButton, action.Verb)
			cancelButton.Visible = false
		else
			Ui.setButton(primaryButton, if draft then "Lock in" else "Place")
			cancelButton.Visible = draft ~= nil
		end
		return nil
	end)

	selectShape = function(shape: BuildShapes.Shape, params: { [string]: number }?): ()
		local changed = shape ~= state.Shape
		state.Shape = shape
		save("Shape", shape.Id)
		if params then
			state.Params[shape.Id] = params
		end
		if changed then
			syncDraftSize() -- a draft becomes the new shape, in the same spot
		end
		if changed and state.Suggest and shape.Suggest then
			local loaded = {}
			for slot, text in shape.Suggest do
				local parsed = BuildPattern.parse(text)
				if parsed and slot <= 2 then
					setPattern(slot, parsed)
					table.insert(loaded, BuildPattern.describe(parsed))
				end
			end
			if #loaded > 0 then
				flash(`{shape.Name}: loaded its suggested materials ({table.concat(loaded, " + ")}). Turn "Suggested Materials" off to keep your own.`)
			end
		end
		local id = "shape:" .. shape.Id
		if state.Selected ~= id then
			state.Selected = id
			explorer:select(id)
			showProperties()
		elseif changed or params then
			showProperties()
		end
	end

	---------------------------------------------------------------------------
	-- The 3D tools
	---------------------------------------------------------------------------

	local mouse = plugin:GetMouse()

	local function shiftHeld(): boolean
		return UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
	end

	local function mouseCell(outward: boolean): Vector3
		local ray = mouse.UnitRay
		return (cellFromRay(ray.Origin, ray.Direction, outward))
	end

	local function brushPlacement(cell: Vector3): (BuildEngine.Plan, BuildEngine.Placement)
		local shape = state.Shape
		local params = cellsOf(shape)
		local plan = planFor(shape, params, shapeDims(shape, params, false))
		return plan, BuildEngine.placement(originAround(plan, cell, state.Turn), state.Turn, state.Grid)
	end

	-- Placing with the Brush: drafts are moved, resized and locked in with the mouse.
	local dragging = false
	local pressAt: Vector2? = nil -- where a press on the shape began (a click if the mouse barely moves)
	local pressMoved = false
	local CLICK_SLOP = 4 -- pixels

	local function placing(): boolean
		return state.Tool == "Brush" and state.BrushMode == "Place"
	end

	local function refreshHover(): ()
		hover:clear()
		if state.Tool == "None" or not widget.Enabled then
			return
		end
		local g = state.Grid
		if state.Tool == "Select" then
			local cell = mouseCell(shiftHeld())
			hover:showBounds(CFrame.new(region:cellCenter(cell)), Vector3.one * g * 1.02, HOVER_COLOR)
		elseif state.Tool == "Brush" then
			if placing() and draft then
				-- A shape is out: it is the preview; just track what the mouse is over.
				local ray = mouse.UnitRay
				draft:setHover(draft:pick(ray.Origin, ray.Direction))
				return
			end
			local cell = mouseCell(state.BrushMode == "Place")
			local ok = pcall(function()
				local plan, placement = brushPlacement(cell)
				local tint = if state.BrushMode == "Erase" then ERASE_COLOR elseif state.BrushMode == "Paint" then PAINT_COLOR else nil
				if state.BrushMode ~= "Place" or (plan.Cells > BRUSH_PREVIEW_LIMIT) then
					local cf, size = BuildEngine.bounds(plan, placement)
					hover:showBounds(cf, size, tint or HOVER_COLOR)
				else
					hover:show(plan, placement, currentPatterns(), tint)
				end
			end)
			if not ok then
				hover:showBounds(CFrame.new(region:cellCenter(cell)), Vector3.one * g, ERASE_COLOR)
			end
		elseif state.Tool == "Paste" then
			local clip = region.Clipboard
			if not clip then
				return
			end
			local cell = mouseCell(true)
			local origin = cell - Vector3.new(math.floor(clip.Size.X / 2), 0, math.floor(clip.Size.Z / 2))
			local cf, size = region:clipboardBox(origin)
			if cf and size then
				hover:showBounds(cf, size, HOVER_COLOR)
				local count = 0
				for _, part in clip.Parts do
					count += 1
					if count > 400 then
						break
					end
					local box = Instance.new("BoxHandleAdornment")
					box.Adornee = workspace.Terrain
					box.CFrame = cf * part.CFrame
					box.Size = part.Size
					box.Color3 = part.Color
					box.Transparency = 0.5
					box.Parent = hover.Folder
				end
			end
		end
	end

	local hoverQueued = false
	local function queueHover(): ()
		if hoverQueued then
			return
		end
		hoverQueued = true
		task.defer(function()
			hoverQueued = false
			refreshHover()
		end)
	end

	setTool = function(name: string): ()
		if name ~= "None" and state.Tool == "None" then
			ToolOwner.activate(plugin, "Build", function()
				state.Tool = "None"
				hover:clear()
				refreshAll()
			end)
		elseif name == "None" and state.Tool ~= "None" then
			ToolOwner.release(plugin, "Build")
		end
		state.Tool = name
		if name == "Paste" and not region.Clipboard then
			flash("The clipboard is empty: select something and Copy first (Explorer > Transform).", true)
		elseif name == "Select" then
			flash("Left-click = corner 1, right-click = corner 2. Shift picks the empty block in front.")
		elseif name == "Brush" then
			flash(if state.BrushMode == "Place"
				then "Click to place a shape, drag it or its handles to move and resize it, then click it to lock it in."
				else `Brush ({state.BrushMode}): click in the 3D view. [ and ] resize, R turns.`)
		elseif name == "Paste" then
			flash("Click in the 3D view to paste there. R turns the clipboard.")
		end
		queueHover()
		refreshAll()
	end

	connect(mouse.Move, function()
		if dragging and draft then
			local ray = mouse.UnitRay
			if pressAt and not pressMoved then
				if (Vector2.new(mouse.X, mouse.Y) - pressAt).Magnitude < CLICK_SLOP then
					return -- still just a click
				end
				pressMoved = true
			end
			if draft:drag(ray.Origin, ray.Direction) then
				refreshPreview()
			end
			return
		end
		if state.Tool ~= "None" then
			queueHover()
		end
	end)

	connect(mouse.Button1Down, function()
		if state.Tool == "Select" then
			local cell = mouseCell(shiftHeld())
			region:setPos(1, cell)
			Sounds.click()
			flash(`Corner 1: {cell.X}, {cell.Y}, {cell.Z}` .. (if region:hasRegion() then `  ·  {region:volume()} blocks selected` else ""))
			refreshAll()
		elseif placing() then
			local ray = mouse.UnitRay
			if draft then
				local hit = draft:pick(ray.Origin, ray.Direction)
				if hit then
					-- On a handle: drag it. On the shape: drag to move, or click to lock in.
					draft:beginDrag(hit, ray.Origin, ray.Direction)
					dragging = true
					pressAt = if hit == "body" then Vector2.new(mouse.X, mouse.Y) else nil
					pressMoved = false
					return
				end
				-- Somewhere else: the shape jumps there (still a draft).
				draft.Origin = originFor(draft.Dims, mouseCell(true))
				draft:render()
				refreshPreview()
				flash("Moved it here. Click the shape to lock it in.")
				return
			end
			local dims = placedDims()
			startDraft(originFor(dims, mouseCell(true)), dims)
			hover:clear()
			Sounds.click()
			flash("Placed. Drag it to move, drag the balls to resize, the arrows to slide it, R to turn. Click it to lock it in.")
			refreshAll()
		elseif state.Tool == "Brush" then
			local cell = mouseCell(false)
			run(function()
				return placeShape(state.Shape, paramsOf(state.Shape), { At = cell, Fit = false, Mode = state.BrushMode })
			end)
			queueHover()
		elseif state.Tool == "Paste" then
			local clip = region.Clipboard
			if not clip then
				flash("The clipboard is empty: Copy something first.", true)
				return
			end
			local cell = mouseCell(true)
			local origin = cell - Vector3.new(math.floor(clip.Size.X / 2), 0, math.floor(clip.Size.Z / 2))
			run(function()
				return region:paste(origin)
			end)
		end
	end)

	-- Handles keep the same size on screen as the camera moves.
	local lastRescale = 0
	local function watchCamera(camera: Camera?): ()
		if not camera then
			return
		end
		connect(camera:GetPropertyChangedSignal("CFrame"), function()
			local now = os.clock()
			if draft and not dragging and now - lastRescale > 0.05 then
				lastRescale = now
				draft:rescale()
			end
		end)
	end
	watchCamera(workspace.CurrentCamera)
	connect(workspace:GetPropertyChangedSignal("CurrentCamera"), function()
		watchCamera(workspace.CurrentCamera)
	end)

	connect(mouse.Button1Up, function()
		if not dragging then
			return
		end
		dragging = false
		local wasClick = pressAt ~= nil and not pressMoved
		pressAt = nil
		if draft then
			draft:endDrag()
			if wasClick then
				run(lockIn)
			end
		end
		refreshAll()
	end)

	connect(mouse.Button2Down, function()
		if state.Tool == "Select" then
			local cell = mouseCell(shiftHeld())
			region:setPos(2, cell)
			Sounds.click()
			flash(`Corner 2: {cell.X}, {cell.Y}, {cell.Z}` .. (if region:hasRegion() then `  ·  {region:volume()} blocks selected` else ""))
			refreshAll()
		end
	end)

	connect(plugin.Deactivation, function()
		if state.Tool ~= "None" and not ToolOwner.justSwitched() and ToolOwner.owner() == "Build" then
			ToolOwner.lost()
			state.Tool = "None"
			hover:clear()
			refreshAll()
		end
	end)

	-- Keys while a tool is out: R turns, [ ] resize, Enter locks in, Delete throws the draft away.
	connect(UserInputService.InputBegan, function(input: InputObject, processed: boolean)
		if processed or state.Tool == "None" or not widget.Enabled then
			return
		end
		if UserInputService:GetFocusedTextBox() then
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.R then
			if state.Tool == "Paste" and region.Clipboard then
				run(function()
					return region:rotateClipboard(1)
				end)
			else
				turnShape()
				flash(`Turned to {state.Turn * 90}°.`)
				refreshAll()
			end
			queueHover()
		elseif key == Enum.KeyCode.LeftBracket or key == Enum.KeyCode.RightBracket then
			local shape = state.Shape
			local params = paramsOf(shape)
			local delta = if key == Enum.KeyCode.RightBracket then 1 else -1
			for _, param in shape.Params do
				-- Every size grows or shrinks by one block together.
				if BuildShapes.isLength(param) then
					params[param.Key] = math.max(params[param.Key] + delta * state.Grid, state.Grid)
				end
			end
			syncDraftSize()
			flash(`{shape.Name} {if delta > 0 then "bigger" else "smaller"}.`)
			refreshAll()
			queueHover()
		elseif draft and (key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter) then
			run(lockIn)
		elseif draft and (key == Enum.KeyCode.Delete or key == Enum.KeyCode.Backspace) then
			cancelDraft()
			flash("Draft removed. Nothing was built.")
			refreshAll()
		end
	end)

	---------------------------------------------------------------------------
	-- Command bar
	---------------------------------------------------------------------------

	local controller: BuildCommands.Controller = {
		Region = region,
		patterns = function()
			return patterns
		end,
		setPattern = setPattern,
		target = function()
			return state.Target
		end,
		setTarget = setTarget,
		smooth = function()
			return state.Smooth
		end,
		setSmooth = setSmooth,
		setGrid = setGrid,
		cameraCell = cameraCell,
		direction = direction,
		placeShape = placeShape,
		shapeParams = function(shape)
			return table.clone(paramsOf(shape))
		end,
		selectShape = function(shape, params)
			selectShape(shape, params)
		end,
		studioSelection = function()
			return Selection:Get()
		end,
		undo = function(times: number)
			return undoRedo(false, times)
		end,
		redo = function(times: number)
			return undoRedo(true, times)
		end,
	}

	local history: { string } = {}
	local historyIndex = 0

	local function runCommand(text: string): (string, boolean)
		local message, ok = BuildCommands.run(text, controller)
		pcall(saveStyle)
		flash(message, not ok)
		refreshAll()
		return message, ok
	end

	local function refreshSuggestions(): ()
		for _, child in suggestFrame:GetChildren() do
			if child:IsA("TextLabel") then
				child:Destroy()
			end
		end
		local lines = if commandBox:IsFocused() then BuildCommands.suggest(commandBox.Text) else {}
		suggestFrame.Visible = #lines > 0
		for order, line in lines do
			local label = Ui.label({
				Text = line,
				TextSize = 12,
				LayoutOrder = order,
				Size = UDim2.new(1, 0, 0, 18),
				ZIndex = 61,
				Parent = suggestFrame,
			})
			label.FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json")
		end
	end

	commandBox:GetPropertyChangedSignal("Text"):Connect(refreshSuggestions)
	commandBox.Focused:Connect(refreshSuggestions)
	commandBox.FocusLost:Connect(function(enterPressed: boolean)
		suggestFrame.Visible = false
		if not enterPressed then
			return
		end
		local text = commandBox.Text
		if string.match(text, "^%s*$") then
			return
		end
		table.insert(history, text)
		if #history > 50 then
			table.remove(history, 1)
		end
		historyIndex = #history + 1
		commandBox.Text = ""
		Sounds.click()
		runCommand(text)
		-- Keep typing commands without clicking the bar again.
		task.defer(function()
			commandBox:CaptureFocus()
		end)
	end)

	-- Up / Down in the command bar walk through earlier commands.
	connect(UserInputService.InputBegan, function(input: InputObject)
		if not commandBox:IsFocused() or #history == 0 then
			return
		end
		if input.KeyCode == Enum.KeyCode.Up then
			historyIndex = math.max(1, historyIndex - 1)
			commandBox.Text = history[historyIndex] or ""
			commandBox.CursorPosition = #commandBox.Text + 1
		elseif input.KeyCode == Enum.KeyCode.Down then
			historyIndex = math.min(#history + 1, historyIndex + 1)
			commandBox.Text = history[historyIndex] or ""
			commandBox.CursorPosition = #commandBox.Text + 1
		end
	end)

	-- Scripts (and automated tests) can drive Building mode with the same commands:
	--   game:GetService("CoreGui").VisualizedEffectsBuildBridge:Invoke("/sphere granite 24")
	local bridge = Instance.new("BindableFunction")
	bridge.Name = "VisualizedEffectsBuildBridge"
	bridge.Archivable = false
	bridge.OnInvoke = function(text: string)
		return runCommand(text)
	end
	bridge.Parent = CoreGui

	---------------------------------------------------------------------------
	-- Keeping things in step
	---------------------------------------------------------------------------

	connect(region.Changed.Event, function()
		refreshAll()
	end)

	-- Opening the window picks up the Brush (in Place mode), ready to click a shape into the world.
	local function onOpened(): ()
		explorer:refresh()
		if state.Tool == "None" then
			state.BrushMode = "Place"
			setTool("Brush")
		end
		refreshAll()
	end

	widget:GetPropertyChangedSignal("Enabled"):Connect(function()
		toolbarButton:SetActive(widget.Enabled)
		region:setVisible(widget.Enabled)
		if widget.Enabled then
			onOpened()
		else
			setTool("None")
			cancelDraft()
			hover:clear()
			tooltip:hide()
		end
	end)
	toolbarButton.Click:Connect(function()
		widget.Enabled = not widget.Enabled
	end)

	-- Start with the last used shape selected.
	state.Selected = "shape:" .. state.Shape.Id
	explorer:select(state.Selected)
	showProperties()
	region:setVisible(widget.Enabled)
	refreshAll()
	if widget.Enabled then
		onOpened()
	else
		flash("Pick a shape, click in the 3D view to place it, shape it, then click it to lock it in. Or type /help.")
	end

	local self = {}
	self.Widget = widget
	function self.destroy(_self: any): ()
		setTool("None")
		cancelDraft()
		for _, connection in connections do
			connection:Disconnect()
		end
		preview:destroy()
		hover:destroy()
		region:destroy()
		bridge:Destroy()
	end
	return self :: any
end

return BuildMode
