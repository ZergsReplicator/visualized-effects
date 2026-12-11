--!strict
--[[
	Icons
	=====
	Every icon the plugin uses, in one place. They're plain white pictures, and
	the UI tints them with Studio's text color, so they read well in both the
	dark and light themes.

	(These are the image ids inside the uploaded decals: a decal's own id can't
	be shown in an ImageLabel, its image id can.)
]]

local function image(id: number): string
	return "rbxassetid://" .. id
end

local Icons = {
	-- Effects
	Snow = image(125884111771213),
	Leaves = image(11330204834),
	Lightning = image(134732592111406),
	Fog = image(131794353088107),
	WaterDrop = image(4987600247),
	Wind = image(17514296880), -- for the wind effect, later
	Particles = image(134732592111406), -- Particle Emitter. Placeholder (same as Lightning): swap in a sparkle icon

	-- Toolbar and buttons
	Visualize = image(6523858394),
	StopVisualize = image(13571270194),
	Speed = image(1114393432),
	Pause = image(6724857700),
	Restart = image(6723921202),
	Search = image(2804603863),
	Delete = image(11768918600),
	Audio = image(302250236),
	SoundOff = image(11488028230),

	-- Messages and sections
	Info = image(76311199408449),
	Warning = image(11745872910),
	Server = image(9692125126),
	Performance = image(92997438169789),
}

return Icons
