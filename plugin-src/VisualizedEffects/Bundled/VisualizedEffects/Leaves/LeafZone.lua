--!strict
--[[
	LeafZone
	========
	Runs ONE falling-leaves zone on a player's computer.

	A leaves zone is a box part tagged "VisualizedLeavesZone". Its attributes hold
	the settings (see Settings.Leaves).

	Each leaf:
	  1. spawns above the camera and falls a little faster than snow,
	  2. rolls and tumbles, and swings from side to side while it falls,
	  3. lands flat on whatever it hits (ground, roofs, steps),
	  4. lies there for a while, then fades away.
	Its color is a random spot on the LeafColors gradient.

	Everything here is visual and only exists on this player's computer.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local Prisma = require(script.Parent.Parent.Prisma)
local Quality = require(script.Parent.Parent.Quality)

local ZONE_TAG = "VisualizedLeavesZone"
local FILTER_REFRESH_INTERVAL = 5 -- seconds between updates of what leaves fall through
local TWO_PI = 2 * math.pi

-- What one leaf will do, decided when it spawns.
type Leaf = {
	LandTime: number, -- seconds after spawning that it touches down
	LandCFrame: CFrame?, -- where it lies once landed (nil = it falls out of the zone)
	SwayDirection: Vector3,
	Wind: Vector3, -- the shared wind when it spawned: it drifts with it while falling
	SwayAmount: number,
	SwaySpeed: number, -- swings per second
	Phase: number,
	BaseTransparency: number,
}

export type LeafZone = {
	Part: BasePart,
	Settings: Settings.Values,
	Folder: Folder,
	Emitter: any, -- a Prisma emitter
	LastRate: number,
	Random: Random,
	RaycastParams: RaycastParams,
	Leaves: { [any]: Leaf }, -- keyed by Prisma particle
	Connections: { RBXScriptConnection },
	FilterTimer: number,
	-- Speeds up spawning (the plugin's time-lapse preview).
	TimeScale: number,
	Level: number, -- how many leaves right now, 0..1 (Intensity x weather, eased)
}

local LeafZone = {}
LeafZone.__index = LeafZone
LeafZone.TAG = ZONE_TAG

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

-- A color at spot `t` (0..1) on a gradient.
local function colorAt(sequence: ColorSequence, t: number): Color3
	local keypoints = sequence.Keypoints
	for index = 1, #keypoints - 1 do
		local a, b = keypoints[index], keypoints[index + 1]
		if t <= b.Time then
			local span = b.Time - a.Time
			local alpha = if span > 0 then (t - a.Time) / span else 0
			return a.Value:Lerp(b.Value, math.clamp(alpha, 0, 1))
		end
	end
	return keypoints[#keypoints].Value
end

-- How far a leaf has swung sideways `time` seconds after spawning.
local function swayOffset(leaf: Leaf, time: number): Vector3
	local angle = leaf.Phase + TWO_PI * leaf.SwaySpeed * time
	-- Mostly side to side, with a little forward/back so the path is a loose loop.
	local across = Vector3.new(-leaf.SwayDirection.Z, 0, leaf.SwayDirection.X)
	return leaf.SwayDirection * (math.sin(angle) * leaf.SwayAmount)
		+ across * (math.cos(angle * 0.5) * leaf.SwayAmount * 0.35)
		+ leaf.Wind * time
end

---------------------------------------------------------------------------
-- Creating and destroying
---------------------------------------------------------------------------

function LeafZone.new(zonePart: BasePart): LeafZone
	local folder = Instance.new("Folder")
	folder.Name = "Leaves_" .. zonePart.Name
	folder.Parent = Common.getLocalFolder()

	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	raycastParams.IgnoreWater = false -- leaves float on water

	local self: LeafZone = setmetatable({
		Part = zonePart,
		Settings = Settings.read(zonePart, Settings.Leaves),
		Folder = folder,
		Emitter = nil,
		LastRate = -1,
		Random = Random.new(),
		RaycastParams = raycastParams,
		Leaves = setmetatable({}, { __mode = "k" }) :: any,
		Connections = {},
		FilterTimer = math.huge, -- refresh on the first frame
		TimeScale = 1,
		Level = 0,
	}, LeafZone) :: any

	self:createEmitter()

	table.insert(self.Connections, zonePart.AttributeChanged:Connect(function()
		self.Settings = Settings.read(zonePart, Settings.Leaves)
		self:applyLeafSettings()
	end))

	return self
end

function LeafZone.destroy(self: LeafZone): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	if self.Emitter then
		self.Emitter:Destroy()
	end
	Common.setParticleBudget(self, nil)
	self.Folder:Destroy()
end

---------------------------------------------------------------------------
-- The leaves
---------------------------------------------------------------------------

function LeafZone.createEmitter(self: LeafZone): ()
	self.Emitter = Prisma.newEmitter({
		Directory = self.Folder,
		EmitterCFrame = self.Part.CFrame,
		EmitterSize = Vector3.zero,
		EmissionDirection = Enum.NormalId.Bottom,
		Rate = 0,
		Lifetime = 10, -- replaced per leaf once we know where it lands
		Rotation = { NumberRange.new(0, 360), NumberRange.new(0, 360), NumberRange.new(0, 360) },

		-- Once landed, a leaf stays where it lies.
		OnUpdate = function(particle: any, _cframe: CFrame, _velocity: Vector3)
			local leaf = self.Leaves[particle]
			if leaf and leaf.LandCFrame and particle.ElapsedTime >= leaf.LandTime then
				return leaf.LandCFrame, Vector3.zero
			end
			return nil
		end,

		-- While falling, a leaf is drawn swung out to the side.
		OnTransform = function(particle: any, cframe: CFrame)
			local leaf = self.Leaves[particle]
			if leaf and particle.ElapsedTime < leaf.LandTime then
				return cframe + swayOffset(leaf, particle.ElapsedTime)
			end
			return cframe
		end,

		-- At the end of its rest, a landed leaf fades out.
		OnVisualUpdate = function(particle: any)
			local leaf = self.Leaves[particle]
			if not leaf then
				return nil
			end
			local fadeStart = leaf.LandTime + self.Settings.LeafRestTime
			if particle.ElapsedTime <= fadeStart then
				return nil
			end
			local fadeTime = math.max(self.Settings.LeafFadeTime, 0.01)
			local alpha = math.clamp((particle.ElapsedTime - fadeStart) / fadeTime, 0, 1)
			local transparency = leaf.BaseTransparency + (1 - leaf.BaseTransparency) * alpha

			-- Face textures fade along with the leaf.
			for _, child in particle.Instance:GetChildren() do
				if child:IsA("Texture") then
					child.Transparency = transparency
				end
			end
			return nil, nil, transparency
		end,
	} :: any)

	self.Emitter.ParticleAdded:Connect(function(particle)
		self:onLeafSpawned(particle)
	end)

	self:applyLeafSettings()
end

-- Decides where a new leaf lands, how it sways, and its color.
function LeafZone.onLeafSpawned(self: LeafZone, particle: any): ()
	local settings = self.Settings
	local random = self.Random
	local fallSpeed = math.max(settings.LeafFallSpeed, 0.1)
	local thickness = settings.LeafSize.Y
	local origin: Vector3 = particle.Position
	if not Common.keepAtEdge(self.Part, origin, settings.EdgeFade, self.Random) then
		particle.Lifetime = 0 -- fewer leaves near the zone's sides: soft edges
		return
	end

	local swayAngle = random:NextNumber() * TWO_PI
	local leaf: Leaf = {
		LandTime = 0,
		LandCFrame = nil,
		SwayDirection = Vector3.new(math.cos(swayAngle), 0, math.sin(swayAngle)),
		Wind = Common.zoneWind(settings) * 0.7, -- leaves are light: they ride the wind
		SwayAmount = settings.LeafSway * random:NextNumber(0.6, 1.4),
		SwaySpeed = settings.LeafSwaySpeed * random:NextNumber(0.8, 1.2),
		Phase = random:NextNumber() * TWO_PI,
		BaseTransparency = settings.LeafTransparency,
	}

	-- How far down can it fall? (To the bottom of the zone at most.)
	local zoneMin = Common.worldBounds(self.Part.CFrame, self.Part.Size)
	local maxDrop = math.max(origin.Y - zoneMin.Y, 0.1)

	-- Find the ground below where the leaf will be when it lands (it swings sideways
	-- on the way down, so look below that spot, not straight below the spawn point).
	local function dropAt(time: number): RaycastResult?
		local from = origin + swayOffset(leaf, time)
		return workspace:Raycast(from, Vector3.new(0, -maxDrop, 0), self.RaycastParams)
	end
	local first = dropAt(maxDrop / fallSpeed)
	local guess = (if first then first.Distance else maxDrop) / fallSpeed
	local result = dropAt(guess)

	if result then
		local fall = math.max(result.Distance - thickness / 2, 0)
		leaf.LandTime = fall / fallSpeed

		-- Lie flat on the surface, turned a random way.
		local up = result.Normal
		local yaw = random:NextNumber() * TWO_PI
		local flat = Vector3.new(math.cos(yaw), 0, math.sin(yaw))
		local forward = flat - up * flat:Dot(up)
		if forward.Magnitude < 1e-3 then
			forward = Vector3.xAxis
		end
		local position = result.Position + up * (thickness / 2 + 0.02)
		leaf.LandCFrame = CFrame.lookAt(position, position + forward.Unit, up)
		particle.Lifetime = leaf.LandTime + settings.LeafRestTime + settings.LeafFadeTime
	else
		leaf.LandTime = maxDrop / fallSpeed
		particle.Lifetime = leaf.LandTime
	end

	-- Every leaf gets its own color from the gradient.
	local color = colorAt(settings.LeafColors, random:NextNumber())
	particle.Color = color
	for _, child in particle.Instance:GetChildren() do
		if child:IsA("Texture") then
			child.Color3 = color
			child.Transparency = leaf.BaseTransparency
		end
	end

	self.Leaves[particle] = leaf
end

function LeafZone.applyLeafSettings(self: LeafZone): ()
	local settings = self.Settings
	local emitter = self.Emitter

	local template = Instance.new("Part")
	template.Name = "Leaf"
	template.Size = settings.LeafSize
	Common.applyLook(template, {
		Color = colorAt(settings.LeafColors, 0.5),
		Material = settings.LeafMaterial,
		Texture = settings.LeafTexture,
		TextureImage = settings.LeafTextureImage,
		TextureTile = settings.LeafTextureTile,
		TextureSides = settings.LeafTextureSides,
		Transparency = settings.LeafTransparency,
	})
	template.TopSurface = Enum.SurfaceType.Smooth
	template.BottomSurface = Enum.SurfaceType.Smooth
	template.Anchored = true
	template.CanCollide = false
	template.CanQuery = false
	template.CanTouch = false
	template.CastShadow = false
	template.Locked = true

	local spin = settings.LeafSpin
	emitter.Speed = settings.LeafFallSpeed
	emitter.Transparency = settings.LeafTransparency
	emitter.RotSpeed = { NumberRange.new(-spin, spin), NumberRange.new(-spin, spin), NumberRange.new(-spin, spin) }
	emitter:SetTemplate(template)

	Common.setParticleBudget(self, settings.MaxLeaves)
end

-- Leaves fall through: our own effect parts, effect zone boxes, and players.
function LeafZone.refreshRaycastFilter(self: LeafZone): ()
	local ignore: { Instance } = { Common.getLocalFolder() }
	for _, tag in { ZONE_TAG, "VisualizedSnowZone" } do
		for _, zone in CollectionService:GetTagged(tag) do
			table.insert(ignore, zone)
		end
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	self.RaycastParams.FilterDescendantsInstances = ignore
end

-- Keeps the leaf spawner hovering above the camera, clipped to the zone.
function LeafZone.updateSpawner(self: LeafZone, cameraPosition: Vector3): ()
	local settings = self.Settings
	local emitter = self.Emitter
	local zoneCFrame = self.Part.CFrame
	local half = self.Part.Size / 2
	local radius = settings.LeafSpawnRadius

	-- Work in the zone's own space, so rotated zones work too.
	local camera = zoneCFrame:PointToObjectSpace(cameraPosition)
	local minX, maxX = math.max(-half.X, camera.X - radius), math.min(half.X, camera.X + radius)
	local minZ, maxZ = math.max(-half.Z, camera.Z - radius), math.min(half.Z, camera.Z + radius)
	local top = math.min(half.Y, camera.Y + settings.LeafSpawnHeight)

	local rate = 0
	if minX < maxX and minZ < maxZ and top > -half.Y then
		emitter.EmitterCFrame = zoneCFrame * CFrame.new((minX + maxX) / 2, top, (minZ + maxZ) / 2)
		emitter.EmitterSize = Vector3.new(maxX - minX, 0, maxZ - minZ)

		-- Spawn area, rounded to tenths so the rate (below) rarely changes.
		local fullArea = 4 * radius * radius
		local area = math.floor((maxX - minX) * (maxZ - minZ) / fullArea * 10 + 0.5) / 10 * fullArea
		local perSecond = settings.LeafRate * self.Level * area / 10000 * self.TimeScale * Quality.level()
		rate = math.floor(perSecond * 10 + 0.5) / 10
	end

	-- Prisma restarts its spawn timer whenever Rate changes, so only touch it when it really changes.
	if rate ~= self.LastRate then
		emitter.Rate = rate
		self.LastRate = rate
	end
end

function LeafZone.update(self: LeafZone, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	-- Intensity x the weather, eased so leaves never pop on or off.
	self.Level = Common.approach(self.Level, Common.zoneLevel(self.Settings, "Leaves"), deltaTime, 3)

	self.FilterTimer += deltaTime
	if self.FilterTimer >= FILTER_REFRESH_INTERVAL then
		self.FilterTimer = 0
		self:refreshRaycastFilter()
	end

	self:updateSpawner(camera.CFrame.Position)
end

-- Handy numbers for testing.
function LeafZone.getStats(self: LeafZone): { [string]: number }
	local falling, resting = 0, 0
	for particle, leaf in self.Leaves do
		if particle.ElapsedTime < leaf.LandTime then
			falling += 1
		else
			resting += 1
		end
	end
	return { Falling = falling, Resting = resting, Rate = self.LastRate }
end

return LeafZone
