--!strict
--[[
	BuildPanels
	===========
	The two halves of the Building window, made to look and feel like
	Studio's own Explorer and Properties (and the Effects window's):

	  Explorer    a tree: folders with arrows, rows with icons, a filter box.
	              Click a row to select it; double-click (or the ▶ that shows
	              on hover) runs an action row.
	  Properties  collapsible categories of name | value rows, with the same
	              editors as the Effects window (numbers, checkboxes, colors,
	              dropdowns, gradients...). Changed-from-default names are bold.
]]

local StudioService = game:GetService("StudioService")

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Editors = require(script.Parent.Editors)
local Icons = require(script.Parent.Icons)
local Sounds = require(script.Parent.Sounds)

local C = Theme.Color
local M = Theme.Modifier

local ROW_HEIGHT = 22
local INDENT = 14
local SEARCH_HEIGHT = 26
local NAME_COLUMN = 0.48

local BuildPanels = {}

type Tooltip = { attach: (self: any, target: GuiObject, getText: () -> string) -> (), hide: (self: any) -> () }

-- Studio's own class icon (the ones in its Explorer), or nil.
local iconCache: { [string]: any } = {}
local function classIcon(className: string): any
	if iconCache[className] == nil then
		local ok, icon = pcall(function()
			return StudioService:GetClassIcon(className)
		end)
		iconCache[className] = if ok and icon then icon else false
	end
	return iconCache[className] or nil
end

local function searchBar(parent: Instance, placeholder: string): (Frame, TextBox)
	local bar = Ui.new("Frame", {
		Name = "Search",
		Size = UDim2.new(1, 0, 0, SEARCH_HEIGHT),
		BorderSizePixel = 0,
		Parent = parent,
	})
	Theme.bind(bar, "BackgroundColor3", C.MainBackground)
	local icon = Ui.icon(Icons.Search, 14, C.DimmedText)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 8, 0.5, 0)
	icon.Parent = bar
	local box = Ui.textBox({
		Name = "SearchBox",
		PlaceholderText = placeholder,
		Text = "",
		Size = UDim2.new(1, -36, 0, 20),
		Position = UDim2.new(0, 28, 0.5, -10),
		Parent = bar,
	})
	Ui.line({ Size = UDim2.new(1, 0, 0, 1), Position = UDim2.new(0, 0, 1, -1), Parent = bar })
	return bar, box
end

---------------------------------------------------------------------------
-- Explorer
---------------------------------------------------------------------------

export type ExplorerItem = {
	Id: string,
	Name: string,
	Parent: string?, -- folder id
	Folder: boolean?,
	ClassIcon: string?, -- a Studio class name for the icon ("Folder", "Tool"...)
	Runnable: boolean?, -- shows ▶ on hover; double-click runs it
	Tooltip: string?,
	Keywords: string?, -- extra words the filter matches
	Thumbnail: ((ViewportFrame) -> ())?, -- draws a tiny 3D icon (shapes)
}

type Row = {
	Item: ExplorerItem,
	Button: TextButton,
	Depth: number,
	Arrow: TextLabel?,
	Label: TextLabel,
	Children: { Row },
	ParentRow: Row?,
	Run: TextButton?,
	View: ViewportFrame?,
	Drawn: boolean,
}

export type Explorer = {
	Frame: Frame,
	List: ScrollingFrame,
	Rows: { [string]: Row },
	Order: { Row },
	Expanded: { [string]: boolean },
	Selected: string?,
	Filter: string,
	OnSelect: (string) -> (),
	OnRun: (string) -> (),
	add: (self: Explorer, item: ExplorerItem) -> (),
	select: (self: Explorer, id: string?) -> (),
	expand: (self: Explorer, id: string, open: boolean) -> (),
	refresh: (self: Explorer) -> (),
	drawThumbnails: (self: Explorer) -> (),
}

local Explorer = {}
Explorer.__index = Explorer

function BuildPanels.newExplorer(parent: GuiObject, tooltip: Tooltip, onSelect: (string) -> (), onRun: (string) -> ()): Explorer
	local frame = Ui.new("Frame", { Name = "Explorer", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = parent })
	local _, box = searchBar(frame, "Filter shapes and tools")
	local list = Ui.new("ScrollingFrame", {
		Name = "Tree",
		Position = UDim2.fromOffset(0, SEARCH_HEIGHT),
		Size = UDim2.new(1, 0, 1, -SEARCH_HEIGHT),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = frame,
	}, {
		Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	Theme.bind(list, "BackgroundColor3", C.MainBackground)
	Theme.bind(list, "ScrollBarImageColor3", C.ScrollBar)

	local self = setmetatable({
		Frame = frame,
		List = list,
		Rows = {},
		Order = {},
		Expanded = {},
		Selected = nil,
		Filter = "",
		OnSelect = onSelect,
		OnRun = onRun,
		Tooltip = tooltip,
	}, Explorer) :: any

	box:GetPropertyChangedSignal("Text"):Connect(function()
		self.Filter = string.lower(box.Text)
		self:refresh()
	end)
	-- Scrolling moves rows out from under the mouse without a "leave": drop any tooltip.
	list:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		tooltip:hide()
	end)
	return self
end

-- Paints a row: selected rows use Studio's selection color.
local function paintRow(row: Row, selected: boolean, hovered: boolean): ()
	local modifier = if selected then M.Selected elseif hovered then M.Hover else M.Default
	Theme.bind(row.Button, "BackgroundColor3", C.Item, modifier)
	Theme.bind(row.Label, "TextColor3", C.MainText, if selected then M.Selected else M.Default)
end

function Explorer.add(self: any, item: ExplorerItem): ()
	local parentRow: Row? = if item.Parent then self.Rows[item.Parent] else nil
	local depth = if parentRow then parentRow.Depth + 1 else 0
	local left = 6 + depth * INDENT

	local button = Ui.new("TextButton", {
		Name = item.Id,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = #self.Order + 1,
		Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
		BorderSizePixel = 0,
		Parent = self.List,
	}) :: TextButton

	local arrow: TextLabel? = nil
	if item.Folder then
		arrow = Ui.label({
			Name = "Arrow",
			TextSize = 8,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.new(0, 12, 1, 0),
			Position = UDim2.fromOffset(left, 0),
			Parent = button,
		})
		Theme.bind(arrow :: TextLabel, "TextColor3", C.DimmedText)
	end

	local iconLeft = left + 14
	local view: ViewportFrame? = nil
	if item.Thumbnail then
		view = Ui.new("ViewportFrame", {
			Name = "Icon",
			BackgroundTransparency = 1,
			Size = UDim2.fromOffset(18, 18),
			Position = UDim2.new(0, iconLeft - 1, 0.5, -9),
			Ambient = Color3.fromRGB(140, 140, 150),
			LightColor = Color3.fromRGB(255, 250, 240),
			LightDirection = Vector3.new(-1, -1.5, -0.7),
			Parent = button,
		})
	elseif item.ClassIcon then
		local icon = classIcon(item.ClassIcon)
		if icon then
			Ui.new("ImageLabel", {
				Name = "Icon",
				BackgroundTransparency = 1,
				Image = icon.Image,
				ImageRectOffset = icon.ImageRectOffset,
				ImageRectSize = icon.ImageRectSize,
				Size = UDim2.fromOffset(16, 16),
				Position = UDim2.new(0, iconLeft, 0.5, -8),
				Parent = button,
			})
		end
	end

	local label = Ui.label({
		Name = "Name",
		Text = item.Name,
		Size = UDim2.new(1, -(iconLeft + 22 + 26), 1, 0),
		Position = UDim2.fromOffset(iconLeft + 22, 0),
		Parent = button,
	})
	if item.Folder then
		label.FontFace = Theme.FontBold
	end

	local run: TextButton? = nil
	if item.Runnable then
		-- A ▶ play button (Studio's font has ▶; drawn as text so it follows the theme).
		local runButton = Ui.new("TextButton", {
			Name = "Run",
			Text = "▶",
			FontFace = Theme.Font,
			TextSize = 11,
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Visible = false,
			AnchorPoint = Vector2.new(1, 0.5),
			Size = UDim2.fromOffset(18, 18),
			Position = UDim2.new(1, -8, 0.5, 0),
			Parent = button,
		}) :: TextButton
		Theme.bind(runButton, "TextColor3", C.DimmedText)
		runButton.MouseEnter:Connect(function()
			Theme.bind(runButton, "TextColor3", C.MainButton)
			Sounds.hover()
		end)
		runButton.MouseLeave:Connect(function()
			Theme.bind(runButton, "TextColor3", C.DimmedText)
		end)
		runButton.Activated:Connect(function()
			Sounds.click()
			self:select(item.Id)
			self.OnRun(item.Id)
		end)
		run = runButton
	end

	local row: Row = {
		Item = item,
		Button = button,
		Depth = depth,
		Arrow = arrow,
		Label = label,
		Children = {},
		ParentRow = parentRow,
		Run = run,
		View = view,
		Drawn = false,
	}
	if parentRow then
		table.insert(parentRow.Children, row)
	end
	self.Rows[item.Id] = row
	table.insert(self.Order, row)
	paintRow(row, false, false)

	if item.Tooltip then
		self.Tooltip:attach(button, function()
			return item.Tooltip :: string
		end)
	end

	local lastClick = 0
	button.MouseEnter:Connect(function()
		paintRow(row, self.Selected == item.Id, true)
		if run then
			run.Visible = true
		end
	end)
	button.MouseLeave:Connect(function()
		paintRow(row, self.Selected == item.Id, false)
		if run then
			run.Visible = false
		end
	end)
	button.Activated:Connect(function()
		local now = os.clock()
		local double = now - lastClick < 0.35
		lastClick = now
		if item.Folder then
			Sounds.click()
			self:expand(item.Id, not self.Expanded[item.Id])
			return
		end
		Sounds.click()
		self:select(item.Id)
		self.OnSelect(item.Id)
		if double and item.Runnable then
			self.OnRun(item.Id)
		end
	end)
end

function Explorer.expand(self: any, id: string, open: boolean): ()
	self.Expanded[id] = open
	self:refresh()
end

function Explorer.select(self: any, id: string?): ()
	local old = self.Selected and self.Rows[self.Selected]
	self.Selected = id
	if old then
		paintRow(old, false, false)
	end
	local row = id and self.Rows[id]
	if row then
		paintRow(row, true, false)
		-- Open the folders above it so it can be seen.
		local up = row.ParentRow
		local changed = false
		while up do
			if not self.Expanded[up.Item.Id] then
				self.Expanded[up.Item.Id] = true
				changed = true
			end
			up = up.ParentRow
		end
		if changed then
			self:refresh()
		end
	end
end

-- Shows the rows that should be seen: inside open folders, or (while filtering) matches and their folders.
function Explorer.refresh(self: any): ()
	local filter = self.Filter
	local matches: { [Row]: boolean } = {}
	if filter ~= "" then
		for _, row in self.Order do
			local item = row.Item
			local text = string.lower(item.Name .. " " .. (item.Keywords or ""))
			if not item.Folder and string.find(text, filter, 1, true) then
				matches[row] = true
				local up = row.ParentRow
				while up do
					matches[up] = true
					up = up.ParentRow
				end
			end
		end
	end
	for _, row in self.Order do
		local visible: boolean
		if filter ~= "" then
			visible = matches[row] == true
		else
			visible = true
			local up = row.ParentRow
			while up do
				if not self.Expanded[up.Item.Id] then
					visible = false
					break
				end
				up = up.ParentRow
			end
		end
		row.Button.Visible = visible
		if row.Arrow then
			local open = filter ~= "" or self.Expanded[row.Item.Id]
			row.Arrow.Text = if open then "▼" else "▶"
		end
	end
	self:drawThumbnails()
end

-- Draws the tiny 3D icons of rows that are showing (once each, a few per frame).
function Explorer.drawThumbnails(self: any): ()
	if self.Drawing then
		return
	end
	self.Drawing = true
	task.spawn(function()
		for _, row in self.Order do
			if row.View and not row.Drawn and row.Button.Visible then
				row.Drawn = true
				pcall(row.Item.Thumbnail, row.View)
				task.wait()
			end
		end
		self.Drawing = false
	end)
end

---------------------------------------------------------------------------
-- Properties
---------------------------------------------------------------------------

export type Property = {
	Name: string,
	Default: any, -- decides the editor (number, boolean, Color3, Vector3, EnumItem, ColorSequence, string)
	Min: number?,
	Max: number?,
	Options: { string }?,
	Choices: string?, -- "Texture" = MaterialService textures
	Description: string,
	get: () -> any,
	set: (any) -> (),
	Plain: boolean?, -- never shown bold
}

export type Category = { Name: string, Rows: { Property } }

export type Properties = {
	Frame: Frame,
	List: ScrollingFrame,
	show: (self: Properties, categories: { Category }) -> (),
	refresh: (self: Properties) -> (),
}

local Properties = {}
Properties.__index = Properties

function BuildPanels.newProperties(parent: GuiObject, layer: Frame, widget: DockWidgetPluginGui, tooltip: Tooltip, onChanged: () -> ()): Properties
	local frame = Ui.new("Frame", { Name = "Properties", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = parent })
	local _, box = searchBar(frame, "Search properties")
	local list = Ui.new("ScrollingFrame", {
		Name = "List",
		Position = UDim2.fromOffset(0, SEARCH_HEIGHT),
		Size = UDim2.new(1, 0, 1, -SEARCH_HEIGHT),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = frame,
	}, {
		Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	Theme.bind(list, "BackgroundColor3", C.MainBackground)
	Theme.bind(list, "ScrollBarImageColor3", C.ScrollBar)

	local self = setmetatable({
		Frame = frame,
		List = list,
		Layer = layer,
		Widget = widget,
		Tooltip = tooltip,
		OnChanged = onChanged,
		Collapsed = {},
		Refreshers = {},
		Groups = {},
		Filter = "",
	}, Properties) :: any

	box:GetPropertyChangedSignal("Text"):Connect(function()
		self.Filter = string.lower(box.Text)
		self:applyVisibility()
	end)
	list:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		tooltip:hide()
	end)
	return self
end

local function describe(value: any): string
	local kind = typeof(value)
	if kind == "number" then
		return Editors.formatNumber(value)
	elseif kind == "boolean" then
		return if value then "On" else "Off"
	elseif kind == "EnumItem" then
		return value.Name
	elseif kind == "Color3" then
		return "#" .. value:ToHex()
	elseif kind == "Vector3" then
		return `{Editors.formatNumber(value.X)}, {Editors.formatNumber(value.Y)}, {Editors.formatNumber(value.Z)}`
	elseif kind == "ColorSequence" then
		return `a gradient of {#value.Keypoints} colors`
	elseif value == "" then
		return "None"
	end
	return tostring(value)
end

local function same(a: any, b: any): boolean
	if typeof(a) == "ColorSequence" and typeof(b) == "ColorSequence" then
		local pa, pb = a.Keypoints, b.Keypoints
		if #pa ~= #pb then
			return false
		end
		for index, point in pa do
			if point.Time ~= pb[index].Time or point.Value ~= pb[index].Value then
				return false
			end
		end
		return true
	end
	return a == b
end

function Properties.show(self: any, categories: { Category }): ()
	for _, child in self.List:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	table.clear(self.Refreshers)
	table.clear(self.Groups)

	local order = 0
	for _, category in categories do
		order += 1
		local header = Ui.new("TextButton", {
			Name = "Category_" .. category.Name,
			Text = "",
			AutoButtonColor = false,
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, Theme.RowHeight),
			BorderSizePixel = 0,
			Parent = self.List,
		}) :: TextButton
		Theme.bind(header, "BackgroundColor3", C.CategoryItem)
		local arrow = Ui.label({
			Text = "",
			TextSize = 8,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.new(0, 12, 1, 0),
			Position = UDim2.fromOffset(4, 0),
			Parent = header,
		})
		Theme.bind(arrow, "TextColor3", C.DimmedText)
		Ui.label({ Text = category.Name, FontFace = Theme.FontBold, Size = UDim2.new(1, -24, 1, 0), Position = UDim2.fromOffset(18, 0), Parent = header })

		local group = { Name = category.Name, Header = header, Arrow = arrow, Rows = {}, Names = {} }
		table.insert(self.Groups, group)
		header.Activated:Connect(function()
			Sounds.click()
			self.Collapsed[category.Name] = not self.Collapsed[category.Name]
			self:applyVisibility()
		end)

		for _, property in category.Rows do
			order += 1
			local row = Ui.new("Frame", {
				Name = property.Name,
				LayoutOrder = order,
				Size = UDim2.new(1, 0, 0, Theme.RowHeight),
				BorderSizePixel = 0,
				Parent = self.List,
			})
			Theme.bind(row, "BackgroundColor3", C.MainBackground)
			local nameLabel = Ui.label({
				Text = property.Name,
				Size = UDim2.new(NAME_COLUMN, -Theme.Indent - 4, 1, 0),
				Position = UDim2.fromOffset(Theme.Indent, 0),
				Active = true,
				Parent = row,
			})
			Ui.line({ Size = UDim2.new(0, 1, 1, 0), Position = UDim2.fromScale(NAME_COLUMN, 0), Parent = row })
			Ui.line({ Size = UDim2.new(1, 0, 0, 1), Position = UDim2.new(0, 0, 1, -1), BackgroundTransparency = 0.6, Parent = row })
			local valueArea = Ui.new("Frame", {
				Name = "Value",
				BackgroundTransparency = 1,
				Size = UDim2.new(1 - NAME_COLUMN, -2, 1, 0),
				Position = UDim2.new(NAME_COLUMN, 1, 0, 0),
				Parent = row,
			})

			local function setValue(value: any)
				property.set(value)
				self.OnChanged()
			end
			local refreshEditor = Editors.create(property :: any, {
				Frame = valueArea,
				Layer = self.Layer,
				Widget = self.Widget,
				getValue = property.get,
				setValue = setValue,
				setValues = function(values: { [string]: any })
					if values[property.Name] ~= nil then
						setValue(values[property.Name])
					end
				end,
			})
			local function refresh()
				refreshEditor()
				local plain = property.Plain or same(property.get(), property.Default)
				nameLabel.FontFace = if plain then Theme.Font else Theme.FontBold
			end
			refresh()
			table.insert(self.Refreshers, refresh)

			self.Tooltip:attach(nameLabel, function()
				local grey = Theme.get(C.DimmedText):ToHex()
				local range = if property.Min and property.Max
					then `Range: {Editors.formatNumber(property.Min)} to {Editors.formatNumber(property.Max)}   ·   `
					else ""
				return `<b>{property.Name}</b>\n{property.Description}\n<font color="#{grey}">{range}Default: {describe(property.Default)}</font>`
			end)
			row.MouseEnter:Connect(function()
				Theme.bind(row, "BackgroundColor3", C.Item, M.Hover)
			end)
			row.MouseLeave:Connect(function()
				Theme.bind(row, "BackgroundColor3", C.MainBackground)
			end)
			table.insert(group.Rows, row)
			table.insert(group.Names, string.lower(property.Name))
		end
	end
	self:applyVisibility()
end

function Properties.applyVisibility(self: any): ()
	local filter = self.Filter
	for _, group in self.Groups do
		local categoryMatches = filter ~= "" and string.find(string.lower(group.Name), filter, 1, true) ~= nil
		local any = false
		for index, row in group.Rows do
			local visible = if filter == ""
				then not self.Collapsed[group.Name]
				else categoryMatches or string.find(group.Names[index], filter, 1, true) ~= nil
			row.Visible = visible
			any = any or visible
		end
		group.Header.Visible = filter == "" or any
		group.Arrow.Text = if self.Collapsed[group.Name] and filter == "" then "▶" else "▼"
	end
end

function Properties.refresh(self: any): ()
	for _, refresh in self.Refreshers do
		refresh()
	end
end

return BuildPanels
