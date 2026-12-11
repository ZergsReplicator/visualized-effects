--!strict
--[[
	Ui
	==
	Small helpers for building the plugin's interface in code.

	    Ui.new("Frame", { Size = UDim2.fromScale(1, 1) }, { child1, child2 })

	creates a Frame, sets its properties, and parents the children to it.
	Every widget here takes its colors from Theme, so it matches Studio.
]]

local Theme = require(script.Parent.Theme)
local Sounds = require(script.Parent.Sounds)

local C = Theme.Color
local M = Theme.Modifier

local Ui = {}

-- Creates an instance, sets properties, and parents children to it.
-- "Parent" is always applied last (it's faster, and avoids half-built UI flashing).
function Ui.new(className: string, properties: { [string]: any }?, children: { Instance }?): any
	local instance = Instance.new(className)
	local parent = nil

	for key, value in properties or {} do
		if key == "Parent" then
			parent = value
		else
			(instance :: any)[key] = value
		end
	end

	for _, child in children or {} do
		child.Parent = instance
	end

	if parent then
		instance.Parent = parent
	end
	return instance
end

-- Plain text in Studio's font.
function Ui.label(properties: { [string]: any }): TextLabel
	local label = Ui.new("TextLabel", {
		BackgroundTransparency = 1,
		FontFace = Theme.Font,
		TextSize = Theme.TextSize,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	Theme.bind(label, "TextColor3", C.MainText)
	for key, value in properties do
		(label :: any)[key] = value
	end
	return label
end

-- A small white icon, tinted with Studio's text color so it shows in both themes.
function Ui.icon(image: string, size: number?, color: Enum.StudioStyleGuideColor?): ImageLabel
	local pixels = size or 16
	local icon: ImageLabel = Ui.new("ImageLabel", {
		Name = "Icon",
		Image = image,
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		Size = UDim2.fromOffset(pixels, pixels),
	})
	Theme.bind(icon, "ImageColor3", color or C.MainText)
	return icon
end

export type ButtonStyle = "Main" | "Normal" | "Flat"

-- A clickable button that lights up on hover and plays the UI sounds.
--   Main   = the blue "do it" button (Save)
--   Normal = a regular grey button
--   Flat   = no background until hovered (toolbar style)
-- With `icon`, the button shows that icon before its text (or only the icon if text is "").
-- Change a button's text or icon later with Ui.setButton.
function Ui.button(text: string, style: ButtonStyle, onClick: () -> (), icon: string?): TextButton
	local background = if style == "Main" then C.MainButton else C.Button
	local textColor = if style == "Main" then C.BrightText else C.ButtonText

	local button: TextButton = Ui.new("TextButton", {
		AutoButtonColor = false,
		FontFace = Theme.Font,
		TextSize = Theme.TextSize,
		Text = if icon then "" else text,
		BorderSizePixel = 0,
		BackgroundTransparency = if style == "Flat" then 1 else 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24),
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
		Ui.new("UIPadding", {
			PaddingLeft = UDim.new(0, if icon then 6 else 10),
			PaddingRight = UDim.new(0, if icon and text == "" then 6 else 10),
		}),
	})

	-- With an icon: [icon] [text], side by side, centred.
	local iconLabel: ImageLabel? = nil
	local textLabel: TextLabel? = nil
	if icon then
		local content = Ui.new("Frame", {
			Name = "Content",
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			Parent = button,
		}, {
			Ui.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 5),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		local newIcon = Ui.icon(icon, 16)
		newIcon.Parent = content
		iconLabel = newIcon
		textLabel = Ui.label({
			Name = "Label",
			Text = text,
			Visible = text ~= "",
			LayoutOrder = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			TextTruncate = Enum.TextTruncate.None,
			Parent = content,
		})
	end

	local enabled = true
	local hovered = false

	-- One place decides the look, so hover and disabled never fight.
	-- A disabled Main button turns grey like Studio's (the theme's
	-- "disabled blue" is still bright blue).
	local function paint(): ()
		local flatAndIdle = style == "Flat" and not (hovered and enabled)
		button.BackgroundTransparency = if flatAndIdle then 1 else 0
		local textTarget: GuiObject = textLabel or button
		if not enabled then
			Theme.bind(button, "BackgroundColor3", C.Button, M.Disabled)
			Theme.bind(textTarget, "TextColor3", C.ButtonText, M.Disabled)
			if iconLabel then
				Theme.bind(iconLabel, "ImageColor3", C.ButtonText, M.Disabled)
			end
		else
			Theme.bind(button, "BackgroundColor3", background, if hovered then M.Hover else M.Default)
			Theme.bind(textTarget, "TextColor3", textColor)
			if iconLabel then
				Theme.bind(iconLabel, "ImageColor3", textColor)
			end
		end
	end
	paint()

	button.MouseEnter:Connect(function()
		hovered = true
		paint()
		if enabled then
			Sounds.hover()
		end
	end)
	button.MouseLeave:Connect(function()
		hovered = false
		paint()
	end)
	button.Activated:Connect(function()
		if enabled then
			Sounds.click()
			onClick()
		end
	end)

	-- Lets callers grey the button out: button:SetAttribute("Enabled", false)
	button:GetAttributeChangedSignal("Enabled"):Connect(function()
		enabled = button:GetAttribute("Enabled") ~= false
		paint()
	end)

	return button
end

-- Changes a button's text and/or icon (works for buttons with or without an icon).
function Ui.setButton(button: TextButton, text: string?, icon: string?): ()
	local content = button:FindFirstChild("Content")
	if not content then
		if text then
			button.Text = text
		end
		return
	end
	local label = content:FindFirstChild("Label") :: TextLabel?
	local image = content:FindFirstChild("Icon") :: ImageLabel?
	if text and label then
		label.Text = text
		label.Visible = text ~= ""
	end
	if icon and image then
		image.Image = icon
	end
end

-- A text input box styled like Studio's property fields.
function Ui.textBox(properties: { [string]: any }): TextBox
	local box: TextBox = Ui.new("TextBox", {
		FontFace = Theme.Font,
		TextSize = Theme.TextSize,
		TextXAlignment = Enum.TextXAlignment.Left,
		ClearTextOnFocus = false,
		BorderSizePixel = 0,
		BackgroundTransparency = 1,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	Theme.bind(box, "TextColor3", C.MainText)
	Theme.bind(box, "PlaceholderColor3", C.DimmedText)

	-- Show an input-field background only while typing, like Studio does.
	box.Focused:Connect(function()
		box.BackgroundTransparency = 0
		box.TextTruncate = Enum.TextTruncate.None
		Theme.bind(box, "BackgroundColor3", C.InputFieldBackground)
	end)
	box.FocusLost:Connect(function()
		box.BackgroundTransparency = 1
		box.TextTruncate = Enum.TextTruncate.AtEnd
	end)

	for key, value in properties do
		(box :: any)[key] = value
	end
	return box
end

-- A 1-pixel line, used between rows and columns.
function Ui.line(properties: { [string]: any }): Frame
	local line = Ui.new("Frame", { BorderSizePixel = 0 })
	Theme.bind(line, "BackgroundColor3", C.Border)
	for key, value in properties do
		(line :: any)[key] = value
	end
	return line
end

-- A section header bar ("EXPLORER", "PROPERTIES").
function Ui.header(text: string): Frame
	local bar = Ui.new("Frame", {
		Size = UDim2.new(1, 0, 0, 22),
		BorderSizePixel = 0,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8) }),
	})
	Theme.bind(bar, "BackgroundColor3", C.Titlebar)

	local label = Ui.label({
		Name = "Title",
		Text = text,
		FontFace = Theme.FontBold,
		TextSize = 12,
		Size = UDim2.fromScale(1, 1),
	})
	label.Parent = bar
	return bar
end

return Ui
