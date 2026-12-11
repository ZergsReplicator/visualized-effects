--!strict
--[[
	SnowMath
	========
	The small bit of math that decides when each snow block appears.

	The idea: every flake that lands on a square has a chance (StickChance) to
	become a snow block on that square. Blocks stack, up to MaxHeight.

	How every player sees the SAME blocks without the server doing heavy work:
	  1. The server picks one random Seed when it starts.
	  2. The server keeps ONE number per zone, Progress, and raises it once a second.
	     Progress = how many flakes have landed per square stud, on average.
	  3. Each square uses (Seed, its position) to roll its own dice, which say at
	     what Progress its 1st, 2nd, 3rd... block arrives. Same dice on every
	     computer, so every player sees the same blocks appear in the same places.

	Melting just runs Progress backwards: the newest blocks disappear first.
]]

local SnowMath = {}

-- Snowfall is measured in flakes per second on every 100 x 100 stud area.
SnowMath.SNOWFALL_AREA = 100 * 100

-- How wide (studs) the big drifts are (areas that catch a bit more or less snow).
local DRIFT_SCALE = 24
-- How wide (studs) the patches are that new blocks gather into (see Clumping).
local PATCH_SCALE = 6

local TWO_POW_32 = 4294967296

-- Safety limit on stacked blocks (memory and part count grow with it).
local MAX_LAYERS = 16

-- How many blocks can stack on one square.
function SnowMath.maxLayers(settings: { [string]: any }): number
	return math.clamp(math.floor(settings.MaxHeight / settings.LayerHeight + 1e-6), 1, MAX_LAYERS)
end

-- How much Progress goes up per second while it snows.
function SnowMath.snowfallRate(settings: { [string]: any }): number
	return settings.Snowfall * (settings.Intensity / 100) / SnowMath.SNOWFALL_AREA
end

-- The Progress at which almost every open square is full. Snowing stops adding
-- past this point, and melting starts from here (so it never "melts nothing" for hours).
function SnowMath.fullAmount(settings: { [string]: any }): number
	local layers = SnowMath.maxLayers(settings)
	local squareArea = settings.CellSize * settings.CellSize
	local stickChance = math.max(settings.StickChance, 0.01)
	-- Average blocks per square = Progress * area * stickChance. A little over the
	-- max fills nearly every square (the hollows of the drifts stay a bit lower).
	return (layers + math.sqrt(layers)) / (squareArea * stickChance)
end

-- How much Progress goes down per second while it melts.
function SnowMath.meltRate(settings: { [string]: any }): number
	return SnowMath.fullAmount(settings) / math.max(settings.MeltTime, 1)
end

-- How strongly this spot collects snow: around 1, higher in drifts, lower in hollows.
-- Smooth noise, so neighbouring squares are similar (looks like real drifts).
function SnowMath.driftFactor(position: Vector3, seed: number, unevenness: number): number
	local seedShift = (seed % 997) + 0.371 -- math.noise is always 0 on whole numbers, so shift off them
	local drift = math.noise(
		position.X / DRIFT_SCALE + seedShift,
		position.Z / DRIFT_SCALE - seedShift,
		position.Y / DRIFT_SCALE
	)
	return math.clamp(1 + drift * unevenness * 1.2, 0.35, 1.65)
end

-- A random-number generator that gives the same numbers for the same square on
-- every computer. Positions are rounded to 1/8 stud (with an offset so typical
-- grid positions never sit right on a rounding edge).
function SnowMath.squareDice(position: Vector3, seed: number): Random
	local x = math.floor(position.X * 8 + 0.37)
	local y = math.floor(position.Y * 8 + 0.37)
	local z = math.floor(position.Z * 8 + 0.37)

	-- Mix the numbers into one. Plain arithmetic (no floating rounding), kept in 32 bits.
	local hash = (x * 73856093) % TWO_POW_32
	hash = bit32.bxor(hash, (y * 19349663) % TWO_POW_32)
	hash = bit32.bxor(hash, (z * 83492791) % TWO_POW_32)
	hash = bit32.bxor(hash, seed % TWO_POW_32)
	return Random.new(hash)
end

-- Fills out[first + 1 .. first + layers] with the Progress at which each block
-- arrives on one square, in increasing order.
--   catchRate = flakes this square catches per 1 Progress (its area, drift and slope)
--   clumping  = 0..1, how much the dice follow smooth patches instead of pure chance.
--               Patches look natural and merge into far fewer parts.
function SnowMath.rollArrivals(
	dice: Random,
	position: Vector3,
	seed: number,
	catchRate: number,
	stickChance: number,
	clumping: number,
	layers: number,
	out: { number },
	first: number
): ()
	local blockRate = math.max(catchRate * stickChance, 1e-6)
	local seedShift = (seed % 991) + 0.613
	local arrival = 0

	for layer = 1, layers do
		local chance = dice:NextNumber()

		if clumping > 0 then
			-- A smooth 0..1 value: similar for neighbouring squares, different per layer.
			local patch = math.noise(
				position.X / PATCH_SCALE + seedShift,
				position.Z / PATCH_SCALE - seedShift,
				layer * 3.17 + position.Y / PATCH_SCALE
			)
			local smooth = math.clamp(0.5 + patch * 1.1, 0.001, 0.999)
			chance = chance * (1 - clumping) + smooth * clumping
		end

		-- Waiting time between random events (an exponential distribution).
		arrival += -math.log(1 - chance) / blockRate
		out[first + layer] = arrival
	end
end

-- How many blocks a square has at this Progress.
function SnowMath.layersAt(arrivals: { number }, first: number, layers: number, progress: number): number
	local count = 0
	for layer = 1, layers do
		if arrivals[first + layer] > progress then
			break
		end
		count = layer
	end
	return count
end

return SnowMath
