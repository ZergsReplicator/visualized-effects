--!strict
--[[
	Tooltip
	=======
	The little window that appears next to your cursor when you hover a
	setting's name, explaining what it does.

	    tooltip:attach(nameLabel, function() return "What this does..." end)
]]

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)

local C = Theme.Color

local SHOW_DELAY = 0.35 -- seconds of hovering before the tooltip appears
local WIDTH = 240
local CURSOR_GAP = Vector2.new(14, 18) -- how far from the cursor the tooltip sits

export type Tooltip = {
	Widget: DockWidgetPluginGui,
	Frame: Frame,
	Text: TextLabel,
	HoverToken: number,
	attach: (self: Tooltip, target: GuiObject, getText: () -> string) -> (),
	show: (self: Tooltip, text: string) -> (),
	hide: (self: Tooltip) -> (),
	follow: (self: Tooltip) -> (),
}

local Tooltip = {}
Tooltip.__index = Tooltip

function Tooltip.new(widget: DockWidgetPluginGui, layer: GuiObject): Tooltip
	local text = Ui.label({
		Name = "Text",
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
		TextYAlignment = Enum.TextYAlignment.Top,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		RichText = true,
		ZIndex = 101,
	})

	local frame = Ui.new("Frame", {
		Name = "Tooltip",
		Visible = false,
		ZIndex = 100,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromOffset(WIDTH, 0),
		BorderSizePixel = 0,
		Parent = layer,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
		Ui.new("UIPadding", {
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
		}),
		text,
	})
	Theme.bind(frame, "BackgroundColor3", C.Tooltip)
	Theme.bind(text, "TextColor3", C.MainText)

	local stroke = Ui.new("UIStroke", { Thickness = 1, Parent = frame })
	Theme.bind(stroke, "Color", C.Border)

	local self = setmetatable({
		Widget = widget,
		Frame = frame,
		Text = text,
		HoverToken = 0,
	}, Tooltip) :: any
	return self
end

-- Moves the tooltip next to the cursor, flipping to the left/up if it would leave the window.
function Tooltip.follow(self: Tooltip): ()
	local mouse = self.Widget:GetRelativeMousePosition()
	local windowSize = self.Widget.AbsoluteSize
	local size = self.Frame.AbsoluteSize

	local x = mouse.X + CURSOR_GAP.X
	local y = mouse.Y + CURSOR_GAP.Y
	if x + size.X > windowSize.X then
		x = math.max(0, mouse.X - size.X - 6)
	end
	if y + size.Y > windowSize.Y then
		y = math.max(0, mouse.Y - size.Y - 6)
	end

	self.Frame.Position = UDim2.fromOffset(x, y)
end

function Tooltip.show(self: Tooltip, text: string): ()
	self.Text.Text = text
	self.Frame.Visible = true
	self:follow()
end

function Tooltip.hide(self: Tooltip): ()
	self.HoverToken += 1 -- cancels a tooltip that was about to appear
	self.Frame.Visible = false
end

-- Shows a tooltip while the mouse rests on `target`.
function Tooltip.attach(self: Tooltip, target: GuiObject, getText: () -> string): ()
	target.MouseEnter:Connect(function()
		self.HoverToken += 1
		local token = self.HoverToken
		task.delay(SHOW_DELAY, function()
			if token == self.HoverToken then
				self:show(getText())
			end
		end)
	end)

	target.MouseMoved:Connect(function()
		if self.Frame.Visible then
			self:follow()
		end
	end)

	target.MouseLeave:Connect(function()
		self:hide()
	end)

	-- Clicking hides it (and stops it appearing), so it never sits over a menu that opens.
	target.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 then
			self:hide()
		end
	end)
end

return Tooltip
