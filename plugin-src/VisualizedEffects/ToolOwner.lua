--!strict
--[[
	ToolOwner
	=========
	The plugin has more than one click-in-the-3D-view tool (the Material
	Painter's brush, Building mode's wand, brush and paste stamp), but they
	all share one plugin mouse. Only one may listen at a time: whoever
	starts last takes over, and the one before is told to stop.

	    ToolOwner.activate(plugin, "Painter", function() ...stop... end)
	    ToolOwner.release(plugin, "Painter")
]]

local ToolOwner = {}

local current: string? = nil
local onLost: (() -> ())? = nil
local lastSwitch = 0

-- Takes the mouse for `name`. The previous owner's onLost runs first.
function ToolOwner.activate(plugin: Plugin, name: string, lost: () -> ()): ()
	if current and current ~= name and onLost then
		local previous = onLost
		current, onLost = nil, nil
		previous()
	end
	current = name
	onLost = lost
	lastSwitch = os.clock()
	plugin:Activate(true)
end

-- Gives the mouse back to Studio (only if `name` still has it).
function ToolOwner.release(plugin: Plugin, name: string): ()
	if current == name then
		current, onLost = nil, nil
		plugin:Deactivate()
	end
end

function ToolOwner.owner(): string?
	return current
end

-- Studio may report a deactivation while one of our tools hands over to another; ignore those.
function ToolOwner.justSwitched(): boolean
	return os.clock() - lastSwitch < 0.35
end

-- Studio took the mouse back (the user picked Select, Move...): forget the owner.
function ToolOwner.lost(): ()
	current, onLost = nil, nil
end

return ToolOwner
