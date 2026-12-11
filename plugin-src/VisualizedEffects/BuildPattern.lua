--!strict
--[[
	BuildPattern
	============
	What Building mode builds *with*. A pattern is one or more materials, each
	with an optional color and a weight:

	    granite                     all granite (in its natural color)
	    brick#a0522d                brick, in that color
	    brick(Really red)           brick, in a BrickColor by name
	    #ff8800                     smooth plastic in that color
	    60%grass,40%leafygrass      a random mix (the same cell always gets
	                                the same pick, so previews match builds)
	    air                         nothing: builds with air clear instead
	    glacier~                    a MaterialService texture by name works too

	Materials are matched without caring about case or spaces, and a short
	unique start is enough ("cobble" = Cobblestone).
]]

local MaterialService = game:GetService("MaterialService")

export type Entry = {
	Material: Enum.Material,
	Variant: string, -- MaterialVariant name ("" = none)
	Color: Color3?, -- nil = the material's natural color
	Weight: number,
	Air: boolean,
	Label: string,
}

export type Pattern = {
	Entries: { Entry },
	Total: number,
	Text: string,
}

local BuildPattern = {}

-- Each built-in material's natural color (grass comes out green, sand tan...).
BuildPattern.NaturalColors = {
	Asphalt = Color3.fromRGB(88, 90, 94), Basalt = Color3.fromRGB(62, 62, 68),
	Brick = Color3.fromRGB(165, 82, 60), Cardboard = Color3.fromRGB(190, 150, 100),
	Carpet = Color3.fromRGB(140, 62, 62), CeramicTiles = Color3.fromRGB(220, 214, 204),
	ClayRoofTiles = Color3.fromRGB(180, 92, 62), Cobblestone = Color3.fromRGB(132, 126, 116),
	Concrete = Color3.fromRGB(170, 170, 164), CorrodedMetal = Color3.fromRGB(122, 92, 72),
	CrackedLava = Color3.fromRGB(232, 112, 42), DiamondPlate = Color3.fromRGB(160, 166, 172),
	Fabric = Color3.fromRGB(110, 120, 152), Foil = Color3.fromRGB(205, 205, 210),
	Glacier = Color3.fromRGB(176, 214, 236), Glass = Color3.fromRGB(170, 210, 230),
	Granite = Color3.fromRGB(142, 136, 130), Grass = Color3.fromRGB(92, 140, 62),
	Ground = Color3.fromRGB(112, 90, 66), Ice = Color3.fromRGB(170, 210, 236),
	LeafyGrass = Color3.fromRGB(80, 130, 56), Leather = Color3.fromRGB(122, 80, 56),
	Limestone = Color3.fromRGB(210, 200, 170), Marble = Color3.fromRGB(222, 222, 216),
	Metal = Color3.fromRGB(150, 156, 162), Mud = Color3.fromRGB(92, 72, 52),
	Neon = Color3.fromRGB(90, 200, 255), Pavement = Color3.fromRGB(142, 142, 140),
	Pebble = Color3.fromRGB(152, 142, 126), Plaster = Color3.fromRGB(226, 220, 210),
	Rock = Color3.fromRGB(112, 106, 100), RoofShingles = Color3.fromRGB(92, 72, 66),
	Rubber = Color3.fromRGB(52, 52, 58), Salt = Color3.fromRGB(226, 226, 220),
	Sand = Color3.fromRGB(220, 196, 140), Sandstone = Color3.fromRGB(200, 152, 102),
	Slate = Color3.fromRGB(92, 96, 102), Snow = Color3.fromRGB(240, 245, 250),
	Wood = Color3.fromRGB(160, 112, 72), WoodPlanks = Color3.fromRGB(172, 122, 76),
	Plastic = Color3.fromRGB(163, 162, 165), SmoothPlastic = Color3.fromRGB(163, 162, 165),
	ForceField = Color3.fromRGB(120, 190, 255), Water = Color3.fromRGB(60, 130, 200),
} :: { [string]: Color3 }

-- Materials Terrain can be filled with. Anything else is swapped for the closest one.
local TERRAIN_OK: { [string]: boolean } = {}
for _, name in {
	"Asphalt", "Basalt", "Brick", "Cobblestone", "Concrete", "CrackedLava", "Glacier", "Grass",
	"Ground", "Ice", "LeafyGrass", "Limestone", "Mud", "Pavement", "Rock", "Salt", "Sand",
	"Sandstone", "Slate", "Snow", "WoodPlanks", "Water", "Air",
} do
	TERRAIN_OK[name] = true
end
local TERRAIN_SWAP: { [string]: string } = {
	Granite = "Rock", Marble = "Limestone", Pebble = "Cobblestone", Wood = "WoodPlanks",
	Plastic = "Concrete", SmoothPlastic = "Concrete", Metal = "Slate", DiamondPlate = "Slate",
	CorrodedMetal = "Basalt", Neon = "CrackedLava", Glass = "Ice", Foil = "Salt",
	Fabric = "Ground", Carpet = "Ground", Plaster = "Limestone", CeramicTiles = "Pavement",
	ClayRoofTiles = "Brick", RoofShingles = "Slate", Rubber = "Asphalt", Leather = "Mud",
	Cardboard = "Sandstone", ForceField = "Ice",
}

local SKIPPED = { Air = false, Water = false }

local function squash(text: string): string
	return string.lower((string.gsub(text, "[%s_%-]", "")))
end

-- name (squashed) -> material, plus every material in A-Z order.
local byName: { [string]: Enum.Material } = {}
local materialNames: { string } = {}
for _, item in Enum.Material:GetEnumItems() do
	byName[squash(item.Name)] = item
	if SKIPPED[item.Name] == nil then
		table.insert(materialNames, item.Name)
	end
end
table.sort(materialNames)
byName["stone"] = Enum.Material.Rock
byName["dirt"] = Enum.Material.Ground
byName["plank"] = Enum.Material.WoodPlanks
byName["planks"] = Enum.Material.WoodPlanks
byName["lava"] = Enum.Material.CrackedLava

-- Every material name a pattern can use (built-ins A-Z).
function BuildPattern.materialNames(): { string }
	return table.clone(materialNames)
end

-- MaterialService textures, by squashed name.
local function findVariant(name: string): MaterialVariant?
	local wanted = squash(name)
	for _, item in MaterialService:GetDescendants() do
		if item:IsA("MaterialVariant") and squash(item.Name) == wanted then
			return item
		end
	end
	return nil
end

local function findMaterial(name: string): (Enum.Material?, string?)
	local key = squash(name)
	if key == "" then
		return nil, nil
	end
	local exact = byName[key]
	if exact then
		return exact, nil
	end
	-- A MaterialService texture by its own name.
	local variant = findVariant(name)
	if variant then
		return variant.BaseMaterial, variant.Name
	end
	-- A unique start of a name ("cobble").
	local found: Enum.Material? = nil
	for squashed, material in byName do
		if string.sub(squashed, 1, #key) == key then
			if found and found ~= material then
				return nil, nil -- ambiguous
			end
			found = material
		end
	end
	return found, nil
end

local function parseColor(text: string): Color3?
	local hex = string.match(text, "^#?(%x%x%x%x%x%x)$")
	if hex then
		return Color3.fromHex(hex)
	end
	local short = string.match(text, "^#(%x%x%x)$")
	if short then
		local r, g, b = string.sub(short, 1, 1), string.sub(short, 2, 2), string.sub(short, 3, 3)
		return Color3.fromHex(r .. r .. g .. g .. b .. b)
	end
	local r, g, b = string.match(text, "^(%d+)%s*,%s*(%d+)%s*,%s*(%d+)$")
	if r then
		return Color3.fromRGB(math.clamp(tonumber(r) :: number, 0, 255), math.clamp(tonumber(g) :: number, 0, 255), math.clamp(tonumber(b) :: number, 0, 255))
	end
	-- A BrickColor by name ("Really red").
	local brick = BrickColor.new(text)
	if string.lower(brick.Name) == string.lower(text) then
		return brick.Color
	end
	return nil
end

local function entryLabel(entry: Entry): string
	if entry.Air then
		return "Air"
	end
	local name = if entry.Variant ~= "" then entry.Variant else entry.Material.Name
	if entry.Color then
		name ..= " #" .. entry.Color:ToHex()
	end
	return name
end

-- Parses one piece: [weight%]material[#hex | (BrickColor) | :r,g,b]
local function parseEntry(raw: string): (Entry?, string?)
	local text = string.match(raw, "^%s*(.-)%s*$") :: string
	local weight = 1
	local w, rest = string.match(text, "^(%d+%.?%d*)%%%s*(.*)$")
	if w then
		weight = math.max(tonumber(w) :: number, 0)
		text = rest :: string
	end

	local colorText: string? = nil
	local name = text
	local before, inParens = string.match(text, "^(.-)%s*%((.+)%)$")
	if before then
		name, colorText = before :: string, inParens
	else
		local b2, hex = string.match(text, "^(.-)(#%x+)$")
		if b2 then
			name, colorText = b2 :: string, hex
		else
			local b3, rgb = string.match(text, "^(.-):%s*(%d+%s*,%s*%d+%s*,%s*%d+)$")
			if b3 then
				name, colorText = b3 :: string, rgb
			end
		end
	end

	local color: Color3? = nil
	if colorText then
		color = parseColor(colorText)
		if not color then
			return nil, `"{colorText}" isn't a color (use #ff8800, 255,136,0 or a BrickColor name like (Really red)).`
		end
	end

	if name == "" then
		if color then
			local entry: Entry = { Material = Enum.Material.SmoothPlastic, Variant = "", Color = color, Weight = weight, Air = false, Label = "" }
			entry.Label = entryLabel(entry)
			return entry, nil
		end
		return nil, "Empty material name."
	end

	if squash(name) == "air" or squash(name) == "none" or squash(name) == "empty" then
		local entry: Entry = { Material = Enum.Material.Air, Variant = "", Color = nil, Weight = weight, Air = true, Label = "Air" }
		return entry, nil
	end

	local material, variant = findMaterial(name)
	if not material then
		return nil, `No material called "{name}". Try granite, brick, wood, glass, neon, grass, sand...`
	end
	local entry: Entry = { Material = material, Variant = variant or "", Color = color, Weight = weight, Air = false, Label = "" }
	entry.Label = entryLabel(entry)
	return entry, nil
end

-- Parses a whole pattern ("60%grass,40%leafygrass"). Returns nil and a message if it's wrong.
function BuildPattern.parse(text: string): (Pattern?, string?)
	local entries: { Entry } = {}
	local total = 0
	-- Split on commas that aren't inside "(...)" or an r,g,b triple after ":".
	local pieces: { string } = {}
	local depth = 0
	local current = ""
	local i = 1
	while i <= #text do
		local ch = string.sub(text, i, i)
		if ch == "(" then
			depth += 1
		elseif ch == ")" then
			depth = math.max(depth - 1, 0)
		end
		if ch == "," and depth == 0 and not string.match(current, ":%s*%d+%s*$") and not string.match(current, ":%s*%d+%s*,%s*%d+%s*$") then
			table.insert(pieces, current)
			current = ""
		else
			current ..= ch
		end
		i += 1
	end
	table.insert(pieces, current)

	for _, piece in pieces do
		if string.match(piece, "^%s*$") then
			continue
		end
		local entry, problem = parseEntry(piece)
		if not entry then
			return nil, problem
		end
		table.insert(entries, entry)
		total += entry.Weight
	end
	if #entries == 0 then
		return nil, "Type a material, like granite or 50%brick,50%cobblestone."
	end
	if total <= 0 then
		return nil, "The weights add up to 0%."
	end
	return { Entries = entries, Total = total, Text = text }, nil
end

-- A pattern of one material (used by the material buttons).
function BuildPattern.single(material: Enum.Material, color: Color3?, variant: string?): Pattern
	local entry: Entry = { Material = material, Variant = variant or "", Color = color, Weight = 1, Air = material == Enum.Material.Air, Label = "" }
	entry.Label = entryLabel(entry)
	return { Entries = { entry }, Total = 1, Text = entry.Label }
end

-- Written-out form of a pattern, for the text box.
function BuildPattern.toText(pattern: Pattern): string
	if #pattern.Entries == 1 then
		local e = pattern.Entries[1]
		if e.Air then
			return "air"
		end
		local name = if e.Variant ~= "" then e.Variant else e.Material.Name
		return if e.Color then `{name}#{e.Color:ToHex()}` else name
	end
	local pieces = {}
	for _, e in pattern.Entries do
		local name = if e.Air then "air" elseif e.Variant ~= "" then e.Variant else e.Material.Name
		if e.Color then
			name ..= "#" .. e.Color:ToHex()
		end
		table.insert(pieces, string.format("%d%%%s", math.round(e.Weight / pattern.Total * 100), name))
	end
	return table.concat(pieces, ",")
end

-- A stable 0..1 number for a cell: the same cell always gets the same pick.
local function cellRandom(x: number, y: number, z: number, salt: number): number
	local h = bit32.bxor(x * 73856093, y * 19349663, z * 83492791, salt * 2654435761) % 4294967296
	h = bit32.bxor(h, bit32.rshift(h, 13))
	h = (h * 1274126177) % 4294967296
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h / 4294967296
end

-- Which entry of the pattern a world cell gets (1-based).
function BuildPattern.pick(pattern: Pattern, x: number, y: number, z: number, salt: number?): number
	local entries = pattern.Entries
	if #entries == 1 then
		return 1
	end
	local roll = cellRandom(math.floor(x), math.floor(y), math.floor(z), salt or 0) * pattern.Total
	for index, entry in entries do
		roll -= entry.Weight
		if roll < 0 then
			return index
		end
	end
	return #entries
end

-- The color a part made from this entry gets.
function BuildPattern.colorOf(entry: Entry): Color3
	if entry.Color then
		return entry.Color
	end
	if entry.Variant ~= "" then
		return Color3.new(1, 1, 1)
	end
	return BuildPattern.NaturalColors[entry.Material.Name] or Color3.fromRGB(163, 162, 165)
end

-- The terrain material this entry becomes (Terrain only has some materials).
function BuildPattern.terrainMaterial(entry: Entry): Enum.Material
	if entry.Air then
		return Enum.Material.Air
	end
	local name = entry.Material.Name
	if TERRAIN_OK[name] then
		return entry.Material
	end
	local swap = TERRAIN_SWAP[name]
	return if swap then (Enum.Material :: any)[swap] else Enum.Material.Rock
end

-- True if a part's look matches this entry (used by Replace). Color only counts if the entry has one.
function BuildPattern.matches(entry: Entry, part: BasePart): boolean
	if entry.Air then
		return false
	end
	if part.Material ~= entry.Material then
		return false
	end
	if entry.Variant ~= "" and part.MaterialVariant ~= entry.Variant then
		return false
	end
	if entry.Color then
		local a, b = part.Color, entry.Color
		if math.abs(a.R - b.R) + math.abs(a.G - b.G) + math.abs(a.B - b.B) > 0.03 then
			return false
		end
	end
	return true
end

-- Short description for the UI ("Granite", "Mix of 2").
function BuildPattern.describe(pattern: Pattern): string
	if #pattern.Entries == 1 then
		return pattern.Entries[1].Label
	end
	return `Mix of {#pattern.Entries}`
end

return BuildPattern
