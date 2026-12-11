--!strict
--[[
	Common
	======
	Small helpers every effect shares:

	  Common.getLocalFolder()    where this computer's effect parts live
	  Common.worldBounds(...)    the world box around a rotated part
	  Common.setParticleBudget() share the particle limit between effects
	  Common.applyLook(...)      material + texture, on all sides or only some
	  Common.alignTexture(...)   lines a texture up with the snow grid
	  Common.runTagged(...)      runs one effect object per tagged part, every frame
]]

local CollectionService = game:GetService("CollectionService")
local MaterialService = game:GetService("MaterialService")
local RunService = game:GetService("RunService")

local Prisma = require(script.Parent.Prisma)
local Weather = require(script.Parent.Weather)

local Common = {}

local LOCAL_FOLDER_NAME = "VisualizedEffects_Local"

-- Every particle effect's own limit adds up to one shared limit,
-- and never more than this, so stacking effects can't flood a phone.
local MAX_TOTAL_PARTICLES = 3000

-- Names of the face textures added by applyLook.
Common.TEXTURE_PREFIX = "VisualizedTexture_"

-- The choices for "which sides get the texture".
Common.TEXTURE_SIDES = { "Top", "Top & Bottom", "All Sides" }

local SIDE_FACES: { [string]: { Enum.NormalId } } = {
	Top = { Enum.NormalId.Top },
	["Top & Bottom"] = { Enum.NormalId.Top, Enum.NormalId.Bottom },
}

local FACE_CHOICES = { Enum.NormalId.Top, Enum.NormalId.Bottom }

---------------------------------------------------------------------------
-- Where effect parts live
---------------------------------------------------------------------------

-- The folder that holds every local-only effect part. Created on first use.
-- In Studio's editor (the plugin's preview) it goes inside the camera, which is
-- never saved, never shared with Team Create collaborators, and never undone.
function Common.getLocalFolder(): Folder
	local parent: Instance = workspace
	if not RunService:IsRunning() and workspace.CurrentCamera then
		parent = workspace.CurrentCamera
	end

	local folder = parent:FindFirstChild(LOCAL_FOLDER_NAME)
	if folder and folder:IsA("Folder") then
		return folder
	end

	local newFolder = Instance.new("Folder")
	newFolder.Name = LOCAL_FOLDER_NAME
	newFolder.Archivable = false
	newFolder.Parent = parent
	return newFolder
end

-- Removes every local effect part (used when the preview stops).
function Common.clearLocalFolder(): ()
	for _, parent in { workspace, workspace.CurrentCamera } do
		local folder = parent and parent:FindFirstChild(LOCAL_FOLDER_NAME)
		if folder then
			folder:Destroy()
		end
	end
end

-- The world-space box that fully contains a (possibly rotated) part.
function Common.worldBounds(cframe: CFrame, size: Vector3): (Vector3, Vector3)
	local half = size / 2
	local extents = Vector3.new(
		math.abs(cframe.XVector.X) * half.X + math.abs(cframe.YVector.X) * half.Y + math.abs(cframe.ZVector.X) * half.Z,
		math.abs(cframe.XVector.Y) * half.X + math.abs(cframe.YVector.Y) * half.Y + math.abs(cframe.ZVector.Y) * half.Z,
		math.abs(cframe.XVector.Z) * half.X + math.abs(cframe.YVector.Z) * half.Y + math.abs(cframe.ZVector.Z) * half.Z
	)
	return cframe.Position - extents, cframe.Position + extents
end

---------------------------------------------------------------------------
-- Particle limit
---------------------------------------------------------------------------

local budgets: { [any]: number } = {}

-- Sets how many particles `owner` may use (0 or nil = remove it).
-- Prisma has one limit for everything, so the owners' limits are added up.
function Common.setParticleBudget(owner: any, count: number?): ()
	budgets[owner] = if count and count > 0 then count else nil

	local total = 0
	for _, budget in budgets do
		total += budget
	end
	Prisma:SetMaxParticles(math.min(total, MAX_TOTAL_PARTICLES))
end

---------------------------------------------------------------------------
-- Looks: material and textures
---------------------------------------------------------------------------

-- Textures found by name, so thousands of snow parts don't each search MaterialService.
local textureCache: { [string]: MaterialVariant } = {}

-- Finds a texture (MaterialVariant) in MaterialService by name, or nil.
function Common.findTexture(name: string): MaterialVariant?
	if name == "" then
		return nil
	end

	local cached = textureCache[name]
	if cached and cached.Name == name and cached:IsDescendantOf(MaterialService) then
		return cached
	end

	for _, item in MaterialService:GetDescendants() do
		if item:IsA("MaterialVariant") and item.Name == name then
			textureCache[name] = item
			return item
		end
	end
	textureCache[name] = nil
	return nil
end

export type Look = {
	Color: Color3,
	Material: Enum.Material,
	Texture: string, -- MaterialVariant name, "" = none
	TextureImage: string, -- its picture (ColorMap), saved by the plugin; "" = unknown
	TextureTile: number, -- its StudsPerTile, saved by the plugin; 0 = unknown
	TextureSides: string, -- one of Common.TEXTURE_SIDES
	Transparency: number,
}

-- Gives a part its color, material and texture.
--   "All Sides"            -> the MaterialVariant itself (keeps its bumpy normal map)
--   "Top" / "Top & Bottom" -> a Texture on just those sides, the rest stays plain
-- (Games can't read a MaterialVariant's picture, only plugins can. That's why the
-- plugin saves the picture and tile size next to the texture's name.)
function Common.applyLook(part: BasePart, look: Look): ()
	local texture = if look.Texture ~= "" then Common.findTexture(look.Texture) else nil
	local faces = if look.Texture ~= "" then SIDE_FACES[look.TextureSides] else nil
	local image = look.TextureImage
	local tile = if look.TextureTile > 0 then look.TextureTile else 4

	-- No picture known (or the texture only has bumps): it can only go on all sides.
	if image == "" then
		faces = nil
	end

	part.Color = look.Color
	part.Transparency = look.Transparency
	if texture and not faces then
		part.Material = texture.BaseMaterial
		part.MaterialVariant = texture.Name
	else
		part.Material = look.Material
		part.MaterialVariant = ""
	end

	for _, face in FACE_CHOICES do
		local name = Common.TEXTURE_PREFIX .. face.Name
		local existing = part:FindFirstChild(name)
		local wanted = faces ~= nil and table.find(faces, face) ~= nil

		if wanted then
			local decal = if existing and existing:IsA("Texture") then existing else Instance.new("Texture")
			decal.Name = name
			decal.Face = face
			decal.Texture = image
			decal.StudsPerTileU = tile
			decal.StudsPerTileV = tile
			decal.Color3 = look.Color -- tinted like the part, the way a MaterialVariant would be
			decal.Transparency = look.Transparency
			decal.Parent = part
		elseif existing then
			existing:Destroy()
		end
	end
end

-- Shifts a part's top texture so its pattern lines up across neighbouring parts.
-- `edgeX` and `edgeZ` are where the part starts, measured along the grid.
function Common.alignTexture(part: BasePart, edgeX: number, edgeZ: number): ()
	local decal = part:FindFirstChild(Common.TEXTURE_PREFIX .. "Top")
	if decal and decal:IsA("Texture") then
		decal.OffsetStudsU = -(edgeX % decal.StudsPerTileU)
		decal.OffsetStudsV = -(edgeZ % decal.StudsPerTileV)
	end
end

---------------------------------------------------------------------------
-- Shared bits for particle effects
---------------------------------------------------------------------------

-- Tags of every kind of effect.
Common.TAGS = {
	Snow = "VisualizedSnowZone",
	Leaves = "VisualizedLeavesZone",
	Rain = "VisualizedRainZone",
	Fog = "VisualizedFogZone",
	Water = "VisualizedWater",
	Waterfall = "VisualizedWaterfall",
	Weather = "VisualizedWeather",
	Emitter = "VisualizedEmitter",
}

---------------------------------------------------------------------------
-- Weather, wind, soft edges and fading (shared by the zone effects)
---------------------------------------------------------------------------

-- How strong a zone should be right now (0..1): its Intensity, times the
-- weather's level for it (`channel` = "Rain", "Snow", "Leaves" or "Fog") when
-- the zone follows the weather.
function Common.zoneLevel(settings: { [string]: any }, channel: string): number
	local own = (settings.Intensity or 100) / 100
	if settings.FollowWeather == false then
		return own
	end
	return own * ((Weather.levels() :: any)[channel] or 1)
end

-- The shared wind for a zone (zero if it doesn't follow the weather).
function Common.zoneWind(settings: { [string]: any }): Vector3
	if settings.FollowWeather == false then
		return Vector3.zero
	end
	return Weather.wind()
end

-- Eases `current` toward `target`, taking about `seconds` (so nothing pops on or off).
function Common.approach(current: number, target: number, deltaTime: number, seconds: number): number
	if seconds <= 0 then
		return target
	end
	local step = deltaTime / seconds
	if current < target then
		return math.min(current + step, target)
	end
	return math.max(current - step, target)
end

-- Soft edges: how much of the effect there is at `position` (0..1), thinning
-- out over `fade` studs near the zone's sides.
function Common.edgeFactor(zone: BasePart, position: Vector3, fade: number): number
	if fade <= 0 then
		return 1
	end
	local localPoint = zone.CFrame:PointToObjectSpace(position)
	local half = zone.Size / 2
	local inside = math.min(half.X - math.abs(localPoint.X), half.Z - math.abs(localPoint.Z))
	return math.clamp(inside / fade, 0, 1)
end

-- Should a particle be born at `position`? (Fewer and fewer toward the edges.)
function Common.keepAtEdge(zone: BasePart, position: Vector3, fade: number, random: Random): boolean
	local factor = Common.edgeFactor(zone, position, fade)
	return factor >= 1 or random:NextNumber() < factor
end

-- Gives a part the soft rounded-block mesh (fog, mist). The mesh is 1 x 1 x 1,
-- so its Scale is simply the size you want; FastParticles keeps it in step.
Common.ROUNDED_MESH = "rbxassetid://7901148353"
function Common.makeRounded(part: BasePart, size: Vector3): ()
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.FileMesh
	mesh.MeshId = Common.ROUNDED_MESH
	mesh.Scale = size
	mesh.Parent = part
end

-- A color at spot `t` (0..1) on a gradient.
function Common.colorAt(sequence: ColorSequence, t: number): Color3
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

-- A plain effect part: anchored, never collides, never blocks raycasts or touches.
function Common.newEffectPart(name: string, size: Vector3, color: Color3, material: Enum.Material, transparency: number): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material
	part.Transparency = transparency
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Locked = true
	return part
end

-- Raycasts for effects pass through our own effect parts and players.
function Common.refreshRaycastFilter(params: RaycastParams, extra: { Instance }?): ()
	local ignore: { Instance } = { Common.getLocalFolder() }
	for _, player in game:GetService("Players"):GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	if extra then
		for _, instance in extra do
			table.insert(ignore, instance)
		end
	end
	params.FilterDescendantsInstances = ignore
end

-- A CFrame at `position` whose UpVector points along `normal` (for splashes on slopes).
function Common.upFrame(position: Vector3, normal: Vector3): CFrame
	if normal.Y > 0.999 then
		return CFrame.new(position)
	end
	return CFrame.lookAlong(position, normal) * CFrame.Angles(-math.pi / 2, 0, 0)
end

-- Where a camera-centred spawner should be, clipped to a zone (in the zone's own space).
-- Returns the spawn box's CFrame, its size, and its share of the full spawn area (0..1),
-- or nil when the camera's spawn area doesn't overlap the zone.
function Common.spawnArea(zone: BasePart, cameraPosition: Vector3, radius: number, height: number, shift: Vector3?): (CFrame?, Vector3, number)
	local zoneCFrame = zone.CFrame
	local half = zone.Size / 2
	local camera = zoneCFrame:PointToObjectSpace(cameraPosition)
	if shift then
		camera += zoneCFrame:VectorToObjectSpace(shift)
	end
	local minX, maxX = math.max(-half.X, camera.X - radius), math.min(half.X, camera.X + radius)
	local minZ, maxZ = math.max(-half.Z, camera.Z - radius), math.min(half.Z, camera.Z + radius)
	local top = math.min(half.Y, camera.Y + height)
	if minX >= maxX or minZ >= maxZ or top <= -half.Y then
		return nil, Vector3.zero, 0
	end
	local cframe = zoneCFrame * CFrame.new((minX + maxX) / 2, top, (minZ + maxZ) / 2)
	local size = Vector3.new(maxX - minX, 0, maxZ - minZ)
	-- Rounded to tenths, so spawn rates built from it rarely change.
	local share = math.floor((maxX - minX) * (maxZ - minZ) / (4 * radius * radius) * 10 + 0.5) / 10
	return cframe, size, share
end

-- A list of things that happen later (splashes, ripples), checked every frame.
export type Event = { Time: number, Position: Vector3, Normal: Vector3, OnWater: boolean }

-- Removes and returns every event due by `now`.
function Common.takeDue(events: { Event }, now: number, out: { Event }): ()
	local index = 1
	while index <= #events do
		local event = events[index]
		if event.Time <= now then
			table.insert(out, event)
			events[index] = events[#events]
			events[#events] = nil
		else
			index += 1
		end
	end
end

---------------------------------------------------------------------------
-- Running effects
---------------------------------------------------------------------------

export type Effect = {
	update: (self: any, deltaTime: number) -> (),
	destroy: (self: any) -> (),
	Folder: Folder,
}

-- Creates one effect object (with `new`) for every part tagged `tag`, updates them
-- every frame, and destroys them when the tag or part goes away.
-- An effect whose Enabled attribute is false is stopped, and started again when
-- it's switched back on (by the plugin or a script: effect:Disable() / effect:Enable()).
-- An effect that errors is reported once and paused, instead of erroring every frame.
function Common.runTagged(tag: string, label: string, new: (BasePart) -> Effect): ()
	local effects: { [Instance]: Effect } = {}
	local broken: { [Instance]: boolean } = {}
	local averageMs: { [Instance]: number } = {}
	local watching: { [Instance]: RBXScriptConnection } = {} -- each tagged part's Enabled switch
	local sinceReport = 0

	local function start(instance: Instance)
		if effects[instance] or not instance:IsA("BasePart") or instance:GetAttribute("Enabled") == false then
			return
		end
		local ok, result = pcall(new, instance)
		if ok then
			effects[instance] = result
		else
			warn(`[VisualizedEffects] {label} {instance:GetFullName()} couldn't start: {result}`)
		end
	end

	local function stop(instance: Instance)
		local effect = effects[instance]
		if effect then
			effects[instance] = nil
			broken[instance] = nil
			averageMs[instance] = nil
			effect:destroy()
		end
	end

	local function add(instance: Instance)
		if not watching[instance] then
			watching[instance] = instance:GetAttributeChangedSignal("Enabled"):Connect(function()
				if instance:GetAttribute("Enabled") == false then
					stop(instance)
				else
					start(instance)
				end
			end)
		end
		start(instance)
	end

	local function remove(instance: Instance)
		local connection = watching[instance]
		if connection then
			connection:Disconnect()
			watching[instance] = nil
		end
		stop(instance)
	end

	for _, instance in CollectionService:GetTagged(tag) do
		add(instance)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(remove)

	local profileLabel = "VisualizedEffects." .. label
	RunService.Heartbeat:Connect(function(deltaTime)
		sinceReport += deltaTime
		local report = sinceReport >= 0.5
		if report then
			sinceReport = 0
		end

		for instance, effect in effects do
			if broken[instance] then
				continue
			end

			debug.profilebegin(profileLabel) -- shows up in the MicroProfiler (Ctrl+F6)
			local startTime = os.clock()
			local ok, message = xpcall(effect.update, debug.traceback, effect, deltaTime)
			local elapsedMs = (os.clock() - startTime) * 1000
			debug.profileend()

			-- A smoothed "milliseconds per frame" number, written to the effect's local
			-- folder twice a second so you can watch the cost live.
			local average = averageMs[instance]
			average = if average then average * 0.95 + elapsedMs * 0.05 else elapsedMs
			averageMs[instance] = average
			if report then
				effect.Folder:SetAttribute("UpdateMs", math.floor(average * 1000 + 0.5) / 1000)
			end

			if not ok then
				broken[instance] = true
				warn(`[VisualizedEffects] {label} {instance:GetFullName()} stopped because of an error:\n{message}`)
			end
		end
	end)
end

return Common
