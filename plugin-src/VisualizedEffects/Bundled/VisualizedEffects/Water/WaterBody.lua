--!strict
--[[
	WaterBody
	=========
	Brings ONE water part to life on a player's computer.

	Any part tagged "VisualizedWater" is water: a pond, a river, or a tall thin
	waterfall sheet. Its attributes hold the settings (see Settings.Water). A
	see-through "skin" the same shape sits on top of the part and carries the
	moving bits:

	  • Flow: the texture slides across every textured face, in the direction
	    of the FlowAngle arrow, at FlowSpeed studs per second. The arrow is read
	    as you look at each face: 180 (pointing down) pours down the sides and,
	    on top, flows toward the part's front.
	  • Waves: the skin gently bobs up and down.
	  • Ripples: rings spread across the top by themselves. Rain zones add
	    their own ripples wherever drops hit the water.

	Which texture flows:
	  • WaterTexture picked  -> that texture, on the sides chosen by TextureSides.
	  • WaterTexture "None"  -> the part's OWN Texture objects, on the same faces.
	    In a running game the originals are hidden on this player's screen while
	    the moving copies show, so the water doesn't look doubled. Your part and
	    its textures are never changed (in Studio's editor, nothing is hidden).

	How a texture moves (measured in Studio): raising OffsetStudsV moves the
	picture toward its top, raising OffsetStudsU moves it toward its left.

	Everything here is visual and only exists on this player's computer.
]]

local RunService = game:GetService("RunService")

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local FastParticles = require(script.Parent.Parent.FastParticles)

local ZONE_TAG = Common.TAGS.Water
local SKIN_GAP = 0.02 -- the skin is this much bigger than the water, so its textures sit just outside
local ACTIVE_DISTANCE = 600 -- farther away than this, the water stops moving (nobody can tell)
local MAX_RIPPLES = 40
local RIPPLE_LIFE = 1.2
local FLAT_CYLINDER = CFrame.Angles(0, 0, math.pi / 2) -- a cylinder lies along X; this stands it up

-- Which faces show a picked texture, for each TextureSides choice.
local SIDE_FACES: { [string]: { Enum.NormalId } } = {
	Top = { Enum.NormalId.Top },
	["Top & Sides"] = { Enum.NormalId.Top, Enum.NormalId.Front, Enum.NormalId.Back, Enum.NormalId.Left, Enum.NormalId.Right },
	["All Sides"] = {
		Enum.NormalId.Top, Enum.NormalId.Bottom,
		Enum.NormalId.Front, Enum.NormalId.Back, Enum.NormalId.Left, Enum.NormalId.Right,
	},
}

export type WaterBody = {
	Part: BasePart,
	Settings: Settings.Values,
	Folder: Folder,
	Skin: Part,
	Flowing: { Texture }, -- the moving textures on the skin
	Hidden: { [Texture]: number }, -- the part's own textures we hid in-game, with their transparency
	Ripples: FastParticles.FastParticles,
	RippleDebt: number,
	Random: Random,
	Connections: { RBXScriptConnection },
	Clock: number,
	TimeScale: number,
}

local WaterBody = {}
WaterBody.__index = WaterBody
WaterBody.TAG = ZONE_TAG

-- How far a texture slides per second, in its own U and V, for a flow angle.
-- The angle is read as you look at the face: 0 = up, 90 = right, 180 = down.
function WaterBody.flowStep(angleDegrees: number, speed: number): (number, number)
	local angle = math.rad(angleDegrees)
	local right, up = math.sin(angle), math.cos(angle)
	-- +V moves the picture up; +U moves it left (so right is -U).
	return -right * speed, up * speed
end

function WaterBody.new(waterPart: BasePart): WaterBody
	local folder = Instance.new("Folder")
	folder.Name = "Water_" .. waterPart.Name
	folder.Parent = Common.getLocalFolder()

	local skin = Common.newEffectPart("WaterSkin", waterPart.Size, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 1)
	skin.Parent = folder

	local self: WaterBody = setmetatable({
		Part = waterPart,
		Settings = Settings.read(waterPart, Settings.Water),
		Folder = folder,
		Skin = skin,
		Flowing = {},
		Hidden = {},
		Ripples = nil :: any,
		RippleDebt = 0,
		Random = Random.new(),
		Connections = {},
		Clock = 0,
		TimeScale = 1,
	}, WaterBody) :: any

	-- Ripples: flat cylinders that grow while they fade.
	local placeholder = Common.newEffectPart("Ripple", Vector3.one, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 0.35)
	self.Ripples = FastParticles.new(folder, placeholder, 0)
	self.Ripples.Scale = NumberSequence.new(0.15, 1)
	self.Ripples.Transparency = NumberSequence.new(0.35, 1)

	self:applySettings()

	table.insert(self.Connections, waterPart.AttributeChanged:Connect(function()
		self.Settings = Settings.read(waterPart, Settings.Water)
		self:applySettings()
	end))
	table.insert(self.Connections, waterPart:GetPropertyChangedSignal("Size"):Connect(function()
		self:applySettings()
	end))

	return self
end

-- Shows the part's own textures again (if we hid them).
function WaterBody.restoreOwnTextures(self: WaterBody): ()
	for texture, transparency in self.Hidden do
		if texture.Parent then
			texture.Transparency = transparency
		end
	end
	table.clear(self.Hidden)
end

function WaterBody.destroy(self: WaterBody): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	self:restoreOwnTextures()
	self.Ripples:destroy()
	self.Folder:Destroy()
end

-- Adds one moving texture to the skin.
function WaterBody.addFlowing(self: WaterBody, face: Enum.NormalId, image: string, tileU: number, tileV: number, color: Color3, transparency: number): Texture
	local texture = Instance.new("Texture")
	texture.Name = "Flow" .. face.Name
	texture.Face = face
	texture.Texture = image
	texture.StudsPerTileU = math.max(tileU, 0.1)
	texture.StudsPerTileV = math.max(tileV, 0.1)
	texture.Color3 = color
	texture.Transparency = transparency
	texture.Parent = self.Skin
	table.insert(self.Flowing, texture)
	return texture
end

function WaterBody.applySettings(self: WaterBody): ()
	local settings = self.Settings
	local part = self.Part
	local skin = self.Skin
	skin.Size = part.Size + Vector3.one * SKIN_GAP

	for _, child in skin:GetChildren() do
		child:Destroy()
	end
	table.clear(self.Flowing)
	self:restoreOwnTextures()

	if settings.WaterTexture ~= "" then
		-- A picked texture (its picture was saved by the plugin).
		local image = settings.WaterTextureImage
		if image ~= "" then
			local tile = if settings.WaterTextureTile > 0 then settings.WaterTextureTile else 4
			for _, face in SIDE_FACES[settings.TextureSides] or SIDE_FACES.Top do
				self:addFlowing(face, image, tile, tile, settings.TextureColor, settings.TextureTransparency)
			end
		end
	else
		-- The part's own textures: copy each one onto the skin, same face and look.
		local hideOriginals = RunService:IsRunning()
		for _, child in part:GetChildren() do
			if child:IsA("Texture") and child.Texture ~= "" then
				local copy = self:addFlowing(child.Face, child.Texture, child.StudsPerTileU, child.StudsPerTileV, child.Color3, child.Transparency)
				copy.OffsetStudsU = child.OffsetStudsU
				copy.OffsetStudsV = child.OffsetStudsV
				if hideOriginals then
					self.Hidden[child] = child.Transparency
					child.Transparency = 1
				end
			end
		end
	end

	local width = settings.RippleSize
	-- About 0.04 thick while it grows (it's scaled from 0.15 to 1 over its life).
	local ring = Common.newEffectPart("Ripple", Vector3.new(0.04 / 0.15, width, width), settings.RippleColor, Enum.Material.SmoothPlastic, 0.35)
	ring.Shape = Enum.PartType.Cylinder
	self.Ripples:setTemplate(ring)
	self.Ripples:setCapacity(MAX_RIPPLES)
end

function WaterBody.update(self: WaterBody, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	local part = self.Part
	if not camera then
		return
	end
	local settings = self.Settings
	self.Clock += deltaTime * self.TimeScale

	-- Bob the skin with the waves (and follow the part if it's moved in Studio).
	local bob = if settings.WaveHeight > 0 then settings.WaveHeight * math.sin(self.Clock * 2 * math.pi * settings.WaveSpeed) else 0
	self.Skin.CFrame = part.CFrame + Vector3.new(0, bob, 0)

	local far = (camera.CFrame.Position - part.Position).Magnitude > ACTIVE_DISTANCE + part.Size.Magnitude / 2
	if far then
		self.RippleDebt = 0
		self.Ripples:update(self.Clock, camera.CFrame) -- lets any last ripples finish
		return
	end

	-- Flow: slide every texture the arrow's way.
	local step = deltaTime * self.TimeScale
	local stepU, stepV = WaterBody.flowStep(settings.FlowAngle, settings.FlowSpeed * step)
	if stepU ~= 0 or stepV ~= 0 then
		for _, texture in self.Flowing do
			texture.OffsetStudsU = (texture.OffsetStudsU + stepU) % texture.StudsPerTileU
			texture.OffsetStudsV = (texture.OffsetStudsV + stepV) % texture.StudsPerTileV
		end
	end

	-- Ripples appear by themselves at random spots on the top surface.
	local size = part.Size
	local perSecond = settings.RippleRate * size.X * size.Z / 100
	self.RippleDebt = math.min(self.RippleDebt + perSecond * step, 5)
	local random = self.Random
	while self.RippleDebt >= 1 do
		self.RippleDebt -= 1
		local spot = part.CFrame * CFrame.new(
			random:NextNumber(-0.45, 0.45) * size.X,
			size.Y / 2 + 0.05 + bob,
			random:NextNumber(-0.45, 0.45) * size.Z
		)
		self.Ripples:emit(self.Clock, {
			Origin = spot.Position,
			Velocity = Vector3.zero,
			Life = RIPPLE_LIFE,
			Rotation = spot.Rotation * FLAT_CYLINDER,
		})
	end
	self.Ripples:update(self.Clock, camera.CFrame)
end

return WaterBody
