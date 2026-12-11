--!strict
--[[
	LightningLab
	============
	A small window with its own little 3D world that shows ONLY a lightning
	bolt, so you can design it without waiting for a storm:

	    ┌──────────────────────────────────┐
	    │  (3D: night sky, ground, a bolt  │  the camera slowly circles the bolt;
	    │   that grows, flashes, fades)    │  the sky brightens with each flash
	    ├──────────────────────────────────┤
	    │ ▓▓░░░░▒▒▒▒▒▒▒▒   0.63 s           │  timeline: grow | flicker | fade
	    │ Lasts 0.63 s · 7 branches · 96 pieces · 412 studs
	    │ [⚡ New bolt] [↻ Replay] [Auto] [Slow-mo]
	    └──────────────────────────────────┘

	It uses the very same Bolt code as the game, with the selected rain zone's
	settings, and updates the moment you change one.
]]

local RunService = game:GetService("RunService")

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Effects = require(script.Parent.Effects)
local Runtime = require(script.Parent.Runtime)
local Icons = require(script.Parent.Icons)

local C = Theme.Color

local NIGHT_SKY = Color3.fromRGB(14, 18, 34)
local GROUND_COLOR = Color3.fromRGB(40, 44, 52)
local AUTO_PAUSE = 1.2 -- seconds between bolts in Auto mode
local INFO_HEIGHT = 96
local ORBIT_SPEED = 0.15 -- radians per second

export type LightningLab = {
	Widget: DockWidgetPluginGui,
	setTarget: (self: LightningLab, zone: BasePart?) -> (),
	destroy: (self: LightningLab) -> (),
}

local LightningLab = {}

function LightningLab.new(plugin: Plugin): LightningLab
	-- The plugin's own Bolt code (never the place's).
	local Bolt = require((Runtime.bundled() :: any).Lightning.Bolt) :: any
	local SettingsModule = Effects.getSettings()

	local widget = plugin:CreateDockWidgetPluginGui(
		"VisualizedEffectsLightningLab",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 420, 440, 300, 300)
	)
	widget.Name = "VisualizedEffectsLightningLab"
	widget.Title = "Lightning Lab"
	widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local root = Ui.new("Frame", { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, Parent = widget })
	Theme.bind(root, "BackgroundColor3", C.MainBackground)

	---------------------------------------------------------------------------
	-- The 3D view
	---------------------------------------------------------------------------

	local viewport = Ui.new("ViewportFrame", {
		Name = "View",
		Size = UDim2.new(1, 0, 1, -INFO_HEIGHT),
		BackgroundColor3 = NIGHT_SKY,
		BorderSizePixel = 0,
		Ambient = Color3.fromRGB(90, 95, 120),
		LightColor = Color3.fromRGB(160, 170, 210),
		LightDirection = Vector3.new(-0.4, -1, -0.3),
		Parent = root,
	}) :: ViewportFrame

	local camera = Instance.new("Camera")
	camera.FieldOfView = 50
	camera.Parent = viewport
	viewport.CurrentCamera = camera

	local ground = Instance.new("Part")
	ground.Anchored = true
	ground.Color = GROUND_COLOR
	ground.Material = Enum.Material.SmoothPlastic
	ground.TopSurface = Enum.SurfaceType.Studs
	ground.Parent = viewport

	local boltFolder = Instance.new("Folder")
	boltFolder.Name = "Bolt"
	boltFolder.Parent = viewport
	local renderer = Bolt.newRenderer(boltFolder)

	local title = Ui.label({
		Text = "",
		TextSize = 12,
		Position = UDim2.fromOffset(8, 4),
		Size = UDim2.new(1, -16, 0, 18),
		Parent = viewport,
	})
	title.TextColor3 = Color3.fromRGB(200, 205, 225)

	---------------------------------------------------------------------------
	-- Info: timeline, numbers, buttons
	---------------------------------------------------------------------------

	local info = Ui.new("Frame", {
		Name = "Info",
		Position = UDim2.new(0, 0, 1, -INFO_HEIGHT),
		Size = UDim2.new(1, 0, 0, INFO_HEIGHT),
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Ui.new("UIPadding", {
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
			PaddingTop = UDim.new(0, 8),
		}),
	})
	Theme.bind(info, "BackgroundColor3", C.Titlebar)

	-- Timeline: three coloured phases and a playhead.
	local timeline = Ui.new("Frame", {
		Name = "Timeline",
		Size = UDim2.new(1, -70, 0, 10),
		BorderSizePixel = 0,
		Parent = info,
	}, {
		Ui.new("UICorner", { CornerRadius = UDim.new(0, 3) }),
	})
	Theme.bind(timeline, "BackgroundColor3", C.InputFieldBackground)

	local function phase(color: Color3): Frame
		return Ui.new("Frame", {
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(0, 1),
			Parent = timeline,
		}) :: Frame
	end
	local growBar = phase(Color3.fromRGB(110, 120, 170))
	local flickerBar = phase(Color3.fromRGB(235, 240, 255))
	local fadeBar = phase(Color3.fromRGB(150, 160, 210))
	local playhead = Ui.new("Frame", {
		BackgroundColor3 = Color3.fromRGB(255, 200, 60),
		BorderSizePixel = 0,
		Size = UDim2.new(0, 2, 1, 4),
		Position = UDim2.new(0, 0, 0, -2),
		ZIndex = 2,
		Parent = timeline,
	})

	local durationLabel = Ui.label({
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, -3),
		Size = UDim2.fromOffset(64, 16),
		Parent = info,
	})

	local phaseLabel = Ui.label({
		TextSize = 11,
		Position = UDim2.fromOffset(0, 14),
		Size = UDim2.new(1, 0, 0, 14),
		Parent = info,
	})
	Theme.bind(phaseLabel, "TextColor3", C.DimmedText)

	local statsLabel = Ui.label({
		TextSize = 12,
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 0, 16),
		Parent = info,
	})

	local buttons = Ui.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, 0, 0, 26),
		Parent = info,
	}, {
		Ui.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})

	---------------------------------------------------------------------------
	-- State
	---------------------------------------------------------------------------

	local target: BasePart? = nil
	local targetConnection: RBXScriptConnection? = nil
	local settings: { [string]: any } = {}
	local seed = 1
	local timing: any = nil
	local time = 0
	local waiting = 0 -- Auto mode: seconds left before the next bolt
	local auto = true
	local slowMotion = false
	local orbit = 0
	local height = 180

	local function readSettings(): ()
		local list = SettingsModule.Rain
		if target and target.Parent then
			settings = SettingsModule.read(target, list)
		else
			settings = {}
			for _, setting in list do
				settings[setting.Name] = setting.Default
			end
		end
	end

	-- Builds the bolt for the current seed and settings (same seed = same bolt,
	-- so changing a setting shows how THAT bolt changes).
	local function rebuild(restart: boolean): ()
		readSettings()
		height = settings.BoltHeight
		local lean = Random.new(seed):NextNumber(-0.12, 0.12)
		local from = Vector3.new(lean * height, height, lean * 0.5 * height)
		local shape = Bolt.generate(settings, seed, from, Vector3.zero)
		timing = Bolt.timing(settings)
		renderer:draw(shape, timing, { Color = settings.BoltColor, Material = settings.BoltMaterial })

		ground.Size = Vector3.new(height * 0.9, 1, height * 0.9)
		ground.CFrame = CFrame.new(0, -0.5, 0)

		local total = math.max(timing.Total, 1e-3)
		growBar.Size = UDim2.fromScale(timing.Grow / total, 1)
		flickerBar.Position = UDim2.fromScale(timing.Grow / total, 0)
		flickerBar.Size = UDim2.fromScale(timing.Restrikes * timing.Gap / total, 1)
		fadeBar.Position = UDim2.fromScale((timing.Grow + timing.Restrikes * timing.Gap) / total, 0)
		fadeBar.Size = UDim2.fromScale(timing.Fade / total, 1)

		durationLabel.Text = string.format("%.2f s", timing.Total)
		phaseLabel.Text = string.format(
			"grow %.2f s  ·  %d flicker%s %.2f s  ·  fade %.2f s",
			timing.Grow,
			timing.Restrikes,
			if timing.Restrikes == 1 then "" else "s",
			timing.Restrikes * timing.Gap,
			timing.Fade
		)
		statsLabel.Text = string.format(
			"Lasts %.2f s  ·  %d branch%s  ·  %d pieces  ·  %d studs of bolt",
			timing.Total,
			shape.Branches,
			if shape.Branches == 1 then "" else "es",
			#shape.Segments,
			math.floor(shape.Length + 0.5)
		)
		title.Text = if target then target.Name else "Default storm (select a Rain & Storm Zone to edit its lightning)"

		if restart then
			time = 0
			waiting = 0
		end
	end

	local function newBolt(): ()
		seed = Random.new():NextInteger(1, 2 ^ 30)
		rebuild(true)
	end

	local function addButton(text: string, order: number, onClick: () -> (), icon: string?): TextButton
		local button = Ui.button(text, "Normal", onClick, icon)
		button.LayoutOrder = order
		button.Parent = buttons
		return button
	end

	addButton("New bolt", 1, newBolt, Icons.Lightning)
	addButton("Replay", 2, function()
		rebuild(true)
	end, Icons.Restart)
	local autoButton: TextButton
	autoButton = addButton("Auto: on", 3, function()
		auto = not auto
		autoButton.Text = if auto then "Auto: on" else "Auto: off"
	end)
	local slowButton: TextButton
	slowButton = addButton("Slow-mo: off", 4, function()
		slowMotion = not slowMotion
		slowButton.Text = if slowMotion then "Slow-mo: on" else "Slow-mo: off"
	end)

	---------------------------------------------------------------------------
	-- Every frame (only while the window is open)
	---------------------------------------------------------------------------

	local heartbeat = RunService.Heartbeat:Connect(function(deltaTime)
		if not widget.Enabled or not timing then
			return
		end
		local step = deltaTime * (if slowMotion then 0.2 else 1)

		-- The camera slowly circles the bolt.
		orbit += deltaTime * ORBIT_SPEED
		local distance = height * 1.25
		local focus = Vector3.new(0, height * 0.45, 0)
		camera.CFrame = CFrame.lookAt(
			focus + Vector3.new(math.sin(orbit) * distance, height * 0.1, math.cos(orbit) * distance),
			focus
		)

		if time <= timing.Total then
			time += step
			renderer:update(time)
		elseif auto then
			waiting += deltaTime
			if waiting >= AUTO_PAUSE then
				newBolt()
			end
		end

		-- The sky brightens with the flash.
		local brightness = Bolt.brightnessAt(timing, time) * settings.SkyFlash
		viewport.BackgroundColor3 = NIGHT_SKY:Lerp(settings.FlashColor, math.clamp(brightness * 0.6, 0, 1))
		viewport.Ambient = Color3.fromRGB(90, 95, 120):Lerp(Color3.new(1, 1, 1), math.clamp(brightness * 0.5, 0, 1))
		playhead.Position = UDim2.new(math.clamp(time / math.max(timing.Total, 1e-3), 0, 1), -1, 0, -2)
	end)

	local lab = {}
	lab.Widget = widget

	-- Shows this rain zone's lightning (nil = the default settings).
	function lab.setTarget(_self: any, zone: BasePart?): ()
		if zone == target then
			return
		end
		if targetConnection then
			targetConnection:Disconnect()
			targetConnection = nil
		end
		target = zone
		if zone then
			targetConnection = zone.AttributeChanged:Connect(function()
				rebuild(true) -- same bolt, new settings: see exactly what the change does
			end)
		end
		rebuild(true)
	end

	function lab.destroy(_self: any): ()
		heartbeat:Disconnect()
		if targetConnection then
			targetConnection:Disconnect()
		end
		renderer:destroy()
	end

	rebuild(true)
	return lab :: any
end

return LightningLab
