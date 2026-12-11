--!strict
--[[
	Tutorial
	========
	A step-by-step guide to the whole plugin, in its own window. It builds a
	small practice map (see PracticeMap), then walks you through adding and
	editing every effect, outlining the part of the editor each step is about.

	    ┌──────────────────────────────────┐
	    │ Step 3 of 16   ▓▓▓▓░░░░░░░░░░░░  │
	    │ Add a Snow Zone                  │
	    │ Click "+ Add", then Snow Zone... │
	    │ Done.                            │  (or what it's waiting for)
	    │ [Place it on the Snow pad]       │  step buttons
	    │ Skip tutorial      [Back] [Next] │
	    └──────────────────────────────────┘

	  • Opens by itself the first time the plugin is used.
	  • "Skip tutorial" closes it for good; the guide button (the "i" in the
	    editor's Explorer bar) starts it again from the beginning.
	  • Next always works: nothing forces you to do a step.
	  • "Place it for me" only ever moves effects made during the tutorial,
	    never ones that were already in your place.
]]

local RunService = game:GetService("RunService")
local Selection = game:GetService("Selection")

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Effects = require(script.Parent.Effects)
local Session = require(script.Parent.Session)
local Preview = require(script.Parent.Preview)
local Runtime = require(script.Parent.Runtime)
local PracticeMap = require(script.Parent.PracticeMap)

local C = Theme.Color

local DONE_SETTING = "VisualizedEffectsTutorialDone"
local CHECK_INTERVAL = 0.3

export type Targets = { [string]: GuiObject }

export type Context = {
	EditorWidget: DockWidgetPluginGui,
	Layer: Frame, -- the editor's top layer (highlights are drawn here)
	Targets: Targets, -- named parts of the editor: Add, Preview, Properties...
	SearchBox: TextBox,
	LabWidget: DockWidgetPluginGui,
	showEffect: (BasePart) -> (),
	flashMessage: (string, boolean?) -> (),
	isPainterOpen: () -> boolean,
}

type Action = { Text: string, Run: () -> () }

type Step = {
	Title: string,
	Body: string,
	Highlight: string?, -- a key of Targets
	Check: (() -> boolean)?, -- true once the step is done
	Waiting: string?, -- shown until Check is true
	Actions: { Action }?,
}

export type Tutorial = {
	Widget: DockWidgetPluginGui,
	open: (self: Tutorial) -> (),
	openIfFirstTime: (self: Tutorial) -> (),
	destroy: (self: Tutorial) -> (),
}

local Tutorial = {}

function Tutorial.new(plugin: Plugin, context: Context): Tutorial
	local widget = plugin:CreateDockWidgetPluginGui(
		"VisualizedEffectsGuide",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, true, 380, 470, 320, 340)
	)
	widget.Name = "VisualizedEffectsGuide"
	widget.Title = "Visualized Effects Guide"
	widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	---------------------------------------------------------------------------
	-- What the tutorial knows about your place
	---------------------------------------------------------------------------

	-- Effects that existed before the tutorial started: never moved by "Place it for me".
	local existing: { [BasePart]: boolean } = {}

	local function kindByTag(tag: string): Effects.Kind?
		for _, kind in Effects.Kinds do
			if kind.Tag == tag then
				return kind
			end
		end
		return nil
	end

	-- The newest effect of this kind made during the tutorial (nil if none).
	local function tutorialEffect(tag: string): BasePart?
		local found: BasePart? = nil
		for _, effect in Effects.list() do
			if effect:HasTag(tag) and not existing[effect] then
				found = effect
			end
		end
		return found
	end

	local function hasTutorialEffect(tag: string): () -> boolean
		return function()
			return tutorialEffect(tag) ~= nil
		end
	end

	-- "Place it for me": moves the tutorial's effect of this kind to its spot on the map.
	local function placeAction(tag: string, padName: string): Action
		return {
			Text = `Place it on the {padName}`,
			Run = function()
				local map = PracticeMap.find()
				local effect = tutorialEffect(tag)
				local kind = kindByTag(tag)
				if not map then
					context.flashMessage("Build the practice map first (step 2).", true)
					return
				elseif not effect then
					context.flashMessage(`Add a {if kind then kind.DisplayName else "zone"} first, with + Add.`, true)
					return
				end
				local spot, size = PracticeMap.spotFor(map, tag)
				if spot and size then
					Session.record(`Place {effect.Name}`, function()
						effect.Size = size
						effect.CFrame = spot
					end)
					Selection:Set({ effect })
					context.showEffect(effect)
				end
			end,
		}
	end

	-- Points Studio's camera at the practice map.
	local function lookAtMap(): ()
		local map = PracticeMap.find()
		local camera = workspace.CurrentCamera
		if map and camera then
			local pivot = map:GetPivot()
			camera.CFrame = CFrame.lookAt((pivot * CFrame.new(0, 60, -120)).Position, pivot.Position)
		end
	end

	---------------------------------------------------------------------------
	-- The steps
	---------------------------------------------------------------------------

	local steps: { Step } = {
		{
			Title = "Welcome to Visualized Effects",
			Body = "This guide shows you every part of the plugin in about ten minutes. You'll build a small practice map and add each effect to it: snow, leaves, rain and lightning, fog, water and a waterfall.\n\nYou can do each step yourself, or use the buttons the guide offers. Next always works, and Skip tutorial closes the guide. You can start it again any time with the guide button (the \"i\") in the editor's Explorer bar.",
		},
		{
			Title = "Build the practice map",
			Body = "Click <b>Build practice map</b>. A small island appears in front of your camera, with marked pads for Snow, Leaves, Rain and Fog, a tree, a hut, and a cliff with a pool for the water steps.\n\nIt's an ordinary model, so you can move it, keep it or delete it later. Ctrl+Z removes it too.",
			Check = function()
				return PracticeMap.find() ~= nil
			end,
			Waiting = "Waiting for the practice map.",
			Actions = {
				{
					Text = "Build practice map",
					Run = function()
						if PracticeMap.find() then
							lookAtMap()
							return
						end
						local camera = workspace.CurrentCamera
						local look = camera.CFrame.LookVector * Vector3.new(1, 0, 1)
						local flat = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
						local ahead = camera.CFrame.Position + flat * 140
						local hit = workspace:Raycast(ahead + Vector3.new(0, 200, 0), Vector3.new(0, -400, 0))
						local ground = if hit then hit.Position else Vector3.new(ahead.X, camera.CFrame.Position.Y - 10, ahead.Z)
						-- The map's front (-Z, where the pads are) faces the camera.
						local origin = CFrame.lookAlong(ground + Vector3.new(0, 0.5, 0), -flat)
						Session.record("Build practice map", function()
							PracticeMap.build(origin)
						end)
						lookAtMap()
					end,
				},
				{ Text = "Show me the map", Run = lookAtMap },
			},
		},
		{
			Title = "The editor window",
			Body = "This is the Visualized Effects editor. It works like Studio's own Explorer and Properties:\n\n<b>Explorer</b> lists every effect in your place. Click one to edit it. Hover one to show its delete button.\n<b>Properties</b> shows the settings of the selected effect.\n\nThe toolbar at the top adds effects and runs the live preview.",
			Highlight = "Explorer",
		},
		{
			Title = "Add a Snow Zone",
			Body = "Click <b>+ Add</b>, then <b>Snow Zone</b>. A zone is an invisible box: snow only falls inside it. Falling flakes land, and each one that sticks becomes a small block, so the snow builds up where it lands.\n\nThen move the zone onto the SNOW pad, or use the button below.",
			Highlight = "Add",
			Check = hasTutorialEffect(Effects.SNOW_TAG),
			Waiting = "Waiting for a new Snow Zone.",
			Actions = { placeAction(Effects.SNOW_TAG, "Snow pad") },
		},
		{
			Title = "Preview it live",
			Body = "Click <b>Preview</b> to see your effects move right here in Studio, without pressing Play. Nothing the preview creates is saved into your place.\n\nThe <b>slider</b> next to it jumps to how much snow has built up (0% to 100%). The <b>speed</b> button runs time faster (10x, 60x) or pauses it.",
			Highlight = "Preview",
			Check = function()
				return Preview.isRunning()
			end,
			Waiting = "Waiting for the preview to start.",
		},
		{
			Title = "Change its settings",
			Body = "With the Snow Zone selected, its settings appear in <b>Properties</b>, in groups you can fold. <b>Hover a setting's name</b> to read what it does, its range and its default.\n\nTry changing <b>Intensity</b> or <b>FlakeSize</b> and watch the preview. Names in bold are settings you've changed. Every change is one Ctrl+Z step.",
			Highlight = "Properties",
			Check = function()
				return Session.hasUnsavedChanges()
			end,
			Waiting = "Waiting for you to change a setting.",
		},
		{
			Title = "Find a setting fast",
			Body = "Type part of a name into the <b>search box</b>, like \"flake\", to show only the settings that match. Clear it to see everything again.",
			Highlight = "Search",
			Check = function()
				return context.SearchBox.Text ~= ""
			end,
			Waiting = "Waiting for you to type in the search box.",
		},
		{
			Title = "Save or go back",
			Body = "<b>Save</b> keeps your changes. <b>Revert</b> puts back the settings from your last save. Both can be undone with Ctrl+Z.\n\nSelect several effects of the same kind (Ctrl+click in Studio's Explorer) and any change you make applies to all of them at once.",
			Highlight = "Footer",
		},
		{
			Title = "Falling leaves",
			Body = "Add a <b>Leaves Zone</b> and put it on the LEAVES pad, around the tree. Leaves fall, spin, land and fade away.\n\nTheir colors come from <b>LeafColors</b>: click its color bar to open the gradient editor. Click the bar to add a color, drag the markers to move them.",
			Highlight = "Add",
			Check = hasTutorialEffect(Effects.LEAVES_TAG),
			Waiting = "Waiting for a new Leaves Zone.",
			Actions = { placeAction(Effects.LEAVES_TAG, "Leaves pad") },
		},
		{
			Title = "Rain and storms",
			Body = "Add a <b>Rain &amp; Storm Zone</b> and put it on the RAIN pad. Drops splash where they land (watch the hut's roof) and make ripples on water.\n\nLightning strikes about every <b>StrikeEvery</b> seconds. Every player sees the same bolt at the same moment, with a flash and optional thunder.",
			Highlight = "Add",
			Check = hasTutorialEffect(Effects.RAIN_TAG),
			Waiting = "Waiting for a new Rain & Storm Zone.",
			Actions = { placeAction(Effects.RAIN_TAG, "Rain pad") },
		},
		{
			Title = "The Lightning Lab",
			Body = "Click the <b>lightning button</b> in the toolbar to open the Lightning Lab: a small 3D view of just the bolt, how long it lasts and how many branches it has.\n\nWith the rain zone selected, change a setting in the Lightning group (like Jaggedness or BranchChance) and the same bolt redraws, so you can see exactly what it does.",
			Highlight = "Lab",
			Check = function()
				return context.LabWidget.Enabled
			end,
			Waiting = "Waiting for the Lightning Lab to open.",
		},
		{
			Title = "Fog",
			Body = "Add a <b>Fog Zone</b> and put it on the FOG pad. Soft, rounded puffs drift above the ground and fade in and out.\n\nIn-game, walking into a fog zone also fades the distance into fog on that player's screen (set by <b>CameraFog</b> and <b>FogEnd</b>).",
			Highlight = "Add",
			Check = hasTutorialEffect(Effects.FOG_TAG),
			Waiting = "Waiting for a new Fog Zone.",
			Actions = { placeAction(Effects.FOG_TAG, "Fog pad") },
		},
		{
			Title = "Flowing water",
			Body = "Water can be any part you build. Select the <b>pool</b> on the practice map, then choose <b>+ Add</b>, then <b>Turn selected parts into Water</b>.\n\nIts texture now flows. Turn the <b>FlowAngle</b> arrow to set which way (drag it, or scroll the mouse wheel over it) and set <b>FlowSpeed</b> for how fast. A part's own textures flow too, if it has any.",
			Highlight = "Add",
			Check = function()
				local map = PracticeMap.find()
				local pool = map and PracticeMap.pool(map)
				return pool ~= nil and pool:HasTag(Effects.WATER_TAG)
			end,
			Waiting = "Waiting for the pool to become water.",
			Actions = {
				{
					Text = "Select the pool for me",
					Run = function()
						local map = PracticeMap.find()
						local pool = map and PracticeMap.pool(map)
						if pool then
							Selection:Set({ pool })
						else
							context.flashMessage("Build the practice map first (step 2).", true)
						end
					end,
				},
			},
		},
		{
			Title = "A waterfall",
			Body = "Add a <b>Waterfall</b> and put it at the cliff's yellow EDGE marker. Water pours out of its front face and arcs down into the pool, where it splashes, sends up mist and spreads foam.\n\nTry <b>SplashStyle</b> (Blocks, Orbs or Droplets) and <b>SprayShape</b>.",
			Highlight = "Add",
			Check = hasTutorialEffect(Effects.WATERFALL_TAG),
			Waiting = "Waiting for a new Waterfall.",
			Actions = { placeAction(Effects.WATERFALL_TAG, "cliff edge") },
		},
		{
			Title = "Presets and key settings",
			Body = "Under the search box: <b>Presets</b> gives you ready-made looks (try one on your Snow Zone), <b>Copy</b> and <b>Paste</b> move settings between effects of the same kind, and <b>Key / All</b> switches between the few settings most people need and every setting.\n\nSearching always looks through all settings.",
			Highlight = "Tools",
		},
		{
			Title = "The Weather Director",
			Body = "Add a <b>Weather Director</b> (one per place). Pick a <b>Preset</b> like Thunderstorm or Misty Morning and every zone follows it: rain gets heavier, lightning starts, the sky darkens, and everything leans in the same wind.\n\nTurn on <b>Cycle</b> to move through a forecast by itself; every player sees the same weather at the same time. Effects react to each other too: rain thins fog out, lightning lights it up.",
			Highlight = "Add",
			Check = function()
				return Effects.findDirector() ~= nil
			end,
			Waiting = "Waiting for a Weather Director.",
		},
		{
			Title = "The Material Painter",
			Body = "Click <b>Materials</b> in Studio's Plugins tab to open the Material Painter: every material and MaterialService texture in a grid.\n\nPick one, then click parts in the 3D view to paint them. <b>Apply to</b> chooses the part, its whole model, or just one face. Alt+click picks up a part's material; right-click stops.",
			Check = function()
				return context.isPainterOpen()
			end,
			Waiting = "Waiting for the Material Painter to open.",
		},
		{
			Title = "In your game",
			Body = "Players need the effects code in your game to see any of this. The plugin installs it the first time you add an effect (ReplicatedStorage.VisualizedEffects plus two small starter scripts).\n\nIf a banner ever appears at the top of the editor, click its <b>Install</b>, <b>Update</b> or <b>Repair</b> button. Then press <b>Play</b> to see your effects in-game.",
			Highlight = "Banner",
			Check = function()
				return Runtime.status() == "UpToDate"
			end,
			Waiting = "The effects code in this game isn't up to date yet.",
		},
		{
			Title = "You're ready",
			Body = "That's everything. Keep the practice map to experiment, or remove it with the button below.\n\nYou can open this guide again any time with the guide button (the \"i\") in the editor's Explorer bar. Have fun building weather.",
			Actions = {
				{
					Text = "Remove practice map",
					Run = function()
						local map = PracticeMap.find()
						if map then
							Session.record("Remove practice map", function()
								map.Parent = nil
							end)
							context.flashMessage("Practice map removed. Ctrl+Z brings it back.")
						end
					end,
				},
			},
		},
	}

	---------------------------------------------------------------------------
	-- The window
	---------------------------------------------------------------------------

	local root = Ui.new("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = widget }, {
		Ui.new("UIPadding", {
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
		}),
	})
	Theme.bind(root, "BackgroundColor3", C.MainBackground)

	local stepLabel = Ui.label({ TextSize = 12, Size = UDim2.new(1, -150, 0, 16), Parent = root })
	Theme.bind(stepLabel, "TextColor3", C.DimmedText)

	local progressTrack = Ui.new("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 5),
		Size = UDim2.fromOffset(140, 6),
		BorderSizePixel = 0,
		Parent = root,
	}, { Ui.new("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	Theme.bind(progressTrack, "BackgroundColor3", C.InputFieldBackground)
	local progressFill = Ui.new("Frame", { Size = UDim2.fromScale(0, 1), BorderSizePixel = 0, Parent = progressTrack }, {
		Ui.new("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	Theme.bind(progressFill, "BackgroundColor3", C.MainButton)

	local title = Ui.label({
		FontFace = Theme.FontBold,
		TextSize = 18,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.new(1, 0, 0, 26),
		Parent = root,
	})

	-- The body scrolls if the window is short.
	local BOTTOM = 112 -- room for status, step buttons and navigation
	local bodyScroll = Ui.new("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 56),
		Size = UDim2.new(1, 0, 1, -(56 + BOTTOM)),
		ScrollBarThickness = 4,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = root,
	})
	Theme.bind(bodyScroll, "ScrollBarImageColor3", C.ScrollBar)
	local body = Ui.label({
		RichText = true,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.None,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextSize = 14,
		LineHeight = 1.15,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, -8, 0, 0),
		Parent = bodyScroll,
	})

	local status = Ui.label({
		TextSize = 13,
		Position = UDim2.new(0, 0, 1, -BOTTOM + 6),
		Size = UDim2.new(1, 0, 0, 18),
		Parent = root,
	})

	local actionRow = Ui.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 0, 1, -BOTTOM + 30),
		Size = UDim2.new(1, 0, 0, 28),
		Parent = root,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})

	local navRow = Ui.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 28),
		Parent = root,
	})
	Ui.line({ Size = UDim2.new(1, 0, 0, 1), Position = UDim2.new(0, 0, 0, -8), Parent = navRow })

	---------------------------------------------------------------------------
	-- Highlight: a glowing outline over part of the editor
	---------------------------------------------------------------------------

	local outline = Ui.new("Frame", {
		Name = "TutorialHighlight",
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 250,
		Parent = context.Layer,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
	})
	local outlineStroke = Ui.new("UIStroke", { Thickness = 2, Parent = outline })
	Theme.bind(outlineStroke, "Color", C.MainButton)

	---------------------------------------------------------------------------
	-- Showing a step
	---------------------------------------------------------------------------

	local current = 1
	local checkTimer = 0

	local backButton: TextButton
	local nextButton: TextButton

	local function refreshStatus(): ()
		local step = steps[current]
		if not step.Check then
			status.Text = ""
			return
		end
		local ok, done = pcall(step.Check :: () -> boolean)
		if ok and done then
			status.Text = "Done."
			Theme.bind(status, "TextColor3", C.MainButton)
		else
			status.Text = step.Waiting or ""
			Theme.bind(status, "TextColor3", C.DimmedText)
		end
	end

	local function show(index: number): ()
		current = math.clamp(index, 1, #steps)
		local step = steps[current]
		stepLabel.Text = `Step {current} of {#steps}`
		progressFill.Size = UDim2.fromScale(current / #steps, 1)
		title.Text = step.Title
		body.Text = step.Body
		bodyScroll.CanvasPosition = Vector2.zero

		for _, child in actionRow:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		for order, action in step.Actions or {} do
			local button = Ui.button(action.Text, "Normal", function()
				local ok, message = pcall(action.Run)
				if not ok then
					context.flashMessage(tostring(message), true)
				end
				refreshStatus()
			end)
			button.LayoutOrder = order
			button.Parent = actionRow
		end

		backButton:SetAttribute("Enabled", current > 1)
		Ui.setButton(nextButton, if current == #steps then "Finish" else "Next")
		refreshStatus()
	end

	local function finish(): ()
		plugin:SetSetting(DONE_SETTING, true)
		widget.Enabled = false
	end

	local skipButton = Ui.button("Skip tutorial", "Flat", finish)
	skipButton.AnchorPoint = Vector2.new(0, 0.5)
	skipButton.Position = UDim2.fromScale(0, 0.5)
	skipButton.Parent = navRow

	local navButtons = Ui.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(170, 28),
		Parent = navRow,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Right,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	backButton = Ui.button("Back", "Normal", function()
		show(current - 1)
	end)
	backButton.LayoutOrder = 1
	backButton.Parent = navButtons
	nextButton = Ui.button("Next", "Main", function()
		if current == #steps then
			finish()
		else
			show(current + 1)
		end
	end)
	nextButton.LayoutOrder = 2
	nextButton.Parent = navButtons

	-- Keeps the outline on its target, gently pulsing, and re-checks the step.
	local heartbeat = RunService.Heartbeat:Connect(function(deltaTime)
		if not widget.Enabled then
			outline.Visible = false
			return
		end
		local key = steps[current].Highlight
		local target = key and context.Targets[key]
		local showOutline = target ~= nil and target.Visible and target.AbsoluteSize.X > 0 and context.EditorWidget.Enabled
		outline.Visible = showOutline == true
		if target and showOutline then
			local offset = target.AbsolutePosition - context.Layer.AbsolutePosition
			outline.Position = UDim2.fromOffset(offset.X - 2, offset.Y - 2)
			outline.Size = UDim2.fromOffset(target.AbsoluteSize.X + 4, target.AbsoluteSize.Y + 4)
			outlineStroke.Transparency = 0.25 + 0.35 * (0.5 + 0.5 * math.sin(os.clock() * 5))
		end

		checkTimer += deltaTime
		if checkTimer >= CHECK_INTERVAL then
			checkTimer = 0
			refreshStatus()
		end
	end)

	widget:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not widget.Enabled then
			outline.Visible = false
		end
	end)

	local tutorial = {}
	tutorial.Widget = widget

	-- Starts the guide from the beginning.
	function tutorial.open(_self: any): ()
		table.clear(existing)
		for _, effect in Effects.list() do
			existing[effect] = true
		end
		context.EditorWidget.Enabled = true
		widget.Enabled = true
		show(1)
	end

	-- Opens the guide by itself the first time the plugin is used.
	function tutorial.openIfFirstTime(self: any): ()
		if plugin:GetSetting(DONE_SETTING) ~= true then
			self:open()
		end
	end

	function tutorial.destroy(_self: any): ()
		heartbeat:Disconnect()
		outline:Destroy()
	end

	show(1)
	return tutorial :: any
end

return Tutorial
