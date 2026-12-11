--!strict
--[[
	HelpWindow
	==========
	The Help & FAQ window: what the plugin is, where its source code lives,
	how to report a bug, the license and credits, and answers to common
	questions (click a question to open it).

	Plugins can't open a web browser, so links are shown in boxes: click a
	box, then Ctrl+C to copy the link.
]]

local Theme = require(script.Parent.Theme)
local Ui = require(script.Parent.Ui)
local Sounds = require(script.Parent.Sounds)
local About = require(script.Parent.About)

local C = Theme.Color

export type HelpWindow = {
	Widget: DockWidgetPluginGui,
	open: (self: HelpWindow) -> (),
	destroy: (self: HelpWindow) -> (),
}

type Question = { string } -- { question, answer }
type Section = { Title: string, Questions: { Question } }

local FAQ: { Section } = {
	{
		Title = "About",
		Questions = {
			{ "What is Visualized Effects?",
				"A free Studio plugin with three tools:\n• Effects: snow, rain and storms (with lightning), fog, falling leaves, water, particles and a weather director, edited in an Explorer and Properties window.\n• Materials: paint materials and textures onto parts with a click.\n• Building: 58 shapes, region tools (fill, walls, replace, stack, copy and paste...), gradients and a command bar." },
			{ "Is it really free? Can I use it in games that make money?",
				"Yes. It's free and open source under the MIT license: use it in any game, paid or not, change it, share it. Credit is appreciated but not required." },
			{ "Where is the source code? How do I report a bug or ask for a feature?",
				"On GitHub (link at the top of this window). Report bugs and ideas in the Issues tab there. Saying what you clicked, what you expected and what happened (plus any red text from the Output window) helps a lot." },
		},
	},
	{
		Title = "Effects",
		Questions = {
			{ "Why can't players see my effects in-game?",
				"Games need the effects code to show them. When it's missing, the Effects window shows a banner with an Install button: it copies ReplicatedStorage.VisualizedEffects and two small starter scripts into your game. If the banner says Update or Repair, click it too (Ctrl+Z undoes it)." },
			{ "Does Preview change my game?",
				"No. Preview only draws the effects in Studio so you can see them without pressing Play. Nothing it shows is saved into your place." },
			{ "How do I learn the Effects window?",
				"Click the guide button (the info icon in the EXPLORER header). It builds a small practice map and walks you through every feature." },
		},
	},
	{
		Title = "Building",
		Questions = {
			{ "How do I build a shape?",
				"Pick a shape in the Building window's Explorer. With the Brush tool on (it is when the window opens), click in the 3D view to place it. Drag it to move it, drag the balls to resize a side, drag the arrows to slide it, press R to turn it. Hover it (it outlines white) and click it to lock it in." },
			{ "How do I undo a build?",
				"Ctrl+Z (or Undo in the Building window). Every build, fill, move or paste is one undo step." },
			{ "My clicks stopped selecting parts in Studio.",
				"A Building or Materials tool has the mouse. Click the highlighted tool button again (Select, Brush or Paste), or pick Studio's own Select tool on the Home tab, to get normal clicking back." },
			{ "My build has too many parts, or Studio slows down.",
				"Use a bigger Block Size, try the Smooth style (real balls, cylinders and wedges), and keep Separate Blocks off. Sphere and Noise gradients cut shapes into more bands, so they add parts. One build is limited to 25,000 parts." },
			{ "Why do terrain builds look blocky?",
				"Roblox terrain is made of 4-stud voxels, so terrain shapes are always at least that coarse. Build with parts for finer detail." },
			{ "Is there a list of commands?",
				"Type /help in the command bar at the top of the Building window. Every shape is a command too: /sphere granite 24, /hcyl glass 8 12 (hollow), /set brick, /stack 3 up, /gradient #ff8800 #6a2cff." },
			{ "Does it work in Team Create?",
				"Yes. Builds are ordinary parts (or terrain), and your Ctrl+Z only undoes your own steps." },
		},
	},
	{
		Title = "Troubleshooting",
		Questions = {
			{ "It says \"Visualized Effects can't run\".",
				"Some of the plugin's files are missing, damaged or from a different version. Reinstall it from the Creator Store. If you changed the source code yourself, rebuild it with build.ps1 (see the GitHub README): the plugin checks its own files and the build updates that check." },
			{ "Something else went wrong.",
				"Open View > Output in Studio, copy any red text that mentions Visualized Effects, and post it in an Issue on GitHub with what you were doing." },
		},
	},
}

local HelpWindow = {}

function HelpWindow.new(plugin: Plugin, toolbarButton: PluginToolbarButton?, version: string): HelpWindow
	local widget = plugin:CreateDockWidgetPluginGui(
		"VisualizedEffectsHelp",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 400, 600, 300, 320)
	)
	widget.Name = "VisualizedEffectsHelp"
	widget.Title = "Visualized Effects - Help & FAQ"
	widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local scroll = Ui.new("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = widget,
	}, {
		Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 0) }),
	})
	Theme.bind(scroll, "BackgroundColor3", C.MainBackground)
	Theme.bind(scroll, "ScrollBarImageColor3", C.ScrollBar)

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	local function block(height: number?): Frame
		return Ui.new("Frame", {
			BackgroundTransparency = 1,
			AutomaticSize = if height then Enum.AutomaticSize.None else Enum.AutomaticSize.Y,
			Size = UDim2.new(1, 0, 0, height or 0),
			LayoutOrder = nextOrder(),
			Parent = scroll,
		}, {
			Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }),
		})
	end

	local function text(parent: Instance, value: string, size: number?, bold: boolean?, dim: boolean?): TextLabel
		local label = Ui.label({
			Text = value,
			TextSize = size or 13,
			TextWrapped = true,
			TextTruncate = Enum.TextTruncate.None,
			RichText = true,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, 0, 0, 0),
			Parent = parent,
		})
		if bold then
			label.FontFace = Theme.FontBold
		end
		if dim then
			Theme.bind(label, "TextColor3", C.DimmedText)
		end
		return label
	end

	local function header(title: string)
		local bar = Ui.header(title)
		bar.LayoutOrder = nextOrder()
		bar.Parent = scroll
	end

	-- Title.
	local top = block()
	Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2), Parent = top })
	text(top, About.Name, 20, true).LayoutOrder = 1
	text(top, `Version {version}  ·  free and open source ({About.License} license)`, 12, false, true).LayoutOrder = 2
	text(top, About.Tagline, 13).LayoutOrder = 3

	-- Links: a box you can click and copy from (plugins can't open a browser).
	header("LINKS")
	local links = block()
	Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), Parent = links })
	local function linkRow(name: string, url: string, hint: string, rowOrder: number)
		local row = Ui.new("Frame", { BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.Y, Size = UDim2.new(1, 0, 0, 0), LayoutOrder = rowOrder, Parent = links }, {
			Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }),
		})
		text(row, name, 13, true).LayoutOrder = 1
		local published = url ~= ""
		local box = Ui.new("TextBox", {
			Text = if published then url else "Not published yet",
			TextEditable = false,
			ClearTextOnFocus = false,
			FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json"),
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, 24),
			LayoutOrder = 2,
			Parent = row,
		}, {
			Ui.new("UICorner", { CornerRadius = UDim.new(0, 4) }),
			Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
		}) :: TextBox
		Theme.bind(box, "BackgroundColor3", C.InputFieldBackground)
		Theme.bind(box, "TextColor3", if published then C.LinkText else C.DimmedText)
		-- Clicking selects the whole link, ready for Ctrl+C.
		box.Focused:Connect(function()
			task.defer(function()
				box.SelectionStart = 1
				box.CursorPosition = #box.Text + 1
			end)
		end)
		text(row, hint, 11, false, true).LayoutOrder = 3
	end
	local issues = if About.GitHub ~= "" then About.GitHub .. "/issues" else ""
	linkRow("Source code (GitHub)", About.GitHub, "Click the box, then Ctrl+C to copy the link.", 1)
	linkRow("Report a bug / suggest a feature", issues, "Opens the GitHub Issues page for this project.", 2)
	linkRow("Creator Store page", About.CreatorStore, "Share this so others can install the plugin.", 3)

	-- FAQ: click a question to open its answer.
	for _, section in FAQ do
		header(string.upper(section.Title))
		for _, question in section.Questions do
			local item = Ui.new("Frame", {
				BackgroundTransparency = 1,
				AutomaticSize = Enum.AutomaticSize.Y,
				Size = UDim2.new(1, 0, 0, 0),
				LayoutOrder = nextOrder(),
				Parent = scroll,
			}, {
				Ui.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }),
			})
			local button = Ui.new("TextButton", {
				Text = "",
				AutoButtonColor = false,
				AutomaticSize = Enum.AutomaticSize.Y,
				Size = UDim2.new(1, 0, 0, 26),
				BorderSizePixel = 0,
				LayoutOrder = 1,
				Parent = item,
			}, {
				Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 24), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 5), PaddingBottom = UDim.new(0, 5) }),
			}) :: TextButton
			Theme.bind(button, "BackgroundColor3", C.MainBackground)
			local arrow = Ui.label({ Text = "▶", TextSize = 8, TextXAlignment = Enum.TextXAlignment.Center, Size = UDim2.fromOffset(12, 16), Position = UDim2.fromOffset(-18, 0), Parent = button })
			Theme.bind(arrow, "TextColor3", C.DimmedText)
			text(button, question[1], 13, true)
			local answerBox = Ui.new("Frame", {
				BackgroundTransparency = 1,
				AutomaticSize = Enum.AutomaticSize.Y,
				Size = UDim2.new(1, 0, 0, 0),
				Visible = false,
				LayoutOrder = 2,
				Parent = item,
			}, {
				Ui.new("UIPadding", { PaddingLeft = UDim.new(0, 24), PaddingRight = UDim.new(0, 10), PaddingBottom = UDim.new(0, 8) }),
			})
			text(answerBox, question[2], 13, false, true)
			Ui.line({ Size = UDim2.new(1, 0, 0, 1), BackgroundTransparency = 0.6, LayoutOrder = 3, Parent = item })

			button.MouseEnter:Connect(function()
				Theme.bind(button, "BackgroundColor3", C.Item, Theme.Modifier.Hover)
				Sounds.hover()
			end)
			button.MouseLeave:Connect(function()
				Theme.bind(button, "BackgroundColor3", C.MainBackground)
			end)
			button.Activated:Connect(function()
				Sounds.click()
				answerBox.Visible = not answerBox.Visible
				arrow.Text = if answerBox.Visible then "▼" else "▶"
			end)
		end
	end

	-- Credits.
	header("CREDITS")
	local credits = block()
	text(credits, (if About.Author ~= "" then `Made by {About.Author}.\n` else "")
		.. "Particle engine: Prisma by spectralwiz (MIT license).\n"
		.. "Thanks to everyone who reports bugs and suggests features on GitHub.", 12, false, true)
	block(10)

	if toolbarButton then
		toolbarButton.Click:Connect(function()
			widget.Enabled = not widget.Enabled
		end)
		widget:GetPropertyChangedSignal("Enabled"):Connect(function()
			toolbarButton:SetActive(widget.Enabled)
		end)
	end

	local self = {}
	self.Widget = widget
	function self.open(_self: any): ()
		widget.Enabled = true
	end
	function self.destroy(_self: any): () end
	return self :: any
end

return HelpWindow
