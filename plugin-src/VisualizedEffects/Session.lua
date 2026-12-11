--!strict
--[[
	Session
	=======
	Handles Save, Revert and Undo (Ctrl+Z) for setting changes.

	  • Every change shows up live, and is its own Undo step (just like
	    Studio's Properties window).
	  • The first time you change an effect, its settings are remembered as
	    the "saved" version.
	  • Save   -> the current settings become the new saved version.
	  • Revert -> puts back the saved version (and that's undoable too).

	Undo steps are kept short on purpose: Studio asks plugins never to hold
	a recording open, so your other Studio edits never get mixed into ours.
]]

local ChangeHistoryService = game:GetService("ChangeHistoryService")

local Session = {}

-- The saved settings of each effect edited since the last Save.
-- Weak keys: a deleted effect is forgotten automatically.
local savedValues: { [Instance]: { [string]: any } } = setmetatable({}, { __mode = "k" }) :: any

local changedEvent = Instance.new("BindableEvent")

-- Fires whenever the saved/unsaved state may have changed.
Session.Changed = changedEvent.Event

-- Runs `action` as one Undo step called `name`.
function Session.record(name: string, action: () -> ()): ()
	local id = ChangeHistoryService:TryBeginRecording(name)
	local ok, message = pcall(action)

	if id then
		ChangeHistoryService:FinishRecording(
			id,
			if ok then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel
		)
	elseif ok then
		-- Another tool is recording right now; fall back to a plain undo point.
		ChangeHistoryService:SetWaypoint(name)
	end

	if not ok then
		error(message, 0)
	end
end

-- Changes several settings on one or more effects, as ONE Undo step.
-- (With several water parts selected, one change sets them all.)
function Session.setAttributesOn(targets: { Instance }, values: { [string]: any }): ()
	local changed = false
	for _, target in targets do
		for name, value in values do
			if target:GetAttribute(name) ~= value then
				changed = true
			end
		end
	end
	if not changed then
		return
	end

	for _, target in targets do
		if not savedValues[target] then
			savedValues[target] = target:GetAttributes()
		end
	end

	local names = {}
	for name in values do
		table.insert(names, name)
	end
	table.sort(names)
	local label = if #targets > 1 then `Change {names[1]} on {#targets} effects` else `Change {names[1]}`

	Session.record(label, function()
		for _, target in targets do
			for name, value in values do
				target:SetAttribute(name, value)
			end
		end
	end)
	changedEvent:Fire()
end

-- Changes one setting (an attribute) on an effect.
function Session.setAttribute(target: Instance, name: string, value: any): ()
	Session.setAttributesOn({ target }, { [name] = value })
end

-- Changes several settings on one effect at once, as ONE Undo step.
function Session.setAttributes(target: Instance, values: { [string]: any }): ()
	Session.setAttributesOn({ target }, values)
end

-- True if any edited effect differs from its saved settings.
-- (Undoing back to the saved values counts as "no changes".)
function Session.hasUnsavedChanges(): boolean
	for target, saved in savedValues do
		if target.Parent then
			for name, value in saved do
				if target:GetAttribute(name) ~= value then
					return true
				end
			end
		end
	end
	return false
end

-- The current settings become the saved version.
function Session.save(): ()
	table.clear(savedValues)
	changedEvent:Fire()
end

-- Puts every edited effect back to its saved settings, as one Undo step.
function Session.revert(): ()
	Session.record("Revert effect settings", function()
		for target, saved in savedValues do
			if target.Parent then
				for name, value in saved do
					target:SetAttribute(name, value)
				end
			end
		end
	end)
	table.clear(savedValues)
	changedEvent:Fire()
end

-- Lets the UI re-check the saved/unsaved state (e.g. after Ctrl+Z).
function Session.notify(): ()
	changedEvent:Fire()
end

return Session
