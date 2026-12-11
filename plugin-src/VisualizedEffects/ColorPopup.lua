--!strict
--[[
	ColorPopup
	==========
	Floating windows for picking colors, styled like Studio's own:

	  ColorPopup.pickColor(...)     a color picker (saturation/brightness square + hue strip)
	  ColorPopup.editGradient(...)  a gradient editor like Studio's ColorSequence editor:
	                                  • click the bar to add a color stop
	                                  • drag a stop's arrow to move it
	                                  • pick a stop to change its color or time
	                                  • Delete removes it, Reset goes back to the default

	Changes are only sent back (one Undo step each) when you finish an action:
	letting go of a drag, pressing Enter in a box, clicking a button. While
	dragging, only the popup itself updates, so Undo never fills up with tiny steps.
]]

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)

local C = Theme.Color
local M = Theme.Modifier

local ColorPopup = {}

local POPUP_Z = 400
local MAX_STOPS = 20 -- ColorSequence's own limit
local PICKER_HEIGHT = 110
local HUE_WIDTH = 14

export type Context = {
	Layer: GuiObject, -- the plugin window's top layer
	Widget: DockWidgetPluginGui, -- for reading the mouse position
}

---------------------------------------------------------------------------
-- Shared pieces
---------------------------------------------------------------------------

local function formatColor(color: Color3): string
	return string.format("%d, %d, %d", math.round(color.R * 255), math.round(color.G * 255), math.round(color.B * 255))
end

-- Accepts "255, 128, 0" or "#ff8000".
local function parseColor(text: string): Color3?
	local hex = string.match(text, "^%s*#?(%x%x%x%x%x%x)%s*$")
	if hex then
		return Color3.fromHex(hex)
	end
	local numbers = {}
	for piece in string.gmatch(text, "[^,%s]+") do
		local number = tonumber(piece)
		if not number then
			return nil
		end
		table.insert(numbers, math.clamp(number, 0, 255))
	end
	if #numbers ~= 3 then
		return nil
	end
	return Color3.fromRGB(numbers[1], numbers[2], numbers[3])
end

-- Mouse position inside the plugin window.
local function mouseIn(context: Context): Vector2
	return context.Widget:GetRelativeMousePosition()
end

-- Calls onMove with the mouse position until the button is released, then onRelease.
-- An invisible cover over the whole window catches the mouse, so dragging keeps
-- working even when the cursor leaves the thing being dragged.
local function dragWithMouse(context: Context, onMove: (Vector2) -> (), onRelease: () -> ()): ()
	local cover = Ui.new("TextButton", {
		Text = "",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = POPUP_Z + 100,
		Parent = context.Layer,
	})

	local finished = false
	local function finish()
		if not finished then
			finished = true
			cover:Destroy()
			onRelease()
		end
	end

	cover.MouseMoved:Connect(function()
		onMove(mouseIn(context))
	end)
	cover.MouseButton1Up:Connect(finish)
	cover.MouseLeave:Connect(finish)
	onMove(mouseIn(context))
end

-- A popup window: a click-catcher behind it (click outside = close) and a panel.
-- Returns the panel's content frame and a close function.
local function openWindow(context: Context, title: string, width: number, onClose: () -> ()): (Frame, () -> ())
	local layer = context.Layer

	local catcher = Ui.new("TextButton", {
		Text = "",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.6,
		Size = UDim2.fromScale(1, 1),
		ZIndex = POPUP_Z,
		AutoButtonColor = false,
		Parent = layer,
	})

	local panelWidth = math.min(width, layer.AbsoluteSize.X - 12)
	local panel = Ui.new("Frame", {
		Name = "Popup",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(panelWidth, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BorderSizePixel = 0,
		ZIndex = POPUP_Z + 1,
		Parent = layer,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 6) }),
		Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	Theme.bind(panel, "BackgroundColor3", C.MainBackground)
	local stroke = Ui.new("UIStroke", { Thickness = 1, Parent = panel })
	Theme.bind(stroke, "Color", C.Border)

	-- Title bar with a close button.
	local titleBar = Ui.new("Frame", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 26),
		BorderSizePixel = 0,
		ZIndex = POPUP_Z + 1,
		Parent = panel,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 6) }),
	})
	Theme.bind(titleBar, "BackgroundColor3", C.Titlebar)
	Ui.label({
		Text = title,
		FontFace = Theme.FontBold,
		Size = UDim2.new(1, -40, 1, 0),
		Position = UDim2.fromOffset(10, 0),
		ZIndex = POPUP_Z + 2,
		Parent = titleBar,
	})

	local content = Ui.new("Frame", {
		LayoutOrder = 2,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		ZIndex = POPUP_Z + 1,
		Parent = panel,
	}, {
		Ui.new("UIPadding", {
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 10),
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 10),
		}),
		Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }),
	})

	local closed = false
	local function close()
		if closed then
			return
		end
		closed = true
		catcher:Destroy()
		panel:Destroy()
		onClose()
	end

	local closeButton = Ui.button("×", "Flat", close) -- not ✕: Studio's font has no glyph for it
	closeButton.AnchorPoint = Vector2.new(1, 0.5)
	closeButton.Position = UDim2.new(1, -2, 0.5, 0)
	closeButton.ZIndex = POPUP_Z + 2
	closeButton.Parent = titleBar
	catcher.Activated:Connect(close)

	return content, close
end

-- Gives every GuiObject inside `root` a ZIndex above the popup's backdrop.
local function raise(root: Instance, z: number): ()
	if root:IsA("GuiObject") and root.ZIndex < z then
		root.ZIndex = z
	end
	for _, child in root:GetDescendants() do
		if child:IsA("GuiObject") and child.ZIndex < z then
			child.ZIndex = z
		end
	end
end

-- A row: a dim label on the left, then whatever `fill` builds on the right.
local function fieldRow(parent: Instance, order: number, label: string): Frame
	local row = Ui.new("Frame", {
		LayoutOrder = order,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 24),
		Parent = parent,
	})
	local text = Ui.label({ Text = label, Size = UDim2.new(0, 48, 1, 0), Parent = row })
	Theme.bind(text, "TextColor3", C.DimmedText)
	return row
end

-- A text box with a visible field background, for popups.
local function fieldBox(parent: Instance, leftInset: number): TextBox
	local box = Ui.textBox({
		Size = UDim2.new(1, -leftInset, 1, 0),
		Position = UDim2.fromOffset(leftInset, 0),
		BackgroundTransparency = 0,
		Parent = parent,
	})
	Theme.bind(box, "BackgroundColor3", C.InputFieldBackground)
	box.FocusLost:Connect(function()
		box.BackgroundTransparency = 0 -- Ui.textBox hides it after typing; keep it in popups
	end)
	Ui.new("UICorner", { CornerRadius = UDim.new(0, 3), Parent = box })
	Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 6), Parent = box })
	local stroke = Ui.new("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = box })
	Theme.bind(stroke, "Color", C.InputFieldBorder)
	return box
end

---------------------------------------------------------------------------
-- The picker: a saturation/brightness square and a hue strip
---------------------------------------------------------------------------

type Picker = {
	Frame: Frame,
	set: (color: Color3) -> (), -- show this color (doesn't call onChange)
}

-- onChange(color, finished): finished = true when the mouse is let go.
local function newPicker(context: Context, parent: Instance, order: number, onChange: (Color3, boolean) -> ()): Picker
	local frame = Ui.new("Frame", {
		LayoutOrder = order,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, PICKER_HEIGHT),
		Parent = parent,
	})

	-- Saturation goes left to right (white to the pure hue), brightness top to bottom.
	local square = Ui.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(1, 1, 1),
		Size = UDim2.new(1, -(HUE_WIDTH + 8), 1, 0),
		Parent = frame,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
	})
	local hueGradient = Ui.new("UIGradient", { Parent = square })
	local shade = Ui.new("Frame", {
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(0, 0, 0),
		Size = UDim2.fromScale(1, 1),
		Parent = square,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
		Ui.new("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new(1, 0),
		}),
	})
	local squareKnob = Ui.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(10, 10),
		BackgroundTransparency = 1,
		Parent = square,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(1, 0) }),
		Ui.new("UIStroke", { Thickness = 2, Color = Color3.new(1, 1, 1) }),
	})

	local hueKeypoints = {}
	for index = 0, 6 do
		table.insert(hueKeypoints, ColorSequenceKeypoint.new(index / 6, Color3.fromHSV((index / 6) % 1, 1, 1)))
	end
	local hueStrip = Ui.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(1, 1, 1),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, HUE_WIDTH, 1, 0),
		Parent = frame,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
		Ui.new("UIGradient", { Rotation = 90, Color = ColorSequence.new(hueKeypoints) }),
	})
	local hueKnob = Ui.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(1, 4, 0, 4),
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(1, 1, 1),
		Parent = hueStrip,
	}, {
		Ui.new("UIStroke", { Thickness = 1, Color = Color3.new(0, 0, 0) }),
	})

	local hue, saturation, value = 0, 0, 1

	local function redraw()
		hueGradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromHSV(hue, 1, 1))
		squareKnob.Position = UDim2.fromScale(saturation, 1 - value)
		hueKnob.Position = UDim2.fromScale(0.5, hue)
	end

	local function current(): Color3
		return Color3.fromHSV(hue, saturation, value)
	end

	square.MouseButton1Down:Connect(function()
		dragWithMouse(context, function(mouse)
			local topLeft = square.AbsolutePosition - context.Layer.AbsolutePosition
			local size = square.AbsoluteSize
			saturation = math.clamp((mouse.X - topLeft.X) / size.X, 0, 1)
			value = 1 - math.clamp((mouse.Y - topLeft.Y) / size.Y, 0, 1)
			redraw()
			onChange(current(), false)
		end, function()
			onChange(current(), true)
		end)
	end)

	hueStrip.MouseButton1Down:Connect(function()
		dragWithMouse(context, function(mouse)
			local top = hueStrip.AbsolutePosition.Y - context.Layer.AbsolutePosition.Y
			hue = math.clamp((mouse.Y - top) / hueStrip.AbsoluteSize.Y, 0, 0.999)
			redraw()
			onChange(current(), false)
		end, function()
			onChange(current(), true)
		end)
	end)

	return {
		Frame = frame,
		set = function(color: Color3)
			local h, s, v = color:ToHSV()
			-- Greys have no hue; keep the old one so the square doesn't jump to red.
			if s > 0 and v > 0 then
				hue = h
			end
			saturation, value = s, v
			redraw()
		end,
	}
end

---------------------------------------------------------------------------
-- Color picker popup (for Color3 settings)
---------------------------------------------------------------------------

-- Opens a color picker. onCommit is called once per finished change.
function ColorPopup.pickColor(context: Context, title: string, color: Color3, onCommit: (Color3) -> ()): ()
	local content, close = openWindow(context, title, 240, function() end)
	local working = color

	local preview: Frame
	local box: TextBox

	local function show()
		preview.BackgroundColor3 = working
		if not box:IsFocused() then
			box.Text = formatColor(working)
		end
	end

	local picker = newPicker(context, content, 1, function(newColor, finished)
		working = newColor
		show()
		if finished then
			onCommit(working)
		end
	end)

	local row = fieldRow(content, 2, "Color")
	preview = Ui.new("Frame", {
		Size = UDim2.fromOffset(20, 20),
		Position = UDim2.new(0, 48, 0.5, -10),
		BorderSizePixel = 0,
		Parent = row,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
	})
	box = fieldBox(row, 74)
	box.FocusLost:Connect(function()
		local parsed = parseColor(box.Text)
		if parsed then
			working = parsed
			picker.set(working)
			onCommit(working)
		end
		box.Text = formatColor(working)
	end)

	local done = Ui.button("Done", "Main", close)
	done.LayoutOrder = 3
	done.Parent = content

	picker.set(working)
	show()
	raise(content.Parent :: Instance, POPUP_Z + 2)
end

---------------------------------------------------------------------------
-- Gradient editor popup (for ColorSequence settings)
---------------------------------------------------------------------------

type Stop = { Time: number, Color: Color3 }

local function toSequence(stops: { Stop }): ColorSequence
	local sorted = table.clone(stops)
	table.sort(sorted, function(a, b)
		return a.Time < b.Time
	end)
	local keypoints = {}
	for _, stop in sorted do
		table.insert(keypoints, ColorSequenceKeypoint.new(stop.Time, stop.Color))
	end
	return ColorSequence.new(keypoints)
end

local function colorAt(stops: { Stop }, t: number): Color3
	local sequence = toSequence(stops)
	local keypoints = sequence.Keypoints
	for index = 1, #keypoints - 1 do
		local a, b = keypoints[index], keypoints[index + 1]
		if t <= b.Time then
			local span = b.Time - a.Time
			return a.Value:Lerp(b.Value, if span > 0 then (t - a.Time) / span else 0)
		end
	end
	return keypoints[#keypoints].Value
end

-- Opens the gradient editor. onCommit is called once per finished change.
function ColorPopup.editGradient(
	context: Context,
	title: string,
	sequence: ColorSequence,
	default: ColorSequence,
	onCommit: (ColorSequence) -> ()
): ()
	local content, close = openWindow(context, title, 300, function() end)

	local stops: { Stop } = {}
	local selected: Stop? = nil

	local function load(from: ColorSequence)
		table.clear(stops)
		for _, keypoint in from.Keypoints do
			table.insert(stops, { Time = keypoint.Time, Color = keypoint.Value })
		end
		selected = stops[1]
	end
	load(sequence)

	local function isEnd(stop: Stop): boolean
		return stop.Time <= 0 or stop.Time >= 1
	end

	-- The gradient bar --------------------------------------------------------
	local barHolder = Ui.new("Frame", {
		LayoutOrder = 1,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 44),
		Parent = content,
	})
	local bar = Ui.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(1, 1, 1),
		Size = UDim2.new(1, 0, 0, 28),
		Parent = barHolder,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
	})
	local barStroke = Ui.new("UIStroke", { Thickness = 1, Parent = bar })
	Theme.bind(barStroke, "Color", C.Border)
	local barGradient = Ui.new("UIGradient", { Parent = bar })

	local markerArea = Ui.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 29),
		Size = UDim2.new(1, 0, 0, 14),
		Parent = barHolder,
	})

	-- The selected stop's fields ---------------------------------------------
	local timeRow = fieldRow(content, 2, "Time")
	local timeBox = fieldBox(timeRow, 48)

	local colorRow = fieldRow(content, 3, "Color")
	local colorPreview = Ui.new("Frame", {
		Size = UDim2.fromOffset(20, 20),
		Position = UDim2.new(0, 48, 0.5, -10),
		BorderSizePixel = 0,
		Parent = colorRow,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
	})
	local colorBox = fieldBox(colorRow, 74)

	local redraw: () -> ()

	local function commit()
		onCommit(toSequence(stops))
	end

	local picker = newPicker(context, content, 4, function(color, finished)
		if selected then
			selected.Color = color
			redraw()
			if finished then
				commit()
			end
		end
	end)

	-- Buttons -------------------------------------------------------------------
	local buttons = Ui.new("Frame", {
		LayoutOrder = 5,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 26),
		Parent = content,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	local deleteButton = Ui.button("Delete", "Normal", function()
		if selected and not isEnd(selected) then
			table.remove(stops, table.find(stops, selected) :: number)
			selected = stops[1]
			redraw()
			commit()
		end
	end)
	deleteButton.LayoutOrder = 1
	deleteButton.Parent = buttons

	local resetButton = Ui.button("Reset", "Normal", function()
		load(default)
		redraw()
		commit()
	end)
	resetButton.LayoutOrder = 2
	resetButton.Parent = buttons

	local doneButton = Ui.button("Done", "Main", close)
	doneButton.LayoutOrder = 3
	doneButton.Parent = buttons

	local hint = Ui.label({
		LayoutOrder = 6,
		Text = "Click the bar to add a color. Drag an arrow to move it.",
		TextSize = 12,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
		Size = UDim2.new(1, 0, 0, 16),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	Theme.bind(hint, "TextColor3", C.DimmedText)

	-- Drawing -------------------------------------------------------------------
	local function timeFromMouse(mouse: Vector2): number
		local left = bar.AbsolutePosition.X - context.Layer.AbsolutePosition.X
		return math.clamp((mouse.X - left) / bar.AbsoluteSize.X, 0, 1)
	end

	redraw = function()
		barGradient.Color = toSequence(stops)

		for _, child in markerArea:GetChildren() do
			child:Destroy()
		end

		for _, stop in stops do
			local isSelected = stop == selected
			local marker = Ui.new("TextButton", {
				Text = "▲",
				AutoButtonColor = false,
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(stop.Time, 0),
				Size = UDim2.fromOffset(14, 14),
				FontFace = Theme.Font,
				TextSize = 13,
				ZIndex = POPUP_Z + 3,
				Parent = markerArea,
			})
			Theme.bind(marker, "TextColor3", if isSelected then C.MainButton else C.DimmedText)

			marker.MouseButton1Down:Connect(function()
				selected = stop
				redraw()
				if isEnd(stop) then
					return -- the first and last stops stay at the ends
				end
				local moved = false
				dragWithMouse(context, function(mouse)
					-- Stay just inside the ends, so the first and last stops stay first and last.
					local t = math.clamp(timeFromMouse(mouse), 0.001, 0.999)
					if t ~= stop.Time then
						moved = true
						stop.Time = t
						redraw()
					end
				end, function()
					if moved then
						commit()
					end
				end)
			end)
		end

		deleteButton:SetAttribute("Enabled", selected ~= nil and not isEnd(selected))
		if selected then
			timeBox.Text = string.format("%.3f", selected.Time)
			timeBox.TextEditable = not isEnd(selected)
			colorPreview.BackgroundColor3 = selected.Color
			if not colorBox:IsFocused() then
				colorBox.Text = formatColor(selected.Color)
			end
			picker.set(selected.Color)
		end
		raise(content.Parent :: Instance, POPUP_Z + 2)
	end

	-- Click on the bar: add a stop there, with the color the gradient already has.
	bar.Activated:Connect(function()
		if #stops >= MAX_STOPS then
			return
		end
		local t = math.clamp(timeFromMouse(mouseIn(context)), 0.001, 0.999)
		local stop = { Time = t, Color = colorAt(stops, t) }
		table.insert(stops, stop)
		selected = stop
		redraw()
		commit()
	end)

	timeBox.FocusLost:Connect(function()
		local number = tonumber(timeBox.Text)
		if selected and number and not isEnd(selected) then
			selected.Time = math.clamp(number, 0.001, 0.999)
			commit()
		end
		redraw()
	end)

	colorBox.FocusLost:Connect(function()
		local parsed = parseColor(colorBox.Text)
		if selected and parsed then
			selected.Color = parsed
			commit()
		end
		redraw()
	end)

	redraw()
end

ColorPopup.formatColor = formatColor
ColorPopup.parseColor = parseColor

return ColorPopup
