--!strict
--[[
	Editors
	=======
	The value side of each Properties row: a box you type a number into, a
	checkbox, a color, a size, or a dropdown list.

	Texture settings get a list of the MaterialVariants in MaterialService.

	Every editor follows the same recipe:
	    Editors.create(setting, host) -> refresh()
	  • It builds itself inside `host`.
	  • When you change it, it calls host.setValue(newValue).
	  • refresh() re-reads host.getValue() and updates what's shown
	    (used after Undo, Revert, or a script changing the attribute).
]]

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local ColorPopup = require(script.Parent.ColorPopup)

local C = Theme.Color
local M = Theme.Modifier

export type Host = {
	Frame: Frame, -- where the editor goes
	Layer: Frame, -- the top layer, for dropdown lists and popups that float above everything
	Widget: DockWidgetPluginGui, -- the plugin window (popups read the mouse from it)
	getValue: () -> any,
	setValue: (any) -> (),
	-- Sets several attributes at once (one Undo step), e.g. a texture and its picture.
	setValues: ({ [string]: any }) -> (),
}

export type Setting = {
	Name: string,
	Default: any,
	Min: number?,
	Max: number?,
	Choices: string?, -- "Texture" = pick a MaterialVariant from MaterialService; "Angle" = an arrow dial
	Options: { string }?, -- a fixed list of text choices
}

local MaterialService = game:GetService("MaterialService")

local Editors = {}

---------------------------------------------------------------------------
-- Turning values into text and back
---------------------------------------------------------------------------

-- 3 -> "3", 0.5 -> "0.5", 0.333333 -> "0.333"
local function formatNumber(value: number): string
	if value == math.floor(value) and math.abs(value) < 1e15 then
		return string.format("%d", value)
	end
	local text = string.format("%.3f", value)
	text = (string.gsub(text, "0+$", ""))
	text = (string.gsub(text, "%.$", ""))
	return text
end

-- "1, 0.5, 1" -> {1, 0.5, 1}, or nil if it isn't exactly `count` numbers.
local function parseNumbers(text: string, count: number): { number }?
	local numbers = {}
	for piece in string.gmatch(text, "[^,%s]+") do
		local number = tonumber(piece)
		if not number then
			return nil
		end
		table.insert(numbers, number)
	end
	if #numbers ~= count then
		return nil
	end
	return numbers
end

local function formatColor(color: Color3): string
	return string.format("%d, %d, %d", math.round(color.R * 255), math.round(color.G * 255), math.round(color.B * 255))
end

-- Accepts "255, 128, 0" or "#ff8000".
local function parseColor(text: string): Color3?
	local hex = string.match(text, "^%s*#?(%x%x%x%x%x%x)%s*$")
	if hex then
		return Color3.fromHex(hex)
	end
	local numbers = parseNumbers(text, 3)
	if numbers then
		return Color3.fromRGB(
			math.clamp(numbers[1], 0, 255),
			math.clamp(numbers[2], 0, 255),
			math.clamp(numbers[3], 0, 255)
		)
	end
	return nil
end

---------------------------------------------------------------------------
-- Shared pieces
---------------------------------------------------------------------------

-- A text box that fills the value area. `parse` turns typed text into a value
-- (or nil if the text makes no sense, which puts the old value back).
local function textEditor(
	host: Host,
	format: (any) -> string,
	parse: (string) -> any?,
	leftInset: number?
): () -> ()
	local box = Ui.textBox({
		Size = UDim2.new(1, -(leftInset or 0), 1, -2),
		Position = UDim2.fromOffset(leftInset or 0, 1),
		Parent = host.Frame,
	})
	Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 4), Parent = box })

	local function refresh()
		if not box:IsFocused() then
			box.Text = format(host.getValue())
		end
	end

	box.FocusLost:Connect(function()
		local value = parse(box.Text)
		if value ~= nil then
			host.setValue(value)
		end
		box.Text = format(host.getValue()) -- shows the cleaned-up (or old) value
	end)

	refresh()
	return refresh
end

---------------------------------------------------------------------------
-- One editor per kind of value
---------------------------------------------------------------------------

local function numberEditor(setting: Setting, host: Host): () -> ()
	return textEditor(host, formatNumber, function(text)
		local number = tonumber(text)
		if not number then
			return nil
		end
		-- Keep the number inside the setting's allowed range.
		return math.clamp(number, setting.Min or -math.huge, setting.Max or math.huge)
	end)
end

-- A direction: a little dial with an arrow you can turn, next to the angle in degrees.
--   • Click or drag on the dial to point the arrow (it snaps to 15 degrees).
--   • Scroll the mouse wheel over it to turn it 15 degrees at a time.
--   • Or type an angle. 0 = up, 90 = right, 180 = down, 270 = left.
local DIAL_SIZE = 20
local SNAP = 15

local function angleEditor(_setting: Setting, host: Host): () -> ()
	local dial = Ui.new("TextButton", {
		Name = "Dial",
		Text = "",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(DIAL_SIZE, DIAL_SIZE),
		Position = UDim2.new(0, 6, 0.5, -DIAL_SIZE / 2),
		Parent = host.Frame,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	Theme.bind(dial, "BackgroundColor3", C.InputFieldBackground)
	local ring = Ui.new("UIStroke", { Thickness = 1, Parent = dial })
	Theme.bind(ring, "Color", C.Border)

	-- The arrow lives in a frame that turns around the dial's centre
	-- (GuiObject.Rotation turns clockwise, so 0 = up and 90 = right, like the angle).
	local needle = Ui.new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = dial })
	local shaft = Ui.new("Frame", {
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0.5, 2),
		Size = UDim2.fromOffset(2, DIAL_SIZE / 2 - 3),
		Parent = needle,
	})
	Theme.bind(shaft, "BackgroundColor3", C.MainButton)
	local head = Ui.label({
		Text = "▲",
		TextSize = 9,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 4),
		Size = UDim2.fromOffset(10, 10),
		Parent = needle,
	})
	Theme.bind(head, "TextColor3", C.MainButton)

	local refreshText = textEditor(host, function(value: number)
		return formatNumber(value) .. "°"
	end, function(text)
		local number = tonumber((string.gsub(text, "°", "")))
		return number and number % 360
	end, DIAL_SIZE + 10)

	local function show(angle: number)
		needle.Rotation = angle
	end

	-- The angle the mouse points at, seen from the dial's centre (snapped).
	local function angleAtMouse(): number?
		local mouse = host.Widget:GetRelativeMousePosition()
		local offset = mouse - (dial.AbsolutePosition + dial.AbsoluteSize / 2)
		if offset.Magnitude < 2 then
			return nil
		end
		local angle = math.deg(math.atan2(offset.X, -offset.Y))
		return (math.round(angle / SNAP) * SNAP) % 360
	end

	-- Dragging: an invisible cover follows the mouse; the value is saved once, on release.
	dial.MouseButton1Down:Connect(function()
		local pending: number? = angleAtMouse()
		if pending then
			show(pending)
		end
		local cover = Ui.new("TextButton", {
			Text = "",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 300,
			Parent = host.Layer,
		})
		local function finish()
			if cover.Parent then
				cover:Destroy()
				if pending and pending ~= host.getValue() then
					host.setValue(pending)
				end
			end
		end
		cover.MouseMoved:Connect(function()
			local angle = angleAtMouse()
			if angle then
				pending = angle
				show(angle)
			end
		end)
		cover.MouseButton1Up:Connect(finish)
		cover.MouseLeave:Connect(finish)
	end)

	local function nudge(by: number)
		host.setValue((host.getValue() + by) % 360)
	end
	dial.MouseWheelForward:Connect(function()
		nudge(SNAP)
	end)
	dial.MouseWheelBackward:Connect(function()
		nudge(-SNAP)
	end)

	local function refresh()
		show(host.getValue())
		refreshText()
	end
	refresh()
	return refresh
end

local function vector3Editor(_setting: Setting, host: Host): () -> ()
	return textEditor(host, function(value: Vector3)
		return `{formatNumber(value.X)}, {formatNumber(value.Y)}, {formatNumber(value.Z)}`
	end, function(text)
		local numbers = parseNumbers(text, 3)
		return numbers and Vector3.new(numbers[1], numbers[2], numbers[3])
	end)
end

-- A color: a swatch (click it for a color picker) and a "r, g, b" text box.
local function colorEditor(setting: Setting, host: Host): () -> ()
	local swatch = Ui.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.new(0, 6, 0.5, -7),
		BorderSizePixel = 0,
		Parent = host.Frame,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 2) }),
	})
	local stroke = Ui.new("UIStroke", { Thickness = 1, Parent = swatch })
	Theme.bind(stroke, "Color", C.Border)

	swatch.Activated:Connect(function()
		ColorPopup.pickColor({ Layer = host.Layer, Widget = host.Widget }, setting.Name, host.getValue(), host.setValue)
	end)

	local refreshText = textEditor(host, formatColor, parseColor, 22)

	return function()
		swatch.BackgroundColor3 = host.getValue()
		refreshText()
	end
end

local function booleanEditor(_setting: Setting, host: Host): () -> ()
	local box = Ui.new("TextButton", {
		AutoButtonColor = false,
		Size = UDim2.fromOffset(16, 16),
		Position = UDim2.new(0, 6, 0.5, -8),
		BorderSizePixel = 0,
		FontFace = Theme.FontBold,
		TextSize = 13,
		Parent = host.Frame,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
	})
	local stroke = Ui.new("UIStroke", { Thickness = 1, Parent = box })
	Theme.bind(stroke, "Color", C.CheckedFieldBorder)

	local function refresh()
		local checked = host.getValue() == true
		box.Text = if checked then "✓" else ""
		Theme.bind(box, "BackgroundColor3", C.CheckedFieldBackground, if checked then M.Selected else M.Default)
		Theme.bind(box, "TextColor3", C.CheckedFieldIndicator)
	end

	box.Activated:Connect(function()
		host.setValue(not (host.getValue() == true))
	end)

	refresh()
	return refresh
end

-- One entry in a dropdown list.
type Choice = {
	Text: string,
	Value: any,
	Image: string?, -- optional small picture (a texture preview)
}

-- A button showing the current choice; clicking it opens a list floating above everything.
--   getChoices : the entries, read each time the list opens (so new textures show up)
--   describe   : the text shown on the button for a value
local function dropdownEditor(host: Host, getChoices: () -> { Choice }, describe: (any) -> string): () -> ()
	local button = Ui.new("TextButton", {
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 1, 0),
		FontFace = Theme.Font,
		TextSize = Theme.TextSize,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = host.Frame,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 18) }),
	})
	Theme.bind(button, "TextColor3", C.MainText)

	local arrow = Ui.label({
		Text = "▼", -- not ▾: Studio's font has no glyph for it
		TextSize = 8,
		Size = UDim2.new(0, 14, 1, 0),
		Position = UDim2.new(1, -16, 0, 0),
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = host.Frame,
	})
	Theme.bind(arrow, "TextColor3", C.DimmedText)

	local function refresh()
		button.Text = describe(host.getValue())
	end

	local function openList()
		local layer = host.Layer
		local items = getChoices()

		local itemHeight = 22
		local listHeight = math.min(#items * itemHeight, 220)
		local buttonPosition = button.AbsolutePosition - layer.AbsolutePosition
		local listY = buttonPosition.Y + button.AbsoluteSize.Y
		if listY + listHeight > layer.AbsoluteSize.Y then
			listY = math.max(0, buttonPosition.Y - listHeight) -- open upward if there's no room below
		end

		-- An invisible button over the whole window: clicking anywhere else closes the list.
		local catcher = Ui.new("TextButton", {
			Text = "",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 200,
			Parent = layer,
		})

		-- Wide enough for long texture names, but never wider than the window.
		local listWidth = math.min(math.max(button.AbsoluteSize.X + 18, 200), layer.AbsoluteSize.X)
		local listX = math.clamp(buttonPosition.X, 0, math.max(layer.AbsoluteSize.X - listWidth, 0))

		local list = Ui.new("ScrollingFrame", {
			Position = UDim2.fromOffset(listX, listY),
			Size = UDim2.fromOffset(listWidth, listHeight),
			CanvasSize = UDim2.fromOffset(0, #items * itemHeight),
			ScrollBarThickness = 6,
			BorderSizePixel = 0,
			ZIndex = 201,
			Parent = layer,
		}, {
			Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
		})
		Theme.bind(list, "BackgroundColor3", C.MainBackground)
		Theme.bind(list, "ScrollBarImageColor3", C.ScrollBar)
		local stroke = Ui.new("UIStroke", { Thickness = 1, Parent = list })
		Theme.bind(stroke, "Color", C.Border)

		local function close()
			catcher:Destroy()
			list:Destroy()
		end
		catcher.Activated:Connect(close)

		local current = host.getValue()
		for index, item in items do
			local hasImage = item.Image ~= nil and item.Image ~= ""
			local option = Ui.new("TextButton", {
				AutoButtonColor = false,
				Text = item.Text,
				LayoutOrder = index,
				Size = UDim2.new(1, 0, 0, itemHeight),
				BorderSizePixel = 0,
				FontFace = Theme.Font,
				TextSize = Theme.TextSize,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 202,
				Parent = list,
			}, {
				Ui.new("UIPadding", { PaddingLeft = UDim.new(0, if hasImage then 30 else 8) }),
			})
			if hasImage then
				Ui.new("ImageLabel", {
					Image = item.Image,
					BackgroundTransparency = 1,
					Size = UDim2.fromOffset(16, 16),
					Position = UDim2.new(0, -22, 0.5, -8),
					ZIndex = 203,
					Parent = option,
				})
			end
			local selected = item.Value == current
			Theme.bind(option, "BackgroundColor3", C.Item, if selected then M.Selected else M.Default)
			Theme.bind(option, "TextColor3", C.MainText, if selected then M.Selected else M.Default)

			option.MouseEnter:Connect(function()
				if not selected then
					Theme.bind(option, "BackgroundColor3", C.Item, M.Hover)
				end
			end)
			option.MouseLeave:Connect(function()
				Theme.bind(option, "BackgroundColor3", C.Item, if selected then M.Selected else M.Default)
			end)
			option.Activated:Connect(function()
				close()
				host.setValue(item.Value)
			end)

			if selected then
				-- Scroll so the current choice is visible.
				list.CanvasPosition = Vector2.new(0, math.max(0, (index - 3) * itemHeight))
			end
		end
	end

	button.Activated:Connect(openList)

	refresh()
	return refresh
end

-- A dropdown of every item of an Enum (like Material).
local function enumEditor(setting: Setting, host: Host): () -> ()
	local enumType = (setting.Default :: EnumItem).EnumType

	return dropdownEditor(host, function()
		local choices: { Choice } = {}
		for _, item in enumType:GetEnumItems() do
			table.insert(choices, { Text = item.Name, Value = item })
		end
		table.sort(choices, function(a, b)
			return a.Text < b.Text
		end)
		return choices
	end, function(value)
		return if typeof(value) == "EnumItem" then value.Name else "?"
	end)
end

-- A dropdown of the textures (MaterialVariants) in MaterialService, plus "None".
-- Games can't read a texture's picture, only plugins can, so picking one also saves
-- its picture and tile size next to it (the hidden <Name>Image and <Name>Tile settings).
local function textureEditor(setting: Setting, host: Host): () -> ()
	local pickHost = table.clone(host)
	pickHost.setValue = function(name: any)
		local image, tile = "", 0
		for _, item in MaterialService:GetDescendants() do
			if item:IsA("MaterialVariant") and item.Name == name then
				image, tile = item.ColorMap, item.StudsPerTile
				break
			end
		end
		host.setValues({
			[setting.Name] = name,
			[setting.Name .. "Image"] = image,
			[setting.Name .. "Tile"] = tile,
		})
	end

	return dropdownEditor(pickHost, function()
		local choices: { Choice } = {}
		local seen: { [string]: boolean } = {}

		for _, item in MaterialService:GetDescendants() do
			if item:IsA("MaterialVariant") and not seen[item.Name] then
				seen[item.Name] = true
				table.insert(choices, { Text = item.Name, Value = item.Name, Image = item.ColorMap })
			end
		end
		table.sort(choices, function(a, b)
			return a.Text < b.Text
		end)

		table.insert(choices, 1, { Text = "None", Value = "" })
		return choices
	end, function(value)
		if value == "" or typeof(value) ~= "string" then
			return "None"
		end
		-- A texture that was deleted or renamed in MaterialService is shown, but marked.
		for _, item in MaterialService:GetDescendants() do
			if item:IsA("MaterialVariant") and item.Name == value then
				return value
			end
		end
		return `{value} (missing)`
	end)
end

-- A dropdown of a fixed list of text choices (like "Top" / "Top & Bottom" / "All Sides").
local function optionsEditor(setting: Setting, host: Host): () -> ()
	local options = setting.Options or {}
	return dropdownEditor(host, function()
		local choices: { Choice } = {}
		for _, option in options do
			table.insert(choices, { Text = option, Value = option })
		end
		return choices
	end, function(value)
		return if typeof(value) == "string" then value else "?"
	end)
end

-- A gradient (ColorSequence): a preview bar; click it to open the gradient editor.
local function gradientEditor(setting: Setting, host: Host): () -> ()
	local button = Ui.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		BackgroundColor3 = Color3.new(1, 1, 1),
		Size = UDim2.new(1, -12, 0, 14),
		Position = UDim2.new(0, 6, 0.5, -7),
		Parent = host.Frame,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 2) }),
	})
	local stroke = Ui.new("UIStroke", { Thickness = 1, Parent = button })
	Theme.bind(stroke, "Color", C.Border)
	local gradient = Ui.new("UIGradient", { Parent = button })

	button.Activated:Connect(function()
		ColorPopup.editGradient(
			{ Layer = host.Layer, Widget = host.Widget },
			setting.Name,
			host.getValue(),
			setting.Default,
			host.setValue
		)
	end)

	local function refresh()
		local value = host.getValue()
		if typeof(value) == "ColorSequence" then
			gradient.Color = value
		end
	end
	refresh()
	return refresh
end

-- Builds the right editor for this setting's kind of value. Returns its refresh function.
function Editors.create(setting: Setting, host: Host): () -> ()
	local kind = typeof(setting.Default)

	if setting.Choices == "Texture" then
		return textureEditor(setting, host)
	elseif setting.Choices == "Angle" then
		return angleEditor(setting, host)
	elseif setting.Options then
		return optionsEditor(setting, host)
	elseif kind == "ColorSequence" then
		return gradientEditor(setting, host)
	elseif kind == "number" then
		return numberEditor(setting, host)
	elseif kind == "boolean" then
		return booleanEditor(setting, host)
	elseif kind == "Color3" then
		return colorEditor(setting, host)
	elseif kind == "Vector3" then
		return vector3Editor(setting, host)
	elseif kind == "EnumItem" then
		return enumEditor(setting, host)
	end

	-- Anything else: plain text.
	return textEditor(host, tostring, function(text)
		return text
	end)
end

Editors.formatNumber = formatNumber
Editors.dropdown = dropdownEditor -- a dropdown on any host (used for the Preset menu)

return Editors
