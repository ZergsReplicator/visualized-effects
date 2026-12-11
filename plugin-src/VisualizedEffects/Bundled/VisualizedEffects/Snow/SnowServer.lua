--!strict
--[[
	SnowServer
	==========
	The server's only snow job: keep ONE number per zone ticking.

	• Seed      is picked once when the server starts, so each server gets its own snow pattern.
	• Progress  goes up while it snows and down while it melts, once a second.
	            (It counts flakes landed per square stud; see SnowMath.)

	That's two tiny attributes per zone. Every player's computer does the rest.
	To control the snow from your own scripts (see the VisualizedEffects module):

	    local snow = VisualizedEffects.find("SnowZone")
	    snow:Set("Intensity", 0)    -- stop snowing, start melting
	    snow:Set("Intensity", 100)  -- blizzard
	    snow:Disable()              -- hide it; the pile waits here until it's back

	A snow zone a LocalScript makes exists only on that player's computer, so the
	server never sees it. The scripting API calls SnowServer.track() for it there,
	so its pile still grows and melts.
]]

local CollectionService = game:GetService("CollectionService")

local Settings = require(script.Parent.Parent.Settings)
local SnowMath = require(script.Parent.SnowMath)
local Weather = require(script.Parent.Parent.Weather)

local ZONE_TAG = "VisualizedSnowZone"
local TICK_SECONDS = 1

local SnowServer = {}

local started = false
local ticking = false
local progressByZone: { [BasePart]: number } = {}
local serverSeed = Random.new():NextInteger(1, 2 ^ 31 - 1)

local function addZone(instance: Instance): ()
	if not instance:IsA("BasePart") then
		warn(`[VisualizedEffects] {instance:GetFullName()} is tagged {ZONE_TAG} but isn't a part, so it was skipped.`)
		return
	end
	if progressByZone[instance] then
		return -- already tracked
	end

	Settings.fillMissing(instance, Settings.Snow)
	instance:SetAttribute("Seed", serverSeed)

	local settings = Settings.read(instance, Settings.Snow)
	local startProgress = settings.StartAmount * SnowMath.fullAmount(settings)
	progressByZone[instance] = startProgress
	instance:SetAttribute("Progress", startProgress)
end

local function removeZone(instance: Instance): ()
	if instance:IsA("BasePart") then
		progressByZone[instance] = nil
	end
end

local function tick(deltaTime: number): ()
	for zone, progress in progressByZone do
		if not zone:IsDescendantOf(game) then
			progressByZone[zone] = nil -- destroyed
			continue
		end
		if not Settings.isEnabled(zone) then
			continue -- switched off: the pile waits, neither growing nor melting
		end
		local settings = Settings.read(zone, Settings.Snow)
		-- With a Weather Director, it snows as hard as the weather's snow level says.
		if settings.FollowWeather then
			settings.Intensity *= Weather.levels().Snow
		end

		if settings.Intensity > 0.5 then
			progress += deltaTime * SnowMath.snowfallRate(settings)
		else
			progress -= deltaTime * SnowMath.meltRate(settings)
		end

		progress = math.clamp(progress, 0, SnowMath.fullAmount(settings))
		progressByZone[zone] = progress
		zone:SetAttribute("Progress", progress)
	end
end

local function startTicking(): ()
	if ticking then
		return
	end
	ticking = true
	task.spawn(function()
		while true do
			tick(task.wait(TICK_SECONDS))
		end
	end)
end

-- Keeps every snow zone in the game ticking. Call once, on the server.
function SnowServer.start(): ()
	if started then
		return
	end
	started = true

	for _, instance in CollectionService:GetTagged(ZONE_TAG) do
		addZone(instance)
	end
	CollectionService:GetInstanceAddedSignal(ZONE_TAG):Connect(addZone)
	CollectionService:GetInstanceRemovedSignal(ZONE_TAG):Connect(removeZone)
	startTicking()
end

-- Keeps ONE snow zone ticking: for a zone that only exists on this computer
-- (made by a LocalScript), which the server can't see.
function SnowServer.track(zone: BasePart): ()
	addZone(zone)
	startTicking()
end

return SnowServer
