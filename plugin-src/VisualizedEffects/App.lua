--!strict
--[[
	App
	===
	The editor itself. Main starts it (inside a safety net) once the plugin's
	files have passed their check; if anything here fails to start, Main shows
	the broken-plugin screen instead.

	    ┌───────────────────────────────┐
	    │ + Add  Preview  1x  ───●──  [L] │  toolbar ([L] = Lightning Lab)
	    │ EXPLORER               [?] [S] │  every effect ([?] = guide, [S] = sounds)
	    │ PROPERTIES - SnowZone          │
	    │  Search settings               │
	    │  ▼ Weather                     │  settings of the selected effect(s)
	    │     Intensity     100          │  (hover a name for help)
	    │ Unsaved changes    Revert Save │  footer
	    └───────────────────────────────┘
]]

export type Context = {
	Toolbar: PluginToolbar, -- the plugin's toolbar in Studio's Plugins tab
	OpenButton: PluginToolbarButton, -- the "Effects" button in Studio's Plugins tab
	Widget: DockWidgetPluginGui, -- the editor window
	Version: string, -- the plugin's version (from the Manifest)
	ButtonConnected: boolean?, -- set once the toolbar button is wired up (Main checks it if starting fails)
}

local App = {}

function App.start(plugin: Plugin, context: Context): ()
	local CollectionService = game:GetService("CollectionService")
	local CoreGui = game:GetService("CoreGui")
	local Selection = game:GetService("Selection")
	local ChangeHistoryService = game:GetService("ChangeHistoryService")

	local Theme = require(script.Parent.Theme)
	local Ui = require(script.Parent.Ui)
	local Tooltip = require(script.Parent.Tooltip)
	local Effects = require(script.Parent.Effects)
	local Runtime = require(script.Parent.Runtime)
	local Session = require(script.Parent.Session)
	local Preview = require(script.Parent.Preview)
	local ExplorerPanel = require(script.Parent.ExplorerPanel)
	local PropertiesPanel = require(script.Parent.PropertiesPanel)
	local LightningLab = require(script.Parent.LightningLab)
	local Tutorial = require(script.Parent.Tutorial)
	local MaterialPainter = require(script.Parent.MaterialPainter)
	local BuildMode = require(script.Parent.BuildMode)
	local HelpWindow = require(script.Parent.HelpWindow)
	local Icons = require(script.Parent.Icons)
	local Sounds = require(script.Parent.Sounds)

	local SOUND_SETTING = "VisualizedEffectsUISounds"
	Sounds.setEnabled(plugin:GetSetting(SOUND_SETTING) ~= false)

	local C = Theme.Color

	local TOOLBAR_HEIGHT = 34
	local HEADER_HEIGHT = 22
	local EXPLORER_HEIGHT = 130
	local FOOTER_HEIGHT = 38
	local BANNER_HEIGHT = 34

	local ZONE_COLOR = Color3.fromRGB(120, 190, 255)

	local openButton = context.OpenButton
	local widget = context.Widget

	local root = Ui.new("Frame", { Name = "Root", Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = widget })
	Theme.bind(root, "BackgroundColor3", C.MainBackground)

	-- The top layer: tooltips and dropdown lists float here, above everything else.
	local layer = Ui.new("Frame", {
		Name = "Layer",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 50,
		Parent = widget,
	})

	local tooltip = Tooltip.new(widget, layer)

	---------------------------------------------------------------------------
	-- Layout: toolbar, explorer, properties, footer
	---------------------------------------------------------------------------

	local toolbarFrame = Ui.new("Frame", {
		Name = "Toolbar",
		Size = UDim2.new(1, 0, 0, TOOLBAR_HEIGHT),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
	})
	Theme.bind(toolbarFrame, "BackgroundColor3", C.MainBackground)

	-- A banner under the toolbar, only shown when the game's runtime needs installing or updating.
	local banner = Ui.new("Frame", {
		Name = "RuntimeBanner",
		Visible = false,
		Position = UDim2.fromOffset(0, TOOLBAR_HEIGHT),
		Size = UDim2.new(1, 0, 0, BANNER_HEIGHT),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 6) }),
	})
	Theme.bind(banner, "BackgroundColor3", C.Titlebar)

	local bannerIcon = Ui.icon(Icons.Warning, 16, C.WarningText)
	bannerIcon.AnchorPoint = Vector2.new(0, 0.5)
	bannerIcon.Position = UDim2.fromScale(0, 0.5)
	bannerIcon.Parent = banner

	local bannerText = Ui.label({
		Name = "Text",
		TextSize = 12,
		TextWrapped = true,
		Position = UDim2.fromOffset(22, 0),
		Size = UDim2.new(1, -112, 1, 0),
		Parent = banner,
	})
	Theme.bind(bannerText, "TextColor3", C.WarningText)

	local explorerHeader = Ui.header("EXPLORER")
	explorerHeader.Parent = root

	local explorerArea = Ui.new("Frame", {
		Name = "ExplorerArea",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, EXPLORER_HEIGHT),
		Parent = root,
	})

	local propertiesHeader = Ui.header("PROPERTIES")
	propertiesHeader.Parent = root

	local propertiesArea = Ui.new("Frame", {
		Name = "PropertiesArea",
		BackgroundTransparency = 1,
		Parent = root,
	})

	-- Places everything below the toolbar (the banner pushes it down when shown).
	local function layout(): ()
		local explorerTop = TOOLBAR_HEIGHT + (if banner.Visible then BANNER_HEIGHT else 0)
		explorerHeader.Position = UDim2.fromOffset(0, explorerTop)
		explorerArea.Position = UDim2.fromOffset(0, explorerTop + HEADER_HEIGHT)

		local propertiesTop = explorerTop + HEADER_HEIGHT + EXPLORER_HEIGHT
		propertiesHeader.Position = UDim2.fromOffset(0, propertiesTop)
		propertiesArea.Position = UDim2.fromOffset(0, propertiesTop + HEADER_HEIGHT)
		propertiesArea.Size = UDim2.new(1, 0, 1, -(propertiesTop + HEADER_HEIGHT + FOOTER_HEIGHT))
	end
	layout()

	local footer = Ui.new("Frame", {
		Name = "Footer",
		Position = UDim2.new(0, 0, 1, -FOOTER_HEIGHT),
		Size = UDim2.new(1, 0, 0, FOOTER_HEIGHT),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	})
	Theme.bind(footer, "BackgroundColor3", C.Titlebar)
	Ui.line({ Size = UDim2.new(1, 16, 0, 1), Position = UDim2.fromOffset(-8, 0), Parent = footer })

	---------------------------------------------------------------------------
	-- Zone outlines in the 3D view (so invisible zone boxes can be seen)
	---------------------------------------------------------------------------

	local outlineFolder = Instance.new("Folder")
	outlineFolder.Name = "VisualizedEffectsOutlines"
	outlineFolder.Parent = CoreGui

	local selectedEffect: BasePart? = nil

	-- A floating name tag over each effect, so invisible zones are easy to find.
	local function makeLabel(effect: BasePart, kind: Effects.Kind?, isSelected: boolean): BillboardGui
		local tag = Instance.new("BillboardGui")
		tag.Name = "Label"
		tag.Adornee = effect
		tag.AlwaysOnTop = true
		tag.LightInfluence = 0
		tag.MaxDistance = 700
		tag.Size = UDim2.fromOffset(170, 22)
		tag.StudsOffsetWorldSpace = Vector3.new(0, effect.Size.Y / 2 + 2, 0)
		local back = Instance.new("Frame")
		back.AnchorPoint = Vector2.new(0.5, 0.5)
		back.Position = UDim2.fromScale(0.5, 0.5)
		back.AutomaticSize = Enum.AutomaticSize.X
		back.Size = UDim2.fromOffset(0, 20)
		back.BackgroundColor3 = if isSelected then ZONE_COLOR else Color3.fromRGB(30, 34, 42)
		back.BackgroundTransparency = if isSelected then 0.1 else 0.3
		back.BorderSizePixel = 0
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = back
		local padding = Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, 5)
		padding.PaddingRight = UDim.new(0, 7)
		padding.Parent = back
		local layoutRow = Instance.new("UIListLayout")
		layoutRow.FillDirection = Enum.FillDirection.Horizontal
		layoutRow.VerticalAlignment = Enum.VerticalAlignment.Center
		layoutRow.Padding = UDim.new(0, 4)
		layoutRow.Parent = back
		if kind then
			local icon = Instance.new("ImageLabel")
			icon.BackgroundTransparency = 1
			icon.Image = kind.Icon
			icon.Size = UDim2.fromOffset(14, 14)
			icon.Parent = back
		end
		local text = Instance.new("TextLabel")
		text.BackgroundTransparency = 1
		text.AutomaticSize = Enum.AutomaticSize.X
		text.Size = UDim2.fromOffset(0, 20)
		text.FontFace = Theme.FontBold
		text.TextSize = 13
		text.TextColor3 = Color3.new(1, 1, 1)
		text.Text = effect.Name
		text.Parent = back
		back.Parent = tag
		return tag
	end

	local function refreshOutlines(): ()
		outlineFolder:ClearAllChildren()
		if not widget.Enabled then
			return
		end

		for _, effect in Effects.list() do
			local isSelected = effect == selectedEffect
			local box = Instance.new("SelectionBox")
			box.Adornee = effect
			box.Color3 = ZONE_COLOR
			box.LineThickness = if isSelected then 0.15 else 0.06
			box.SurfaceColor3 = ZONE_COLOR
			box.SurfaceTransparency = if isSelected then 0.9 else 0.97
			box.Parent = outlineFolder
			makeLabel(effect, Effects.kindOf(effect), isSelected).Parent = outlineFolder
		end
	end

	---------------------------------------------------------------------------
	-- Resize handles: drag a zone's sides right in the 3D view
	---------------------------------------------------------------------------

	local handles = Instance.new("Handles")
	handles.Name = "VisualizedEffectsResize"
	handles.Style = Enum.HandlesStyle.Resize
	handles.Color3 = ZONE_COLOR
	handles.Parent = CoreGui

	local dragStart: { Size: Vector3, CFrame: CFrame }? = nil
	local dragRecording: string? = nil

	-- Shows handles on the selected zone or particle emitter (not water: it's your
	-- own part; not the Director: its size doesn't matter).
	local function refreshHandles(): ()
		local kind = if selectedEffect then Effects.kindOf(selectedEffect) else nil
		local show = widget.Enabled and kind ~= nil and (kind.Shape == "Zone" or kind.Shape == "Emitter")
		handles.Adornee = if show then selectedEffect else nil
	end

	handles.MouseButton1Down:Connect(function()
		local part = handles.Adornee
		if part and part:IsA("BasePart") then
			dragStart = { Size = part.Size, CFrame = part.CFrame }
			dragRecording = ChangeHistoryService:TryBeginRecording(`Resize {part.Name}`)
		end
	end)
	handles.MouseDrag:Connect(function(face: Enum.NormalId, distance: number)
		local part = handles.Adornee
		local start = dragStart
		if not (part and part:IsA("BasePart") and start) then
			return
		end
		-- Grow (or shrink) the dragged side only, in whole studs, never below 2.
		local direction = Vector3.FromNormalId(face)
		local axis = Vector3.new(math.abs(direction.X), math.abs(direction.Y), math.abs(direction.Z))
		local along = start.Size:Dot(axis)
		local newLength = math.max(along + math.round(distance), 2)
		local grown = newLength - along
		part.Size = start.Size + axis * grown
		part.CFrame = start.CFrame * CFrame.new(direction * (grown / 2))
	end)
	handles.MouseButton1Up:Connect(function()
		if dragRecording then
			ChangeHistoryService:FinishRecording(dragRecording, Enum.FinishRecordingOperation.Commit)
		end
		dragRecording = nil
		dragStart = nil
	end)
	---------------------------------------------------------------------------
	-- Explorer + Properties
	---------------------------------------------------------------------------

	local flashMessage: (text: string, isError: boolean?) -> () -- (set up with the footer, below)

	local ADVANCED_SETTING = "VisualizedEffectsAdvancedSettings"
	local properties = PropertiesPanel.new(propertiesArea, layer, widget, tooltip, {
		Advanced = plugin:GetSetting(ADVANCED_SETTING) == true, -- Simple mode by default
		OnAdvancedChanged = function(advanced: boolean)
			plugin:SetSetting(ADVANCED_SETTING, advanced)
		end,
		Flash = function(text: string, isError: boolean?)
			flashMessage(text, isError)
		end,
	})
	local explorer: ExplorerPanel.ExplorerPanel
	local lab = LightningLab.new(plugin)

	-- Every selected effect of the same kind as the one shown (edits apply to all of them).
	local selectedGroup: { BasePart } = {}

	-- Shows `effect` in Properties. `group` = all selected effects of its kind; when left out,
	-- the current group is kept if it's still the same effect (so refreshes don't drop it).
	local function showEffect(effect: BasePart?, group: { BasePart }?): ()
		if group then
			selectedGroup = group
		elseif effect == nil or effect ~= selectedEffect then
			selectedGroup = if effect then { effect } else {}
		end
		-- Drop anything deleted since.
		local stillThere: { BasePart } = {}
		for _, part in selectedGroup do
			if part:IsDescendantOf(workspace) then
				table.insert(stillThere, part)
			end
		end
		selectedGroup = stillThere

		selectedEffect = effect
		Preview.setFocus(effect)

		local kind = if effect then Effects.kindOf(effect) else nil
		if effect and kind and kind.Tag == Effects.RAIN_TAG then
			lab:setTarget(effect) -- the Lightning Lab follows the storm you're editing
		end
		local settingsModule = Effects.getSettings()
		local schema = if kind and settingsModule then settingsModule[kind.SettingsKey] else nil

		local presets = if kind and settingsModule and settingsModule.Presets then settingsModule.Presets[kind.SettingsKey] else nil
		properties:setTarget(effect, schema, selectedGroup, presets)
		if effect and #selectedGroup > 1 then
			propertiesHeader.Title.Text = `PROPERTIES  -  {#selectedGroup} {if kind then kind.DisplayName else "effects"} selected`
		else
			propertiesHeader.Title.Text = if effect then `PROPERTIES  -  {effect.Name}` else "PROPERTIES"
		end
		explorer:refresh(effect, selectedGroup)
		refreshOutlines()
		refreshHandles()
	end

	-- Removing an effect (the bin icon on an Explorer row). One Ctrl+Z brings it back.
	local function deleteEffect(effect: BasePart): ()
		local name = effect.Name
		local removedPart = false
		local ok, message = pcall(Session.record, `Remove {name}`, function()
			removedPart = Effects.remove(effect)
		end)
		if not ok then
			flashMessage(tostring(message), true)
			return
		end
		if selectedEffect == effect then
			Selection:Set({})
			showEffect(nil)
		else
			explorer:refresh(selectedEffect, selectedGroup)
		end
		refreshOutlines()
		flashMessage(if removedPart
			then `Removed {name}. Ctrl+Z brings it back.`
			else `{name} is no longer water (the part itself is kept). Ctrl+Z undoes it.`)
	end

	explorer = ExplorerPanel.new(explorerArea, function(effect)
		Selection:Set({ effect })
		showEffect(effect)
	end, deleteEffect)

	-- Selecting effects anywhere in Studio (Explorer, viewport) opens them here too.
	-- With several of the same kind selected, Properties edits them all at once.
	Selection.SelectionChanged:Connect(function()
		local primary: BasePart? = nil
		local primaryKind: Effects.Kind? = nil
		local group: { BasePart } = {}
		for _, instance in Selection:Get() do
			if instance:IsA("BasePart") then
				local kind = Effects.kindOf(instance)
				if kind and (primaryKind == nil or kind == primaryKind) then
					primary = primary or instance
					primaryKind = kind
					table.insert(group, instance)
				end
			end
		end
		if primary then
			showEffect(primary, group)
		end
	end)

	---------------------------------------------------------------------------
	-- Footer: unsaved changes, Revert, Save
	---------------------------------------------------------------------------

	-- An info / warning icon shows next to short messages.
	local statusIcon = Ui.icon(Icons.Info, 14)
	statusIcon.AnchorPoint = Vector2.new(0, 0.5)
	statusIcon.Position = UDim2.fromScale(0, 0.5)
	statusIcon.Visible = false
	statusIcon.Parent = footer

	local statusLabel = Ui.label({
		Name = "Status",
		Size = UDim2.new(1, -160, 1, 0),
		Parent = footer,
	})

	local function showStatusIcon(image: string?, color: Enum.StudioStyleGuideColor?): ()
		statusIcon.Visible = image ~= nil
		if image then
			statusIcon.Image = image
			Theme.bind(statusIcon, "ImageColor3", color or C.MainText)
		end
		statusLabel.Position = UDim2.fromOffset(if image then 20 else 0, 0)
	end

	local footerButtons = Ui.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(150, 26),
		Parent = footer,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	local revertButton = Ui.button("Revert", "Normal", function()
		Session.revert()
	end, Icons.Restart)
	revertButton.LayoutOrder = 1
	revertButton.Parent = footerButtons

	local saveButton = Ui.button("Save", "Main", function()
		Session.save()
	end)
	saveButton.LayoutOrder = 2
	saveButton.Parent = footerButtons

	local messageToken = 0
	local messageShowing = false

	local function refreshFooter(): ()
		local unsaved = Session.hasUnsavedChanges()
		revertButton:SetAttribute("Enabled", unsaved)
		saveButton:SetAttribute("Enabled", unsaved)

		-- Don't overwrite a message that is still showing.
		if messageShowing then
			return
		end
		statusLabel.Text = if unsaved then "Unsaved changes" else "All changes saved"
		Theme.bind(statusLabel, "TextColor3", if unsaved then C.WarningText else C.DimmedText)
		if unsaved then
			showStatusIcon(Icons.Warning, C.WarningText)
		else
			showStatusIcon(nil)
		end
	end

	-- Shows a short message in the footer for a few seconds.
	flashMessage = function(text: string, isError: boolean?): ()
		messageToken += 1
		local token = messageToken
		messageShowing = true
		statusLabel.Text = text
		Theme.bind(statusLabel, "TextColor3", if isError then C.ErrorText else C.MainText)
		showStatusIcon(if isError then Icons.Warning else Icons.Info, if isError then C.ErrorText else C.MainText)

		task.delay(5, function()
			if token == messageToken then -- a newer message didn't replace this one
				messageShowing = false
				refreshFooter()
			end
		end)
	end

	Session.Changed:Connect(refreshFooter)
	refreshFooter()

	---------------------------------------------------------------------------
	-- Toolbar: add effect, preview, preview amount
	---------------------------------------------------------------------------

	-- "+ Add" opens a Studio-style menu with every kind of effect.
	local addMenu = plugin:CreatePluginMenu("VisualizedEffectsAddMenu", "Add effect")
	local kindByAction: { [PluginAction]: Effects.Kind } = {}
	for _, kind in Effects.Kinds do
		-- Menus treat "&" as a keyboard-shortcut marker, so "&&" shows a real "&".
		local label = string.gsub(kind.DisplayName, "&", "&&")
		local action = addMenu:AddNewAction(`VisualizedEffectsAdd_{kind.BaseName}`, label, kind.Icon)
		kindByAction[action] = kind
	end
	addMenu:AddSeparator()
	local makeWaterAction = addMenu:AddNewAction("VisualizedEffectsMakeWater", "Turn selected parts into Water", Icons.WaterDrop)
	-- For games that only make effects from scripts (nothing added here yet).
	local installAction = addMenu:AddNewAction("VisualizedEffectsInstall", "Install effects code (to use from scripts)", Icons.Server)

	local refreshBanner: () -> ()

	local function addEffect(kind: Effects.Kind): ()
		local existingDirector = if kind.Shape == "Director" then Effects.findDirector() else nil
		if existingDirector then
			Selection:Set({ existingDirector })
			showEffect(existingDirector)
			flashMessage("There's already a Weather Director (one per place): it's selected now.")
			return
		end

		local zone: BasePart? = nil
		local ok, message = pcall(Session.record, `Add {kind.DisplayName}`, function()
			zone = Effects.createZone(kind)
		end)
		if not ok then
			flashMessage(tostring(message), true)
			return
		end

		if zone then
			Selection:Set({ zone })
			showEffect(zone)
			refreshBanner()
			flashMessage(if kind.Shape == "Director"
				then `Added {zone.Name}: pick a Preset to change the weather everywhere.`
				elseif kind.Shape == "Emitter"
				then `Added {zone.Name}. Particles fly out of this invisible box: pick a Preset, then press Preview.`
				else `Added {zone.Name}. It's an invisible box: the effect only happens inside it.`)
		end
	end

	-- Turns the parts selected in Studio into water (keeps your build, adds the effect).
	local function makeSelectionWater(): ()
		local count = 0
		local ok, message = pcall(Session.record, "Turn parts into Water", function()
			count = Effects.makeWater(Selection:Get())
		end)
		if not ok then
			flashMessage(tostring(message), true)
		elseif count == 0 then
			flashMessage("Select some parts first (in Studio's Explorer or the 3D view).", true)
		else
			refreshBanner()
			-- Open the first new water in Properties, so you can set its texture right away.
			for _, instance in Selection:Get() do
				if instance:IsA("BasePart") and Effects.kindOf(instance) then
					showEffect(instance)
					break
				end
			end
			flashMessage(`{count} part{if count == 1 then "" else "s"} turned into water. Pick a WaterTexture to see it flow.`)
		end
	end

	local addButton = Ui.button("+ Add", "Flat", function()
		local chosen = addMenu:ShowAsync()
		if chosen == makeWaterAction then
			makeSelectionWater()
			return
		elseif chosen == installAction then
			if Runtime.status() == "UpToDate" then
				flashMessage("The effects code is already installed and up to date. Scripts can require ReplicatedStorage.VisualizedEffects.")
			else
				local ok, message = pcall(Session.record, "Install Visualized Effects runtime", Runtime.install)
				flashMessage(if ok
					then "Installed. Scripts can now use require(ReplicatedStorage.VisualizedEffects).create(...) (Ctrl+Z to undo)."
					else tostring(message), not ok)
				refreshBanner()
			end
			return
		end
		local kind = chosen and kindByAction[chosen]
		if kind then
			addEffect(kind)
		end
	end)
	addButton.LayoutOrder = 1
	addButton.Parent = toolbarFrame
	tooltip:attach(addButton, function()
		local lines = { "<b>Add an effect</b>", "Creates a zone on the ground in front of the camera:" }
		for _, kind in Effects.Kinds do
			table.insert(lines, `<b>{kind.DisplayName}</b>: {kind.Description}`)
		end
		return table.concat(lines, "\n")
	end)

	local previewButton = Ui.button("Preview", "Flat", function()
		if Preview.isRunning() then
			Preview.stop()
		else
			local ok, reason = Preview.start()
			if not ok then
				flashMessage(reason or "Preview couldn't start.", true)
			end
		end
	end, Icons.Visualize)
	previewButton.LayoutOrder = 2
	previewButton.Parent = toolbarFrame
	tooltip:attach(previewButton, function()
		return "<b>Preview</b>\nShows your effects live in Studio without pressing Play. Nothing it shows is saved into your place."
	end)

	-- Time-lapse: how fast the preview's weather runs.
	local speedButton = Ui.button("1×", "Flat", function()
		Preview.nextSpeed()
	end, Icons.Speed)
	speedButton.LayoutOrder = 3
	speedButton.Parent = toolbarFrame
	tooltip:attach(speedButton, function()
		return "<b>Preview speed</b>\nHow fast the preview's weather runs. 1× = real time (what players see), 10× and 60× = time-lapse, the pause icon = paused.\nWhile it snows, watch flakes land and stack. Set Intensity to 0 to watch it melt."
	end)

	local function refreshPreviewButtons(): ()
		local running = Preview.isRunning()
		Ui.setButton(previewButton, if running then "Stop" else "Preview", if running then Icons.StopVisualize else Icons.Visualize)
		local speed = Preview.getSpeed()
		Ui.setButton(speedButton, if speed == 0 then "" else `{speed}×`, if speed == 0 then Icons.Pause else Icons.Speed)
	end
	Preview.Changed:Connect(refreshPreviewButtons)
	refreshPreviewButtons()

	-- The amount slider: how much snow the preview shows (0 = bare ground, 1 = full).
	local sliderArea = Ui.new("TextButton", {
		Name = "AmountSlider",
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		LayoutOrder = 4,
		Size = UDim2.fromOffset(84, 24),
		Parent = toolbarFrame,
	})
	local track = Ui.new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 6, 0.5, 0),
		Size = UDim2.new(1, -12, 0, 4),
		BorderSizePixel = 0,
		Parent = sliderArea,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	Theme.bind(track, "BackgroundColor3", C.Border)
	local knob = Ui.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(12, 12),
		BorderSizePixel = 0,
		Parent = track,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	Theme.bind(knob, "BackgroundColor3", C.MainButton)

	local amountLabel = Ui.label({
		LayoutOrder = 5,
		Size = UDim2.fromOffset(34, 24),
		TextSize = 12,
		Parent = toolbarFrame,
	})
	Theme.bind(amountLabel, "TextColor3", C.DimmedText)

	local function showAmount(): ()
		local amount = Preview.getAmount()
		knob.Position = UDim2.fromScale(amount, 0.5)
		amountLabel.Text = string.format("%d%%", math.floor(amount * 100))
	end
	showAmount()
	Preview.AmountChanged:Connect(showAmount)

	local function setAmountFromMouse(): ()
		local mouseX = widget:GetRelativeMousePosition().X
		local alpha = math.clamp((mouseX - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		Preview.setAmount(math.round(alpha * 100) / 100)
		if not Preview.isRunning() then
			Preview.start() -- dragging the slider is a clear sign you want to see the snow
		end
	end

	-- While dragging, an invisible cover over the whole window follows the mouse,
	-- so the drag keeps working even when the cursor leaves the slider.
	sliderArea.MouseButton1Down:Connect(function()
		setAmountFromMouse()

		local cover = Ui.new("TextButton", {
			Text = "",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 300,
			Parent = layer,
		})
		cover.MouseMoved:Connect(setAmountFromMouse)
		cover.MouseButton1Up:Connect(function()
			cover:Destroy()
		end)
		cover.MouseLeave:Connect(function()
			cover:Destroy()
		end)
	end)

	local labButton = Ui.button("", "Flat", function()
		lab.Widget.Enabled = not lab.Widget.Enabled
	end, Icons.Lightning)
	labButton.LayoutOrder = 6
	labButton.Parent = toolbarFrame
	tooltip:attach(labButton, function()
		return "<b>Lightning Lab</b>\nOpens a little 3D window that shows only the lightning of the selected Rain & Storm Zone: how it grows, flickers and fades, how long it lasts and how many branches it has. Change a setting and watch the bolt change."
	end)

	-- UI sounds on/off (remembered between Studio sessions).
	local soundButton: TextButton
	soundButton = Ui.button("", "Flat", function()
		Sounds.setEnabled(not Sounds.isEnabled())
		plugin:SetSetting(SOUND_SETTING, Sounds.isEnabled())
		Ui.setButton(soundButton, nil, if Sounds.isEnabled() then Icons.Audio else Icons.SoundOff)
		Sounds.click()
	end, if Sounds.isEnabled() then Icons.Audio else Icons.SoundOff)
	-- It sits at the right end of the EXPLORER header (the toolbar is full on narrow windows).
	soundButton.AnchorPoint = Vector2.new(1, 0.5)
	soundButton.Position = UDim2.new(1, -2, 0.5, 0)
	soundButton.Size = UDim2.fromOffset(0, 20)
	soundButton.Parent = explorerHeader
	tooltip:attach(soundButton, function()
		return "<b>UI sounds</b>\nTurns the plugin's hover and click sounds on or off."
	end)

	local painterWidget: DockWidgetPluginGui? = nil -- (set once the Material Painter exists, below)

	-- The guide: a step-by-step tutorial with a practice map. Opens by itself the
	-- first time; this button (next to the sound button) starts it again.
	local tutorial = Tutorial.new(plugin, {
		EditorWidget = widget,
		Layer = layer,
		Targets = {
			Add = addButton,
			Preview = previewButton,
			Lab = labButton,
			Explorer = explorerArea,
			Properties = propertiesArea,
			Search = properties.SearchBox.Parent :: GuiObject,
			Tools = propertiesArea:FindFirstChild("Tools") :: GuiObject,
			Footer = footer,
			Banner = banner,
		},
		SearchBox = properties.SearchBox,
		LabWidget = lab.Widget,
		showEffect = function(effect: BasePart)
			showEffect(effect)
		end,
		isPainterOpen = function(): boolean
			return painterWidget ~= nil and painterWidget.Enabled
		end,
		flashMessage = function(text: string, isError: boolean?)
			flashMessage(text, isError)
		end,
	})
	local guideButton = Ui.button("", "Flat", function()
		tutorial:open()
	end, Icons.Info)
	guideButton.AnchorPoint = Vector2.new(1, 0.5)
	guideButton.Position = UDim2.new(1, -34, 0.5, 0)
	guideButton.Size = UDim2.fromOffset(0, 20)
	guideButton.Parent = explorerHeader
	tooltip:attach(guideButton, function()
		return "<b>Guide</b>\nStarts the step-by-step tutorial from the beginning: it builds a practice map and shows you every feature."
	end)
	tooltip:attach(sliderArea, function()
		return "<b>Preview amount</b>\nHow much snow the preview shows. 0% = bare ground, 100% = full.\nIt moves by itself while the preview plays, just like in-game. Drag it to jump ahead or back."
	end)

	---------------------------------------------------------------------------
	-- Runtime banner: install or update the game's copy of the runtime
	---------------------------------------------------------------------------

	local bannerButton = Ui.button("Install", "Main", function()
		local ok, message = pcall(Session.record, "Install Visualized Effects runtime", Runtime.install)
		if ok then
			flashMessage("Effects code installed in ReplicatedStorage.VisualizedEffects (Ctrl+Z to undo).")
		else
			flashMessage(tostring(message), true)
		end
		refreshBanner()
	end, Icons.Server)
	bannerButton.AnchorPoint = Vector2.new(1, 0.5)
	bannerButton.Position = UDim2.fromScale(1, 0.5)
	bannerButton.Parent = banner
	tooltip:attach(bannerButton, function()
		return "<b>Effects code</b>\nPlayers need the runtime (ReplicatedStorage.VisualizedEffects plus two small starter scripts) to see your effects in-game. This copies the plugin's version into your game and replaces an older copy. Ctrl+Z undoes it."
	end)

	refreshBanner = function(): ()
		local status = Runtime.status()
		local show = status == "Different" or status == "Damaged" or (status == "Missing" and #Effects.list() > 0)
		local damaged = status == "Damaged"
		Theme.bind(bannerText, "TextColor3", if damaged then C.ErrorText else C.WarningText)
		Theme.bind(bannerIcon, "ImageColor3", if damaged then C.ErrorText else C.WarningText)
		if status == "Missing" then
			bannerText.Text = "Effects won't show in-game yet: this game doesn't have the effects code."
			Ui.setButton(bannerButton, "Install")
		elseif damaged then
			bannerText.Text = "This game's effects code is damaged (files are missing), so effects may break in-game."
			Ui.setButton(bannerButton, "Repair")
		else
			bannerText.Text = "This game's effects code is a different version from the plugin's."
			Ui.setButton(bannerButton, "Update")
		end
		if banner.Visible ~= show then
			banner.Visible = show
			layout()
			if not show then
				tooltip:hide() -- its button just vanished from under the mouse
			end
		end
	end

	---------------------------------------------------------------------------
	-- Keeping everything up to date
	---------------------------------------------------------------------------

	-- Re-draws the explorer when effects are added, removed or renamed.
	local lastSignature = ""
	local function refreshIfEffectsChanged(): ()
		local names = {}
		for _, effect in Effects.list() do
			table.insert(names, effect.Name)
		end
		local signature = table.concat(names, "\0")

		if selectedEffect and not selectedEffect:IsDescendantOf(workspace) then
			showEffect(nil)
			lastSignature = signature
		elseif signature ~= lastSignature then
			lastSignature = signature
			showEffect(selectedEffect)
		end
	end

	for _, kind in Effects.Kinds do
		CollectionService:GetInstanceAddedSignal(kind.Tag):Connect(refreshIfEffectsChanged)
		CollectionService:GetInstanceRemovedSignal(kind.Tag):Connect(refreshIfEffectsChanged)
	end

	task.spawn(function()
		local sinceBanner = math.huge
		while widget.Parent do
			if widget.Enabled then
				refreshIfEffectsChanged()
				-- Comparing the game's copy reads ~200 KB of code, so not every second.
				sinceBanner += 1
				if sinceBanner >= 3 then
					sinceBanner = 0
					refreshBanner()
				end
			end
			task.wait(1)
		end
	end)

	openButton.Click:Connect(function()
		widget.Enabled = not widget.Enabled
	end)
	context.ButtonConnected = true

	local function onWindowToggled(): ()
		openButton:SetActive(widget.Enabled)
		if widget.Enabled then
			showEffect(selectedEffect)
			refreshBanner()
		else
			tooltip:hide()
			Preview.stop() -- don't keep spending performance on a preview nobody sees
		end
		refreshOutlines()
		refreshHandles()
	end
	widget:GetPropertyChangedSignal("Enabled"):Connect(onWindowToggled)
	onWindowToggled()

	-- The Material Painter: its own window, opened from Studio's toolbar.
	local materialsButton = context.Toolbar:CreateButton(
		"VisualizedEffectsMaterials",
		"Paint materials and textures onto parts with a click",
		"",
		"Materials"
	)
	materialsButton.ClickableWhenViewportHidden = true
	local painter = MaterialPainter.new(plugin, materialsButton)
	painterWidget = painter.Widget

	-- Building mode: shapes, selections and region tools, in its own window.
	local buildingButton = context.Toolbar:CreateButton(
		"VisualizedEffectsBuilding",
		"Build with shapes, selections and region tools (fill, walls, copy, stack...)",
		"",
		"Building"
	)
	buildingButton.ClickableWhenViewportHidden = true

	-- Help & FAQ: links (GitHub, bug reports), license, credits and common questions.
	local helpButton = context.Toolbar:CreateButton(
		"VisualizedEffectsHelp",
		"Help, FAQ and links (source code, bug reports)",
		"",
		"Help"
	)
	helpButton.ClickableWhenViewportHidden = true
	local help = HelpWindow.new(plugin, helpButton, context.Version)

	local building = BuildMode.new(plugin, buildingButton, function()
		help:open()
	end)

	-- First time using the plugin? Start the guide.
	tutorial:openIfFirstTime()

	plugin.Unloading:Connect(function()
		Preview.stop()
		outlineFolder:Destroy()
		addMenu:Destroy()
		lab:destroy()
		tutorial:destroy()
		painter:destroy()
		building:destroy()
		handles:Destroy()
		Sounds.destroy()
	end)
end

return App
