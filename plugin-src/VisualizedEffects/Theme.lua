--!strict
--[[
	Theme
	=====
	Takes every color from Studio itself, so the plugin always matches the
	user's light or dark theme, and switches instantly when they change it.

	    Theme.bind(frame, "BackgroundColor3", Theme.Color.MainBackground)

	means "keep this frame's background the same as Studio's main background".
]]

local Theme = {}

Theme.Color = Enum.StudioStyleGuideColor
Theme.Modifier = Enum.StudioStyleGuideModifier

-- Studio's own font and sizes, so rows line up with the real Properties window.
Theme.Font = Font.new("rbxasset://fonts/families/BuilderSans.json")
Theme.FontBold = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
Theme.TextSize = 14
Theme.RowHeight = 24
Theme.Indent = 18

type Binding = {
	Property: string,
	Color: Enum.StudioStyleGuideColor,
	Modifier: Enum.StudioStyleGuideModifier,
}

-- Weak keys: when a UI object is destroyed, its bindings are forgotten too.
local bindings: { [Instance]: { Binding } } = setmetatable({}, { __mode = "k" }) :: any

-- Returns one of Studio's theme colors.
function Theme.get(color: Enum.StudioStyleGuideColor, modifier: Enum.StudioStyleGuideModifier?): Color3
	return settings().Studio.Theme:GetColor(color, modifier or Enum.StudioStyleGuideModifier.Default)
end

-- Sets object[property] to a theme color now, and again whenever the theme changes.
function Theme.bind(
	object: Instance,
	property: string,
	color: Enum.StudioStyleGuideColor,
	modifier: Enum.StudioStyleGuideModifier?
): ()
	local list = bindings[object]
	if not list then
		list = {}
		bindings[object] = list
	end

	-- Replace an older binding for the same property (e.g. hover -> normal).
	for index, binding in list do
		if binding.Property == property then
			table.remove(list, index)
			break
		end
	end

	local finalModifier = modifier or Enum.StudioStyleGuideModifier.Default
	table.insert(list, { Property = property, Color = color, Modifier = finalModifier })

	local target: any = object
	target[property] = Theme.get(color, finalModifier)
end

settings().Studio.ThemeChanged:Connect(function()
	for object, list in bindings do
		local target: any = object
		for _, binding in list do
			target[binding.Property] = Theme.get(binding.Color, binding.Modifier)
		end
	end
end)

return Theme
