--!strict
--[[
	Integrity
	=========
	Checks that every file of the plugin is present and exactly as it was
	built, before the editor is allowed to start.

	When the plugin is built, every one of its scripts (and every file of the
	bundled effects code) gets a fingerprint: a number worked out from its
	text. They are listed in the Manifest module. At startup the same numbers
	are worked out again from what's actually installed. A file that is
	missing, changed, half-updated, rolled back to an older version, or mixed
	in from a different version gives a different number, and so does any
	unexpected extra script slipped in next to ours.

	This catches broken and mismatched installs. (It isn't a lock against
	someone determined to tamper with the plugin, who could rewrite the
	Manifest too.)
]]

export type Manifest = {
	Version: string,
	Built: string,
	Files: { [string]: number }, -- "Theme" or "Bundled/VisualizedEffects/Snow/SnowZone" -> fingerprint
}

export type Report = {
	Ok: boolean,
	Problems: { string },
	Version: string,
	Checked: number,
}

local Integrity = {}

local MAX_PROBLEMS = 40

-- FNV-1a: a fast 32-bit fingerprint of a text (the build script uses the same one).
-- 16777619 = 2^24 + 403, so the multiply is split to stay exact in Luau numbers.
function Integrity.fingerprint(text: string): number
	local bytes = buffer.fromstring(text)
	local hash = 2166136261
	for index = 0, buffer.len(bytes) - 1 do
		hash = bit32.bxor(hash, buffer.readu8(bytes, index))
		hash = (bit32.lshift(hash, 24) + hash * 403) % 4294967296
	end
	return hash
end

-- The text a file's fingerprint is taken from.
local function contentOf(instance: Instance): string?
	if instance:IsA("LuaSourceContainer") then
		return (instance :: any).Source
	elseif instance:IsA("StringValue") then
		return instance.Value
	end
	return nil
end

-- Finds "Bundled/VisualizedEffects/Snow" inside the plugin script ("Main" = the script itself).
local function find(pluginScript: Instance, path: string): Instance?
	if path == "Main" then
		return pluginScript
	end
	local current: Instance? = pluginScript
	for name in string.gmatch(path, "[^/]+") do
		current = current and current:FindFirstChild(name)
	end
	return current
end

function Integrity.check(pluginScript: Instance, manifest: Manifest?): Report
	local problems: { string } = {}
	local function problem(text: string)
		if #problems < MAX_PROBLEMS then
			table.insert(problems, text)
		end
	end

	if not manifest or type(manifest.Files) ~= "table" then
		return {
			Ok = false,
			Problems = { "The plugin's list of its own files (Manifest) is missing or damaged." },
			Version = "unknown",
			Checked = 0,
		}
	end

	local checked = 0
	local paths: { string } = {}
	for path in manifest.Files do
		table.insert(paths, path)
	end
	table.sort(paths)

	for _, path in paths do
		checked += 1
		local instance = find(pluginScript, path)
		local content = instance and contentOf(instance)
		if not instance then
			problem(`Missing: {path}`)
		elseif not content then
			problem(`Not a script: {path}`)
		elseif Integrity.fingerprint(content) ~= manifest.Files[path] then
			problem(`Damaged or from a different version: {path}`)
		end
	end

	-- Any extra script next to ours wasn't part of the build.
	for _, child in pluginScript:GetChildren() do
		if child:IsA("LuaSourceContainer") and child.Name ~= "Manifest" and manifest.Files[child.Name] == nil then
			problem(`Unexpected extra script: {child.Name}`)
		end
	end

	return {
		Ok = #problems == 0,
		Problems = problems,
		Version = tostring(manifest.Version),
		Checked = checked,
	}
end

return Integrity
