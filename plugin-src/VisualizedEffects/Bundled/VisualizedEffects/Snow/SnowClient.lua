--!strict
--[[
	SnowClient
	==========
	Runs every snow zone in the game on this player's computer.
	Zones added later (or streamed in) are picked up automatically.
]]

local Common = require(script.Parent.Parent.Common)
local SnowZone = require(script.Parent.SnowZone)

local SnowClient = {}

local started = false

function SnowClient.start(): ()
	if started then
		return
	end
	started = true
	Common.runTagged(SnowZone.TAG, "Snow", SnowZone.new :: any)
end

return SnowClient
