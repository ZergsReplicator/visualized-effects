--!strict
--[[
	Failsafe
	========
	The "this plugin is broken" screen. Main shows it instead of the editor
	when the plugin's files fail their check, or when the editor crashes while
	starting. Nothing else of the plugin runs then: no preview, no installing
	code into your game, no edits.

	It deliberately uses nothing but plain Roblox UI (not our Theme or Ui
	modules), so it still works when those are the files that are broken.
]]

local Failsafe = {}

local function studioColor(color: Enum.StudioStyleGuideColor, fallback: Color3): Color3
	local ok, value = pcall(function()
		return (settings() :: any).Studio.Theme:GetColor(color)
	end)
	return if ok and typeof(value) == "Color3" then value else fallback
end

-- Fills `widget` with the warning. `problems` lists what went wrong (shown as details).
function Failsafe.show(widget: DockWidgetPluginGui, problems: { string }, version: string): ()
	for _, child in widget:GetChildren() do
		child:Destroy()
	end

	local background = studioColor(Enum.StudioStyleGuideColor.MainBackground, Color3.fromRGB(46, 46, 46))
	local text = studioColor(Enum.StudioStyleGuideColor.MainText, Color3.fromRGB(220, 220, 220))
	local dimmed = studioColor(Enum.StudioStyleGuideColor.DimmedText, Color3.fromRGB(150, 150, 150))
	local warning = studioColor(Enum.StudioStyleGuideColor.ErrorText, Color3.fromRGB(255, 110, 100))
	local field = studioColor(Enum.StudioStyleGuideColor.InputFieldBackground, Color3.fromRGB(37, 37, 37))

	local root = Instance.new("ScrollingFrame")
	root.Name = "Failsafe"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundColor3 = background
	root.BorderSizePixel = 0
	root.ScrollBarThickness = 6
	root.AutomaticCanvasSize = Enum.AutomaticSize.Y
	root.CanvasSize = UDim2.new()

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 14)
	padding.PaddingRight = UDim.new(0, 14)
	padding.PaddingTop = UDim.new(0, 14)
	padding.PaddingBottom = UDim.new(0, 14)
	padding.Parent = root

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 10)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = root

	local function paragraph(order: number, content: string, color: Color3, bold: boolean?, size: number?): TextLabel
		local label = Instance.new("TextLabel")
		label.LayoutOrder = order
		label.BackgroundTransparency = 1
		label.Size = UDim2.new(1, 0, 0, 0)
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.FontFace = Font.new("rbxasset://fonts/families/BuilderSans.json", if bold then Enum.FontWeight.Bold else Enum.FontWeight.Regular)
		label.TextSize = size or 14
		label.TextColor3 = color
		label.Text = content
		label.Parent = root
		return label
	end

	paragraph(1, "Visualized Effects can't run", warning, true, 18)
	paragraph(
		2,
		"This copy of the plugin is broken or badly out of date, so it has been switched off to keep your game safe. Some of its files are missing, damaged, or from a different version of the plugin, and using it like this could break your effects.",
		text
	)
	paragraph(
		3,
		"Please update or reinstall Visualized Effects (Plugins tab > Manage Plugins, or the Creator Store), then restart Studio. The developer is working on a fix for problems like this.",
		text
	)
	paragraph(4, "Your game itself is untouched: effects already in it keep working for players.", dimmed)
	paragraph(5, `Plugin version: {version}`, dimmed, false, 12)
	paragraph(6, "What was found:", text, true)

	-- Selectable, so the details can be copied into a bug report.
	local details = Instance.new("TextBox")
	details.LayoutOrder = 7
	details.Size = UDim2.new(1, 0, 0, 0)
	details.AutomaticSize = Enum.AutomaticSize.Y
	details.BackgroundColor3 = field
	details.BorderSizePixel = 0
	details.TextEditable = false
	details.ClearTextOnFocus = false
	details.MultiLine = true
	details.TextWrapped = true
	details.TextXAlignment = Enum.TextXAlignment.Left
	details.TextYAlignment = Enum.TextYAlignment.Top
	details.FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json")
	details.TextSize = 12
	details.TextColor3 = dimmed
	details.Text = table.concat(problems, "\n")
	local detailsPadding = Instance.new("UIPadding")
	detailsPadding.PaddingLeft = UDim.new(0, 8)
	detailsPadding.PaddingRight = UDim.new(0, 8)
	detailsPadding.PaddingTop = UDim.new(0, 6)
	detailsPadding.PaddingBottom = UDim.new(0, 6)
	detailsPadding.Parent = details
	details.Parent = root

	root.Parent = widget
	widget.Title = "Visualized Effects (switched off)"
end

return Failsafe
