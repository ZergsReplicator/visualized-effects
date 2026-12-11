--!strict
--[[
	SnowZone
	========
	Runs ONE snow zone on a player's computer: falling flakes, and snow piling up.

	A snow zone is a box part tagged "VisualizedSnowZone". Its attributes hold the
	settings (see Settings.Snow). The server adds two more attributes:
	    Seed      a random number picked once per server
	    Progress  how many flakes have landed per square stud, updated about once a second

	How a block appears:
	  1. Progress goes up. SnowMath says which squares just got a new block.
	  2. Near the camera, a flake is dropped onto each of those squares, and the
	     block only shows up when its flake lands. (Far away, or after a big jump
	     such as joining the game, blocks just appear.)
	  3. Other flakes fall too; they are the ones that didn't stick (see StickChance).

	Everything here is visual and only exists on this player's computer.
]]

local Players = game:GetService("Players")

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local Prisma = require(script.Parent.Parent.Prisma)
local Weather = require(script.Parent.Parent.Weather)
local Quality = require(script.Parent.Parent.Quality)
local SnowMath = require(script.Parent.SnowMath)
local SnowSurface = require(script.Parent.SnowSurface)

type Surface = SnowSurface.Surface
type Chunk = SnowSurface.Chunk
type Detail = SnowSurface.Detail
type Context = SnowSurface.Context

local ZONE_TAG = "VisualizedSnowZone"
local NO_SNOW_ATTRIBUTE = "NoSnow" -- set this to true on any part that should never get snow

local RESCAN_INTERVAL = 5 -- seconds between checks for parts that were added, removed or moved
local SORT_INTERVAL = 0.25 -- seconds between re-deciding each chunk's detail level
local RESORT_DISTANCE = 4 -- chunks are re-sorted by distance only after the camera moves this far

-- Checking the zone for parts is split into tiles of this size (studs), and spread over
-- frames so it never uses more than SCAN_BUDGET seconds per frame. One big check of a
-- large, busy zone can take 20+ ms, which is a visible hitch.
local SCAN_TILE = 64
local SCAN_BUDGET = 0.001

-- Spare snow parts kept for reuse. Past this, a few extra are destroyed each frame,
-- so a big moment (like a jump to full snow) doesn't keep its parts in memory forever.
local SPARE_PARTS_KEPT = 300
local SPARE_PARTS_TRIMMED_PER_FRAME = 50

-- Creating parts is the slowest thing snow does. Once this many new parts were made in
-- a frame, the remaining chunk rebuilds wait for the next frame.
local NEW_PARTS_PER_FRAME = 150
local FAR_AWAY = CFrame.new(0, -1e5, 0) -- where unused snow parts wait

-- How often (seconds) a chunk at each detail level looks for new blocks.
-- Far chunks update rarely, because nobody can see a 0.5 stud change from far away.
-- Hidden chunks never refresh (they're cleared once, when they become hidden).
local REFRESH_INTERVAL: { [Detail]: number } = { Detail = 1, Simple = 6, Flat = 20, Hidden = math.huge }

-- More new blocks than this in one chunk at once is a jump (joining the game, dragging
-- the preview slider): they appear straight away instead of each getting a flake.
local MAX_DROPS_PER_CHUNK = 40

-- New blocks are found about once a second; their flakes are spread over that second.
local DROP_SPREAD = 1

-- Changing one of these means the grid itself must be rebuilt.
local GRID_SETTINGS = {
	CellSize = true,
	LayerHeight = true,
	MaxHeight = true,
	SlideAngle = true,
	Unevenness = true,
	StickChance = true,
	Clumping = true,
	Seed = true,
}

-- Changing one of these only changes how existing snow parts look.
local SNOW_LOOK_SETTINGS = {
	SnowColor = true,
	SnowMaterial = true,
	SnowTexture = true,
	SnowTextureImage = true,
	SnowTextureTile = true,
	SnowTextureSides = true,
	SnowTransparency = true,
	SnowReflectance = true,
	SnowCastsShadow = true,
}

-- What we remember about each part in the zone, to notice when it moves.
type KnownPart = {
	CFrame: CFrame,
	Size: Vector3,
	Surface: Surface?,
}

-- A check of the zone for added, removed or moved parts, done a little each frame.
type Scan = {
	Tiles: { CFrame },
	TileSize: Vector3,
	NextTile: number,
	Found: { BasePart }, -- parts from the current tile still to look at
	NextFound: number,
	Seen: { [BasePart]: boolean },
	Holding: { [BasePart]: boolean }, -- seen parts that can hold snow
	Invisible: { BasePart },
	ChangedAreas: { { Vector3 } },
}

-- A block waiting for its flake. Time = when the flake spawns, or when it lands.
type Drop = {
	Time: number,
	Chunk: Chunk,
	Index: number,
}

export type SnowZone = {
	Part: BasePart,
	Settings: Settings.Values,
	Context: Context,

	Folder: Folder,
	GroundFolder: Folder,
	FlakeFolder: Folder,
	Emitter: any, -- a Prisma emitter
	LastFlakeRate: number,
	DroppingFlake: boolean,
	Random: Random,

	Known: { [BasePart]: KnownPart },
	Chunks: { Chunk },
	FreeParts: { BasePart }, -- spare parts, parked far away, ready to reuse
	AllParts: { [BasePart]: true }, -- every snow part (used and spare)
	RaycastParams: RaycastParams,
	OverlapParams: OverlapParams,
	Connections: { RBXScriptConnection },
	Scan: Scan?, -- the check in progress, if any
	PartsCreatedThisFrame: number,
	ChunksChanged: boolean, -- chunks were added or removed since the last sort
	LastSortPosition: Vector3,

	WaitingDrops: { Drop }, -- flakes not spawned yet
	FallingDrops: { Drop }, -- flakes on their way down
	-- Seconds this zone has been updated. Drops are timed with it (not the real clock),
	-- so they stay in step with the flakes even if updates pause.
	Clock: number,

	GridIsStale: boolean,
	RescanTimer: number,
	SortTimer: number,

	-- When set, this Progress is shown instead of the server's.
	-- The plugin uses it to preview snow in Studio without pressing Play.
	ProgressOverride: number?,
	-- Speeds up the falling flakes' spawn rate (the plugin's time-lapse preview).
	TimeScale: number,
}

local SnowZone = {}
SnowZone.__index = SnowZone
SnowZone.TAG = ZONE_TAG

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local getLocalFolder = Common.getLocalFolder
local worldBounds = Common.worldBounds

local function newFolder(name: string, parent: Instance): Folder
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function isCharacterPart(part: BasePart): boolean
	local model = part:FindFirstAncestorOfClass("Model")
	return model ~= nil and model:FindFirstChildOfClass("Humanoid") ~= nil
end

-- Do two boxes overlap when seen from above? (Height is ignored: a new part high up
-- can still shade the ground far below it.)
local function overlapsFromAbove(aMin: Vector3, aMax: Vector3, bMin: Vector3, bMax: Vector3): boolean
	return aMin.X <= bMax.X and aMax.X >= bMin.X and aMin.Z <= bMax.Z and aMax.Z >= bMin.Z
end

---------------------------------------------------------------------------
-- Creating and destroying
---------------------------------------------------------------------------

function SnowZone.new(zonePart: BasePart): SnowZone
	local folder = newFolder("Snow_" .. zonePart.Name, getLocalFolder())

	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	raycastParams.IgnoreWater = true

	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	overlapParams.FilterDescendantsInstances = { getLocalFolder(), zonePart }

	local self: SnowZone = setmetatable({
		Part = zonePart,
		Settings = Settings.read(zonePart, Settings.Snow),
		Context = nil :: any, -- filled in by refreshContext below

		Folder = folder,
		GroundFolder = newFolder("Ground", folder),
		FlakeFolder = newFolder("Flakes", folder),
		Emitter = nil,
		LastFlakeRate = -1,
		DroppingFlake = false,
		Random = Random.new(),

		Known = {},
		Chunks = {},
		FreeParts = {},
		AllParts = {},
		RaycastParams = raycastParams,
		OverlapParams = overlapParams,
		Connections = {},
		Scan = nil,
		PartsCreatedThisFrame = 0,
		ChunksChanged = true,
		LastSortPosition = Vector3.new(math.huge, math.huge, math.huge),

		WaitingDrops = {},
		FallingDrops = {},
		Clock = 0,

		GridIsStale = false,
		RescanTimer = 0,
		SortTimer = math.huge, -- sort on the first frame
		ProgressOverride = nil,
		TimeScale = 1,
	}, SnowZone) :: any

	self:refreshContext()
	self:createEmitter()
	self:refreshRaycastFilter({})
	self:startScan() -- finds the parts over the next frames, so creating a zone never hitches

	table.insert(self.Connections, zonePart.AttributeChanged:Connect(function(name)
		self:onAttributeChanged(name)
	end))

	-- Moving or resizing the zone changes which squares are inside it.
	local function markGridStale()
		self.GridIsStale = true
	end
	table.insert(self.Connections, zonePart:GetPropertyChangedSignal("CFrame"):Connect(markGridStale))
	table.insert(self.Connections, zonePart:GetPropertyChangedSignal("Size"):Connect(markGridStale))

	return self
end

function SnowZone.destroy(self: SnowZone): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	if self.Emitter then
		self.Emitter:Destroy()
	end
	Common.setParticleBudget(self, nil)
	self.Folder:Destroy()
end

-- Rebuilds the bundle of zone info that SnowSurface uses.
function SnowZone.refreshContext(self: SnowZone): ()
	local zone = self.Part
	local settings = self.Settings
	local seed = zone:GetAttribute("Seed")

	-- Highest point of the (possibly rotated) zone box.
	local _, boundsMax = worldBounds(zone.CFrame, zone.Size)

	self.Context = {
		ZoneCFrame = zone.CFrame,
		ZoneSize = zone.Size,
		ZoneTopY = boundsMax.Y,
		Settings = settings,
		Seed = if typeof(seed) == "number" then seed else 1,
		MaxLayers = SnowMath.maxLayers(settings),
		RaycastParams = self.RaycastParams,
		TakePart = function(): BasePart
			return self:takePart()
		end,
		ReturnPart = function(part: BasePart)
			self:returnPart(part)
		end,
	}
end

function SnowZone.onAttributeChanged(self: SnowZone, name: string): ()
	if name == "Progress" then
		return -- read every frame anyway
	end

	self.Settings = Settings.read(self.Part, Settings.Snow)
	self:refreshContext()
	self.ChunksChanged = true -- detail distances or the part limit may have changed

	if GRID_SETTINGS[name] then
		self.GridIsStale = true
	elseif SNOW_LOOK_SETTINGS[name] then
		for part in self.AllParts do
			self:applySnowLook(part)
		end
		for _, chunk in self.Chunks do
			SnowSurface.alignTextures(chunk)
		end
	else
		self:applyFlakeSettings()
	end
end

---------------------------------------------------------------------------
-- Snow parts (pooled: parts are reused instead of destroyed and re-created)
---------------------------------------------------------------------------

function SnowZone.applySnowLook(self: SnowZone, part: BasePart): ()
	local settings = self.Settings
	Common.applyLook(part, {
		Color = settings.SnowColor,
		Material = settings.SnowMaterial,
		Texture = settings.SnowTexture,
		TextureImage = settings.SnowTextureImage,
		TextureTile = settings.SnowTextureTile,
		TextureSides = settings.SnowTextureSides,
		Transparency = settings.SnowTransparency,
	})
	part.Reflectance = settings.SnowReflectance
	part.CastShadow = settings.SnowCastsShadow
end

function SnowZone.takePart(self: SnowZone): BasePart
	local part = table.remove(self.FreeParts)
	if part then
		return part
	end

	self.PartsCreatedThisFrame += 1
	local newPart = Instance.new("Part")
	newPart.Name = "Snow"
	newPart.Anchored = true
	newPart.CanCollide = false
	newPart.CanQuery = false
	newPart.CanTouch = false
	newPart.AudioCanCollide = false
	newPart.Locked = true -- can't be clicked or selected in Studio
	newPart.TopSurface = Enum.SurfaceType.Smooth
	newPart.BottomSurface = Enum.SurfaceType.Smooth
	newPart.CFrame = FAR_AWAY
	self:applySnowLook(newPart)
	newPart.Parent = self.GroundFolder

	self.AllParts[newPart] = true
	return newPart
end

function SnowZone.returnPart(self: SnowZone, part: BasePart): ()
	part.CFrame = FAR_AWAY
	table.insert(self.FreeParts, part)
end

---------------------------------------------------------------------------
-- Finding the parts snow can land on
---------------------------------------------------------------------------

function SnowZone.canHoldSnow(self: SnowZone, part: BasePart): boolean
	return part ~= self.Part
		and not part:HasTag(ZONE_TAG)
		and part:GetAttribute(NO_SNOW_ATTRIBUTE) ~= true
		and part.Transparency < 1
		and part.Anchored -- loose parts (cars, crates) are coming later: snow will slide off them
		and not isCharacterPart(part)
end

-- Rays should pass through: our own snow and flakes, the zone box, players,
-- and invisible parts (an invisible wall shouldn't leave a bare stripe in the snow).
function SnowZone.refreshRaycastFilter(self: SnowZone, invisibleParts: { BasePart }): ()
	local ignore: { Instance } = { getLocalFolder(), self.Part }

	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end

	for _, part in invisibleParts do
		table.insert(ignore, part)
	end

	self.RaycastParams.FilterDescendantsInstances = ignore
end

-- Starts checking the zone for parts that were added, removed or moved.
-- The zone is cut into tiles; scanStep works through them a little each frame.
function SnowZone.startScan(self: SnowZone): ()
	local zone = self.Part
	local size = zone.Size
	local columns = math.max(1, math.ceil(size.X / SCAN_TILE))
	local rows = math.max(1, math.ceil(size.Z / SCAN_TILE))
	local tileSize = Vector3.new(size.X / columns, size.Y, size.Z / rows)

	local tiles: { CFrame } = {}
	for row = 1, rows do
		for column = 1, columns do
			local x = -size.X / 2 + (column - 0.5) * tileSize.X
			local z = -size.Z / 2 + (row - 0.5) * tileSize.Z
			table.insert(tiles, zone.CFrame * CFrame.new(x, 0, z))
		end
	end

	self.Scan = {
		Tiles = tiles,
		TileSize = tileSize,
		NextTile = 1,
		Found = {},
		NextFound = 1,
		Seen = {},
		Holding = {},
		Invisible = {},
		ChangedAreas = {},
	}
end

-- Looks at one part found by the scan.
function SnowZone.checkPart(self: SnowZone, scan: Scan, part: BasePart): ()
	if scan.Seen[part] then
		return -- big parts show up in several tiles
	end
	scan.Seen[part] = true

	if part.Transparency >= 1 then
		table.insert(scan.Invisible, part)
	end
	if not self:canHoldSnow(part) then
		return
	end
	scan.Holding[part] = true

	local function noteChange(cframe: CFrame, size: Vector3)
		local low, high = worldBounds(cframe, size)
		table.insert(scan.ChangedAreas, { low, high })
	end

	local known = self.Known[part]
	if known and (known.CFrame ~= part.CFrame or known.Size ~= part.Size) then
		-- It moved: forget the old snow, treat it as new.
		noteChange(known.CFrame, known.Size)
		self:forgetPart(part)
		known = nil
	end

	if not known then
		noteChange(part.CFrame, part.Size)
		self:addPart(part)
	end
end

-- Every tile has been checked: forget parts that are gone, and re-check roofs near changes.
function SnowZone.finishScan(self: SnowZone, scan: Scan): ()
	for part, known in self.Known do
		if not scan.Holding[part] then
			-- Deleted, moved out of the zone, or can't hold snow any more.
			local low, high = worldBounds(known.CFrame, known.Size)
			table.insert(scan.ChangedAreas, { low, high })
			self:forgetPart(part)
		end
	end

	self:refreshRaycastFilter(scan.Invisible)

	-- Something new may now shade (or stop shading) the squares below it.
	local changedAreas = scan.ChangedAreas
	if #changedAreas > 0 then
		for _, chunk in self.Chunks do
			if chunk.IsScanned then
				for _, area in changedAreas do
					if overlapsFromAbove(chunk.BoundsMin, chunk.BoundsMax, area[1], area[2]) then
						chunk.IsScanned = false
						break
					end
				end
			end
		end
		self.SortTimer = math.huge -- re-sort right away so new chunks get drawn
	end

	self.Scan = nil
	self.RescanTimer = 0
end

-- Works on the scan until `deadline` (an os.clock() time).
function SnowZone.scanStep(self: SnowZone, deadline: number): ()
	local scan = self.Scan
	if not scan then
		return
	end

	repeat
		if scan.NextFound <= #scan.Found then
			local part = scan.Found[scan.NextFound]
			scan.NextFound += 1
			if part.Parent then
				self:checkPart(scan, part)
			end
		elseif scan.NextTile <= #scan.Tiles then
			scan.Found = workspace:GetPartBoundsInBox(scan.Tiles[scan.NextTile], scan.TileSize, self.OverlapParams)
			scan.NextFound = 1
			scan.NextTile += 1
		else
			self:finishScan(scan)
			return
		end
	until os.clock() >= deadline
end

-- Checks the whole zone right now (all at once). Handy for tools and tests.
function SnowZone.rescan(self: SnowZone): ()
	self:startScan()
	self:scanStep(math.huge)
end

function SnowZone.addPart(self: SnowZone, part: BasePart): ()
	local surface = SnowSurface.new(part, self.Context)

	self.Known[part] = {
		CFrame = part.CFrame,
		Size = part.Size,
		Surface = surface,
	}

	if surface then
		for _, chunk in surface.Chunks do
			table.insert(self.Chunks, chunk)
		end
		self.ChunksChanged = true
	end
end

function SnowZone.forgetPart(self: SnowZone, part: BasePart): ()
	local known = self.Known[part]
	if not known then
		return
	end

	local surface = known.Surface
	if surface then
		-- Remove this surface's chunks from the zone's list.
		for index = #self.Chunks, 1, -1 do
			if self.Chunks[index].Surface == surface then
				table.remove(self.Chunks, index)
			end
		end
		self.ChunksChanged = true
		SnowSurface.destroy(surface, self.Context)
	end

	self.Known[part] = nil
end

-- Throws away every surface and builds them again (after a grid setting changed).
function SnowZone.rebuildAll(self: SnowZone): ()
	self.GridIsStale = false
	self:refreshContext()

	for part in self.Known do
		self:forgetPart(part)
	end
	table.clear(self.Chunks)
	table.clear(self.WaitingDrops)
	table.clear(self.FallingDrops)
	self.ChunksChanged = true

	self:startScan()
end

---------------------------------------------------------------------------
-- Falling flakes (Prisma particles)
---------------------------------------------------------------------------

function SnowZone.createEmitter(self: SnowZone): ()
	self.Emitter = Prisma.newEmitter({
		Directory = self.FlakeFolder,
		EmitterCFrame = self.Part.CFrame,
		EmitterSize = Vector3.zero,
		EmissionDirection = Enum.NormalId.Bottom, -- flakes start moving downward
		Rate = 0,
		Lifetime = 10, -- replaced per flake once we know where it lands
		Rotation = { NumberRange.new(0, 360), NumberRange.new(0, 360), NumberRange.new(0, 360) },
	} :: any)

	-- When a flake is born, find where it will land and let it live exactly that long.
	-- (Flakes that carry a block already know where they land: see dropFlake.)
	self.Emitter.ParticleAdded:Connect(function(particle)
		if self.DroppingFlake then
			return
		end

		local settings = self.Settings
		local origin: Vector3 = particle.Position
		if not Common.keepAtEdge(self.Part, origin, settings.EdgeFade, self.Random) then
			particle.Lifetime = 0 -- fewer flakes near the zone's sides: soft edges
			return
		end

		-- Flakes drift with half the shared wind on the way down.
		local fallSpeed = math.max(settings.FlakeFallSpeed, 0.1)
		local wind = Common.zoneWind(settings) * 0.5
		local velocity = Vector3.new(wind.X, -fallSpeed, wind.Z)
		local _, zoneMax = worldBounds(self.Part.CFrame, self.Part.Size)
		local zoneBottom = 2 * self.Part.Position.Y - zoneMax.Y
		local fallTime = math.max(origin.Y - zoneBottom, 0.1) / fallSpeed
		if wind.Magnitude > 0.05 then
			particle.Velocity = velocity
		end

		local result = workspace:Raycast(origin, velocity * fallTime, self.RaycastParams)
		local travel = if result then result.Distance / velocity.Magnitude else fallTime
		particle.Lifetime = math.max(travel, 0.05)
	end)

	self:applyFlakeSettings()
end

function SnowZone.applyFlakeSettings(self: SnowZone): ()
	local settings = self.Settings
	local emitter = self.Emitter

	local template = Instance.new("Part")
	template.Name = "Flake"
	template.Size = settings.FlakeSize
	Common.applyLook(template, {
		Color = settings.FlakeColor,
		Material = settings.FlakeMaterial,
		Texture = settings.FlakeTexture,
		TextureImage = settings.FlakeTextureImage,
		TextureTile = settings.FlakeTextureTile,
		TextureSides = settings.FlakeTextureSides,
		Transparency = settings.FlakeTransparency,
	})
	template.Reflectance = settings.FlakeReflectance
	template.TopSurface = Enum.SurfaceType.Smooth
	template.BottomSurface = Enum.SurfaceType.Smooth
	template.Anchored = true
	template.CanCollide = false
	template.CanQuery = false
	template.CanTouch = false
	template.CastShadow = false
	template.Locked = true

	local spin = settings.FlakeSpin
	emitter.Speed = settings.FlakeFallSpeed
	emitter.Color = settings.FlakeColor
	emitter.Transparency = settings.FlakeTransparency
	emitter.Reflectance = settings.FlakeReflectance
	emitter.RotSpeed = { NumberRange.new(-spin, spin), NumberRange.new(-spin, spin), NumberRange.new(-spin, spin) }
	emitter:SetTemplate(template)

	Common.setParticleBudget(self, settings.MaxFlakes)
end

-- Keeps the spawner of the "didn't stick" flakes hovering above the camera,
-- clipped to the zone. (Flakes that become blocks are dropped by dropFlake.)
function SnowZone.updateFlakes(self: SnowZone, cameraPosition: Vector3): ()
	local settings = self.Settings
	local emitter = self.Emitter
	local zoneCFrame = self.Part.CFrame
	local half = self.Part.Size / 2
	local radius = settings.FlakeSpawnRadius

	-- Work in the zone's own space, so rotated zones work too.
	local camera = zoneCFrame:PointToObjectSpace(cameraPosition)
	local minX, maxX = math.max(-half.X, camera.X - radius), math.min(half.X, camera.X + radius)
	local minZ, maxZ = math.max(-half.Z, camera.Z - radius), math.min(half.Z, camera.Z + radius)
	local top = math.min(half.Y, camera.Y + settings.FlakeSpawnHeight)

	local rate = 0
	if minX < maxX and minZ < maxZ and top > -half.Y then
		emitter.EmitterCFrame = zoneCFrame * CFrame.new((minX + maxX) / 2, top, (minZ + maxZ) / 2)
		emitter.EmitterSize = Vector3.new(maxX - minX, 0, maxZ - minZ)

		-- Spawn area, rounded to tenths of the full circle-ish square (see below).
		local fullArea = 4 * radius * radius
		local area = math.floor((maxX - minX) * (maxZ - minZ) / fullArea * 10 + 0.5) / 10 * fullArea

		-- Following the weather, flakes fall as hard as the weather's snow level says.
		local weather = if settings.FollowWeather ~= false then Weather.levels().Snow else 1
		local landingsPerSecond = SnowMath.snowfallRate(settings) * weather * area * self.TimeScale * Quality.level()
		local missing = 1 - settings.StickChance
		rate = math.floor(landingsPerSecond * missing * 10 + 0.5) / 10
	end

	-- Prisma restarts its spawn timer whenever Rate changes, so only touch it when it
	-- really changes (that's also why the numbers above are rounded).
	if rate ~= self.LastFlakeRate then
		emitter.Rate = rate
		self.LastFlakeRate = rate
	end
end

---------------------------------------------------------------------------
-- Flakes that become blocks
---------------------------------------------------------------------------

-- Can new blocks in this chunk arrive as falling flakes? Only close to the camera.
function SnowZone.canDropFlakes(self: SnowZone, chunk: Chunk): boolean
	return chunk.WantedDetail == "Detail" and chunk.Distance <= self.Settings.FlakeSpawnRadius
end

-- Compares a chunk's new target heights with the old ones. New blocks near the
-- camera wait for a flake; everything else (melting, far away, big jumps) shows now.
function SnowZone.queueDrops(self: SnowZone, chunk: Chunk, target: { number }, allowDrops: boolean): ()
	local old, pending = chunk.Target, chunk.Pending
	local now = self.Clock

	local newBlocks = 0
	if allowDrops and self:canDropFlakes(chunk) then
		for index = 1, #target do
			newBlocks += math.max(target[index] - (old[index] or 0), 0)
		end
	end

	if newBlocks == 0 or newBlocks > MAX_DROPS_PER_CHUNK then
		-- Nothing new to drop. If it was a jump or drops aren't allowed, show everything now.
		if newBlocks > 0 or not allowDrops then
			for index = 1, #target do
				pending[index] = 0
			end
		else
			-- Squares that lost blocks (melting) stop waiting for flakes.
			for index = 1, #target do
				if target[index] < (old[index] or 0) then
					pending[index] = 0
				end
			end
		end
		return
	end

	for index = 1, #target do
		local change = target[index] - (old[index] or 0)
		if change < 0 then
			pending[index] = 0
		elseif change > 0 then
			for _ = 1, change do
				pending[index] = (pending[index] or 0) + 1
				table.insert(self.WaitingDrops, {
					Time = now + self.Random:NextNumber() * DROP_SPREAD,
					Chunk = chunk,
					Index = index,
				})
			end
		end
	end
end

-- A flake has landed (or couldn't be spawned): its block appears.
local function landDrop(drop: Drop): ()
	local pending = drop.Chunk.Pending
	pending[drop.Index] = math.max((pending[drop.Index] or 0) - 1, 0)
	drop.Chunk.NeedsDraw = true
end

-- Spawns a flake straight above the drop's square, timed to land on top of the stack.
function SnowZone.dropFlake(self: SnowZone, drop: Drop, cameraPosition: Vector3): ()
	local settings = self.Settings
	local chunk = drop.Chunk
	local landing = SnowSurface.squarePoint(chunk, drop.Index, chunk.Heights[drop.Index] or 0, self.Context)

	local spawnY = math.min(self.Context.ZoneTopY, cameraPosition.Y + settings.FlakeSpawnHeight)
	spawnY = math.max(spawnY, landing.Y + 2)
	local fall = spawnY - (landing.Y + settings.FlakeSize.Y / 2)
	local lifetime = math.max(fall / math.max(settings.FlakeFallSpeed, 0.1), 0.05)

	self.DroppingFlake = true
	local particles = self.Emitter:Emit(1, CFrame.new(landing.X, spawnY, landing.Z), Vector3.zero)
	self.DroppingFlake = false

	local particle = particles[1]
	if particle then
		particle.Lifetime = lifetime
		drop.Time = self.Clock + lifetime
		table.insert(self.FallingDrops, drop)
	else
		landDrop(drop) -- too many flakes on screen: just show the block
	end
end

-- Spawns flakes whose time has come, and shows blocks whose flake has landed.
function SnowZone.updateDrops(self: SnowZone, cameraPosition: Vector3): ()
	local now = self.Clock

	local waiting = self.WaitingDrops
	local index = 1
	while index <= #waiting do
		local drop = waiting[index]
		if drop.Time <= now then
			-- Swap-remove: order doesn't matter, and this avoids shifting the list.
			waiting[index] = waiting[#waiting]
			waiting[#waiting] = nil
			if (drop.Chunk.Pending[drop.Index] or 0) > 0 then -- not cancelled meanwhile
				self:dropFlake(drop, cameraPosition)
			end
		else
			index += 1
		end
	end

	local falling = self.FallingDrops
	index = 1
	while index <= #falling do
		local drop = falling[index]
		if drop.Time <= now then
			falling[index] = falling[#falling]
			falling[#falling] = nil
			landDrop(drop)
		else
			index += 1
		end
	end
end

---------------------------------------------------------------------------
-- Every frame
---------------------------------------------------------------------------

-- The Progress at which the zone is full (see SnowMath.fullAmount).
function SnowZone.getFullAmount(self: SnowZone): number
	return SnowMath.fullAmount(self.Settings)
end

function SnowZone.getProgress(self: SnowZone): number
	local full = self:getFullAmount()
	if self.ProgressOverride then
		return math.clamp(self.ProgressOverride, 0, full)
	end

	local progress = self.Part:GetAttribute("Progress")
	if typeof(progress) ~= "number" then
		progress = self.Settings.StartAmount * full
	end
	return math.clamp(progress :: number, 0, full)
end

-- Sorts a list that is already almost sorted (the camera moved a little). Much faster
-- than table.sort in that case, which matters with thousands of chunks.
local function insertionSortByDistance(chunks: { Chunk }): ()
	for index = 2, #chunks do
		local chunk = chunks[index]
		local distance = chunk.Distance
		local before = index - 1
		while before >= 1 and chunks[before].Distance > distance do
			chunks[before + 1] = chunks[before]
			before -= 1
		end
		chunks[before + 1] = chunk
	end
end

-- Decides how detailed each chunk should be, closest chunks first.
function SnowZone.sortChunks(self: SnowZone, cameraPosition: Vector3): ()
	local settings = self.Settings
	local chunks = self.Chunks

	-- Distances only change when the camera moves (or chunks come and go).
	local moved = (cameraPosition - self.LastSortPosition).Magnitude >= RESORT_DISTANCE
	if moved or self.ChunksChanged then
		self.LastSortPosition = cameraPosition

		for _, chunk in chunks do
			local distance = math.max((chunk.Center - cameraPosition).Magnitude - chunk.Radius, 0)
			chunk.Distance = distance

			if distance < settings.DetailDistance then
				chunk.DistanceDetail = "Detail"
			elseif distance < settings.SimpleDistance then
				chunk.DistanceDetail = "Simple"
			elseif distance < settings.DrawDistance then
				chunk.DistanceDetail = "Flat"
			else
				chunk.DistanceDetail = "Hidden"
			end
		end

		if self.ChunksChanged then
			table.sort(chunks, function(a, b)
				return a.Distance < b.Distance
			end)
		else
			insertionSortByDistance(chunks)
		end
		self.ChunksChanged = false
	end

	-- The part limit: nearest chunks get their full detail until the limit is used up,
	-- then flat piles, and the farthest snow is hidden. Each chunk's cost is its part
	-- count from the last time it was drawn that way, so the choice doesn't flicker.
	local partsLeft = settings.MaxSnowParts
	for _, chunk in chunks do
		local detail = chunk.DistanceDetail
		local detailCost = chunk.DetailParts or math.ceil(chunk.Columns * chunk.Rows / 4)
		local flatCost = chunk.FlatParts or 2

		if (detail == "Detail" or detail == "Simple") and detailCost > partsLeft then
			detail = "Flat"
		end
		if detail == "Flat" and flatCost > partsLeft then
			detail = "Hidden"
		end

		if detail == "Detail" or detail == "Simple" then
			partsLeft -= detailCost
		elseif detail == "Flat" then
			partsLeft -= flatCost
		end
		chunk.WantedDetail = detail
	end
end

-- Does as much chunk work as this frame's budget allows, nearest chunks first.
function SnowZone.updateChunks(self: SnowZone): ()
	local settings = self.Settings
	local context = self.Context
	local progress = self:getProgress()
	local now = os.clock()
	local raysLeft = settings.RaycastsPerFrame
	local rebuildsLeft = settings.RebuildsPerFrame

	self.PartsCreatedThisFrame = 0

	for _, chunk in self.Chunks do
		if rebuildsLeft <= 0 or self.PartsCreatedThisFrame >= NEW_PARTS_PER_FRAME then
			break
		end

		local detail = chunk.WantedDetail

		-- First time this chunk is needed: check its squares for roofs.
		if detail ~= "Hidden" and not chunk.IsScanned then
			if raysLeft <= 0 then
				continue
			end
			raysLeft -= SnowSurface.scanChunk(chunk, context)
		end

		local detailChanged = detail ~= chunk.ShownDetail
		local growthDue = progress ~= chunk.ShownProgress and now - chunk.ShownAt >= REFRESH_INTERVAL[detail]

		if detailChanged or growthDue then
			-- A chunk shown for the first time (or at a new detail level) just appears;
			-- after that, new blocks near the camera fall in as flakes.
			local allowDrops = not detailChanged and chunk.ShownProgress >= 0
			local target = SnowSurface.targetHeights(chunk, progress, detail)
			self:queueDrops(chunk, target, allowDrops)

			chunk.Target = target
			chunk.ShownDetail = detail
			chunk.ShownProgress = progress
			chunk.ShownAt = now
			chunk.NeedsDraw = true
		end

		if chunk.NeedsDraw and SnowSurface.draw(chunk, context) then
			rebuildsLeft -= 1
		end
	end
end

function SnowZone.update(self: SnowZone, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local cameraPosition = camera.CFrame.Position
	self.Clock += deltaTime

	if self.GridIsStale then
		self:rebuildAll()
	end

	-- Look for added, removed or moved parts every few seconds, a little per frame.
	if self.Scan then
		self:scanStep(os.clock() + SCAN_BUDGET)
	else
		self.RescanTimer += deltaTime
		if self.RescanTimer >= RESCAN_INTERVAL then
			self:startScan()
		end
	end

	self:updateFlakes(cameraPosition)

	self.SortTimer += deltaTime
	if self.SortTimer >= SORT_INTERVAL then
		self.SortTimer = 0
		self:sortChunks(cameraPosition)
	end

	self:updateChunks()
	self:updateDrops(cameraPosition)
	self:trimSpareParts()
end

-- Destroys a few spare parts if there are many more than we need.
function SnowZone.trimSpareParts(self: SnowZone): ()
	local spare = self.FreeParts
	for _ = 1, SPARE_PARTS_TRIMMED_PER_FRAME do
		if #spare <= SPARE_PARTS_KEPT then
			return
		end
		local part = table.remove(spare) :: BasePart
		self.AllParts[part] = nil
		part:Destroy()
	end
end

-- Handy numbers for testing and for the plugin's stats panel.
function SnowZone.getStats(self: SnowZone): { [string]: number }
	local scanned, shown, blocks = 0, 0, 0
	for _, chunk in self.Chunks do
		if chunk.IsScanned then
			scanned += 1
		end
		shown += #chunk.Parts
		for _, height in chunk.Heights do
			blocks += height
		end
	end

	local surfaces = 0
	for _, known in self.Known do
		if known.Surface then
			surfaces += 1
		end
	end

	return {
		Surfaces = surfaces,
		Chunks = #self.Chunks,
		ScannedChunks = scanned,
		Blocks = blocks,
		SnowParts = shown,
		PooledParts = #self.FreeParts,
		Flakes = #self.Emitter:GetParticles(),
		WaitingDrops = #self.WaitingDrops,
		FallingDrops = #self.FallingDrops,
		Progress = self:getProgress(),
		Full = self:getFullAmount(),
	}
end

return SnowZone
