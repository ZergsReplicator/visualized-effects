--!strict
--[[
	Preview
	=======
	Shows effects live in Studio, without pressing Play.

	It runs the plugin's own copy of the runtime (the same code players get
	once it's installed), so what you see is what you get in-game. Everything
	it creates lives in a folder that is never saved into the place.

	The preview plays the weather like the server would: while it snows, flakes
	land and blocks stack up; at 0% intensity the snow melts. Two controls:
	  • Amount  (0% = bare ground, 100% = full): jump to any amount of snow.
	  • Speed   (paused, 1x, 10x, 60x): watch hours of snowfall in minutes.
]]

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Effects = require(script.Parent.Effects)
local Runtime = require(script.Parent.Runtime)

local LOCAL_FOLDER_NAME = "VisualizedEffects_Local"

-- How often (seconds) the amount shown in the toolbar is updated while snow builds up.
local AMOUNT_REPORT_INTERVAL = 0.1

local Preview = {}

Preview.SPEEDS = { 0, 1, 10, 60 } -- 0 = paused

local running = false
local amount = 0.3 -- what new zones start at, and what the slider shows (0..1)
local speed = 1
local focus: BasePart? = nil -- the zone whose amount the slider shows
local heartbeat: RBXScriptConnection? = nil
local zones: { [BasePart]: any } = {}
local progressByZone: { [BasePart]: number } = {}
local brokenZones: { [BasePart]: boolean } = {}
local SnowMath: any = nil
local Weather: any = nil -- the runtime's shared weather (from the plugin's own copy)

local stateChanged = Instance.new("BindableEvent")
Preview.Changed = stateChanged.Event -- preview turned on or off, or the speed changed

local amountChanged = Instance.new("BindableEvent")
Preview.AmountChanged = amountChanged.Event -- the amount of snow shown changed

function Preview.isRunning(): boolean
	return running
end

function Preview.getAmount(): number
	return amount
end

function Preview.getSpeed(): number
	return speed
end

-- Cycles paused -> 1x -> 10x -> 60x -> paused.
function Preview.nextSpeed(): ()
	local index = table.find(Preview.SPEEDS, speed) or 1
	speed = Preview.SPEEDS[index % #Preview.SPEEDS + 1]
	stateChanged:Fire()
end

-- The slider follows this zone (the one selected in the editor).
function Preview.setFocus(zonePart: BasePart?): ()
	focus = zonePart
end

-- Jumps every zone to this amount of snow (0 = bare, 1 = full).
function Preview.setAmount(newAmount: number): ()
	amount = math.clamp(newAmount, 0, 1)
	for part, zone in zones do
		if zone.getFullAmount then
			progressByZone[part] = amount * zone:getFullAmount()
		end
	end
	amountChanged:Fire()
end

local function destroyZone(part: BasePart): ()
	local zone = zones[part]
	if zone then
		zone:destroy()
		zones[part] = nil
	end
	progressByZone[part] = nil
	brokenZones[part] = nil
end

function Preview.stop(): ()
	if heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end

	for part in zones do
		destroyZone(part)
	end

	-- The runtime keeps preview parts inside the camera (never saved or shared);
	-- older versions used the workspace. Clean up both.
	for _, parent in { workspace, workspace.CurrentCamera } do
		local folder = parent and parent:FindFirstChild(LOCAL_FOLDER_NAME)
		if folder then
			folder:Destroy()
		end
	end

	if running then
		running = false
		stateChanged:Fire()
	end
end

-- Moves one zone's snow forward (or backward, while melting) like the server does.
-- Effects without a snow pile (leaves) only need to know the speed.
local function simulate(part: BasePart, zone: any, deltaTime: number): ()
	zone.TimeScale = speed
	if not zone.getFullAmount then
		return
	end

	local settings = zone.Settings
	if settings.FollowWeather and Weather then
		-- It snows as hard as the Weather Director's snow level, like on a real server.
		settings = table.clone(settings)
		settings.Intensity *= Weather.levels().Snow
	end
	local full = zone:getFullAmount()
	local progress = progressByZone[part] or amount * full

	if speed > 0 then
		local rate = if settings.Intensity > 0.5 then SnowMath.snowfallRate(settings) else -SnowMath.meltRate(settings)
		progress = math.clamp(progress + rate * deltaTime * speed, 0, full)
	end

	progressByZone[part] = progress
	zone.ProgressOverride = progress

	if part == focus or focus == nil then
		amount = if full > 0 then progress / full else 0
	end
end

-- Returns false (and a reason) if the preview can't start.
function Preview.start(): (boolean, string?)
	if running then
		return true
	end

	-- Run the plugin's OWN copy of the runtime, never the place's (see Runtime.luau).
	-- A fresh clone each time, so every preview starts from a clean state.
	local runtime = Runtime.bundled():Clone()

	local function findModule(path: { string }): ModuleScript?
		local current: Instance? = runtime
		for _, name in path do
			current = current and current:FindFirstChild(name)
		end
		return if current and current:IsA("ModuleScript") then current else nil
	end

	-- Each kind of effect, and the runtime class that draws it.
	local classes: { [string]: any } = {}
	for _, kind in Effects.Kinds do
		local module = findModule(kind.RuntimePath)
		if module then
			classes[kind.Tag] = require(module) :: any
		end
	end

	local mathModule = findModule({ "Snow", "SnowMath" })
	local prismaModule = findModule({ "Prisma" })
	if not (mathModule and prismaModule and next(classes)) then
		return false, "The plugin's runtime is incomplete. Reinstall the plugin."
	end
	local Prisma = require(prismaModule) :: any
	SnowMath = require(mathModule) :: any
	local weatherModule = findModule({ "Weather" })
	Weather = if weatherModule then require(weatherModule) :: any else nil

	running = true
	stateChanged:Fire()

	local sinceReport = 0
	local sinceScan = math.huge

	-- Starts and stops previews as zones are added, removed, or switched on and off (Enabled).
	local function syncZones()
		local current: { [BasePart]: boolean } = {}
		for tag, class in classes do
			for _, instance in CollectionService:GetTagged(tag) do
				if instance:IsA("BasePart") and instance:IsDescendantOf(workspace) and instance:GetAttribute("Enabled") ~= false then
					current[instance] = true
					if not zones[instance] and not brokenZones[instance] then
						local ok, result = pcall(class.new, instance)
						if ok then
							zones[instance] = result
						else
							brokenZones[instance] = true
							warn(`[Visualized Effects] Couldn't preview {instance:GetFullName()}: {result}`)
						end
					end
				end
			end
		end
		for part in zones do
			if not current[part] then
				destroyZone(part)
			end
		end
	end

	heartbeat = RunService.Heartbeat:Connect(function(deltaTime)
		sinceScan += deltaTime
		if sinceScan >= 0.5 then
			sinceScan = 0
			syncZones()
		end

		-- Paused: everything freezes in place (but dragging the slider still redraws).
		local step = if speed == 0 then 0 else deltaTime

		for part, zone in zones do
			if not brokenZones[part] then
				local ok, message = xpcall(function()
					simulate(part, zone, step)
					zone:update(step)
				end, debug.traceback)

				if not ok then
					brokenZones[part] = true
					warn(`[Visualized Effects] Preview of {part:GetFullName()} stopped because of an error:\n{message}`)
				end
			end
		end

		-- Prisma only animates particles on its own while the game is running,
		-- so in Studio we move the flakes ourselves.
		if step > 0 then
			Prisma:Update(step)
		end

		sinceReport += deltaTime
		if sinceReport >= AMOUNT_REPORT_INTERVAL then
			sinceReport = 0
			amountChanged:Fire()
		end
	end)

	return true
end

return Preview
