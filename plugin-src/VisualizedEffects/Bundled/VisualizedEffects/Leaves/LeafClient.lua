--!strict
--[[
	LeafClient
	==========
	Runs every falling-leaves zone in the game on this player's computer.
]]

local Common = require(script.Parent.Parent.Common)
local LeafZone = require(script.Parent.LeafZone)

local LeafClient = {}

local started = false

function LeafClient.start(): ()
	if started then
		return
	end
	started = true
	Common.runTagged(LeafZone.TAG, "Leaves", LeafZone.new :: any)
end

return LeafClient
