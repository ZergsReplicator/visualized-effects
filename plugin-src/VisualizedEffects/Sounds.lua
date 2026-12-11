--!strict
--[[
	Sounds
	======
	The little UI sounds: a soft tick when the mouse moves onto a button, and a
	click when you press one. They can be turned off with the speaker button in
	the toolbar (remembered between Studio sessions).

	The Sound objects live in CoreGui, which only exists on your computer: they
	are never saved into the place or shared with Team Create collaborators.
]]

local CoreGui = game:GetService("CoreGui")
local SoundService = game:GetService("SoundService")

local HOVER_SOUND = "rbxassetid://139719503904449"
local CLICK_SOUND = "rbxassetid://88442833509532"
local HOVER_GAP = 0.06 -- seconds; sweeping across a row of buttons doesn't machine-gun ticks

local Sounds = {}

local enabled = true
local folder: Folder? = nil
local hoverSound: Sound? = nil
local clickSound: Sound? = nil
local lastHover = 0

local function makeSound(parent: Instance, id: string, volume: number): Sound
	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Volume = volume
	sound.Archivable = false
	sound.Parent = parent
	return sound
end

-- Creates the sounds the first time they're needed.
local function ensure(): ()
	if folder then
		return
	end
	local newFolder = Instance.new("Folder")
	newFolder.Name = "VisualizedEffectsSounds"
	newFolder.Archivable = false
	newFolder.Parent = CoreGui
	folder = newFolder
	hoverSound = makeSound(newFolder, HOVER_SOUND, 0.35)
	clickSound = makeSound(newFolder, CLICK_SOUND, 0.6)
end

function Sounds.setEnabled(on: boolean): ()
	enabled = on
end

function Sounds.isEnabled(): boolean
	return enabled
end

function Sounds.hover(): ()
	local now = os.clock()
	if not enabled or now - lastHover < HOVER_GAP then
		return
	end
	lastHover = now
	ensure()
	SoundService:PlayLocalSound(hoverSound :: Sound)
end

function Sounds.click(): ()
	if not enabled then
		return
	end
	ensure()
	SoundService:PlayLocalSound(clickSound :: Sound)
end

function Sounds.destroy(): ()
	if folder then
		folder:Destroy()
		folder = nil
	end
end

return Sounds
