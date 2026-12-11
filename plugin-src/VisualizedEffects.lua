--!strict
--[[
	Visualized Effects  (Studio plugin)
	===================================
	Entry point. Kept tiny on purpose, so it can't be the part that breaks:

	  1. Creates the "Effects" toolbar button and the editor window.
	  2. Checks the plugin's own files (Integrity + the Manifest written when
	     the plugin was built). Missing, damaged or mismatched files?
	     -> show the "Visualized Effects can't run" screen and stop.
	  3. Starts the editor (App) inside a safety net. If it crashes while
	     starting, the same screen is shown, with what went wrong.

	The plugin only runs in Edit mode (not while play-testing).
]]

local RunService = game:GetService("RunService")
if not RunService:IsEdit() then
	return
end

local toolbar = plugin:CreateToolbar("Visualized Effects")
local openButton = toolbar:CreateButton(
	"VisualizedEffectsEditor",
	"Open the Visualized Effects editor",
	"",
	"Effects"
)
openButton.ClickableWhenViewportHidden = true

local widget = plugin:CreateDockWidgetPluginGui(
	"VisualizedEffectsEditor",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 320, 560, 260, 320)
)
widget.Name = "VisualizedEffectsEditor"
widget.Title = "Visualized Effects"
widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

-- Handed to the editor (App.start); the editor marks in it what it has set up.
local context: { [string]: any } = {}

-- Shows the broken-plugin screen and makes the toolbar button open it.
local function switchOff(problems: { string }, version: string): ()
	local ok = pcall(function()
		local Failsafe = require(script:FindFirstChild("Failsafe") :: ModuleScript) :: any
		Failsafe.show(widget, problems, version)
	end)
	if not ok then
		-- Even the warning screen is missing: say it in the Output window instead.
		warn("[Visualized Effects] This copy of the plugin is broken and can't run. Please update or reinstall it. " .. table.concat(problems, "; "))
	end
	if not context.ButtonConnected then -- (the editor may have wired it up before it crashed)
		openButton.Click:Connect(function()
			widget.Enabled = not widget.Enabled
		end)
	end
	widget.Enabled = true
end

-- 1. Check every file of the plugin against its fingerprint.
local manifestVersion = "unknown"
local checked, report = pcall(function()
	local Integrity = require(script:FindFirstChild("Integrity") :: ModuleScript) :: any
	local manifestModule = script:FindFirstChild("Manifest")
	local manifest = if manifestModule and manifestModule:IsA("ModuleScript") then require(manifestModule) :: any else nil
	return Integrity.check(script, manifest)
end)
if not checked then
	switchOff({ "The plugin couldn't check its own files:", tostring(report) }, manifestVersion)
	return
end
manifestVersion = report.Version
if not report.Ok then
	switchOff(report.Problems, manifestVersion)
	return
end

-- 2. Start the editor, inside a safety net.
local started, failure = xpcall(function()
	local App = require(script:FindFirstChild("App") :: ModuleScript) :: any
	context.Toolbar = toolbar
	context.OpenButton = openButton
	context.Widget = widget
	context.Version = manifestVersion
	App.start(plugin, context)
end, debug.traceback)
if not started then
	switchOff({ "The editor crashed while starting:", tostring(failure) }, manifestVersion)
end
