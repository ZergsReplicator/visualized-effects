--!strict
--[[
	Director
	========
	Runs the Weather Director on a player's computer. The Director is a small
	invisible part tagged "VisualizedWeather"; there should be one per place.
	Its settings (see Settings.Weather) choose the weather:

	  • Preset: Clear, Overcast, Rain, Thunderstorm, Blizzard... Every rain,
	    snow, leaves and fog zone that follows the weather scales itself by
	    the preset's level for it (a zone at Intensity 100 during "Drizzle"
	    rains at 30%). Lightning only strikes in stormy presets.
	  • Forecast: with Cycle on, the weather moves through a list of presets,
	    HoldTime seconds each, blending over TransitionTime. Every player sees
	    the same weather at the same time (it's worked out from the server's
	    clock).
	  • Wind: one direction and strength for every effect, with gusts. Wind
	    streaks can show it (handy while designing, and nice in-game too).
	  • Sky: the screen darkens and cools in bad weather; in-game the clouds
	    thicken too (Terrain's Clouds, if the place has them).
	  • Sound: an optional wind loop that swells with the wind.

	This file only does the looks; Weather (the shared module) does the maths.
]]

local RunService = game:GetService("RunService")

local Common = require(script.Parent.Parent.Common)
local Settings = require(script.Parent.Parent.Settings)
local FastParticles = require(script.Parent.Parent.FastParticles)
local Weather = require(script.Parent)
local Quality = require(script.Parent.Parent.Quality)

local SKY_NAME = "VisualizedEffects_SkyMood"
local STREAK_RADIUS = 45
local MAX_STREAKS = 80

export type Director = {
	Part: BasePart,
	Settings: Settings.Values,
	Folder: Folder,
	Sky: ColorCorrectionEffect,
	Streaks: FastParticles.FastParticles,
	StreakDebt: number,
	WindSound: Sound,
	SavedCover: number?, -- Terrain.Clouds.Cover before we touched it (in-game only)
	Random: Random,
	Connections: { RBXScriptConnection },
	Clock: number,
	TimeScale: number,
}

local Director = {}
Director.__index = Director
Director.TAG = Weather.TAG

function Director.new(part: BasePart): Director
	local folder = Instance.new("Folder")
	folder.Name = "Weather_" .. part.Name
	folder.Parent = Common.getLocalFolder()

	local sky = Instance.new("ColorCorrectionEffect")
	sky.Name = SKY_NAME
	sky.Archivable = false -- never saved, even in Studio's preview
	sky.Enabled = false

	local windSound = Instance.new("Sound")
	windSound.Name = "Wind"
	windSound.Looped = true
	windSound.Volume = 0
	windSound.Parent = folder -- not under a part: it plays everywhere, like wind does

	local streak = Common.newEffectPart("WindStreak", Vector3.new(0.06, 0.06, 4), Color3.new(1, 1, 1), Enum.Material.SmoothPlastic, 0.7)

	local self: Director = setmetatable({
		Part = part,
		Settings = Settings.read(part, Settings.Weather),
		Folder = folder,
		Sky = sky,
		Streaks = FastParticles.new(folder, streak, MAX_STREAKS),
		StreakDebt = 0,
		WindSound = windSound,
		SavedCover = nil,
		Random = Random.new(),
		Connections = {},
		Clock = 0,
		TimeScale = 1,
	}, Director) :: any

	self.Streaks.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.3, 0.65),
		NumberSequenceKeypoint.new(1, 1),
	})
	self:applySettings()

	table.insert(self.Connections, part.AttributeChanged:Connect(function()
		self.Settings = Settings.read(part, Settings.Weather)
		self:applySettings()
	end))
	return self
end

function Director.applySettings(self: Director): ()
	local settings = self.Settings
	if self.WindSound.SoundId ~= settings.WindSound then
		self.WindSound.SoundId = settings.WindSound
		if settings.WindSound ~= "" and RunService:IsRunning() then
			self.WindSound:Play()
		end
	end
	Quality.setEnabled(settings.AutoQuality)
end

-- Puts the clouds back the way the game had them.
function Director.restoreClouds(self: Director): ()
	local clouds = workspace.Terrain:FindFirstChildOfClass("Clouds")
	if clouds and self.SavedCover then
		clouds.Cover = self.SavedCover
	end
	self.SavedCover = nil
end

function Director.destroy(self: Director): ()
	for _, connection in self.Connections do
		connection:Disconnect()
	end
	self:restoreClouds()
	self.Streaks:destroy()
	self.Sky:Destroy()
	self.Folder:Destroy()
end

function Director.update(self: Director, deltaTime: number): ()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local settings = self.Settings
	local levels = Weather.levels()
	local wind = Weather.wind()
	self.Clock += deltaTime

	-- Sky mood: darker, greyer and a touch blue in bad weather (a lightning
	-- flash still brightens on top of this; see RainZone).
	local darkness = if settings.DarkenSky then levels.Darkness else 0
	if self.Sky.Parent ~= camera then
		self.Sky.Parent = camera
	end
	self.Sky.Enabled = darkness > 0.01
	self.Sky.Brightness = -0.12 * darkness
	self.Sky.Contrast = 0.05 * darkness
	self.Sky.Saturation = -0.4 * darkness
	self.Sky.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(196, 206, 222), darkness)

	-- Clouds thicken in bad weather (in-game only: in Studio's editor this
	-- would change your place).
	if RunService:IsRunning() and settings.ChangeClouds then
		local clouds = workspace.Terrain:FindFirstChildOfClass("Clouds")
		if clouds then
			self.SavedCover = self.SavedCover or clouds.Cover
			local base = self.SavedCover :: number
			clouds.Cover = base + (math.max(0.85, base) - base) * darkness
		end
	end

	-- Wind sound swells with the wind.
	if settings.WindSound ~= "" then
		local target = settings.WindVolume * math.clamp(wind.Magnitude / 30, 0, 1)
		self.WindSound.Volume += (target - self.WindSound.Volume) * math.min(deltaTime * 2, 1)
	end

	-- Wind streaks: faint lines that fly with the wind around the camera.
	local speed = wind.Magnitude
	if settings.ShowWindStreaks and speed > 0.5 then
		local perSecond = math.clamp(speed, 0, 40) * 1.5 * Quality.level() * self.TimeScale
		self.StreakDebt = math.min(self.StreakDebt + perSecond * deltaTime, 20)
		local random = self.Random
		local center = camera.CFrame.Position
		while self.StreakDebt >= 1 do
			self.StreakDebt -= 1
			local offset = Vector3.new(
				random:NextNumber(-1, 1) * STREAK_RADIUS,
				random:NextNumber(-0.3, 0.6) * STREAK_RADIUS * 0.5,
				random:NextNumber(-1, 1) * STREAK_RADIUS
			)
			self.Streaks:emit(self.Clock, {
				Origin = center + offset - wind * 0.6,
				Velocity = wind * 1.5,
				Life = random:NextNumber(0.8, 1.4),
				FaceVelocity = true,
			})
		end
	else
		self.StreakDebt = 0
	end
	self.Streaks:update(self.Clock, camera.CFrame)
end

function Director.getStats(self: Director): { [string]: number }
	local levels = Weather.levels()
	return {
		Rain = levels.Rain,
		Snow = levels.Snow,
		Fog = levels.Fog,
		Lightning = levels.Lightning,
		Wind = Weather.wind().Magnitude,
		Darkness = levels.Darkness,
		Streaks = self.Streaks:count(),
	}
end

return Director
