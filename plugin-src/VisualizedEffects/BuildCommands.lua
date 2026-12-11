--!strict
--[[
	BuildCommands
	=============
	The command bar at the top of Building mode: type what you want, press
	Enter. Slashes are optional (/set, //set and set all work).

	    /sphere granite 24         a granite ball, radius 24 studs, at corner 1
	    /hsphere glass 24          the same, hollow
	    /set 50%brick,50%cobble    fill the selection with a mix
	    /walls wood 2              2-block-thick walls around the selection
	    /stack 4 up                repeat the selection 4 times upwards
	    /gen neon x^2+z^2<y^2      a formula shape inside the selection

	Each command calls into the "controller" Building mode gives it, so
	buttons and commands always do exactly the same thing.
]]

local BuildPattern = require(script.Parent.BuildPattern)
local BuildShapes = require(script.Parent.BuildShapes)
local BuildExpr = require(script.Parent.BuildExpr)

export type Controller = {
	Region: any,
	patterns: () -> { [number]: BuildPattern.Pattern },
	setPattern: (slot: number, pattern: BuildPattern.Pattern) -> (),
	target: () -> string,
	setTarget: (target: string) -> (),
	smooth: () -> boolean,
	setSmooth: (on: boolean) -> (),
	setGrid: (studs: number) -> (),
	cameraCell: () -> Vector3,
	direction: (word: string?) -> Vector3?,
	placeShape: (shape: BuildShapes.Shape, params: { [string]: number }, options: { [string]: any }) -> string,
	shapeParams: (shape: BuildShapes.Shape) -> { [string]: number },
	selectShape: (shape: BuildShapes.Shape, params: { [string]: number }?) -> (),
	studioSelection: () -> { Instance },
	undo: (times: number) -> string,
	redo: (times: number) -> string,
}

type Command = {
	Names: { string },
	Usage: string,
	Help: string,
	Run: (args: { string }, ctl: Controller) -> string,
}

local BuildCommands = {}

local commands: { Command } = {}
local byName: { [string]: Command } = {}

local function command(names: { string }, usage: string, help: string, run: (args: { string }, ctl: Controller) -> string)
	local entry: Command = { Names = names, Usage = usage, Help = help, Run = run }
	table.insert(commands, entry)
	for _, name in names do
		byName[name] = entry
	end
end

-- Splits on spaces, keeping "quoted text" and (brick color names) together.
function BuildCommands.split(text: string): { string }
	local words: { string } = {}
	local current = ""
	local depth = 0
	local quote = false
	for index = 1, #text do
		local ch = string.sub(text, index, index)
		if ch == '"' then
			quote = not quote
		elseif ch == "(" and not quote then
			depth += 1
			current ..= ch
		elseif ch == ")" and not quote then
			depth = math.max(0, depth - 1)
			current ..= ch
		elseif string.match(ch, "%s") and depth == 0 and not quote then
			if current ~= "" then
				table.insert(words, current)
				current = ""
			end
		else
			current ..= ch
		end
	end
	if current ~= "" then
		table.insert(words, current)
	end
	return words
end

local function needPattern(text: string?): BuildPattern.Pattern
	if not text then
		error("Which material? For example: granite, brick#a0522d or 50%grass,50%leafygrass", 0)
	end
	local pattern, problem = BuildPattern.parse(text)
	if not pattern then
		error(problem, 0)
	end
	return pattern
end

local function number(text: string?, default: number, label: string): number
	if text == nil then
		return default
	end
	local value = tonumber(text)
	if not value then
		error(`"{text}" isn't a number ({label}).`, 0)
	end
	return value
end

local function dirOf(ctl: Controller, word: string?): Vector3
	local dir = ctl.direction(word)
	if not dir then
		error(`"{word}" isn't a direction. Use up, down, forward, back, left, right, north, south, east, west or +x, -y...`, 0)
	end
	return dir
end

-- Patterns for a region action: the given main material, the current second one.
local function withPrimary(ctl: Controller, pattern: BuildPattern.Pattern): { [number]: BuildPattern.Pattern }
	local current = ctl.patterns()
	return { [1] = pattern, [2] = current[2] or pattern }
end

-- A number or a direction, in either order ("stack 3 up" or "stack up 3").
local function amountAndDirection(args: { string }, default: number): (number, string?)
	local amount, dir = default, nil
	for _, word in args do
		if tonumber(word) then
			amount = tonumber(word) :: number
		else
			dir = word
		end
	end
	return amount, dir
end

---------------------------------------------------------------------------
-- The commands
---------------------------------------------------------------------------

command({ "help", "?", "commands" }, "help [command]", "Lists every command, or explains one.", function(args)
	if args[1] then
		local entry = byName[string.lower(args[1])]
		if entry then
			return `/{entry.Usage}  -  {entry.Help}`
		end
		local shape = BuildShapes.find(args[1])
		if shape then
			local names = {}
			for _, param in shape.Params do
				table.insert(names, string.lower(param.Label))
			end
			return `/{shape.Id} <material> {table.concat(names, " ")}  -  {shape.Description} Sizes are in studs. (add "hollow", "smooth" or "fit"; /h{shape.Id} = hollow)`
		end
		return `There's no command called "{args[1]}".`
	end
	local names = {}
	for _, entry in commands do
		table.insert(names, entry.Names[1])
	end
	return "Commands: " .. table.concat(names, ", ") .. ". Shapes: type /shapes. More: /help <command>."
end)

command({ "shapes", "shapelist" }, "shapes", "Lists every shape you can build.", function()
	local names = {}
	for _, shape in BuildShapes.List do
		table.insert(names, shape.Id)
	end
	return `{#names} shapes: ` .. table.concat(names, ", ") .. ". Build one: /<shape> <material> <sizes in studs...>"
end)

command({ "pos1", "p1", "1" }, "pos1 [x y z]", "Puts corner 1 where the camera is looking (or at x y z, in studs).", function(args, ctl)
	local cell = if args[3] then ctl.Region:cellAt(Vector3.new(number(args[1], 0, "x"), number(args[2], 0, "y"), number(args[3], 0, "z"))) else ctl.cameraCell()
	ctl.Region:setPos(1, cell)
	return `Corner 1 set at {cell.X}, {cell.Y}, {cell.Z}.`
end)

command({ "pos2", "p2", "2" }, "pos2 [x y z]", "Puts corner 2 where the camera is looking (or at x y z, in studs).", function(args, ctl)
	local cell = if args[3] then ctl.Region:cellAt(Vector3.new(number(args[1], 0, "x"), number(args[2], 0, "y"), number(args[3], 0, "z"))) else ctl.cameraCell()
	ctl.Region:setPos(2, cell)
	return `Corner 2 set at {cell.X}, {cell.Y}, {cell.Z}.`
end)

command({ "desel", "deselect", "unselect", "selclear" }, "desel", "Clears the selection.", function(_args, ctl)
	ctl.Region:clear()
	return "Selection cleared."
end)

command({ "selparts", "fitsel", "around" }, "selparts", "Fits the selection around the parts selected in Studio.", function(_args, ctl)
	if ctl.Region:fitTo(ctl.studioSelection()) then
		local s = ctl.Region:size()
		return `Selection fitted around the selected parts: {s.X} × {s.Y} × {s.Z}.`
	end
	return "Select some parts or models in Studio first."
end)

command({ "size", "info", "count" }, "size", "Tells you the selection's size and how many parts are in it.", function(_args, ctl)
	local s = ctl.Region:size()
	local parts = ctl.Region:partsInside()
	return `Selection: {s.X} × {s.Y} × {s.Z} blocks ({ctl.Region:volume()} total) of {ctl.Region.Grid} studs. {#parts} part{if #parts == 1 then "" else "s"} inside.`
end)

command({ "grid", "blocksize", "unit" }, "grid <studs>", "Sets the block size in studs (0.05 to 64).", function(args, ctl)
	local studs = math.clamp(number(args[1], 4, "studs"), 0.05, 64)
	ctl.setGrid(studs)
	return `Blocks are now {studs} studs.`
end)

command({ "target", "mode" }, "target parts|terrain", "Builds with parts or with terrain.", function(args, ctl)
	local word = string.lower(args[1] or "")
	if word == "terrain" or word == "t" then
		ctl.setTarget("Terrain")
	elseif word == "parts" or word == "part" or word == "p" then
		ctl.setTarget("Parts")
	else
		error("Use /target parts or /target terrain.", 0)
	end
	return `Now building with {string.lower(ctl.target())}.`
end)

command({ "terrain" }, "terrain", "Switches to building with terrain.", function(_args, ctl)
	ctl.setTarget("Terrain")
	return "Now building with terrain."
end)

command({ "parts" }, "parts", "Switches to building with parts.", function(_args, ctl)
	ctl.setTarget("Parts")
	return "Now building with parts."
end)

command({ "style" }, "style blocky|smooth", "Blocky = grid blocks. Smooth = real balls, cylinders and wedges where the shape allows.", function(args, ctl)
	local word = string.lower(args[1] or "")
	if word == "smooth" then
		ctl.setSmooth(true)
	elseif word == "blocky" or word == "blocks" then
		ctl.setSmooth(false)
	else
		ctl.setSmooth(not ctl.smooth())
	end
	return `Style: {if ctl.smooth() then "Smooth" else "Blocky"}.`
end)

command({ "mat", "material", "pattern", "use" }, "mat <material>", "Sets the main material.", function(args, ctl)
	local pattern = needPattern(table.concat(args, " "))
	ctl.setPattern(1, pattern)
	return `Main material: {BuildPattern.describe(pattern)}.`
end)

command({ "mat2", "material2", "second" }, "mat2 <material>", "Sets the second material (leaves, snow caps, rungs, railings).", function(args, ctl)
	local pattern = needPattern(table.concat(args, " "))
	ctl.setPattern(2, pattern)
	return `Second material: {BuildPattern.describe(pattern)}.`
end)

command({ "set", "fill" }, "set [material]", "Fills the whole selection.", function(args, ctl)
	local pattern = if args[1] then needPattern(args[1]) else ctl.patterns()[1]
	return ctl.Region:fill(withPrimary(ctl, pattern), ctl.target())
end)

command({ "walls", "wall" }, "walls [material] [thickness]", "Builds the four walls around the selection.", function(args, ctl)
	local pattern = if args[1] and not tonumber(args[1]) then needPattern(args[1]) else ctl.patterns()[1]
	local t = tonumber(args[2] or (if tonumber(args[1]) then args[1] else nil)) or 1
	return ctl.Region:walls(withPrimary(ctl, pattern), ctl.target(), t)
end)

command({ "faces", "outline", "box", "room" }, "faces [material] [thickness]", "Builds walls, floor and ceiling: a hollow box.", function(args, ctl)
	local pattern = if args[1] and not tonumber(args[1]) then needPattern(args[1]) else ctl.patterns()[1]
	local t = tonumber(args[2] or (if tonumber(args[1]) then args[1] else nil)) or 1
	return ctl.Region:faces(withPrimary(ctl, pattern), ctl.target(), t)
end)

command({ "clear", "del", "delete", "remove", "erase" }, "clear", "Removes everything in the selection.", function(_args, ctl)
	return ctl.Region:clearInside(ctl.target())
end)

command({ "replace", "rep", "swap" }, "replace [from] <to>", "Changes matching parts (or all, if you give one material) to another material.", function(args, ctl)
	if #args >= 2 then
		local from = if args[1] == "*" or string.lower(args[1]) == "any" then nil else needPattern(args[1])
		return ctl.Region:replace(from, needPattern(args[2]), ctl.target())
	end
	return ctl.Region:replace(nil, needPattern(args[1]), ctl.target())
end)

command({ "overlay", "cover", "layer" }, "overlay [material] [depth]", "Puts a layer on top of every surface in the selection.", function(args, ctl)
	local pattern = if args[1] and not tonumber(args[1]) then needPattern(args[1]) else ctl.patterns()[1]
	local depth = tonumber(args[2] or (if tonumber(args[1]) then args[1] else nil)) or 1
	return ctl.Region:overlay(withPrimary(ctl, pattern), ctl.target(), depth)
end)

command({ "line", "ln" }, "line [material] [thickness]", "Draws a line from corner 1 to corner 2.", function(args, ctl)
	local pattern = if args[1] and not tonumber(args[1]) then needPattern(args[1]) else ctl.patterns()[1]
	local t = tonumber(args[2] or (if tonumber(args[1]) then args[1] else nil)) or 1
	return ctl.Region:line(withPrimary(ctl, pattern), ctl.target(), t, ctl.smooth())
end)

command({ "move", "mv" }, "move [amount] [direction]", "Moves everything in the selection (default: 1 block, the way you're facing).", function(args, ctl)
	local amount, dir = amountAndDirection(args, 1)
	return ctl.Region:move(amount, dirOf(ctl, dir), ctl.target())
end)

command({ "stack", "repeat" }, "stack [count] [direction]", "Repeats the selection's contents next to itself.", function(args, ctl)
	local count, dir = amountAndDirection(args, 1)
	return ctl.Region:stack(math.clamp(math.floor(count), 1, 200), dirOf(ctl, dir), ctl.target())
end)

command({ "expand", "grow" }, "expand <amount> [direction]", "Grows the selection (both ways along every side if no direction).", function(args, ctl)
	local amount, dir = amountAndDirection(args, 1)
	ctl.Region:expand(amount, if dir then dirOf(ctl, dir) else nil)
	local s = ctl.Region:size()
	return `Selection is now {s.X} × {s.Y} × {s.Z}.`
end)

command({ "contract", "shrink" }, "contract <amount> [direction]", "Shrinks the selection.", function(args, ctl)
	local amount, dir = amountAndDirection(args, 1)
	if dir then
		-- Shrinking "up" pulls the top side down.
		ctl.Region:expand(-amount, dirOf(ctl, dir))
	else
		ctl.Region:expand(-amount, nil)
	end
	local s = ctl.Region:size()
	return `Selection is now {s.X} × {s.Y} × {s.Z}.`
end)

command({ "shift", "nudge" }, "shift <amount> [direction]", "Moves the selection box (not what's in it).", function(args, ctl)
	local amount, dir = amountAndDirection(args, 1)
	ctl.Region:shift(amount, dirOf(ctl, dir))
	return "Selection moved."
end)

command({ "copy", "c" }, "copy", "Copies the selection's parts (and terrain, in terrain mode).", function(_args, ctl)
	return ctl.Region:copy(ctl.target() == "Terrain")
end)

command({ "cut", "x" }, "cut", "Copies the selection, then clears it.", function(_args, ctl)
	return ctl.Region:cut(ctl.target())
end)

command({ "paste", "v" }, "paste", "Pastes the clipboard at corner 1.", function(_args, ctl)
	local cell = ctl.Region.Pos1 or ctl.cameraCell()
	return ctl.Region:paste(cell)
end)

command({ "rotate", "rot", "turn" }, "rotate [degrees]", "Turns the clipboard (90, 180, 270; negative = other way).", function(args, ctl)
	local degrees = number(args[1], 90, "degrees")
	return ctl.Region:rotateClipboard(math.round(degrees / 90))
end)

command({ "flip", "mirror" }, "flip [direction]", "Mirrors the clipboard (default: the way you're facing).", function(args, ctl)
	local dir = dirOf(ctl, args[1])
	local axis = if math.abs(dir.X) > 0.5 then "x" elseif math.abs(dir.Y) > 0.5 then "y" else "z"
	return ctl.Region:flipClipboard(axis)
end)

command({ "naturalize", "natural" }, "naturalize", "Terrain: grass on top, ground below, rock deeper.", function(_args, ctl)
	return ctl.Region:naturalize()
end)

command({ "gen", "generate", "g", "formula" }, "gen <material> <formula>", "Fills the selection where a formula in x, y, z (-1..1) is true. Example: /gen glass x^2+z^2 < (1-y)/2", function(args, ctl)
	if #args < 2 then
		error("Give a material and a formula, like: /gen glass x^2+y^2+z^2 < 1", 0)
	end
	local pattern = needPattern(args[1])
	local fn, problem = BuildExpr.compile(table.concat(args, " ", 2))
	if not fn then
		error(problem, 0)
	end
	return ctl.Region:formula(withPrimary(ctl, pattern), ctl.target(), fn)
end)

command({ "undo", "z" }, "undo [times]", "Undoes the last build step(s).", function(args, ctl)
	return ctl.undo(math.clamp(math.floor(number(args[1], 1, "times")), 1, 50))
end)

command({ "redo", "y" }, "redo [times]", "Redoes what Undo took back.", function(args, ctl)
	return ctl.redo(math.clamp(math.floor(number(args[1], 1, "times")), 1, 50))
end)

command({ "separate", "blocks", "merge" }, "separate [on|off]", "On: every visible block is its own block-sized part (stretching adds blocks). Off: blocks merge into as few parts as possible.", function(args)
	local Engine = require(script.Parent.BuildEngine) :: any
	local word = string.lower(args[1] or "")
	Engine.Style.Separate = if word == "on" then true elseif word == "off" then false else not Engine.Style.Separate
	return if Engine.Style.Separate then "Separate blocks: on (each visible block is its own part)." else "Separate blocks: off (merged into few parts)."
end)

command({ "shading", "shade" }, "shading <percent>", "How much each block's color varies with separate blocks (0 to 30).", function(args)
	local Engine = require(script.Parent.BuildEngine) :: any
	Engine.Style.Shading = math.clamp(number(args[1], 6, "percent"), 0, 30) / 100
	return `Block shading: {math.round(Engine.Style.Shading * 100)}%.`
end)

command({ "gradient", "grad", "fade" }, "gradient [on|off|colors|mode|dir|angle|steps|jitter|apply|reverse|scale] ...",
	"Colors builds with a gradient. Examples: /gradient #ff8800 #6a2cff  ·  /gradient mode radial  ·  /gradient dir x  ·  /gradient angle 45 30  ·  /gradient steps 5  ·  /gradient jitter 10  ·  /gradient apply second",
	function(args)
		local Engine = require(script.Parent.BuildEngine) :: any
		local Gradient = require(script.Parent.BuildGradient) :: any
		local g = Engine.Style.Gradient
		local sub = string.lower(args[1] or "")
		local rest = { table.unpack(args, 2) }

		local function colorsFrom(words: { string }): ColorSequence
			local colors = {}
			for _, word in words do
				local color = Gradient.parseColor(word)
				if not color then
					error(`"{word}" isn't a color. Use #ff8800, 255,136,0 or a BrickColor name (Really_red).`, 0)
				end
				table.insert(colors, color)
			end
			if #colors < 2 then
				error("A gradient needs at least two colors, like: /gradient #ff8800 #6a2cff", 0)
			end
			return Gradient.fromColors(colors)
		end

		if sub == "" then
			-- just describe it
		elseif sub == "on" or sub == "off" then
			g.Enabled = sub == "on"
		elseif sub == "colors" or sub == "colours" or sub == "color" then
			g.Colors = colorsFrom(rest)
			g.Enabled = true
		elseif sub == "mode" then
			local wanted = string.lower(rest[1] or "")
			local found = nil
			for _, mode in Gradient.Modes do
				if string.lower(mode) == wanted then
					found = mode
				end
			end
			if not found then
				error("Modes: linear, mirror, radial, sphere, noise.", 0)
			end
			g.Mode = found
			g.Enabled = true
		elseif sub == "dir" or sub == "direction" then
			local preset = Gradient.Directions[string.lower(rest[1] or "")]
			if not preset then
				error("Directions: up, down, x, -x, z, -z, north, south, east, west, diagonal (or /gradient angle <yaw> <pitch>).", 0)
			end
			g.Yaw, g.Pitch = preset[1], preset[2]
			g.Enabled = true
		elseif sub == "angle" or sub == "rotation" or sub == "rotate" then
			g.Yaw = number(rest[1], g.Yaw, "yaw") % 360
			g.Pitch = math.clamp(number(rest[2], g.Pitch, "pitch"), -90, 90)
			g.Enabled = true
		elseif sub == "steps" or sub == "bands" then
			local n = math.floor(number(rest[1], 0, "steps"))
			g.Steps = if n < 2 then 0 else math.min(n, 64)
		elseif sub == "jitter" or sub == "noise" and rest[1] and tonumber(rest[1]) then
			g.Jitter = math.clamp(number(rest[1], 0, "percent"), 0, 50) / 100
		elseif sub == "apply" or sub == "on-material" or sub == "target" then
			local word = string.lower(rest[1] or "")
			g.Apply = if word == "second" or word == "2" then "Second" elseif word == "both" or word == "all" then "Both" else "Main"
		elseif sub == "reverse" or sub == "flip" then
			g.Reverse = not g.Reverse
		elseif sub == "scale" then
			g.Scale = math.max(number(rest[1], 12, "studs"), 0.5)
		else
			-- "/gradient red blue" = set the colors straight away
			g.Colors = colorsFrom(args)
			g.Enabled = true
		end
		return Gradient.describe(g)
	end)

command({ "hide", "show" }, "hide | show", "Hides or shows the selection box in the 3D view.", function(args, ctl)
	local _ = args
	ctl.Region:setVisible(not ctl.Region.Visible)
	return if ctl.Region.Visible then "Selection box shown." else "Selection box hidden."
end)

---------------------------------------------------------------------------
-- Shapes: /<shape> [material] [numbers...] [hollow] [smooth] [fit]
---------------------------------------------------------------------------

local function runShape(shape: BuildShapes.Shape, args: { string }, ctl: Controller, hollow: boolean): string
	-- Start from the shape's current settings (sizes in studs).
	local params = ctl.shapeParams(shape)
	local options: { [string]: any } = { Hollow = hollow }
	local numbers: { number } = {}
	local pattern: BuildPattern.Pattern? = nil
	local formulaWords: { string } = {}
	for _, word in args do
		local lower = string.lower(word)
		if tonumber(word) and not shape.Expression then
			table.insert(numbers, tonumber(word) :: number)
		elseif lower == "hollow" or lower == "-h" then
			options.Hollow = true
		elseif lower == "smooth" or lower == "-s" then
			options.Smooth = true
		elseif lower == "blocky" or lower == "-b" then
			options.Smooth = false
		elseif lower == "fit" or lower == "-f" then
			options.Fit = true
		elseif lower == "here" or lower == "cam" then
			options.AtCamera = true
		elseif pattern == nil and (not shape.Expression or #formulaWords == 0) and BuildPattern.parse(word) then
			pattern = BuildPattern.parse(word)
		elseif shape.Expression then
			table.insert(formulaWords, word)
		else
			error(`"{word}" isn't a material, a number, or one of: hollow, smooth, fit.`, 0)
		end
	end
	for index, value in numbers do
		local param = shape.Params[index]
		if param then
			params[param.Key] = if BuildShapes.isLength(param) then math.max(value, 0.05) else math.clamp(value, param.Min, param.Max)
		end
	end
	if shape.Expression then
		options.FormulaText = table.concat(formulaWords, " ")
	end
	if pattern then
		options.Pattern = pattern
	end
	ctl.selectShape(shape, params)
	return ctl.placeShape(shape, params, options)
end

-- Runs one line typed into the command bar. Returns the message to show, and whether it worked.
function BuildCommands.run(line: string, ctl: Controller): (string, boolean)
	local text = string.gsub(line, "^%s*/*", "")
	local words = BuildCommands.split(text)
	if #words == 0 then
		return "Type a command, like /sphere granite 6 or /help.", false
	end
	local name = string.lower(table.remove(words, 1) :: string)
	local ok, result = pcall(function(): string
		local entry = byName[name]
		if entry then
			return entry.Run(words, ctl)
		end
		local shape = BuildShapes.find(name)
		if shape then
			return runShape(shape, words, ctl, false)
		end
		-- "h" + a shape = hollow ("/hsphere", "/hcyl").
		if string.sub(name, 1, 1) == "h" then
			local hollowShape = BuildShapes.find(string.sub(name, 2))
			if hollowShape then
				return runShape(hollowShape, words, ctl, true)
			end
		end
		error(`Unknown command "{name}". Type /help for the list, or /shapes for every shape.`, 0)
	end)
	return tostring(result), ok
end

-- Suggestions for the command bar as you type: { "/usage - help" }.
function BuildCommands.suggest(prefix: string): { string }
	local text = string.lower((string.gsub(prefix, "^%s*/*", "")))
	local word = string.match(text, "^(%S*)") or ""
	local hasSpace = string.find(text, "%s") ~= nil
	local out: { string } = {}
	if word == "" then
		return out
	end
	for _, entry in commands do
		for _, name in entry.Names do
			if (hasSpace and name == word) or (not hasSpace and string.sub(name, 1, #word) == word) then
				table.insert(out, `/{entry.Usage}  -  {entry.Help}`)
				break
			end
		end
		if #out >= 4 then
			return out
		end
	end
	for _, shape in BuildShapes.List do
		local id = shape.Id
		if (hasSpace and (id == word or "h" .. id == word)) or (not hasSpace and (string.sub(id, 1, #word) == word or string.sub("h" .. id, 1, #word) == word)) then
			local labels = {}
			for _, param in shape.Params do
				table.insert(labels, string.lower(param.Label))
			end
			table.insert(out, `/{id} <material> {table.concat(labels, " ")}  -  {shape.Name}`)
		end
		if #out >= 4 then
			break
		end
	end
	return out
end

BuildCommands.List = commands

return BuildCommands
