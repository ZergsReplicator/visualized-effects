--!strict
--[[
	PracticeMap
	===========
	The small island the tutorial builds in front of your camera, so every
	effect has a place to go:

	      [ cliff ]          a cliff with a pool in front: Water + Waterfall
	       [pool]
	  SNOW  LEAVES  RAIN  FOG   four marked pads (a tree on Leaves, a hut on Rain)

	It's a normal model in Workspace (tagged "VisualizedEffectsPracticeMap"),
	so you can move it, keep it or delete it. Building it is one Ctrl+Z step.
]]

local CollectionService = game:GetService("CollectionService")

local PracticeMap = {}

PracticeMap.TAG = "VisualizedEffectsPracticeMap"
PracticeMap.NAME = "Visualized Effects Practice Map"

-- Where each effect goes, by its pad's name.
PracticeMap.PADS = {
	VisualizedSnowZone = "SnowPad",
	VisualizedLeavesZone = "LeavesPad",
	VisualizedRainZone = "RainPad",
	VisualizedFogZone = "FogPad",
}

local GRASS = Color3.fromRGB(75, 151, 75)
local DIRT = Color3.fromRGB(124, 92, 70)
local ROCK = Color3.fromRGB(99, 95, 98)
local WATER = Color3.fromRGB(13, 105, 172)

-- The practice map in this place, if there is one.
function PracticeMap.find(): Model?
	for _, instance in CollectionService:GetTagged(PracticeMap.TAG) do
		if instance:IsA("Model") and instance:IsDescendantOf(workspace) then
			return instance
		end
	end
	return nil
end

local function block(model: Model, name: string, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = offset
	part.Color = color
	part.Material = material or Enum.Material.Plastic
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Studs
	part.BottomSurface = Enum.SurfaceType.Inlet
	part.Parent = model
	return part
end

-- A big flat label lying on top of a part ("SNOW", "POOL"), readable from the
-- map's front. It sits on its own invisible sheet, turned so the text faces the
-- front (a Top-face SurfaceGui reads along the part's X axis otherwise).
local function label(model: Model, part: BasePart, text: string): ()
	local sheet = Instance.new("Part")
	sheet.Name = part.Name .. "Label"
	sheet.Size = Vector3.new(part.Size.Z, 0.05, part.Size.X)
	sheet.CFrame = part.CFrame * CFrame.new(0, part.Size.Y / 2 + 0.03, 0) * CFrame.Angles(0, math.pi / 2, 0)
	sheet.Transparency = 1
	sheet.Anchored = true
	sheet.CanCollide = false
	sheet.CanQuery = false
	sheet.CanTouch = false
	sheet.Parent = model

	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.LightInfluence = 0
	local textLabel = Instance.new("TextLabel")
	textLabel.BackgroundTransparency = 1
	textLabel.Size = UDim2.fromScale(1, 1)
	textLabel.Text = text
	textLabel.TextScaled = true
	textLabel.FontFace = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
	textLabel.TextColor3 = Color3.new(1, 1, 1)
	textLabel.TextStrokeColor3 = Color3.fromRGB(30, 30, 30)
	textLabel.TextStrokeTransparency = 0.4 -- readable on the white snow pad too
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = 150
	constraint.Parent = textLabel
	textLabel.Parent = gui
	gui.Parent = sheet
end

-- Builds the map with its centre at `origin` (on the ground, facing the camera).
-- Call inside Session.record so it can be undone.
function PracticeMap.build(origin: CFrame): Model
	local model = Instance.new("Model")
	model.Name = PracticeMap.NAME

	local function at(x: number, y: number, z: number): CFrame
		return origin * CFrame.new(x, y, z)
	end

	-- The island.
	block(model, "Ground", Vector3.new(150, 4, 100), at(0, -2, 0), GRASS, Enum.Material.Grass)
	block(model, "Underside", Vector3.new(140, 8, 90), at(0, -8, 0), DIRT)

	-- Four pads along the front edge (the side facing the camera is -Z).
	local pads = {
		-- (+X is the left side, seen from the front: they read SNOW, LEAVES, RAIN, FOG)
		{ "SnowPad", "SNOW", 51, Color3.fromRGB(176, 196, 222) },
		{ "LeavesPad", "LEAVES", 17, Color3.fromRGB(196, 140, 60) },
		{ "RainPad", "RAIN", -17, Color3.fromRGB(110, 140, 175) },
		{ "FogPad", "FOG", -51, Color3.fromRGB(140, 146, 154) },
	}
	for _, info in pads do
		local name, text, x, color = info[1], info[2], info[3], info[4]
		local pad = block(model, name, Vector3.new(30, 0.4, 30), at(x, 0.2, -25), color, Enum.Material.SmoothPlastic)
		pad.Transparency = 0.2
		label(model, pad, text)
	end

	-- A stud tree at the back of the Leaves pad (so its label stays visible).
	block(model, "TreeTrunk", Vector3.new(2, 12, 2), at(17, 6.4, -15), DIRT, Enum.Material.Wood)
	block(model, "TreeLeaves", Vector3.new(12, 6, 12), at(17, 14.4, -15), Color3.fromRGB(64, 130, 52))
	block(model, "TreeTop", Vector3.new(7, 3, 7), at(17, 18.9, -15), Color3.fromRGB(70, 145, 58))

	-- A little hut at the back of the Rain pad, for drops to splash on.
	block(model, "Hut", Vector3.new(10, 7, 8), at(-17, 3.9, -15), Color3.fromRGB(163, 162, 165), Enum.Material.Brick)
	block(model, "HutRoof", Vector3.new(12, 1, 10), at(-17, 7.9, -15), Color3.fromRGB(151, 0, 0))

	-- A cliff at the back, with a pool in front of it.
	block(model, "Cliff", Vector3.new(36, 22, 16), at(0, 11, 38), ROCK, Enum.Material.Slate)
	block(model, "CliffGrass", Vector3.new(36, 1, 16), at(0, 22.5, 38), GRASS, Enum.Material.Grass)
	local edge = block(model, "CliffEdge", Vector3.new(10, 0.2, 2), at(0, 23.1, 30.5), Color3.fromRGB(255, 200, 60), Enum.Material.Neon)
	edge.Transparency = 0.3
	label(model, edge, "EDGE")
	block(model, "PoolRimLeft", Vector3.new(3, 2, 18), at(-14.5, 1, 20), ROCK)
	block(model, "PoolRimRight", Vector3.new(3, 2, 18), at(14.5, 1, 20), ROCK)
	block(model, "PoolRimFront", Vector3.new(32, 2, 3), at(0, 1, 9.5), ROCK)
	local pool = block(model, "Pool", Vector3.new(26, 1.4, 18), at(0, 0.7, 20), WATER, Enum.Material.SmoothPlastic)
	pool.Transparency = 0.35
	pool.CanCollide = false
	pool.TopSurface = Enum.SurfaceType.Smooth
	label(model, pool, "POOL")

	model.PrimaryPart = model:FindFirstChild("Ground") :: BasePart
	model:AddTag(PracticeMap.TAG)
	model.Parent = workspace
	return model
end

-- Where an effect of this tag belongs on the map: its CFrame and size, or nil.
-- Zones sit on their pad (bottom just under the ground); the waterfall sits at
-- the cliff edge and pours toward the pool.
function PracticeMap.spotFor(map: Model, tag: string): (CFrame?, Vector3?)
	local padName = PracticeMap.PADS[tag]
	if padName then
		local pad = map:FindFirstChild(padName)
		if pad and pad:IsA("BasePart") then
			local height = if tag == "VisualizedFogZone" then 24 else 50
			local size = Vector3.new(pad.Size.X + 2, height, pad.Size.Z + 2)
			return pad.CFrame * CFrame.new(0, height / 2 - 2, 0), size
		end
	elseif tag == "VisualizedWaterfall" then
		local edge = map:FindFirstChild("CliffEdge")
		if edge and edge:IsA("BasePart") then
			-- Just above the edge, its front face toward the pool (the map's front, -Z).
			local spot = CFrame.lookAlong(edge.Position + Vector3.new(0, 0.6, 0), edge.CFrame.LookVector)
			return spot, Vector3.new(8, 1, 1)
		end
	end
	return nil, nil
end

-- The pool part (for the Water step).
function PracticeMap.pool(map: Model): BasePart?
	local pool = map:FindFirstChild("Pool")
	return if pool and pool:IsA("BasePart") then pool else nil
end

return PracticeMap
