--!strict
--[[
	Runtime
	=======
	The runtime is the code that makes effects work in-game. The plugin carries
	its own copy (the "Bundled" folder, built from runtime/ in the source).

	Security rule: the plugin NEVER runs code from the open place. Plugins have
	more power than game scripts, so running a place's VisualizedEffects module
	would let a booby-trapped place (a free model, a shared file) act with the
	plugin's permissions. Everything the plugin runs (settings, preview) comes
	from its own bundled copy. The place only receives a copy to run in-game.

	  Runtime.bundled()   the plugin's own copy (safe to require)
	  Runtime.status()    is the game's copy missing, up to date or different?
	  Runtime.install()   copies the bundled runtime (and two starter scripts)
	                      into the game, replacing an old copy
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayer = game:GetService("StarterPlayer")

local Runtime = {}

Runtime.NAME = "VisualizedEffects"

local SERVER_SCRIPT_NAME = "VisualizedEffectsServer"
local CLIENT_SCRIPT_NAME = "VisualizedEffectsClient"

local SERVER_SOURCE = [[-- Starts the server side of Visualized Effects (keeps weather the same for every player).
-- Added by the Visualized Effects plugin.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
require(ReplicatedStorage:WaitForChild("VisualizedEffects")).startServer()
]]

local CLIENT_SOURCE = [[-- Starts Visualized Effects on this player's computer (all the visuals).
-- Added by the Visualized Effects plugin.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
require(ReplicatedStorage:WaitForChild("VisualizedEffects")).startClient()
]]

-- Missing   = the game has no effects code yet
-- UpToDate  = exactly the plugin's version
-- Different = another version (older or newer) of the plugin
-- Damaged   = some of its files are missing: effects may break in-game
export type Status = "Missing" | "UpToDate" | "Different" | "Damaged"

-- The plugin's own copy of the runtime. Never parented into the place.
function Runtime.bundled(): ModuleScript
	local bundle = script.Parent:FindFirstChild("Bundled")
	local module = bundle and bundle:FindFirstChild(Runtime.NAME)
	assert(module and module:IsA("ModuleScript"), "The plugin is missing its runtime. Reinstall the plugin.")
	return module
end

-- The game's copy, or nil.
function Runtime.installed(): ModuleScript?
	local module = ReplicatedStorage:FindFirstChild(Runtime.NAME)
	if module and module:IsA("ModuleScript") then
		return module
	end
	return nil
end

-- A fingerprint of a runtime tree: every path with its class and code.
-- Two copies are the same if their fingerprints match exactly.
local function fingerprint(root: Instance): string
	local lines: { string } = {}
	local function visit(instance: Instance, path: string)
		local line = `{path}|{instance.ClassName}`
		if instance:IsA("LuaSourceContainer") then
			line ..= "|" .. (instance :: any).Source
		elseif instance:IsA("StringValue") then
			line ..= "|" .. instance.Value
		end
		table.insert(lines, line)
		for _, child in instance:GetChildren() do
			visit(child, `{path}/{child.Name}`)
		end
	end
	visit(root, root.Name)
	table.sort(lines)
	return table.concat(lines, "\0")
end

local bundledFingerprint: string? = nil

function Runtime.status(): Status
	local installed = Runtime.installed()
	if not installed then
		return "Missing"
	end
	-- Reading code is safe; only running it would not be.
	bundledFingerprint = bundledFingerprint or fingerprint(Runtime.bundled())
	if fingerprint(installed) == bundledFingerprint then
		return "UpToDate"
	end
	return if Runtime.isComplete(installed) then "Different" else "Damaged"
end

-- The files every version of the effects code has. If any is missing, the copy is damaged.
local REQUIRED_FILES = {
	"Settings", "Common", "FastParticles", "Prisma",
	"Snow/SnowZone", "Snow/SnowServer", "Snow/SnowClient",
	"Leaves/LeafZone", "Rain/RainZone", "Lightning/Bolt",
	"Fog/FogZone", "Water/WaterBody", "Water/Waterfall",
	"Weather", "Weather/Director", "Quality", "Rain/RainAmbience",
}

function Runtime.isComplete(root: Instance): boolean
	for _, path in REQUIRED_FILES do
		local current: Instance? = root
		for name in string.gmatch(path, "[^/]+") do
			current = current and current:FindFirstChild(name)
		end
		if not (current and current:IsA("ModuleScript") and (current :: ModuleScript).Source ~= "") then
			return false
		end
	end
	return true
end

-- Adds a starter script if the place doesn't have it yet.
local function ensureScript(className: string, name: string, source: string, parent: Instance?): ()
	if not parent or parent:FindFirstChild(name) then
		return
	end
	local starter = Instance.new(className) :: any
	starter.Name = name
	starter.Source = source
	starter.Parent = parent
end

-- Copies the bundled runtime into the game. Call inside Session.record so it
-- can be undone. An old copy is replaced (Ctrl+Z brings it back).
function Runtime.install(): ()
	local old = Runtime.installed()
	local copy = Runtime.bundled():Clone()
	copy.Parent = ReplicatedStorage
	if old then
		old:Destroy()
	end

	ensureScript("Script", SERVER_SCRIPT_NAME, SERVER_SOURCE, ServerScriptService)
	ensureScript(
		"LocalScript",
		CLIENT_SCRIPT_NAME,
		CLIENT_SOURCE,
		StarterPlayer:FindFirstChildOfClass("StarterPlayerScripts")
	)
end

return Runtime
