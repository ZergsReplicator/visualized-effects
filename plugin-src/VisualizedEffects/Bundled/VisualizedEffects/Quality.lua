--!strict
--[[
	Quality
	=======
	Automatic quality, so effects stay smooth on phones without anyone
	touching a setting.

	  Quality.level()  -> 0.3 .. 1: multiply particle spawn rates by this.

	  • Phones and tablets start at 0.6.
	  • It watches the frame rate: below ~45 frames per second it steps down,
	    and when frames are fast again it slowly steps back up.
	  • In Studio's editor (the plugin's preview) it always stays at 1, so
	    what you design is what a fast computer shows.
	  • A Weather Director can turn it off (AutoQuality).
]]

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Quality = {}

local LOWEST = 0.3
local LOW_FPS = 45
local GOOD_FPS = 57
local STEP_DOWN = 0.1 -- per check while it's struggling
local STEP_UP = 0.05 -- per check while it's fast (slower, so it doesn't bounce)
local CHECK_EVERY = 2 -- seconds

local level = 1
local enabled = true
local started = false

local function start(): ()
	if started or not RunService:IsRunning() or not RunService:IsClient() then
		return
	end
	started = true

	-- Phones and tablets: a touch screen and no keyboard.
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		level = 0.6
	end

	local frames, elapsed = 0, 0
	RunService.Heartbeat:Connect(function(deltaTime)
		frames += 1
		elapsed += deltaTime
		if elapsed < CHECK_EVERY then
			return
		end
		local fps = frames / elapsed
		frames, elapsed = 0, 0
		if not enabled then
			level = 1
		elseif fps < LOW_FPS then
			level = math.max(level - STEP_DOWN, LOWEST)
		elseif fps > GOOD_FPS then
			level = math.min(level + STEP_UP, 1)
		end
	end)
end

-- 0.3 .. 1: how much of each effect to show right now.
function Quality.level(): number
	start()
	return if enabled then level else 1
end

-- Turns automatic quality on or off (the Weather Director's AutoQuality setting).
function Quality.setEnabled(on: boolean): ()
	enabled = on
end

return Quality
