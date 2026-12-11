--!strict
--[[
	PropertiesPanel
	===============
	The bottom half of the plugin: every setting of the selected effect,
	grouped into collapsible sections, looking just like Studio's Properties.

	  • Hover a setting's name to see what it does.
	  • Settings you changed from the default are shown in bold.
	  • The list is built from the runtime's Settings module, so adding a new
	    setting there makes it show up here automatically.
	  • Under the search box: a Preset menu (ready-made looks), Copy and Paste
	    (settings from one effect to another of the same kind), and the key /
	    all settings switch (Simple mode shows only the few settings most
	    people need; searching always looks through all of them).
]]

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Editors = require(script.Parent.Editors)
local Icons = require(script.Parent.Icons)
local Session = require(script.Parent.Session)

local C = Theme.Color
local M = Theme.Modifier

-- How much of the row the name column takes (the rest is the value).
local NAME_COLUMN = 0.48

type Setting = {
	Name: string,
	Category: string,
	Default: any,
	Min: number?,
	Max: number?,
	Description: string,
	Choices: string?,
	Options: { string }?,
	Hidden: boolean?,
	Simple: boolean?,
}

type Preset = { Name: string, Values: { [string]: any } }

export type Options = {
	Advanced: boolean, -- start showing every setting (true) or only the key ones (false)
	OnAdvancedChanged: (boolean) -> (), -- so the choice can be remembered
	Flash: (string, boolean?) -> (), -- shows a short message in the footer
}

-- Copied settings (Copy / Paste), shared by every Properties panel.
local clipboard: { Schema: { Setting }, Values: { [string]: any } }? = nil

type Tooltip = {
	attach: (self: any, target: GuiObject, getText: () -> string) -> (),
}

-- One category and its rows, for collapsing and searching.
type Group = {
	Category: string,
	Header: TextButton,
	Rows: { Frame },
	Names: { string }, -- lower-case setting names, same order as Rows
	Simple: { boolean }, -- shown in Simple mode? (same order as Rows)
}

-- Icons for categories that have a fitting one.
local CATEGORY_ICONS: { [string]: string } = {
	Performance = Icons.Performance,
	Lightning = Icons.Lightning,
	Flakes = Icons.Snow,
	["Build-up"] = Icons.Snow,
	Leaves = Icons.Leaves,
	Drops = Icons.WaterDrop,
	Splashes = Icons.WaterDrop,
	Splash = Icons.WaterDrop,
	Water = Icons.WaterDrop,
	Surface = Icons.WaterDrop,
	Waves = Icons.WaterDrop,
	Foam = Icons.WaterDrop,
	Mist = Icons.Fog,
	Camera = Icons.Visualize,
	Motion = Icons.Speed,
}

local SEARCH_HEIGHT = 26
local TOOLS_HEIGHT = 28
local HEADER_AREA = SEARCH_HEIGHT + TOOLS_HEIGHT

export type PropertiesPanel = {
	List: ScrollingFrame,
	Layer: Frame,
	Widget: DockWidgetPluginGui,
	Tooltip: Tooltip,
	Target: BasePart?, -- the effect whose values are shown
	Targets: { BasePart }, -- every selected effect of the same kind: a change sets them all
	Refreshers: { [string]: () -> () },
	Collapsed: { [string]: boolean },
	TargetConnection: RBXScriptConnection?,
	Filter: string, -- lower-case search text ("" = show everything)
	Groups: { Group },
	SearchBox: TextBox,
	Advanced: boolean,
	Schema: { Setting }?,
	Presets: { Preset },
	RefreshPresetMenu: () -> (),
	Options: Options,
	AdvancedButton: TextButton,
	applyVisibility: (self: PropertiesPanel) -> (),
	buildTools: (self: PropertiesPanel, parent: GuiObject) -> (),
	applyPreset: (self: PropertiesPanel, name: string) -> (),
	copySettings: (self: PropertiesPanel) -> (),
	pasteSettings: (self: PropertiesPanel) -> (),
	setTarget: (self: PropertiesPanel, target: BasePart?, schema: { Setting }?, group: { BasePart }?, presets: { Preset }?) -> (),
}

local PropertiesPanel = {}
PropertiesPanel.__index = PropertiesPanel

function PropertiesPanel.new(parent: GuiObject, layer: Frame, widget: DockWidgetPluginGui, tooltip: Tooltip, options: Options): PropertiesPanel
	-- Search bar: type to show only the settings whose name matches.
	local searchBar = Ui.new("Frame", {
		Name = "Search",
		Size = UDim2.new(1, 0, 0, SEARCH_HEIGHT),
		BorderSizePixel = 0,
		Parent = parent,
	})
	Theme.bind(searchBar, "BackgroundColor3", C.MainBackground)
	local searchIcon = Ui.icon(Icons.Search, 14, C.DimmedText)
	searchIcon.AnchorPoint = Vector2.new(0, 0.5)
	searchIcon.Position = UDim2.new(0, 8, 0.5, 0)
	searchIcon.Parent = searchBar
	local searchBox = Ui.textBox({
		Name = "SearchBox",
		PlaceholderText = "Search settings",
		Text = "",
		Size = UDim2.new(1, -36, 0, 20),
		Position = UDim2.new(0, 28, 0.5, -10),
		Parent = searchBar,
	})
	Ui.line({ Size = UDim2.new(1, 0, 0, 1), Position = UDim2.new(0, 0, 1, -1), Parent = searchBar })

	local list = Ui.new("ScrollingFrame", {
		Name = "PropertiesList",
		Position = UDim2.fromOffset(0, HEADER_AREA),
		Size = UDim2.new(1, 0, 1, -HEADER_AREA),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = parent,
	}, {
		Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	Theme.bind(list, "BackgroundColor3", C.MainBackground)
	Theme.bind(list, "ScrollBarImageColor3", C.ScrollBar)

	local self = setmetatable({
		List = list,
		Layer = layer,
		Widget = widget,
		Tooltip = tooltip,
		Target = nil,
		Targets = {},
		Refreshers = {},
		Collapsed = {},
		TargetConnection = nil,
		Filter = "",
		Groups = {},
		SearchBox = searchBox,
		Advanced = options.Advanced,
		Schema = nil,
		Presets = {},
		RefreshPresetMenu = function() end, -- set by buildTools
		Options = options,
		AdvancedButton = nil :: any,
	}, PropertiesPanel) :: any

	self:buildTools(parent)

	searchBox:GetPropertyChangedSignal("Text"):Connect(function()
		self.Filter = string.lower(searchBox.Text)
		self:applyVisibility()
	end)

	self:setTarget(nil, nil)
	return self
end

-- Turns a value into short text for the tooltip ("1, 0.5, 1", "SmoothPlastic", ...).
local function describeValue(value: any): string
	local kind = typeof(value)
	if kind == "number" then
		return Editors.formatNumber(value)
	elseif kind == "Vector3" then
		return `{Editors.formatNumber(value.X)}, {Editors.formatNumber(value.Y)}, {Editors.formatNumber(value.Z)}`
	elseif kind == "Color3" then
		return string.format("%d, %d, %d", math.round(value.R * 255), math.round(value.G * 255), math.round(value.B * 255))
	elseif kind == "EnumItem" then
		return value.Name
	elseif kind == "ColorSequence" then
		return `a gradient of {#value.Keypoints} colors`
	elseif value == "" then
		return "None"
	end
	return tostring(value)
end

-- How a script would set this setting, e.g. effect:Set("Intensity", 100).
local function scriptExample(setting: Setting): string
	local value = setting.Default
	local kind = typeof(value)
	local text: string
	if kind == "string" then
		text = `"{value}"`
	elseif kind == "boolean" or kind == "number" then
		text = tostring(value)
	elseif kind == "Vector3" then
		text = `Vector3.new({describeValue(value)})`
	elseif kind == "Color3" or kind == "ColorSequence" then
		text = "Color3.fromRGB(255, 120, 0)"
	elseif kind == "EnumItem" then
		text = tostring(value)
	else
		text = "..."
	end
	return `effect:Set("{setting.Name}", {text})`
end

-- Tooltip text: name, description, then the allowed range and default in grey,
-- and how to set it from a script.
local function tooltipText(setting: Setting): string
	local grey = Theme.get(C.DimmedText):ToHex()
	local details = `Default: {describeValue(setting.Default)}`
	if setting.Min and setting.Max then
		details = `Range: {Editors.formatNumber(setting.Min)} to {Editors.formatNumber(setting.Max)}   ·   ` .. details
	end
	return `<b>{setting.Name}</b>\n{setting.Description}\n<font color="#{grey}">{details}\nScript: {scriptExample(setting)}</font>`
end

local function clearList(list: ScrollingFrame): ()
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

-- A section header: "▾ Weather". Click to collapse or expand.
local function makeCategoryRow(self: PropertiesPanel, category: string, order: number, onToggle: () -> ()): TextButton
	local row = Ui.new("TextButton", {
		Name = "Category_" .. category,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, Theme.RowHeight),
		BorderSizePixel = 0,
		Parent = self.List,
	})
	Theme.bind(row, "BackgroundColor3", C.CategoryItem)

	-- The arrow is its own small label: Studio's font has ▼ and ▶ but not the
	-- small ▾ ▸ arrows, which would show up as empty boxes.
	local arrow = Ui.label({
		Name = "Arrow",
		TextSize = 8,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(0, 12, 1, 0),
		Position = UDim2.fromOffset(4, 0),
		Parent = row,
	})
	Theme.bind(arrow, "TextColor3", C.DimmedText)

	local iconImage = CATEGORY_ICONS[category]
	local textLeft = 18
	if iconImage then
		local icon = Ui.icon(iconImage, 14)
		icon.AnchorPoint = Vector2.new(0, 0.5)
		icon.Position = UDim2.new(0, 19, 0.5, 0)
		icon.Parent = row
		textLeft = 38
	end

	Ui.label({
		Name = "Label",
		Text = category,
		FontFace = Theme.FontBold,
		Size = UDim2.new(1, -textLeft - 6, 1, 0),
		Position = UDim2.fromOffset(textLeft, 0),
		Parent = row,
	})

	local function redraw()
		arrow.Text = if self.Collapsed[category] then "▶" else "▼"
	end
	redraw()

	row.Activated:Connect(function()
		self.Collapsed[category] = not self.Collapsed[category]
		redraw()
		onToggle()
	end)

	return row
end

-- One setting: name on the left, editor on the right.
local function makeSettingRow(self: PropertiesPanel, target: BasePart, setting: Setting, order: number): Frame
	local row = Ui.new("Frame", {
		Name = setting.Name,
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, Theme.RowHeight),
		BorderSizePixel = 0,
		Parent = self.List,
	})
	Theme.bind(row, "BackgroundColor3", C.MainBackground)

	local nameLabel = Ui.label({
		Name = "SettingName",
		Text = setting.Name,
		Size = UDim2.new(NAME_COLUMN, -Theme.Indent - 4, 1, 0),
		Position = UDim2.fromOffset(Theme.Indent, 0),
		Active = true, -- so it receives hover events for the tooltip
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

	local function getValue(): any
		local value = target:GetAttribute(setting.Name)
		if typeof(value) ~= typeof(setting.Default) then
			return setting.Default
		end
		return value
	end

	local refreshEditor = Editors.create(setting, {
		Frame = valueArea,
		Layer = self.Layer,
		Widget = self.Widget,
		getValue = getValue,
		-- With several effects selected, a change goes to all of them (one Undo step).
		setValue = function(value: any)
			Session.setAttributesOn(self.Targets, { [setting.Name] = value })
		end,
		setValues = function(values: { [string]: any })
			Session.setAttributesOn(self.Targets, values)
		end,
	})

	-- Bold name = changed from the default, like Studio does for modified properties.
	self.Refreshers[setting.Name] = function()
		refreshEditor()
		local isDefault = getValue() == setting.Default
		nameLabel.FontFace = if isDefault then Theme.Font else Theme.FontBold
	end
	self.Refreshers[setting.Name]()

	self.Tooltip:attach(nameLabel, function()
		return tooltipText(setting)
	end)

	row.MouseEnter:Connect(function()
		Theme.bind(row, "BackgroundColor3", C.Item, M.Hover)
	end)
	row.MouseLeave:Connect(function()
		Theme.bind(row, "BackgroundColor3", C.MainBackground)
	end)

	return row
end

-- The row under the search box: Preset menu, Copy, Paste, key / all settings.
function PropertiesPanel.buildTools(self: PropertiesPanel, parent: GuiObject): ()
	local row = Ui.new("Frame", {
		Name = "Tools",
		Position = UDim2.fromOffset(0, SEARCH_HEIGHT),
		Size = UDim2.new(1, 0, 0, TOOLS_HEIGHT),
		BorderSizePixel = 0,
		Parent = parent,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
	})
	Theme.bind(row, "BackgroundColor3", C.MainBackground)
	Ui.line({ Size = UDim2.new(1, 12, 0, 1), Position = UDim2.new(0, -6, 1, -1), Parent = row })

	-- Preset menu (a dropdown, like the ones in Properties).
	local presetFrame = Ui.new("Frame", {
		Name = "Preset",
		Size = UDim2.new(0.42, 0, 0, 22),
		Position = UDim2.new(0, 0, 0.5, -11),
		BorderSizePixel = 0,
		Parent = row,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
	})
	Theme.bind(presetFrame, "BackgroundColor3", C.InputFieldBackground)
	self.RefreshPresetMenu = Editors.dropdown({
		Frame = presetFrame,
		Layer = self.Layer,
		Widget = self.Widget,
		getValue = function()
			return ""
		end,
		setValue = function(name: any)
			self:applyPreset(name)
		end,
		setValues = function() end,
	}, function()
		local choices = {}
		for _, preset in self.Presets do
			table.insert(choices, { Text = preset.Name, Value = preset.Name })
		end
		return choices
	end, function()
		return if #self.Presets > 0 then "Presets..." else "No presets"
	end)
	self.Tooltip:attach(presetFrame, function()
		return "<b>Presets</b>\nReady-made looks for this effect. Picking one sets several settings at once (one Ctrl+Z step); everything else stays as it is."
	end)

	local buttons = Ui.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.58, -6, 1, 0),
		Parent = row,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 2),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	local copyButton = Ui.button("Copy", "Flat", function()
		self:copySettings()
	end)
	copyButton.Size = UDim2.fromOffset(0, 22)
	copyButton.LayoutOrder = 1
	copyButton.Parent = buttons
	self.Tooltip:attach(copyButton, function()
		return "<b>Copy settings</b>\nRemembers every setting of the selected effect, to paste onto another effect of the same kind."
	end)

	local pasteButton = Ui.button("Paste", "Flat", function()
		self:pasteSettings()
	end)
	pasteButton.Size = UDim2.fromOffset(0, 22)
	pasteButton.LayoutOrder = 2
	pasteButton.Parent = buttons
	self.Tooltip:attach(pasteButton, function()
		return "<b>Paste settings</b>\nPuts the copied settings onto the selected effect (all selected effects of the same kind). One Ctrl+Z step."
	end)

	local advancedButton = Ui.button(if self.Advanced then "All" else "Key", "Normal", function()
		self.Advanced = not self.Advanced
		Ui.setButton(self.AdvancedButton, if self.Advanced then "All" else "Key")
		self.Options.OnAdvancedChanged(self.Advanced)
		self:applyVisibility()
	end)
	advancedButton.Size = UDim2.fromOffset(0, 22)
	advancedButton.LayoutOrder = 3
	advancedButton.Parent = buttons
	self.AdvancedButton = advancedButton
	self.Tooltip:attach(advancedButton, function()
		return "<b>Key / All settings</b>\nKey shows only the few settings most people need (Simple mode). All shows every setting. Searching always looks through all of them."
	end)
end

-- Applies a preset's values to every selected effect (one Undo step).
function PropertiesPanel.applyPreset(self: PropertiesPanel, name: string): ()
	for _, preset in self.Presets do
		if preset.Name == name then
			Session.setAttributesOn(self.Targets, preset.Values)
			self.Options.Flash(`Applied the "{name}" preset. Ctrl+Z undoes it.`)
			return
		end
	end
end

function PropertiesPanel.copySettings(self: PropertiesPanel): ()
	local target, schema = self.Target, self.Schema
	if not target or not schema then
		self.Options.Flash("Select an effect first.", true)
		return
	end
	local values: { [string]: any } = {}
	for _, setting in schema do
		local value = target:GetAttribute(setting.Name)
		if value ~= nil then
			values[setting.Name] = value
		end
	end
	clipboard = { Schema = schema, Values = values }
	self.Options.Flash(`Copied the settings of {target.Name}.`)
end

function PropertiesPanel.pasteSettings(self: PropertiesPanel): ()
	local copied = clipboard
	if not copied then
		self.Options.Flash("Nothing copied yet: select an effect and click Copy.", true)
	elseif not self.Schema or copied.Schema ~= self.Schema then
		self.Options.Flash("Those settings are from a different kind of effect.", true)
	else
		Session.setAttributesOn(self.Targets, copied.Values)
		self.Options.Flash(`Pasted onto {#self.Targets} effect{if #self.Targets == 1 then "" else "s"}. Ctrl+Z undoes it.`)
	end
end

-- Shows the settings of `target` (or a hint when nothing is selected).-- `group` = every selected effect of the same kind (target included): edits apply to all.
function PropertiesPanel.setTarget(self: PropertiesPanel, target: BasePart?, schema: { Setting }?, group: { BasePart }?, presets: { Preset }?): ()
	if self.TargetConnection then
		self.TargetConnection:Disconnect()
		self.TargetConnection = nil
	end

	self.Target = target
	self.Schema = schema
	self.Presets = presets or {}
	self.RefreshPresetMenu()
	self.Targets = if group and #group > 0 then group elseif target then { target } else {}
	table.clear(self.Refreshers)
	table.clear(self.Groups)
	clearList(self.List)

	if not target or not schema then
		local hint = Ui.label({
			Text = "Select an effect above to edit its settings.",
			TextWrapped = true,
			TextTruncate = Enum.TextTruncate.None,
			Size = UDim2.new(1, -16, 0, 40),
			Position = UDim2.fromOffset(8, 0),
			Parent = self.List,
		})
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 4), Parent = hint })
		Theme.bind(hint, "TextColor3", C.DimmedText)
		return
	end

	-- Group settings by category, keeping the order they're written in.
	local categories: { string } = {}
	local byCategory: { [string]: { Setting } } = {}
	for _, setting in schema do
		if setting.Hidden then
			continue -- filled in by the plugin itself (like a texture's picture)
		end
		if not byCategory[setting.Category] then
			byCategory[setting.Category] = {}
			table.insert(categories, setting.Category)
		end
		table.insert(byCategory[setting.Category], setting)
	end

	local order = 0
	for _, category in categories do
		order += 1
		local group: Group = {
			Category = category,
			Header = makeCategoryRow(self, category, order, function()
				self:applyVisibility()
			end),
			Rows = {},
			Names = {},
			Simple = {},
		}
		for _, setting in byCategory[category] do
			order += 1
			table.insert(group.Rows, makeSettingRow(self, target, setting, order))
			table.insert(group.Names, string.lower(setting.Name))
			table.insert(group.Simple, setting.Simple == true)
		end
		table.insert(self.Groups, group)
	end
	self:applyVisibility()

	-- Keep the panel in sync when values change from anywhere (Undo, Revert, scripts).
	self.TargetConnection = target.AttributeChanged:Connect(function(name)
		local refresh = self.Refreshers[name]
		if refresh then
			refresh()
		end
		Session.notify()
	end)
end

-- Shows or hides rows for collapsed categories and the search text.
-- While searching, every category with a match is shown open.
function PropertiesPanel.applyVisibility(self: PropertiesPanel): ()
	local filter = self.Filter
	for _, group in self.Groups do
		local categoryMatches = filter ~= "" and string.find(string.lower(group.Category), filter, 1, true) ~= nil
		local anyVisible = false
		for index, row in group.Rows do
			local visible: boolean
			if filter == "" then
				visible = not self.Collapsed[group.Category] and (self.Advanced or group.Simple[index])
			else
				visible = categoryMatches or string.find(group.Names[index], filter, 1, true) ~= nil
			end
			row.Visible = visible
			anyVisible = anyVisible or visible
		end
		local hasShown = self.Advanced or table.find(group.Simple, true) ~= nil
		group.Header.Visible = if filter == "" then hasShown else anyVisible
	end
end

return PropertiesPanel
