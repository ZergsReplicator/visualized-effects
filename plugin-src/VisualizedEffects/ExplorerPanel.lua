--!strict
--[[
	ExplorerPanel
	=============
	The top half of the plugin: a list of every effect in the place,
	looking just like Studio's Explorer. Click one to edit it; hover one to
	show its delete button.
]]

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Effects = require(script.Parent.Effects)
local Icons = require(script.Parent.Icons)
local Sounds = require(script.Parent.Sounds)

local C = Theme.Color
local M = Theme.Modifier

export type ExplorerPanel = {
	List: ScrollingFrame,
	OnPick: (BasePart) -> (),
	OnDelete: (BasePart) -> (),
	refresh: (self: ExplorerPanel, selected: BasePart?, group: { BasePart }?) -> (),
}

local ExplorerPanel = {}
ExplorerPanel.__index = ExplorerPanel

local ROW_HEIGHT = 22

function ExplorerPanel.new(parent: GuiObject, onPick: (BasePart) -> (), onDelete: (BasePart) -> ()): ExplorerPanel
	local list = Ui.new("ScrollingFrame", {
		Name = "ExplorerList",
		Size = UDim2.fromScale(1, 1),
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

	return setmetatable({ List = list, OnPick = onPick, OnDelete = onDelete }, ExplorerPanel) :: any
end

-- Rebuilds the list. `selected` (and every effect in `group`) is drawn highlighted.
function ExplorerPanel.refresh(self: ExplorerPanel, selected: BasePart?, group: { BasePart }?): ()
	for _, child in self.List:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	local effects = Effects.list()

	if #effects == 0 then
		local hint = Ui.label({
			Text = "No effects yet. Click \"+ Add\" to add one.",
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

	for index, effect in effects do
		local kind = Effects.kindOf(effect)
		local isSelected = effect == selected or (group ~= nil and table.find(group, effect) ~= nil)

		local row = Ui.new("TextButton", {
			Name = effect.Name,
			Text = "",
			AutoButtonColor = false,
			LayoutOrder = index,
			Size = UDim2.new(1, 0, 0, ROW_HEIGHT),
			BorderSizePixel = 0,
			Parent = self.List,
		})
		local modifier = if isSelected then M.Selected else M.Default
		Theme.bind(row, "BackgroundColor3", C.Item, modifier)

		if kind then
			local icon = Ui.icon(kind.Icon, 16)
			icon.AnchorPoint = Vector2.new(0, 0.5)
			icon.Position = UDim2.new(0, 9, 0.5, 0)
			icon.Parent = row
		end

		local name = Ui.label({
			Text = effect.Name,
			Size = UDim2.new(1, -60, 1, 0),
			Position = UDim2.fromOffset(30, 0),
			Parent = row,
		})
		Theme.bind(name, "TextColor3", C.MainText, modifier)

		local kindLabel = Ui.label({
			Text = if kind then kind.DisplayName else "",
			TextXAlignment = Enum.TextXAlignment.Right,
			TextSize = 12,
			Size = UDim2.new(0, 80, 1, 0),
			Position = UDim2.new(1, -88, 0, 0),
			Parent = row,
		})
		Theme.bind(kindLabel, "TextColor3", C.DimmedText, modifier)

		-- Delete button: shows in place of the kind name while the row is hovered.
		local delete = Ui.new("ImageButton", {
			Name = "Delete",
			Image = Icons.Delete,
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Fit,
			Visible = false,
			AnchorPoint = Vector2.new(1, 0.5),
			Size = UDim2.fromOffset(16, 16),
			Position = UDim2.new(1, -10, 0.5, 0),
			Parent = row,
		})
		Theme.bind(delete, "ImageColor3", C.DimmedText)
		delete.MouseEnter:Connect(function()
			Theme.bind(delete, "ImageColor3", C.ErrorText)
			Sounds.hover()
		end)
		delete.MouseLeave:Connect(function()
			Theme.bind(delete, "ImageColor3", C.DimmedText)
		end)
		delete.Activated:Connect(function()
			Sounds.click()
			self.OnDelete(effect)
		end)

		row.MouseEnter:Connect(function()
			if not isSelected then
				Theme.bind(row, "BackgroundColor3", C.Item, M.Hover)
			end
			kindLabel.Visible = false
			delete.Visible = true
		end)
		row.MouseLeave:Connect(function()
			Theme.bind(row, "BackgroundColor3", C.Item, modifier)
			kindLabel.Visible = true
			delete.Visible = false
		end)
		row.Activated:Connect(function()
			Sounds.click()
			self.OnPick(effect)
		end)
	end
end

return ExplorerPanel
