--!strict
--[[
	Settings
	========
	Every setting an effect can have, written down in ONE place.

	• The runtime reads this list to fill in default values.
	• The plugin reads this list to build its Properties panel and the
	  little tooltip that appears when you hover a setting's name.

	Settings are saved as attributes on the effect's part. If an attribute is
	missing or has the wrong type, the Default below is used instead, and
	numbers are always kept between Min and Max. (So a broken or hacked
	attribute can never push an effect past its limits.)
]]

export type Setting = {
	Name: string,
	Category: string,
	Default: any,
	Min: number?,
	Max: number?,
	Description: string,
	-- "Texture" = the value is the name of a MaterialVariant in MaterialService
	-- (the plugin shows a list of them to pick from).
	-- "Angle" = a direction in degrees (the plugin shows an arrow you can turn).
	Choices: ("Texture" | "Angle")?,
	-- A fixed list of text choices (the plugin shows a dropdown).
	Options: { string }?,
	-- Shown before you click "Advanced" in the plugin (the few settings most people need).
	Simple: boolean?,
	-- Saved and read like any setting, but not shown in the plugin's Properties panel
	-- (the plugin fills these in itself).
	Hidden: boolean?,
}

export type Values = { [string]: any }

local TEXTURE_SIDES = { "Top", "Top & Bottom", "All Sides" }

local Settings = {}

-- Games can't read a texture's picture from MaterialService (only plugins can), so
-- when you pick a texture the plugin also saves its picture and tile size. These
-- are those two hidden settings, for the texture setting called `name`.
local function textureDetails(name: string, category: string): (Setting, Setting)
	return {
		Name = name .. "Image", Category = category, Default = "", Hidden = true,
		Description = "The picture of " .. name .. ", saved by the plugin.",
	}, {
		Name = name .. "Tile", Category = category, Default = 0, Min = 0, Max = 1024, Hidden = true,
		Description = "The tile size of " .. name .. ", saved by the plugin.",
	}
end

local flakeImage, flakeTile = textureDetails("FlakeTexture", "Flakes")
local snowImage, snowTile = textureDetails("SnowTexture", "Build-up")
local leafImage, leafTile = textureDetails("LeafTexture", "Leaves")
local waterImage, waterTile = textureDetails("WaterTexture", "Surface")
local fallImage, fallTile = textureDetails("FallTexture", "Water")

local WATER_SIDES = { "Top", "Top & Sides", "All Sides" }

---------------------------------------------------------------------------
-- Snow zone (a box part tagged "VisualizedSnowZone")
---------------------------------------------------------------------------

Settings.Snow = {
	-- Weather ----------------------------------------------------------------
	{
		Name = "Intensity", Category = "Weather", Default = 100, Min = 0, Max = 100,
		Description = "How hard it is snowing, from 0% (stopped) to 100% (blizzard). At 0% the snow on the ground slowly melts.",
	},
	{
		Name = "Snowfall", Category = "Weather", Default = 25, Min = 0, Max = 2000,
		Description = "How many flakes land per second on every 100 x 100 stud area, at 100% intensity. More flakes = thicker snowfall and faster pile-up.",
	},
	{
		Name = "MeltTime", Category = "Weather", Default = 3600, Min = 1, Max = 172800,
		Description = "Seconds for a full snow pile to melt away once it stops snowing. 172800 = two real days.",
	},
	{
		Name = "StartAmount", Category = "Weather", Default = 0, Min = 0, Max = 1,
		Description = "How much snow is already on the ground when the server starts. 0 = bare ground, 1 = full.",
	},

	-- Falling flakes ----------------------------------------------------------
	{
		Name = "FlakeSize", Category = "Flakes", Default = Vector3.new(1, 0.5, 1), Min = 0.05, Max = 20,
		Description = "Size of each falling flake in studs. The default is a classic 1 x 0.5 x 1 plate.",
	},
	{
		Name = "FlakeColor", Category = "Flakes", Default = Color3.fromRGB(245, 248, 255),
		Description = "Color of the falling flakes.",
	},
	{
		Name = "FlakeMaterial", Category = "Flakes", Default = Enum.Material.SmoothPlastic,
		Description = "Material of the falling flakes.",
	},
	{
		Name = "FlakeTexture", Category = "Flakes", Default = "", Choices = "Texture",
		Description = "A texture (MaterialVariant) from MaterialService to put on the flakes, like a classic stud texture. None = plain.",
	},
	flakeImage,
	flakeTile,
	{
		Name = "FlakeTextureSides", Category = "Flakes", Default = "Top & Bottom", Options = TEXTURE_SIDES,
		Description = "Which sides of a flake get the texture. All Sides also keeps the texture's bumps.",
	},
	{
		Name = "FlakeTransparency", Category = "Flakes", Default = 0, Min = 0, Max = 1,
		Description = "How see-through the flakes are. 0 = solid, 1 = invisible.",
	},
	{
		Name = "FlakeReflectance", Category = "Flakes", Default = 0, Min = 0, Max = 1,
		Description = "How shiny the flakes are. 0 = matte, 1 = mirror.",
	},
	{
		Name = "FlakeFallSpeed", Category = "Flakes", Default = 10, Min = 0.5, Max = 200,
		Description = "How fast flakes fall, in studs per second.",
	},
	{
		Name = "FlakeSpin", Category = "Flakes", Default = 90, Min = 0, Max = 1440,
		Description = "The fastest a flake can tumble, in degrees per second. Each flake picks a random spin up to this.",
	},
	{
		Name = "FlakeSpawnRadius", Category = "Flakes", Default = 60, Min = 5, Max = 500,
		Description = "Flakes only spawn within this many studs of the camera, so a huge zone costs the same as a small one.",
	},
	{
		Name = "FlakeSpawnHeight", Category = "Flakes", Default = 50, Min = 5, Max = 500,
		Description = "How far above the camera flakes appear (never higher than the top of the zone).",
	},

	-- Build-up ----------------------------------------------------------------
	{
		Name = "CellSize", Category = "Build-up", Default = 1, Min = 0.5, Max = 16,
		Description = "Width of one square of the snow grid, in studs. Smaller looks finer but costs more.",
	},
	{
		Name = "LayerHeight", Category = "Build-up", Default = 0.5, Min = 0.1, Max = 4,
		Description = "How thick each snow block is, in studs.",
	},
	{
		Name = "MaxHeight", Category = "Build-up", Default = 1, Min = 0.1, Max = 8,
		Description = "The tallest the snow can stack, in studs. Rounded down to whole blocks (1 stud = 2 blocks of 0.5). At most 16 blocks.",
	},
	{
		Name = "StickChance", Category = "Build-up", Default = 0.7, Min = 0, Max = 1,
		Description = "Chance that a landing flake turns into a snow block where it lands. 1 = every flake sticks, 0.5 = half of them melt on impact.",
	},
	{
		Name = "Clumping", Category = "Build-up", Default = 0.7, Min = 0, Max = 1,
		Description = "How much new blocks gather into small patches. 0 = blocks land anywhere at random (most parts). Higher = natural patches that merge into far fewer parts (faster on phones).",
	},
	{
		Name = "SlideAngle", Category = "Build-up", Default = 45, Min = 0, Max = 90,
		Description = "Surfaces steeper than this many degrees don't hold snow, it slides off. 0 = only flat ground.",
	},
	{
		Name = "Unevenness", Category = "Build-up", Default = 0.5, Min = 0, Max = 1,
		Description = "0 = snow builds evenly everywhere. 1 = big drifts that fill faster and hollows that fill slower.",
	},
	{
		Name = "SnowColor", Category = "Build-up", Default = Color3.fromRGB(240, 244, 252),
		Description = "Color of the snow on the ground.",
	},
	{
		Name = "SnowMaterial", Category = "Build-up", Default = Enum.Material.SmoothPlastic,
		Description = "Material of the snow on the ground.",
	},
	{
		Name = "SnowTexture", Category = "Build-up", Default = "", Choices = "Texture",
		Description = "A texture (MaterialVariant) from MaterialService to put on the ground snow. None = plain.",
	},
	snowImage,
	snowTile,
	{
		Name = "SnowTextureSides", Category = "Build-up", Default = "Top", Options = TEXTURE_SIDES,
		Description = "Which sides of the ground snow get the texture. Top = only the surface you walk on.",
	},
	{
		Name = "SnowTransparency", Category = "Build-up", Default = 0, Min = 0, Max = 1,
		Description = "How see-through the ground snow is. 0 = solid.",
	},
	{
		Name = "SnowReflectance", Category = "Build-up", Default = 0, Min = 0, Max = 1,
		Description = "How shiny the ground snow is.",
	},
	{
		Name = "SnowCastsShadow", Category = "Build-up", Default = false,
		Description = "Whether ground snow casts shadows. Looks nicer, costs a little performance.",
	},

	-- Performance -------------------------------------------------------------
	{
		Name = "DetailDistance", Category = "Performance", Default = 150, Min = 10, Max = 2000,
		Description = "Within this many studs of the camera, every grid square is shown exactly.",
	},
	{
		Name = "SimpleDistance", Category = "Performance", Default = 300, Min = 10, Max = 4000,
		Description = "Between Detail and this distance, snow is shown in coarser steps. Past it, snow becomes a flat pile.",
	},
	{
		Name = "DrawDistance", Category = "Performance", Default = 800, Min = 10, Max = 8000,
		Description = "Past this distance, ground snow is not shown at all.",
	},
	{
		Name = "MaxSnowParts", Category = "Performance", Default = 5000, Min = 100, Max = 50000,
		Description = "The most ground-snow parts each player's computer shows. Past this, farther snow is shown as simple flat piles. Lower it for phones.",
	},
	{
		Name = "MaxFlakes", Category = "Performance", Default = 500, Min = 0, Max = 3000,
		Description = "The most falling flakes that can exist at once on each player's screen.",
	},
	{
		Name = "RaycastsPerFrame", Category = "Performance", Default = 150, Min = 10, Max = 5000,
		Description = "How many grid squares can be checked for roofs per frame while snow is first set up. Lower = smoother, slower setup.",
	},
	{
		Name = "RebuildsPerFrame", Category = "Performance", Default = 4, Min = 1, Max = 100,
		Description = "How many 16x16 snow chunks can be rebuilt per frame. Lower = smoother, snow updates a bit later.",
	},
} :: { Setting }

---------------------------------------------------------------------------
-- Falling leaves (a box part tagged "VisualizedLeavesZone")
---------------------------------------------------------------------------

Settings.Leaves = {
	-- Weather ----------------------------------------------------------------
	{
		Name = "Intensity", Category = "Weather", Default = 100, Min = 0, Max = 100,
		Description = "How many leaves are falling, from 0% (none) to 100% (full autumn storm).",
	},
	{
		Name = "LeafRate", Category = "Weather", Default = 8, Min = 0, Max = 500,
		Description = "How many leaves fall per second on every 100 x 100 stud area, at 100% intensity.",
	},

	-- Look --------------------------------------------------------------------
	{
		Name = "LeafSize", Category = "Leaves", Default = Vector3.new(1, 0.2, 1), Min = 0.05, Max = 20,
		Description = "Size of each leaf in studs. Thin plates flutter nicely.",
	},
	{
		Name = "LeafColors", Category = "Leaves",
		Default = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(122, 150, 48)),
			ColorSequenceKeypoint.new(0.35, Color3.fromRGB(226, 172, 38)),
			ColorSequenceKeypoint.new(0.7, Color3.fromRGB(214, 102, 30)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(150, 42, 28)),
		}),
		Description = "The colors leaves can have. Each leaf picks a random spot on this gradient, so they all look a bit different.",
	},
	{
		Name = "LeafMaterial", Category = "Leaves", Default = Enum.Material.SmoothPlastic,
		Description = "Material of the leaves.",
	},
	{
		Name = "LeafTexture", Category = "Leaves", Default = "", Choices = "Texture",
		Description = "A texture (MaterialVariant) from MaterialService to put on the leaves. None = plain.",
	},
	leafImage,
	leafTile,
	{
		Name = "LeafTextureSides", Category = "Leaves", Default = "Top & Bottom", Options = TEXTURE_SIDES,
		Description = "Which sides of a leaf get the texture.",
	},
	{
		Name = "LeafTransparency", Category = "Leaves", Default = 0, Min = 0, Max = 1,
		Description = "How see-through the leaves are. 0 = solid.",
	},

	-- Motion ------------------------------------------------------------------
	{
		Name = "LeafFallSpeed", Category = "Motion", Default = 12, Min = 0.5, Max = 200,
		Description = "How fast leaves fall, in studs per second (a little faster than snow).",
	},
	{
		Name = "LeafSpin", Category = "Motion", Default = 420, Min = 0, Max = 1440,
		Description = "The fastest a leaf can roll and rotate, in degrees per second. Each leaf picks its own spin.",
	},
	{
		Name = "LeafSway", Category = "Motion", Default = 2.5, Min = 0, Max = 30,
		Description = "How far leaves drift side to side while falling, in studs.",
	},
	{
		Name = "LeafSwaySpeed", Category = "Motion", Default = 0.6, Min = 0, Max = 5,
		Description = "How many times per second a leaf swings from side to side.",
	},
	{
		Name = "LeafRestTime", Category = "Motion", Default = 6, Min = 0, Max = 120,
		Description = "Seconds a leaf lies on the ground after landing, before it fades away.",
	},
	{
		Name = "LeafFadeTime", Category = "Motion", Default = 1.5, Min = 0, Max = 20,
		Description = "Seconds a landed leaf takes to fade out.",
	},
	{
		Name = "LeafSpawnRadius", Category = "Motion", Default = 60, Min = 5, Max = 500,
		Description = "Leaves only spawn within this many studs of the camera, so a huge zone costs the same as a small one.",
	},
	{
		Name = "LeafSpawnHeight", Category = "Motion", Default = 40, Min = 5, Max = 500,
		Description = "How far above the camera leaves appear (never higher than the top of the zone).",
	},

	-- Performance -------------------------------------------------------------
	{
		Name = "MaxLeaves", Category = "Performance", Default = 300, Min = 0, Max = 3000,
		Description = "The most leaves (falling and lying) that can exist at once on each player's screen.",
	},
} :: { Setting }

---------------------------------------------------------------------------
-- Rain and storms (a box part tagged "VisualizedRainZone")
---------------------------------------------------------------------------

Settings.Rain = {
	-- Weather ----------------------------------------------------------------
	{
		Name = "Intensity", Category = "Weather", Default = 100, Min = 0, Max = 100,
		Description = "How hard it is raining, from 0% (dry) to 100% (downpour). Lightning keeps going at 0% if it's turned on, for a dry thunderstorm.",
	},
	{
		Name = "RainRate", Category = "Weather", Default = 450, Min = 0, Max = 20000,
		Description = "How many drops fall per second on every 100 x 100 stud area, at 100% intensity.",
	},
	{
		Name = "Wind", Category = "Weather", Default = Vector3.new(6, 0, 2), Min = -150, Max = 150,
		Description = "Sideways speed of the rain in studs per second (X, Y, Z). Drops slant in this direction. Y is ignored.",
	},

	-- Drops -------------------------------------------------------------------
	{
		Name = "DropSize", Category = "Drops", Default = Vector3.new(0.15, 0.15, 2.4), Min = 0.02, Max = 20,
		Description = "Size of each raindrop in studs. The last number is its length along the direction it falls.",
	},
	{
		Name = "DropColor", Category = "Drops", Default = Color3.fromRGB(175, 205, 240),
		Description = "Color of the raindrops.",
	},
	{
		Name = "DropMaterial", Category = "Drops", Default = Enum.Material.SmoothPlastic,
		Description = "Material of the raindrops. Glass or Neon look nice at night.",
	},
	{
		Name = "DropTransparency", Category = "Drops", Default = 0.35, Min = 0, Max = 1,
		Description = "How see-through the drops are. 0 = solid, 1 = invisible.",
	},
	{
		Name = "DropFallSpeed", Category = "Drops", Default = 90, Min = 5, Max = 500,
		Description = "How fast drops fall, in studs per second.",
	},
	{
		Name = "DropSpawnRadius", Category = "Drops", Default = 60, Min = 5, Max = 500,
		Description = "Drops only spawn within this many studs of the camera, so a huge zone costs the same as a small one.",
	},
	{
		Name = "DropSpawnHeight", Category = "Drops", Default = 50, Min = 5, Max = 500,
		Description = "How far above the camera drops appear (never higher than the top of the zone).",
	},

	-- Splashes ----------------------------------------------------------------
	{
		Name = "SplashOrbs", Category = "Splashes", Default = 2, Min = 0, Max = 12,
		Description = "How many little orbs jump up where a drop lands. 0 = no splashes.",
	},
	{
		Name = "SplashChance", Category = "Splashes", Default = 0.5, Min = 0, Max = 1,
		Description = "Chance that a landing drop splashes. Lower it on busy scenes to save performance.",
	},
	{
		Name = "SplashSize", Category = "Splashes", Default = 0.25, Min = 0.02, Max = 5,
		Description = "Size of each splash orb, in studs.",
	},
	{
		Name = "SplashSpeed", Category = "Splashes", Default = 9, Min = 0, Max = 100,
		Description = "How fast the orbs jump up, in studs per second. Higher = taller splashes.",
	},
	{
		Name = "SplashGravity", Category = "Splashes", Default = 0.2, Min = 0, Max = 3,
		Description = "How quickly the orbs fall back down, as a share of the game's gravity.",
	},
	{
		Name = "SplashLifetime", Category = "Splashes", Default = 0.35, Min = 0.05, Max = 5,
		Description = "Seconds an orb lives before it disappears.",
	},
	{
		Name = "SplashColor", Category = "Splashes", Default = Color3.fromRGB(210, 228, 250),
		Description = "Color of the splash orbs.",
	},
	{
		Name = "Ripples", Category = "Splashes", Default = true,
		Description = "Drops that land on water (a part with a Water effect) make a ring that spreads out.",
	},
	{
		Name = "RippleSize", Category = "Splashes", Default = 2.5, Min = 0.2, Max = 30,
		Description = "How wide a ripple grows, in studs.",
	},

	-- Lightning ---------------------------------------------------------------
	{
		Name = "Lightning", Category = "Lightning", Default = true,
		Description = "Lightning strikes inside the zone. Every player sees the same strike at the same moment.",
	},
	{
		Name = "StrikeEvery", Category = "Lightning", Default = 12, Min = 1, Max = 600,
		Description = "About how many seconds between strikes.",
	},
	{
		Name = "StrikeChance", Category = "Lightning", Default = 0.8, Min = 0, Max = 1,
		Description = "Chance that each strike actually happens. Lower = more irregular storms.",
	},
	{
		Name = "BoltHeight", Category = "Lightning", Default = 180, Min = 20, Max = 2000,
		Description = "How high above the ground a bolt starts, in studs.",
	},
	{
		Name = "BoltColor", Category = "Lightning", Default = Color3.fromRGB(215, 225, 255),
		Description = "Color of the bolt.",
	},
	{
		Name = "BoltMaterial", Category = "Lightning", Default = Enum.Material.Neon,
		Description = "Material of the bolt. Neon glows.",
	},
	{
		Name = "BoltWidth", Category = "Lightning", Default = 1, Min = 0.05, Max = 10,
		Description = "Thickness of the main channel, in studs. Branches are thinner.",
	},
	{
		Name = "BoltDetail", Category = "Lightning", Default = 5, Min = 1, Max = 8,
		Description = "How many times the bolt is split into smaller zig-zags. 5 = 32 pieces. Higher = more detailed, more parts.",
	},
	{
		Name = "Jaggedness", Category = "Lightning", Default = 0.35, Min = 0, Max = 1.5,
		Description = "How wildly the bolt zig-zags. 0 = a straight line.",
	},
	{
		Name = "BranchChance", Category = "Lightning", Default = 0.35, Min = 0, Max = 1,
		Description = "How branchy the bolt is. About this many branches fork off for every 8 bends (0.35 = roughly 3 on a default bolt). Branches of branches fork less.",
	},
	{
		Name = "BranchDepth", Category = "Lightning", Default = 2, Min = 0, Max = 4,
		Description = "How many times branches can fork again. 0 = no branches at all.",
	},
	{
		Name = "BranchLength", Category = "Lightning", Default = 0.35, Min = 0.05, Max = 1,
		Description = "How long branches are, as a share of the bolt left below them.",
	},
	{
		Name = "GrowTime", Category = "Lightning", Default = 0.12, Min = 0, Max = 2,
		Description = "Seconds the bolt takes to creep down from the sky before the flash.",
	},
	{
		Name = "Restrikes", Category = "Lightning", Default = 2, Min = 0, Max = 6,
		Description = "How many times the bolt flickers after the first flash.",
	},
	{
		Name = "RestrikeGap", Category = "Lightning", Default = 0.08, Min = 0.02, Max = 1,
		Description = "Seconds between flickers.",
	},
	{
		Name = "FadeTime", Category = "Lightning", Default = 0.4, Min = 0.02, Max = 5,
		Description = "Seconds the bolt takes to fade out after the last flicker.",
	},
	{
		Name = "SkyFlash", Category = "Lightning", Default = 0.5, Min = 0, Max = 2,
		Description = "How much the whole screen brightens when lightning strikes. 0 = no flash.",
	},
	{
		Name = "FlashColor", Category = "Lightning", Default = Color3.fromRGB(205, 215, 255),
		Description = "The tint of the sky flash.",
	},
	{
		Name = "FlashLightRange", Category = "Lightning", Default = 80, Min = 0, Max = 300,
		Description = "A bright light where the bolt hits lights up the ground around it, this many studs wide. 0 = off.",
	},
	{
		Name = "ThunderSound", Category = "Lightning", Default = "rbxassetid://9113169432",
		Description = "Thunder sound (an asset id like rbxassetid://123; empty = silent). It plays later and quieter the farther away the strike is, like real thunder.",
	},
	{
		Name = "ThunderVolume", Category = "Lightning", Default = 1, Min = 0, Max = 10,
		Description = "How loud the thunder is.",
	},
	{
		Name = "Seed", Category = "Lightning", Default = 1, Min = 0, Max = 1e9, Hidden = true,
		Description = "Picks this zone's lightning pattern. Set by the plugin.",
	},

	-- Performance -------------------------------------------------------------
	{
		Name = "MaxDrops", Category = "Performance", Default = 450, Min = 0, Max = 3000,
		Description = "The most raindrops that can exist at once on each player's screen. Drops behind the camera cost almost nothing; lower this for phones.",
	},
	{
		Name = "MaxSplashes", Category = "Performance", Default = 300, Min = 0, Max = 3000,
		Description = "The most splash orbs and ripples that can exist at once on each player's screen.",
	},
} :: { Setting }

---------------------------------------------------------------------------
-- Fog (a box part tagged "VisualizedFogZone")
---------------------------------------------------------------------------

Settings.Fog = {
	-- Weather ----------------------------------------------------------------
	{
		Name = "Intensity", Category = "Weather", Default = 100, Min = 0, Max = 100,
		Description = "How thick the fog is, from 0% (clear) to 100% (pea soup).",
	},
	{
		Name = "PuffRate", Category = "Weather", Default = 5, Min = 0, Max = 200,
		Description = "How many fog puffs form per second on every 100 x 100 stud area, at 100% intensity.",
	},

	-- Look --------------------------------------------------------------------
	{
		Name = "PuffSize", Category = "Look", Default = Vector3.new(26, 2, 26), Min = 0.5, Max = 300,
		Description = "Size of a fog puff in studs. Wide, flat puffs layer into soft fog banks; tall ones look like clouds of steam.",
	},
	{
		Name = "SizeVariation", Category = "Look", Default = 0.4, Min = 0, Max = 0.9,
		Description = "How much puff sizes vary. 0.4 = each side can be 40% bigger or smaller.",
	},
	{
		Name = "FogColor", Category = "Look", Default = Color3.fromRGB(222, 226, 232),
		Description = "Color of the fog.",
	},
	{
		Name = "FogMaterial", Category = "Look", Default = Enum.Material.SmoothPlastic,
		Description = "Material of the fog puffs.",
	},
	{
		Name = "FogShape", Category = "Look", Default = "Rounded", Options = { "Rounded", "Block" },
		Description = "Rounded = soft rounded blocks with no hard corners (looks most like fog). Block = plain sharp-edged blocks, for a classic stud look.",
	},
	{
		Name = "FogTransparency", Category = "Look", Default = 0.9, Min = 0.3, Max = 1,
		Description = "How see-through each puff is at its thickest. Overlapping puffs add up.",
	},

	-- Motion ------------------------------------------------------------------
	{
		Name = "Height", Category = "Motion", Default = 2, Min = -50, Max = 500,
		Description = "How high above the ground the fog floats, in studs. 0 = hugging the ground.",
	},
	{
		Name = "HeightVariation", Category = "Motion", Default = 4, Min = 0, Max = 200,
		Description = "Puffs float up to this many studs higher, so the fog has depth.",
	},
	{
		Name = "Drift", Category = "Motion", Default = Vector3.new(2, 0, 1), Min = -50, Max = 50,
		Description = "Which way and how fast the fog drifts, in studs per second.",
	},
	{
		Name = "PuffLifetime", Category = "Motion", Default = 16, Min = 1, Max = 300,
		Description = "Seconds a puff lives, including fading in and out.",
	},
	{
		Name = "FadeTime", Category = "Motion", Default = 4, Min = 0.1, Max = 60,
		Description = "Seconds a puff takes to fade in, and to fade out.",
	},
	{
		Name = "SpawnRadius", Category = "Motion", Default = 120, Min = 10, Max = 1000,
		Description = "Puffs form within this many studs of the camera.",
	},

	-- Camera ------------------------------------------------------------------
	{
		Name = "CameraFog", Category = "Camera", Default = true,
		Description = "In-game, when a player walks into the zone the distance blurs into fog too (Roblox's built-in fog, only on their screen). Not shown in the Studio preview.",
	},
	{
		Name = "FogEnd", Category = "Camera", Default = 300, Min = 10, Max = 10000,
		Description = "Inside the zone, things farther than this many studs disappear into the fog.",
	},
	{
		Name = "BlendTime", Category = "Camera", Default = 2, Min = 0, Max = 20,
		Description = "Seconds the camera fog takes to roll in when you enter, and out when you leave.",
	},

	-- Performance -------------------------------------------------------------
	{
		Name = "MaxPuffs", Category = "Performance", Default = 120, Min = 0, Max = 1000,
		Description = "The most fog puffs that can exist at once on each player's screen.",
	},
} :: { Setting }

---------------------------------------------------------------------------
-- Water (any part tagged "VisualizedWater": the part itself is the water)
---------------------------------------------------------------------------

Settings.Water = {
	-- Surface -----------------------------------------------------------------
	{
		Name = "WaterTexture", Category = "Surface", Default = "", Choices = "Texture",
		Description = "A texture (MaterialVariant) from MaterialService that flows across the water. None = the part's own Texture flows, if it has one.",
	},
	waterImage,
	waterTile,
	{
		Name = "TextureSides", Category = "Surface", Default = "Top & Sides", Options = WATER_SIDES,
		Description = "Which sides show the flowing texture (only when a WaterTexture is picked; a part's own textures flow on the faces they're already on).",
	},
	{
		Name = "TextureColor", Category = "Surface", Default = Color3.fromRGB(255, 255, 255),
		Description = "Tint of the flowing texture.",
	},
	{
		Name = "TextureTransparency", Category = "Surface", Default = 0.2, Min = 0, Max = 1,
		Description = "How see-through the flowing texture is.",
	},
	{
		Name = "FlowAngle", Category = "Surface", Default = 180, Min = 0, Max = 360, Choices = "Angle",
		Description = "Which way the texture moves: turn the arrow. It's read as you look at each face, so pointing down (180) pours down the sides like a waterfall, and on the top it flows toward the part's front. Select several water parts to set them all at once.",
	},
	{
		Name = "FlowSpeed", Category = "Surface", Default = 2, Min = 0, Max = 100,
		Description = "How fast the texture moves, in studs per second. 0 = still water.",
	},

	-- Waves -------------------------------------------------------------------
	{
		Name = "WaveHeight", Category = "Waves", Default = 0.1, Min = 0, Max = 5,
		Description = "How far the surface bobs up and down, in studs. 0 = flat.",
	},
	{
		Name = "WaveSpeed", Category = "Waves", Default = 0.4, Min = 0, Max = 10,
		Description = "How many times per second the surface bobs.",
	},
	{
		Name = "RippleRate", Category = "Waves", Default = 0.5, Min = 0, Max = 50,
		Description = "How many ripples appear by themselves per second on every 10 x 10 studs of surface. Rain adds more.",
	},
	{
		Name = "RippleSize", Category = "Waves", Default = 3, Min = 0.2, Max = 30,
		Description = "How wide a ripple grows, in studs.",
	},
	{
		Name = "RippleColor", Category = "Waves", Default = Color3.fromRGB(220, 238, 255),
		Description = "Color of the ripples.",
	},
} :: { Setting }

---------------------------------------------------------------------------
-- Waterfall (a part tagged "VisualizedWaterfall": water pours from its front face)
---------------------------------------------------------------------------

Settings.Waterfall = {
	-- Water -------------------------------------------------------------------
	{
		Name = "FlowRate", Category = "Water", Default = 14, Min = 0, Max = 500,
		Description = "How many water blocks pour out per second, for every stud of the source's width.",
	},
	{
		Name = "FlowSpeed", Category = "Water", Default = 8, Min = 0, Max = 200,
		Description = "How fast the water shoots out of the front face, in studs per second.",
	},
	{
		Name = "Gravity", Category = "Water", Default = 0.5, Min = 0, Max = 3,
		Description = "How strongly the water is pulled down, as a share of the game's gravity.",
	},
	{
		Name = "Spread", Category = "Water", Default = 6, Min = 0, Max = 60,
		Description = "How much the stream fans out, in degrees.",
	},
	{
		Name = "BlockSize", Category = "Water", Default = Vector3.new(1, 1, 1), Min = 0.05, Max = 20,
		Description = "Size of each falling water block, in studs.",
	},
	{
		Name = "SprayShape", Category = "Water", Default = "Blocks", Options = { "Blocks", "Droplets" },
		Description = "Blocks = cubes that tumble as they fall. Droplets = streaks stretched along the way they fall.",
	},
	{
		Name = "BlockSpin", Category = "Water", Default = 90, Min = 0, Max = 1440,
		Description = "How fast falling blocks tumble, in degrees per second. Each block picks its own spin up to this.",
	},
	{
		Name = "WaterColor", Category = "Water", Default = Color3.fromRGB(13, 105, 172),
		Description = "Color of the falling water.",
	},
	{
		Name = "WaterMaterial", Category = "Water", Default = Enum.Material.SmoothPlastic,
		Description = "Material of the falling water.",
	},
	{
		Name = "WaterTransparency", Category = "Water", Default = 0.4, Min = 0, Max = 1,
		Description = "How see-through the falling water is. It also fades out a little as it falls.",
	},
	{
		Name = "FallTexture", Category = "Water", Default = "", Choices = "Texture",
		Description = "A texture (MaterialVariant) from MaterialService for the falling water. On the curtain it scrolls downward. None = plain.",
	},
	fallImage,
	fallTile,
	{
		Name = "Curtain", Category = "Water", Default = true,
		Description = "A smooth sheet of water follows the stream's path from the lip to where it lands, with the blocks as spray around it. Off = only blocks.",
	},
	{
		Name = "CurtainThickness", Category = "Water", Default = 0.6, Min = 0.05, Max = 10,
		Description = "How thick the curtain of water is, in studs.",
	},
	{
		Name = "CurtainScroll", Category = "Water", Default = 10, Min = 0, Max = 200,
		Description = "How fast the curtain's texture pours down, in studs per second (needs a FallTexture).",
	},

	-- Splash ------------------------------------------------------------------
	{
		Name = "SplashStyle", Category = "Splash", Default = "Blocks", Options = { "Blocks", "Orbs", "Droplets" },
		Description = "What jumps up where the water lands. Blocks = little cubes that tumble, shrink and fade (the classic Prisma look). Orbs = round balls. Droplets = streaks that point the way they fly.",
	},
	{
		Name = "SplashCount", Category = "Splash", Default = 2, Min = 0, Max = 12,
		Description = "How many pieces jump up where each water block lands. 0 = no splash.",
	},
	{
		Name = "SplashSize", Category = "Splash", Default = 0.4, Min = 0.02, Max = 5,
		Description = "Size of each splash piece, in studs.",
	},
	{
		Name = "SplashSpeed", Category = "Splash", Default = 14, Min = 0, Max = 100,
		Description = "How fast the pieces jump up, in studs per second. Higher = taller splashes.",
	},
	{
		Name = "SplashSpread", Category = "Splash", Default = 45, Min = 0, Max = 90,
		Description = "How wide the splash fans out, in degrees from straight up.",
	},
	{
		Name = "SplashLifetime", Category = "Splash", Default = 0.5, Min = 0.05, Max = 5,
		Description = "Seconds a splash piece lives. It shrinks and fades away over this time.",
	},
	{
		Name = "SplashColor", Category = "Splash", Default = Color3.fromRGB(225, 238, 250),
		Description = "Color of the splash pieces.",
	},

	-- Mist --------------------------------------------------------------------
	{
		Name = "MistRate", Category = "Mist", Default = 4, Min = 0, Max = 100,
		Description = "How many mist puffs rise per second where the water lands.",
	},
	{
		Name = "MistSize", Category = "Mist", Default = 2.5, Min = 0.1, Max = 30,
		Description = "Size of each mist puff, in studs. Puffs swell to about twice this as they rise.",
	},
	{
		Name = "MistColor", Category = "Mist", Default = Color3.fromRGB(242, 243, 243),
		Description = "Color of the mist.",
	},
	{
		Name = "MistTransparency", Category = "Mist", Default = 0.55, Min = 0, Max = 1,
		Description = "How see-through the mist is at its thickest.",
	},
	{
		Name = "MistRise", Category = "Mist", Default = 3, Min = 0, Max = 50,
		Description = "How fast the mist rises, in studs per second. It slows down as it drifts up.",
	},

	-- Foam --------------------------------------------------------------------
	{
		Name = "FoamRate", Category = "Foam", Default = 6, Min = 0, Max = 100,
		Description = "How many patches of white foam form per second where the water hits a pool (a part with a Water effect).",
	},
	{
		Name = "FoamSize", Category = "Foam", Default = 1.5, Min = 0.1, Max = 20,
		Description = "Size of each foam patch, in studs. Patches spread out while they fade.",
	},
	{
		Name = "FoamColor", Category = "Foam", Default = Color3.fromRGB(240, 246, 250),
		Description = "Color of the foam.",
	},
	{
		Name = "FoamDrift", Category = "Foam", Default = 2, Min = 0, Max = 30,
		Description = "How fast foam drifts away from where the water lands, in studs per second.",
	},

	-- Performance -------------------------------------------------------------
	{
		Name = "MaxBlocks", Category = "Performance", Default = 400, Min = 0, Max = 3000,
		Description = "The most water blocks, orbs and mist puffs this waterfall can show at once.",
	},
	{
		Name = "DrawDistance", Category = "Performance", Default = 400, Min = 20, Max = 5000,
		Description = "Past this distance from the camera, the waterfall stops pouring to save performance.",
	},
} :: { Setting }

---------------------------------------------------------------------------
-- Weather Director (one small part tagged "VisualizedWeather")
---------------------------------------------------------------------------

local PRESET_NAMES = {
	"Clear", "Overcast", "Drizzle", "Rain", "Thunderstorm",
	"Snowfall", "Blizzard", "Misty Morning", "Autumn Breeze",
}

Settings.Weather = {
	-- Weather ----------------------------------------------------------------
	{
		Name = "Preset", Category = "Weather", Default = "Clear", Options = PRESET_NAMES,
		Description = "The weather right now. Every rain, snow, leaves and fog zone that follows the weather takes its strength from this (Drizzle = light rain, Thunderstorm = heavy rain and lightning, Misty Morning = thick fog...). Changing it blends smoothly over TransitionTime.",
	},
	{
		Name = "TransitionTime", Category = "Weather", Default = 30, Min = 0, Max = 600,
		Description = "Seconds the weather takes to blend from one preset into the next.",
	},
	{
		Name = "Cycle", Category = "Weather", Default = false,
		Description = "Moves through the Forecast by itself, HoldTime seconds per preset. Every player sees the same weather at the same time.",
	},
	{
		Name = "Forecast", Category = "Weather", Default = "Clear, Overcast, Drizzle, Rain, Thunderstorm, Rain, Overcast",
		Description = "The presets Cycle moves through, in order, separated by commas.",
	},
	{
		Name = "HoldTime", Category = "Weather", Default = 300, Min = 10, Max = 86400,
		Description = "Seconds each preset in the Forecast lasts (including blending into it).",
	},

	-- Wind --------------------------------------------------------------------
	{
		Name = "WindDirection", Category = "Wind", Default = 45, Min = 0, Max = 360, Choices = "Angle",
		Description = "Which way the wind blows, like a compass seen from above: 0 = toward -Z, 90 = toward +X. Rain, leaves, fog, falling snow, spray and mist all drift this way.",
	},
	{
		Name = "WindStrength", Category = "Wind", Default = 1, Min = 0, Max = 3,
		Description = "Multiplies the preset's wind. 0 = no wind at all, 2 = twice as windy.",
	},
	{
		Name = "ShowWindStreaks", Category = "Wind", Default = false,
		Description = "Faint streaks fly with the wind around the camera, so you can see it. Handy while designing, and they look nice in-game too.",
	},

	-- Sky ---------------------------------------------------------------------
	{
		Name = "DarkenSky", Category = "Sky", Default = true,
		Description = "The screen gets darker, greyer and a little blue in bad weather (lightning flashes still brighten it).",
	},
	{
		Name = "ChangeClouds", Category = "Sky", Default = true,
		Description = "In-game, Terrain's clouds (if the place has them) thicken in bad weather. Not shown in the Studio preview.",
	},

	-- Sound -------------------------------------------------------------------
	{
		Name = "WindSound", Category = "Sound", Default = "",
		Description = "Optional looping wind sound (an asset id like rbxassetid://123). It gets louder the stronger the wind blows.",
	},
	{
		Name = "WindVolume", Category = "Sound", Default = 0.5, Min = 0, Max = 3,
		Description = "How loud the wind sound is at full strength.",
	},

	-- Performance -------------------------------------------------------------
	{
		Name = "AutoQuality", Category = "Performance", Default = true,
		Description = "Phones and slow computers automatically show fewer particles to stay smooth (it watches the frame rate). Off = everyone gets the full amount.",
	},
} :: { Setting }

---------------------------------------------------------------------------
-- Settings shared by the zone effects, and extra settings for some effects
---------------------------------------------------------------------------

local function add(list: { Setting }, extra: { Setting }): ()
	for _, setting in extra do
		table.insert(list, setting)
	end
end

-- Every zone (snow, leaves, rain, fog) follows the weather and fades at its edges.
local function zoneSettings(channel: string): { Setting }
	return {
		{
			Name = "FollowWeather", Category = "Zone", Default = true,
			Description = `With a Weather Director in the place, this zone's strength follows the weather (its {channel} level) and the shared wind. Off = it ignores the Director.`,
		},
		{
			Name = "EdgeFade", Category = "Zone", Default = 12, Min = 0, Max = 200,
			Description = "The effect thins out over this many studs near the zone's sides, instead of stopping at a hard wall. 0 = hard edges.",
		},
	}
end

add(Settings.Snow, zoneSettings("snow"))
add(Settings.Leaves, zoneSettings("leaves"))
add(Settings.Rain, zoneSettings("rain"))
add(Settings.Fog, zoneSettings("fog"))

add(Settings.Rain, {
	{
		Name = "RainSound", Category = "Sound", Default = "rbxassetid://9112856553",
		Description = "Looping rain sound while you're out in the rain. It gets louder the harder it rains. \"\" = silent.",
	},
	{
		Name = "RoofSound", Category = "Sound", Default = "rbxassetid://9112853287",
		Description = "Looping rain sound while there's a roof over your head (rain drumming above). \"\" = use RainSound, muffled.",
	},
	{
		Name = "RainVolume", Category = "Sound", Default = 0.6, Min = 0, Max = 3,
		Description = "How loud the rain sounds at full strength.",
	},
	{
		Name = "Puddles", Category = "Puddles", Default = true,
		Description = "Puddles form on flat ground the longer it rains, and dry up slowly after.",
	},
	{
		Name = "PuddleColor", Category = "Puddles", Default = Color3.fromRGB(90, 110, 130),
		Description = "Color of the puddles.",
	},
	{
		Name = "PuddleSize", Category = "Puddles", Default = 5, Min = 0.5, Max = 40,
		Description = "How wide a puddle grows, in studs.",
	},
	{
		Name = "MaxPuddles", Category = "Puddles", Default = 24, Min = 0, Max = 200,
		Description = "The most puddles around each player at once.",
	},
	{
		Name = "WetTime", Category = "Puddles", Default = 40, Min = 1, Max = 3600,
		Description = "Seconds of full rain until puddles are full size. They take twice as long to dry.",
	},
})

add(Settings.Fog, {
	{
		Name = "RainThinsFog", Category = "Reactions", Default = true,
		Description = "Rain washes fog out: inside a rain zone, fog gets thinner the harder it rains (like real rain clearing mist).",
	},
	{
		Name = "WindThinsFog", Category = "Reactions", Default = true,
		Description = "Strong wind blows fog away: the windier it is, the thinner the fog (and it drifts with the wind).",
	},
	{
		Name = "LightningGlow", Category = "Reactions", Default = true,
		Description = "Fog lights up when lightning flashes, like clouds glowing in a storm.",
	},
})

add(Settings.Waterfall, {
	{
		Name = "FallSound", Category = "Sound", Default = "rbxassetid://9116496316",
		Description = "Looping sound of rushing water, heard near the waterfall. \"\" = silent.",
	},
	{
		Name = "FallVolume", Category = "Sound", Default = 0.8, Min = 0, Max = 3,
		Description = "How loud the waterfall is.",
	},
	{
		Name = "FallSoundRange", Category = "Sound", Default = 90, Min = 5, Max = 1000,
		Description = "How far away the waterfall can be heard, in studs.",
	},
})

---------------------------------------------------------------------------
-- Particle Emitter (a box part tagged "VisualizedEmitter")
-- A general 3D particle emitter: real parts fly out of the box.
-- Every value here is a plain number, true/false, color or choice, so it's
-- easy to set from a script too: effect:Set("Speed", 20).
---------------------------------------------------------------------------

local particleImage, particleTile = textureDetails("ParticleTexture", "Looks")

Settings.Emitter = {
	-- Emission ----------------------------------------------------------------
	{
		Name = "Rate", Category = "Emission", Default = 20, Min = 0, Max = 500,
		Description = "How many particles come out every second. 0 = none on their own: only bursts (a script calls effect:Emit(30)).",
	},
	{
		Name = "EmitShape", Category = "Emission", Default = "Box", Options = { "Box", "Sphere", "Cylinder", "Disc" },
		Description = "The shape particles come out of, stretched to fit this box. Sphere sends them outward in every direction.",
	},
	{
		Name = "EmitFrom", Category = "Emission", Default = "Inside", Options = { "Inside", "Surface" },
		Description = "Inside = anywhere in the shape. Surface = only from its outer skin (a ring, a shell).",
	},
	{
		Name = "Direction", Category = "Emission", Default = "Up", Options = { "Up", "Down", "Front", "Back", "Left", "Right" },
		Description = "Which way particles fly out, measured from the box (turn the box to aim it).",
	},
	{
		Name = "Spread", Category = "Emission", Default = 15, Min = 0, Max = 180,
		Description = "How far, in degrees, each particle may stray from Direction. 0 = a straight beam, 180 = every direction.",
	},

	-- Motion -------------------------------------------------------------------
	{
		Name = "Speed", Category = "Motion", Default = 8, Min = 0, Max = 500,
		Description = "How fast particles leave the emitter, in studs per second.",
	},
	{
		Name = "Lifetime", Category = "Motion", Default = 2, Min = 0.05, Max = 60,
		Description = "How many seconds each particle lives before it disappears.",
	},
	{
		Name = "Randomness", Category = "Motion", Default = 0.3, Min = 0, Max = 1,
		Description = "How much Speed and Lifetime vary from particle to particle. 0 = all the same, 1 = anywhere from nothing to double.",
	},
	{
		Name = "Gravity", Category = "Motion", Default = 0, Min = -1, Max = 1,
		Description = "How strongly particles fall. 1 = like a dropped part, 0 = they float, negative = they rise like smoke or bubbles.",
	},
	{
		Name = "Acceleration", Category = "Motion", Default = Vector3.zero, Min = -500, Max = 500,
		Description = "An extra steady push on every particle, in studs per second each second (like a constant wind).",
	},
	{
		Name = "Drag", Category = "Motion", Default = 0, Min = 0, Max = 20,
		Description = "Air resistance: how fast particles slow down. 0 = never, 5 = they stop after a fraction of a second.",
	},
	{
		Name = "Spin", Category = "Motion", Default = 90, Min = 0, Max = 1440,
		Description = "How fast particles tumble, in degrees per second (each one spins a random way, up to this).",
	},
	{
		Name = "RandomRotation", Category = "Motion", Default = true,
		Description = "Each particle starts turned a random way. Off = they all start lined up with the box.",
	},
	{
		Name = "FaceMovement", Category = "Motion", Default = false,
		Description = "Particles point the way they fly (good for sparks and streaks). Turns off Spin.",
	},
	{
		Name = "MoveWithPart", Category = "Motion", Default = false,
		Description = "Particles that are already out move along with the box when it moves (a jet flame on a moving car). Off = they're left behind (a smoke trail).",
	},

	-- Looks --------------------------------------------------------------------
	{
		Name = "ParticleShape", Category = "Looks", Default = "Block", Options = { "Block", "Ball", "Wedge", "Cylinder" },
		Description = "The shape of each particle.",
	},
	{
		Name = "ParticleSize", Category = "Looks", Default = Vector3.new(1, 1, 1), Min = 0.05, Max = 50,
		Description = "Size of each particle in studs when it's born.",
	},
	{
		Name = "EndSize", Category = "Looks", Default = 1, Min = 0, Max = 10,
		Description = "Size at the end of its life, times ParticleSize. 1 = stays the same, 0 = shrinks away, 3 = grows to triple (smoke).",
	},
	{
		Name = "ParticleColor", Category = "Looks", Default = ColorSequence.new(Color3.fromRGB(255, 255, 255)),
		Description = "Color over each particle's life: left of the gradient = when it's born, right = when it disappears.",
	},
	{
		Name = "ParticleMaterial", Category = "Looks", Default = Enum.Material.SmoothPlastic,
		Description = "Material of the particles. Neon makes them glow.",
	},
	{
		Name = "ParticleTransparency", Category = "Looks", Default = 0, Min = 0, Max = 1,
		Description = "How see-through particles are. 0 = solid, 1 = invisible.",
	},
	{
		Name = "FadeOut", Category = "Looks", Default = true,
		Description = "Particles fade away at the end of their life instead of vanishing all at once.",
	},
	{
		Name = "ParticleTexture", Category = "Looks", Default = "", Choices = "Texture",
		Description = "A texture (MaterialVariant) from MaterialService to put on the particles, like a classic stud texture. None = plain.",
	},
	particleImage,
	particleTile,
	{
		Name = "ParticleTextureSides", Category = "Looks", Default = "All Sides", Options = TEXTURE_SIDES,
		Description = "Which sides of a particle get the texture. All Sides also keeps the texture's bumps.",
	},

	-- Collisions -----------------------------------------------------------------
	{
		Name = "Collide", Category = "Collisions", Default = false,
		Description = "Particles bounce off the world instead of flying through it. Costs a little more performance.",
	},
	{
		Name = "Bounce", Category = "Collisions", Default = 0.4, Min = 0, Max = 1,
		Description = "How bouncy particles are when they hit something. 0 = they stop dead, 1 = they bounce back at full speed.",
	},
	{
		Name = "Friction", Category = "Collisions", Default = 0.3, Min = 0, Max = 1,
		Description = "How much particles slow down when they slide along a surface.",
	},

	-- Performance ----------------------------------------------------------------
	{
		Name = "MaxParticles", Category = "Performance", Default = 200, Min = 1, Max = 2000,
		Description = "The most particles this emitter may have at once. (All effects together never go over 3000.)",
	},
	{
		Name = "MaxDistance", Category = "Performance", Default = 500, Min = 10, Max = 5000,
		Description = "Stops making new particles when the camera is farther away than this, in studs.",
	},

	-- Bursts from scripts (effect:Emit). Hidden: scripts set it, not people. ---
	{
		Name = "Burst", Category = "Emission", Default = "", Hidden = true,
		Description = "The latest burst a script asked for, as \"time|count\" (time = the shared server clock). One attribute, so a burst always arrives whole.",
	},
}

---------------------------------------------------------------------------
-- Enabled: every effect can be switched on and off (by the plugin or a script)
---------------------------------------------------------------------------

local ENABLED_TEXT = {
	Snow = "Turns this snow zone on or off. Off = no falling flakes and no piles (the pile's amount is kept for when it comes back).",
	Leaves = "Turns this leaves zone on or off.",
	Rain = "Turns this rain zone on or off, lightning included.",
	Fog = "Turns this fog zone on or off.",
	Water = "Turns the moving water on or off. Off = it's just the plain part again.",
	Waterfall = "Turns this waterfall on or off.",
	Weather = "Turns the Weather Director on or off. Off = zones stop following the weather and use their own settings.",
	Emitter = "Turns this emitter on or off. Off = it stops right away and its particles disappear.",
}

-- Put first, in the list's first category, so it's the top line in Properties.
for key, text in ENABLED_TEXT do
	local list = (Settings :: any)[key] :: { Setting }
	table.insert(list, 1, {
		Name = "Enabled", Category = list[1].Category, Default = true,
		Description = text .. " From a script: effect:Enable() / effect:Disable().",
	})
end

-- Is this effect switched on? (Missing = on, so effects from older versions keep working.)
function Settings.isEnabled(instance: Instance): boolean
	return instance:GetAttribute("Enabled") ~= false
end

---------------------------------------------------------------------------
-- Simple mode: the few settings shown before you click "Advanced"
---------------------------------------------------------------------------

local SIMPLE = {
	Snow = { "Intensity", "Snowfall", "FlakeSize", "FlakeColor", "MaxHeight", "SnowColor", "SnowMaterial" },
	Leaves = { "Intensity", "LeafRate", "LeafColors", "LeafSize", "LeafFallSpeed" },
	Rain = { "Intensity", "RainRate", "DropColor", "Lightning", "StrikeEvery", "BoltColor", "RainVolume" },
	Fog = { "Intensity", "FogColor", "FogTransparency", "Height", "FogShape" },
	Water = { "WaterTexture", "FlowAngle", "FlowSpeed", "WaveHeight" },
	Waterfall = { "FlowRate", "FlowSpeed", "WaterColor", "SplashStyle", "MistRate", "FoamRate", "FallVolume" },
	Weather = { "Preset", "WindDirection", "WindStrength", "Cycle", "ShowWindStreaks" },
	Emitter = { "Rate", "EmitShape", "Direction", "Spread", "Speed", "Lifetime", "Gravity", "ParticleShape", "ParticleSize", "EndSize", "ParticleColor", "ParticleMaterial" },
}

for key, names in SIMPLE do
	local list = (Settings :: any)[key] :: { Setting }
	table.insert(names, 1, "Enabled") -- every effect's on/off switch is always shown
	for _, name in names do
		for _, setting in list do
			if setting.Name == name then
				setting.Simple = true
			end
		end
	end
end

---------------------------------------------------------------------------
-- Presets: ready-made looks for each effect (the Preset menu in Properties)
---------------------------------------------------------------------------

export type Preset = { Name: string, Values: Values }

Settings.Presets = {
	Snow = {
		{ Name = "Light flurries", Values = { Intensity = 40, Snowfall = 10, FlakeSize = Vector3.new(0.6, 0.3, 0.6), FlakeFallSpeed = 7, MaxHeight = 0.5 } },
		{ Name = "Steady snow", Values = { Intensity = 100, Snowfall = 25, FlakeSize = Vector3.new(1, 0.5, 1), FlakeFallSpeed = 10, MaxHeight = 1 } },
		{ Name = "Heavy blizzard", Values = { Intensity = 100, Snowfall = 120, FlakeSize = Vector3.new(0.8, 0.4, 0.8), FlakeFallSpeed = 18, MaxHeight = 3 } },
		{ Name = "Big soft flakes", Values = { Intensity = 70, Snowfall = 20, FlakeSize = Vector3.new(1.6, 0.6, 1.6), FlakeFallSpeed = 5, FlakeSpin = 40 } },
	},
	Leaves = {
		{ Name = "Gentle autumn", Values = { Intensity = 60, LeafRate = 5, LeafFallSpeed = 9, LeafSway = 2.5, LeafSpin = 300 } },
		{ Name = "Windy autumn", Values = { Intensity = 100, LeafRate = 18, LeafFallSpeed = 14, LeafSway = 5, LeafSpin = 720 } },
		{ Name = "Cherry blossoms", Values = {
			Intensity = 80, LeafRate = 12, LeafSize = Vector3.new(0.6, 0.1, 0.6), LeafFallSpeed = 6, LeafSway = 3,
			LeafColors = ColorSequence.new(Color3.fromRGB(255, 196, 214), Color3.fromRGB(255, 236, 242)),
		} },
	},
	Rain = {
		{ Name = "Drizzle", Values = { Intensity = 35, RainRate = 250, DropSize = Vector3.new(0.1, 0.1, 1.4), DropFallSpeed = 60, Lightning = false } },
		{ Name = "Steady rain", Values = { Intensity = 100, RainRate = 450, DropSize = Vector3.new(0.15, 0.15, 2.4), DropFallSpeed = 90, Lightning = false } },
		{ Name = "Thunderstorm", Values = { Intensity = 100, RainRate = 700, DropFallSpeed = 110, Lightning = true, StrikeEvery = 8 } },
		{ Name = "Dry lightning", Values = { Intensity = 0, Lightning = true, StrikeEvery = 6 } },
	},
	Fog = {
		{ Name = "Low ground mist", Values = { Intensity = 70, Height = 0, HeightVariation = 2, PuffSize = Vector3.new(26, 2, 26), FogTransparency = 0.9 } },
		{ Name = "Thick fog bank", Values = { Intensity = 100, PuffRate = 10, Height = 2, HeightVariation = 10, PuffSize = Vector3.new(30, 8, 30), FogTransparency = 0.85 } },
		{ Name = "Spooky green", Values = { Intensity = 80, FogColor = Color3.fromRGB(150, 200, 140), FogTransparency = 0.85, Height = 1 } },
	},
	Water = {
		{ Name = "Still pond", Values = { FlowSpeed = 0, WaveHeight = 0.08, RippleRate = 0.6 } },
		{ Name = "Gentle river", Values = { FlowSpeed = 2, WaveHeight = 0.05, RippleRate = 0.3 } },
		{ Name = "Waterfall sheet", Values = { FlowAngle = 180, FlowSpeed = 8, WaveHeight = 0, RippleRate = 0 } },
	},
	Waterfall = {
		{ Name = "Trickle", Values = { FlowRate = 4, FlowSpeed = 4, SplashCount = 1, MistRate = 1, FoamRate = 2 } },
		{ Name = "Waterfall", Values = { FlowRate = 14, FlowSpeed = 8, SplashCount = 2, MistRate = 4, FoamRate = 6 } },
		{ Name = "Roaring falls", Values = { FlowRate = 30, FlowSpeed = 12, SplashCount = 3, MistRate = 10, FoamRate = 12, MistSize = 4 } },
	},
	Weather = {
		{ Name = "Calm day", Values = { Preset = "Clear", Cycle = false, WindStrength = 0.5 } },
		{ Name = "Stormy evening", Values = { Preset = "Thunderstorm", Cycle = false, WindStrength = 1.2 } },
		{ Name = "Changing weather", Values = { Cycle = true, HoldTime = 300 } },
	},
	Emitter = {
		{ Name = "Sparks", Values = {
			Rate = 40, EmitShape = "Box", Direction = "Up", Spread = 40, Speed = 28, Lifetime = 0.9, Randomness = 0.5,
			Gravity = 0.25, Drag = 0.5, Spin = 0, FaceMovement = true, ParticleShape = "Block",
			ParticleSize = Vector3.new(0.12, 0.12, 0.7), EndSize = 0.3, ParticleMaterial = Enum.Material.Neon,
			ParticleColor = ColorSequence.new(Color3.fromRGB(255, 230, 140), Color3.fromRGB(255, 90, 20)),
			ParticleTransparency = 0, FadeOut = true, Collide = true, Bounce = 0.5,
		} },
		{ Name = "Magic dust", Values = {
			Rate = 15, EmitShape = "Sphere", EmitFrom = "Inside", Spread = 180, Speed = 1.5, Lifetime = 3, Randomness = 0.6,
			Gravity = -0.01, Drag = 0.5, Spin = 0, FaceMovement = false, ParticleShape = "Ball",
			ParticleSize = Vector3.new(0.3, 0.3, 0.3), EndSize = 0, ParticleMaterial = Enum.Material.Neon,
			ParticleColor = ColorSequence.new(Color3.fromRGB(190, 120, 255), Color3.fromRGB(110, 230, 255)),
			ParticleTransparency = 0.1, FadeOut = true, Collide = false,
		} },
		{ Name = "Smoke puffs", Values = {
			Rate = 6, EmitShape = "Disc", Direction = "Up", Spread = 15, Speed = 4, Lifetime = 4, Randomness = 0.4,
			Gravity = -0.01, Drag = 0.4, Spin = 30, FaceMovement = false, ParticleShape = "Ball",
			ParticleSize = Vector3.new(2, 2, 2), EndSize = 3, ParticleMaterial = Enum.Material.SmoothPlastic,
			ParticleColor = ColorSequence.new(Color3.fromRGB(120, 120, 125), Color3.fromRGB(200, 200, 205)),
			ParticleTransparency = 0.35, FadeOut = true, Collide = false,
		} },
		{ Name = "Confetti burst", Values = {
			Rate = 0, EmitShape = "Box", Direction = "Up", Spread = 45, Speed = 35, Lifetime = 4, Randomness = 0.5,
			Gravity = 0.1, Drag = 1.5, Spin = 540, FaceMovement = false, ParticleShape = "Block",
			ParticleSize = Vector3.new(0.6, 0.05, 0.4), EndSize = 1, ParticleMaterial = Enum.Material.SmoothPlastic,
			ParticleColor = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 80, 80)),
				ColorSequenceKeypoint.new(0.33, Color3.fromRGB(255, 220, 60)),
				ColorSequenceKeypoint.new(0.66, Color3.fromRGB(80, 200, 255)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(180, 90, 255)),
			}),
			ParticleTransparency = 0, FadeOut = true, Collide = true, Bounce = 0.2,
		} },
		{ Name = "Fountain", Values = {
			Rate = 60, EmitShape = "Disc", Direction = "Up", Spread = 8, Speed = 30, Lifetime = 2.5, Randomness = 0.15,
			Gravity = 0.12, Drag = 0, Spin = 0, FaceMovement = true, ParticleShape = "Ball",
			ParticleSize = Vector3.new(0.4, 0.4, 0.4), EndSize = 0.6, ParticleMaterial = Enum.Material.Glass,
			ParticleColor = ColorSequence.new(Color3.fromRGB(120, 190, 255), Color3.fromRGB(220, 240, 255)),
			ParticleTransparency = 0.3, FadeOut = true, Collide = true, Bounce = 0.1,
		} },
	},
} :: { [string]: { Preset } }

---------------------------------------------------------------------------
-- Reading and writing settings
---------------------------------------------------------------------------

-- Returns the setting named `name` from `list`, or nil.
function Settings.find(list: { Setting }, name: string): Setting?
	for _, setting in list do
		if setting.Name == name then
			return setting
		end
	end
	return nil
end

-- Reads every setting from an instance's attributes.
-- Missing or wrong-type attributes fall back to the default, numbers are kept within
-- Min..Max (and must be real numbers), and text options must be one of the choices.
function Settings.read(instance: Instance, list: { Setting }): Values
	local values: Values = {}

	for _, setting in list do
		local value = instance:GetAttribute(setting.Name)

		if typeof(value) ~= typeof(setting.Default) then
			value = setting.Default
		elseif typeof(value) == "number" then
			if value ~= value then -- NaN
				value = setting.Default
			else
				value = math.clamp(value, setting.Min or -math.huge, setting.Max or math.huge)
			end
		elseif typeof(value) == "Vector3" then
			-- Sizes: every side kept within Min..Max (and NaN replaced by the default).
			local low, high = setting.Min or -math.huge, setting.Max or math.huge
			local default = setting.Default :: Vector3
			local function fix(number: number, fallback: number): number
				return if number ~= number then fallback else math.clamp(number, low, high)
			end
			value = Vector3.new(fix(value.X, default.X), fix(value.Y, default.Y), fix(value.Z, default.Z))
		elseif setting.Options and not table.find(setting.Options, value) then
			value = setting.Default
		elseif typeof(value) == "string" and #value > 200 then
			value = setting.Default -- no real texture name is this long
		end

		values[setting.Name] = value
	end

	return values
end

-- Settings from older versions, removed when an effect is opened or the game starts.
-- (Only removed from effects that don't use that name any more: rain still has SplashOrbs.)
local RETIRED = { "FillTime", "FlakeRate", "StartProgress", "SplashOrbs", "FlowDirection", "FallSpeed" }

-- Writes the default value of every setting the instance doesn't have yet.
-- Used by the plugin and server so every setting shows up in the Properties panel.
function Settings.fillMissing(instance: Instance, list: { Setting }): ()
	for _, name in RETIRED do
		if instance:GetAttribute(name) ~= nil and not Settings.find(list, name) then
			instance:SetAttribute(name, nil)
		end
	end

	for _, setting in list do
		if instance:GetAttribute(setting.Name) == nil then
			instance:SetAttribute(setting.Name, setting.Default)
		end
	end
end

return Settings
