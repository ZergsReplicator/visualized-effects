--!strict
--[[
	MaterialPainter
	===============
	A window with every material in a grid: Studio's built-in materials plus
	the textures (MaterialVariants) in MaterialService. Each tile is a small
	3D preview. Pick one, then click parts in the 3D view to paint them.

	    ┌────────────────────────────────────┐
	    │ Search materials                   │
	    │ Apply to: [Part] [Model] [Face]    │
	    │ [x] Keep part color                │
	    │ ┌────┐ ┌────┐ ┌────┐ ┌────┐        │  every material, as tiles
	    │ │Wood│ │Slate│ │Grass│ │ ...│      │
	    │ Click parts to paint. Right-click  │
	    │ or Stop to finish.     [Stop]      │
	    └────────────────────────────────────┘

	  • Part  = the clicked part.  Model = every part in its model.
	  • Face  = only the clicked side. Built-in materials always cover a whole
	    part (that's how Roblox works), so one face needs a texture from
	    MaterialService; it's added as a Texture on that side.
	  • Alt+click a part to pick up its material.
	  • Each click is one Ctrl+Z step. Locked parts are skipped.
]]

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local CoreGui = game:GetService("CoreGui")
local MaterialService = game:GetService("MaterialService")
local UserInputService = game:GetService("UserInputService")

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Sounds = require(script.Parent.Sounds)
local ToolOwner = require(script.Parent.ToolOwner)

local C = Theme.Color

local TILE_WIDTH = 78
local TILE_HEIGHT = 92
local FACE_TEXTURE_PREFIX = "PaintedFace_"
local HIGHLIGHT = Color3.fromRGB(120, 190, 255)
local PLAIN = Color3.fromRGB(163, 162, 165)

-- Each built-in material's natural color: shown on its tile, and used when
-- painting with "Keep part color" off (grass comes out green, sand tan...).
local NATURAL_COLORS: { [string]: Color3 } = {
	Asphalt = Color3.fromRGB(88, 90, 94), Basalt = Color3.fromRGB(62, 62, 68),
	Brick = Color3.fromRGB(165, 82, 60), Cardboard = Color3.fromRGB(190, 150, 100),
	Carpet = Color3.fromRGB(140, 62, 62), CeramicTiles = Color3.fromRGB(220, 214, 204),
	ClayRoofTiles = Color3.fromRGB(180, 92, 62), Cobblestone = Color3.fromRGB(132, 126, 116),
	Concrete = Color3.fromRGB(170, 170, 164), CorrodedMetal = Color3.fromRGB(122, 92, 72),
	CrackedLava = Color3.fromRGB(232, 112, 42), DiamondPlate = Color3.fromRGB(160, 166, 172),
	Fabric = Color3.fromRGB(110, 120, 152), Foil = Color3.fromRGB(205, 205, 210),
	Glacier = Color3.fromRGB(176, 214, 236), Glass = Color3.fromRGB(170, 210, 230),
	Granite = Color3.fromRGB(142, 136, 130), Grass = Color3.fromRGB(92, 140, 62),
	Ground = Color3.fromRGB(112, 90, 66), Ice = Color3.fromRGB(170, 210, 236),
	LeafyGrass = Color3.fromRGB(80, 130, 56), Leather = Color3.fromRGB(122, 80, 56),
	Limestone = Color3.fromRGB(210, 200, 170), Marble = Color3.fromRGB(222, 222, 216),
	Metal = Color3.fromRGB(150, 156, 162), Mud = Color3.fromRGB(92, 72, 52),
	Neon = Color3.fromRGB(90, 200, 255), Pavement = Color3.fromRGB(142, 142, 140),
	Pebble = Color3.fromRGB(152, 142, 126), Plaster = Color3.fromRGB(226, 220, 210),
	Rock = Color3.fromRGB(112, 106, 100), RoofShingles = Color3.fromRGB(92, 72, 66),
	Rubber = Color3.fromRGB(52, 52, 58), Salt = Color3.fromRGB(226, 226, 220),
	Sand = Color3.fromRGB(220, 196, 140), Sandstone = Color3.fromRGB(200, 152, 102),
	Slate = Color3.fromRGB(92, 96, 102), Snow = Color3.fromRGB(240, 245, 250),
	Wood = Color3.fromRGB(160, 112, 72), WoodPlanks = Color3.fromRGB(172, 122, 76),
}

local function naturalColor(material: Enum.Material, isVariant: boolean): Color3
	if isVariant then
		return Color3.new(1, 1, 1) -- a texture brings its own colors
	end
	return NATURAL_COLORS[material.Name] or PLAIN
end
local SKIPPED = { Air = true, Water = true } -- not paintable on parts

type Material = {
	Name: string, -- shown under the tile
	Base: Enum.Material,
	Variant: MaterialVariant?, -- a MaterialService texture, or nil for a built-in material
}

type Mode = "Part" | "Model" | "Face"

export type MaterialPainter = {
	Widget: DockWidgetPluginGui,
	destroy: (self: MaterialPainter) -> (),
}

local MaterialPainter = {}

-- Every material: built-in ones first (A to Z), then MaterialService textures.
local function allMaterials(): { Material }
	local list: { Material } = {}
	for _, item in Enum.Material:GetEnumItems() do
		if not SKIPPED[item.Name] then
			table.insert(list, { Name = item.Name, Base = item })
		end
	end
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)
	local variants: { Material } = {}
	for _, item in MaterialService:GetDescendants() do
		if item:IsA("MaterialVariant") then
			table.insert(variants, { Name = item.Name, Base = item.BaseMaterial, Variant = item })
		end
	end
	table.sort(variants, function(a, b)
		return a.Name < b.Name
	end)
	for _, variant in variants do
		table.insert(list, variant)
	end
	return list
end

function MaterialPainter.new(plugin: Plugin, toolbarButton: PluginToolbarButton): MaterialPainter
	local widget = plugin:CreateDockWidgetPluginGui(
		"VisualizedEffectsMaterials",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 370, 540, 300, 320)
	)
	widget.Name = "VisualizedEffectsMaterials"
	widget.Title = "Material Painter"
	widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local root = Ui.new("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = widget })
	Theme.bind(root, "BackgroundColor3", C.MainBackground)

	---------------------------------------------------------------------------
	-- State
	---------------------------------------------------------------------------

	local selected: Material? = nil
	local mode: Mode = "Part"
	local keepColor = true
	local painting = false
	local tiles: { [Material]: TextButton } = {}

	-- The outline that shows what a click would paint.
	local box = Instance.new("SelectionBox")
	box.Name = "VisualizedEffectsPaintPreview"
	box.Color3 = HIGHLIGHT
	box.LineThickness = 0.06
	box.SurfaceColor3 = HIGHLIGHT
	box.SurfaceTransparency = 0.8
	box.Parent = CoreGui
	local faceBox = Instance.new("SurfaceSelection")
	faceBox.Name = "VisualizedEffectsPaintFace"
	faceBox.Color3 = HIGHLIGHT
	faceBox.Transparency = 0.4
	faceBox.Parent = CoreGui

	---------------------------------------------------------------------------
	-- Header: search, Apply to, Keep color
	---------------------------------------------------------------------------

	local header = Ui.new("Frame", {
		Size = UDim2.new(1, 0, 0, 92),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 6) }),
	})
	Theme.bind(header, "BackgroundColor3", C.MainBackground)

	local search = Ui.textBox({
		PlaceholderText = "Search materials",
		Text = "",
		Size = UDim2.new(1, 0, 0, 22),
		Parent = header,
	})
	search.BackgroundTransparency = 0
	Theme.bind(search, "BackgroundColor3", C.InputFieldBackground)
	Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 6), Parent = search })

	local modeRow = Ui.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 0, 24),
		Parent = header,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	Ui.label({ Text = "Apply to", TextSize = 13, Size = UDim2.fromOffset(56, 24), Parent = modeRow })

	-- A small segmented switch: the chosen mode is drawn blue.
	local modeButtons: { [Mode]: TextButton } = {}
	local function refreshModes(): ()
		for name, button in modeButtons do
			local chosen = name == mode
			Theme.bind(button, "BackgroundColor3", if chosen then C.MainButton else C.Button)
			Theme.bind(button, "TextColor3", if chosen then C.BrightText else C.ButtonText)
		end
	end
	for order, name in { "Part", "Model", "Face" } :: { Mode } do
		local button = Ui.new("TextButton", {
			Text = name,
			AutoButtonColor = false,
			FontFace = Theme.Font,
			TextSize = Theme.TextSize,
			LayoutOrder = order,
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(54, 22),
			Parent = modeRow,
		}, {
			Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
		})
		button.MouseEnter:Connect(function()
			Sounds.hover()
		end)
		button.Activated:Connect(function()
			Sounds.click()
			mode = name
			refreshModes()
		end)
		modeButtons[name] = button
	end

	local keepColorButton: TextButton
	keepColorButton = Ui.button("Keep part color: On", "Flat", function()
		keepColor = not keepColor
		Ui.setButton(keepColorButton, if keepColor then "Keep part color: On" else "Keep part color: Off")
	end)
	keepColorButton.Position = UDim2.fromOffset(-6, 60)
	keepColorButton.Size = UDim2.fromOffset(0, 22)
	keepColorButton.Parent = header

	---------------------------------------------------------------------------
	-- The grid
	---------------------------------------------------------------------------

	local FOOTER = 58
	local grid = Ui.new("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 1, -(92 + FOOTER)),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = root,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 8) }),
		Ui.new("UIGridLayout", {
			CellSize = UDim2.fromOffset(TILE_WIDTH, TILE_HEIGHT),
			CellPadding = UDim2.fromOffset(6, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	Theme.bind(grid, "BackgroundColor3", C.MainBackground)
	Theme.bind(grid, "ScrollBarImageColor3", C.ScrollBar)

	local footer = Ui.new("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, FOOTER),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	})
	Theme.bind(footer, "BackgroundColor3", C.Titlebar)
	local status = Ui.label({
		TextSize = 12,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
		Size = UDim2.new(1, -70, 1, 0),
		Parent = footer,
	})
	local stopButton: TextButton

	local function setStatus(text: string, isError: boolean?): ()
		status.Text = text
		Theme.bind(status, "TextColor3", if isError then C.ErrorText else C.DimmedText)
	end

	local function refreshTiles(): ()
		for material, tile in tiles do
			local stroke = tile:FindFirstChildWhichIsA("UIStroke")
			if stroke then
				stroke.Transparency = if material == selected then 0 else 1
			end
		end
	end

	-- Puts the window back to "not painting" (without touching who has the mouse).
	local function showStopped(): ()
		box.Adornee = nil
		faceBox.Adornee = nil
		stopButton:SetAttribute("Enabled", false)
		setStatus(if selected then `Picked {selected.Name}. Click it again (or another tile) to paint.` else "Pick a material, then click parts in the 3D view to paint them.")
	end

	local function stopPainting(): ()
		if painting then
			painting = false
			ToolOwner.release(plugin, "Painter")
		end
		showStopped()
	end

	local function startPainting(): ()
		painting = true
		-- Another of the plugin's 3D tools (Building mode) stops when the painter takes the mouse.
		ToolOwner.activate(plugin, "Painter", function()
			painting = false
			showStopped()
		end)
		stopButton:SetAttribute("Enabled", true)
		setStatus(`Painting with {(selected :: Material).Name}: click parts. Alt+click picks up a part's material. Right-click or Stop to finish.`)
	end

	stopButton = Ui.button("Stop", "Normal", stopPainting)
	stopButton.AnchorPoint = Vector2.new(1, 0.5)
	stopButton.Position = UDim2.fromScale(1, 0.5)
	stopButton.Parent = footer

	-- One tile: a little 3D block in the material, with its name under it.
	local function makeTile(material: Material, order: number): TextButton
		local tile = Ui.new("TextButton", {
			Name = material.Name,
			Text = "",
			AutoButtonColor = false,
			LayoutOrder = order,
			BorderSizePixel = 0,
		}, {
			Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
		})
		Theme.bind(tile, "BackgroundColor3", C.Item)
		local stroke = Ui.new("UIStroke", { Thickness = 2, Transparency = 1, Parent = tile })
		Theme.bind(stroke, "Color", C.MainButton)

		local view = Ui.new("ViewportFrame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(3, 3),
			Size = UDim2.new(1, -6, 0, TILE_WIDTH - 10),
			Ambient = Color3.fromRGB(120, 120, 125),
			LightColor = Color3.fromRGB(255, 252, 245),
			LightDirection = Vector3.new(-1, -1.4, -0.8),
			Parent = tile,
		}) :: ViewportFrame
		local block = Instance.new("Part")
		block.Size = Vector3.new(4, 4, 4)
		block.Material = material.Base
		if material.Variant then
			block.MaterialVariant = material.Variant.Name
		end
		block.Color = naturalColor(material.Base, material.Variant ~= nil)
		-- Seen from close up so the texture's pattern fills most of the tile.
		block.CFrame = CFrame.Angles(math.rad(-22), math.rad(32), 0)
		block.Parent = view
		local camera = Instance.new("Camera")
		camera.FieldOfView = 40
		camera.CFrame = CFrame.lookAt(Vector3.new(0, 1.3, 9.4), Vector3.zero)
		camera.Parent = view
		view.CurrentCamera = camera

		local name = Ui.label({
			Text = material.Name,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.new(0, 2, 1, -20),
			Size = UDim2.new(1, -4, 0, 18),
			Parent = tile,
		})
		if material.Variant then
			Theme.bind(name, "TextColor3", C.LinkText)
		end

		tile.MouseEnter:Connect(function()
			Sounds.hover()
		end)
		tile.Activated:Connect(function()
			Sounds.click()
			selected = material
			refreshTiles()
			startPainting()
		end)
		tile.Parent = grid
		tiles[material] = tile
		return tile
	end

	local function buildGrid(): ()
		for _, child in grid:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		table.clear(tiles)
		for order, material in allMaterials() do
			makeTile(material, order)
		end
		refreshTiles()
	end

	search:GetPropertyChangedSignal("Text"):Connect(function()
		local filter = string.lower(search.Text)
		for material, tile in tiles do
			tile.Visible = filter == "" or string.find(string.lower(material.Name), filter, 1, true) ~= nil
		end
	end)

	---------------------------------------------------------------------------
	-- Painting
	---------------------------------------------------------------------------

	local function paintable(target: Instance?): BasePart?
		if target and target:IsA("BasePart") and not target.Locked and not target:IsA("Terrain") then
			return target
		end
		return nil
	end

	-- The parts a click on `part` would paint.
	local function partsFor(part: BasePart): { BasePart }
		if mode == "Model" then
			local model = part:FindFirstAncestorWhichIsA("Model")
			if model and model ~= workspace then
				local parts: { BasePart } = {}
				for _, descendant in model:GetDescendants() do
					if descendant:IsA("BasePart") and not descendant.Locked then
						table.insert(parts, descendant)
					end
				end
				return parts
			end
		end
		return { part }
	end

	local function apply(part: BasePart, face: Enum.NormalId): ()
		local material = selected
		if not material then
			return
		end
		if mode == "Face" then
			local variant = material.Variant
			if not variant or variant.ColorMap == "" then
				setStatus("Built-in materials always cover a whole part. To paint one face, pick a texture from MaterialService (the blue names at the end of the list).", true)
				return
			end
			local recording = ChangeHistoryService:TryBeginRecording(`Paint {variant.Name} on {part.Name}`)
			local name = FACE_TEXTURE_PREFIX .. face.Name
			local existing = part:FindFirstChild(name)
			local texture = if existing and existing:IsA("Texture") then existing else Instance.new("Texture")
			texture.Name = name
			texture.Face = face
			texture.Texture = variant.ColorMap
			texture.StudsPerTileU = variant.StudsPerTile
			texture.StudsPerTileV = variant.StudsPerTile
			texture.Color3 = if keepColor then part.Color else Color3.new(1, 1, 1)
			texture.Parent = part
			if recording then
				ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
			end
			return
		end

		local parts = partsFor(part)
		local recording = ChangeHistoryService:TryBeginRecording(`Paint {material.Name} on {#parts} part{if #parts == 1 then "" else "s"}`)
		for _, target in parts do
			target.Material = material.Base
			target.MaterialVariant = if material.Variant then material.Variant.Name else ""
			if not keepColor then
				target.Color = naturalColor(material.Base, material.Variant ~= nil)
			end
		end
		if recording then
			ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
		end
	end

	-- Alt+click: pick up the clicked part's material.
	local function pickFrom(part: BasePart): ()
		for material, _ in tiles do
			local sameVariant = (material.Variant and material.Variant.Name or "") == part.MaterialVariant
			if material.Base == part.Material and sameVariant then
				selected = material
				refreshTiles()
				setStatus(`Picked up {material.Name}. Click parts to paint with it.`)
				return
			end
		end
	end

	local mouse = plugin:GetMouse()
	local connections: { RBXScriptConnection } = {}

	table.insert(connections, mouse.Move:Connect(function()
		if not painting then
			return
		end
		local part = paintable(mouse.Target)
		if not part then
			box.Adornee = nil
			faceBox.Adornee = nil
		elseif mode == "Face" then
			box.Adornee = nil
			faceBox.Adornee = part
			faceBox.TargetSurface = mouse.TargetSurface
		elseif mode == "Model" then
			faceBox.Adornee = nil
			local model = part:FindFirstAncestorWhichIsA("Model")
			box.Adornee = if model and model ~= workspace then model else part
		else
			faceBox.Adornee = nil
			box.Adornee = part
		end
	end))

	table.insert(connections, mouse.Button1Down:Connect(function()
		if not painting then
			return
		end
		local part = paintable(mouse.Target)
		if not part then
			return
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) or UserInputService:IsKeyDown(Enum.KeyCode.RightAlt) then
			pickFrom(part)
			return
		end
		Sounds.click()
		apply(part, mouse.TargetSurface)
	end))

	table.insert(connections, mouse.Button2Down:Connect(function()
		if painting then
			stopPainting()
		end
	end))

	-- Another tool (Select, Move...) was picked in Studio: stop painting.
	table.insert(connections, plugin.Deactivation:Connect(function()
		if painting and not ToolOwner.justSwitched() then
			painting = false
			ToolOwner.lost()
			stopPainting()
		end
	end))

	widget:GetPropertyChangedSignal("Enabled"):Connect(function()
		toolbarButton:SetActive(widget.Enabled)
		if widget.Enabled then
			buildGrid() -- picks up textures added to MaterialService since last time
			refreshModes()
			stopPainting()
		else
			stopPainting()
		end
	end)
	toolbarButton.Click:Connect(function()
		widget.Enabled = not widget.Enabled
	end)

	refreshModes()
	stopPainting()

	local painter = {}
	painter.Widget = widget
	function painter.destroy(_self: any): ()
		stopPainting()
		for _, connection in connections do
			connection:Disconnect()
		end
		box:Destroy()
		faceBox:Destroy()
	end
	return painter :: any
end

return MaterialPainter
