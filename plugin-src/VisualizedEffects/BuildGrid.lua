--!strict
--[[
	BuildGrid
	=========
	The block grid behind Building mode. A shape is worked out cell by cell
	into a 3D grid (each cell: 0 = empty, 1 = main material, 2 = second
	material), and then the grid is packed into as few boxes as possible, so a
	solid 40×40×40 cube becomes one part instead of 64,000.

	    local grid = BuildGrid.new(sx, sy, sz)
	    grid:set(i, j, k, 1)
	    grid:hollow(1)                 -- keep only a 1-cell-thick skin
	    local boxes = grid:pack(keyOf) -- { {x0,y0,z0,x1,y1,z1,key}, ... }

	Cells are 0-based: i = 0..sx-1 (X), j = 0..sy-1 (Y, up), k = 0..sz-1 (Z).
	Long jobs call Yield.step() now and then, so Studio never freezes.
]]

export type Box = { number } -- { x0, y0, z0, x1, y1, z1, key } (inclusive cell ranges)

export type Grid = {
	SX: number,
	SY: number,
	SZ: number,
	Cells: buffer,
	get: (self: Grid, i: number, j: number, k: number) -> number,
	set: (self: Grid, i: number, j: number, k: number, value: number) -> (),
	fillBox: (self: Grid, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number, value: number) -> (),
	stampBall: (self: Grid, cx: number, cy: number, cz: number, radius: number, value: number) -> (),
	count: (self: Grid) -> number,
	hollow: (self: Grid, thickness: number) -> (),
	pack: (self: Grid, keyOf: ((i: number, j: number, k: number, value: number) -> number)?) -> { Box },
}

local BuildGrid = {}

---------------------------------------------------------------------------
-- Yielding: long loops call Yield.step(); every ~12 ms of work it waits a frame.
---------------------------------------------------------------------------

local Yield = {}
local lastYield = os.clock()
local BUDGET = 0.012

function Yield.step(): ()
	local now = os.clock()
	if now - lastYield > BUDGET then
		task.wait()
		lastYield = os.clock()
	end
end

function Yield.reset(): ()
	lastYield = os.clock()
end

BuildGrid.Yield = Yield

-- The largest grid we'll work out (cells). Bigger jobs are refused with a message.
BuildGrid.MAX_CELLS = 6_000_000

local Grid = {}
Grid.__index = Grid

function BuildGrid.new(sx: number, sy: number, sz: number): Grid
	sx, sy, sz = math.max(1, math.floor(sx)), math.max(1, math.floor(sy)), math.max(1, math.floor(sz))
	local total = sx * sy * sz
	if total > BuildGrid.MAX_CELLS then
		error(`That's {total} blocks to work out, more than the {BuildGrid.MAX_CELLS} limit. Use a bigger grid size or a smaller shape.`, 0)
	end
	local self = setmetatable({
		SX = sx,
		SY = sy,
		SZ = sz,
		Cells = buffer.create(total),
	}, Grid)
	return self :: any
end

function Grid.get(self: Grid, i: number, j: number, k: number): number
	if i < 0 or j < 0 or k < 0 or i >= self.SX or j >= self.SY or k >= self.SZ then
		return 0
	end
	return buffer.readu8(self.Cells, i + self.SX * (j + self.SY * k))
end

function Grid.set(self: Grid, i: number, j: number, k: number, value: number): ()
	if i < 0 or j < 0 or k < 0 or i >= self.SX or j >= self.SY or k >= self.SZ then
		return
	end
	buffer.writeu8(self.Cells, i + self.SX * (j + self.SY * k), value)
end

function Grid.fillBox(self: Grid, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number, value: number): ()
	x0, y0, z0 = math.max(x0, 0), math.max(y0, 0), math.max(z0, 0)
	x1, y1, z1 = math.min(x1, self.SX - 1), math.min(y1, self.SY - 1), math.min(z1, self.SZ - 1)
	for k = z0, z1 do
		for j = y0, y1 do
			local base = self.SX * (j + self.SY * k)
			for i = x0, x1 do
				buffer.writeu8(self.Cells, base + i, value)
			end
		end
		Yield.step()
	end
end

-- Fills every cell whose centre is within `radius` cells of (cx, cy, cz) (cell units, centres at +0.5).
function Grid.stampBall(self: Grid, cx: number, cy: number, cz: number, radius: number, value: number): ()
	local r2 = radius * radius
	for k = math.floor(cz - radius), math.ceil(cz + radius) do
		for j = math.floor(cy - radius), math.ceil(cy + radius) do
			for i = math.floor(cx - radius), math.ceil(cx + radius) do
				local dx, dy, dz = i + 0.5 - cx, j + 0.5 - cy, k + 0.5 - cz
				if dx * dx + dy * dy + dz * dz <= r2 then
					self:set(i, j, k, value)
				end
			end
		end
	end
end

function Grid.count(self: Grid): number
	local n = 0
	for index = 0, buffer.len(self.Cells) - 1 do
		if buffer.readu8(self.Cells, index) ~= 0 then
			n += 1
		end
	end
	return n
end

-- Keeps only the cells within `thickness` steps of the outside (or of the grid's edge).
function Grid.hollow(self: Grid, thickness: number): ()
	thickness = math.max(1, math.floor(thickness))
	local sx, sy, sz = self.SX, self.SY, self.SZ
	local cells = self.Cells
	local total = sx * sy * sz
	local dist = buffer.create(total) -- 0 = not reached yet
	local queue: { number } = {}
	local head = 1
	local layer = sx * sy

	local function filled(i: number, j: number, k: number): boolean
		if i < 0 or j < 0 or k < 0 or i >= sx or j >= sy or k >= sz then
			return false
		end
		return buffer.readu8(cells, i + sx * (j + sy * k)) ~= 0
	end

	-- Seeds: filled cells that touch the outside.
	for k = 0, sz - 1 do
		for j = 0, sy - 1 do
			for i = 0, sx - 1 do
				local index = i + sx * (j + sy * k)
				if buffer.readu8(cells, index) ~= 0 then
					if not (filled(i - 1, j, k) and filled(i + 1, j, k) and filled(i, j - 1, k) and filled(i, j + 1, k) and filled(i, j, k - 1) and filled(i, j, k + 1)) then
						buffer.writeu8(dist, index, 1)
						table.insert(queue, index)
					end
				end
			end
		end
		Yield.step()
	end

	-- Walk inwards up to `thickness` steps.
	while head <= #queue do
		local index = queue[head]
		head += 1
		local d = buffer.readu8(dist, index)
		if d >= thickness then
			continue
		end
		local i = index % sx
		local j = (index // sx) % sy
		local k = index // layer
		local function visit(ni: number, nj: number, nk: number)
			if ni < 0 or nj < 0 or nk < 0 or ni >= sx or nj >= sy or nk >= sz then
				return
			end
			local n = ni + sx * (nj + sy * nk)
			if buffer.readu8(cells, n) ~= 0 and buffer.readu8(dist, n) == 0 then
				buffer.writeu8(dist, n, d + 1)
				table.insert(queue, n)
			end
		end
		visit(i - 1, j, k)
		visit(i + 1, j, k)
		visit(i, j - 1, k)
		visit(i, j + 1, k)
		visit(i, j, k - 1)
		visit(i, j, k + 1)
		if head % 20000 == 0 then
			Yield.step()
		end
	end

	-- Everything not reached is inside: empty it.
	for index = 0, total - 1 do
		if buffer.readu8(dist, index) == 0 then
			buffer.writeu8(cells, index, 0)
		end
	end
end

-- Packs the filled cells into boxes. keyOf(i, j, k, value) decides which cells may share a
-- box (same key = same material); by default the cell value itself.
function Grid.pack(self: Grid, keyOf: ((i: number, j: number, k: number, value: number) -> number)?): { Box }
	local sx, sy, sz = self.SX, self.SY, self.SZ
	local total = sx * sy * sz
	local keys = buffer.create(total * 2) -- u16 key per cell, 0 = empty / already used
	local cells = self.Cells

	for k = 0, sz - 1 do
		for j = 0, sy - 1 do
			for i = 0, sx - 1 do
				local index = i + sx * (j + sy * k)
				local value = buffer.readu8(cells, index)
				if value ~= 0 then
					local key = if keyOf then keyOf(i, j, k, value) else value
					buffer.writeu16(keys, index * 2, math.clamp(key, 1, 65535))
				end
			end
		end
		Yield.step()
	end

	local function keyAt(i: number, j: number, k: number): number
		return buffer.readu16(keys, (i + sx * (j + sy * k)) * 2)
	end

	local boxes: { Box } = {}
	for k = 0, sz - 1 do
		for j = 0, sy - 1 do
			for i = 0, sx - 1 do
				local key = keyAt(i, j, k)
				if key == 0 then
					continue
				end
				-- Grow along X...
				local x1 = i
				while x1 + 1 < sx and keyAt(x1 + 1, j, k) == key do
					x1 += 1
				end
				-- ...then along Z, a whole row at a time...
				local z1 = k
				while z1 + 1 < sz do
					local ok = true
					for x = i, x1 do
						if keyAt(x, j, z1 + 1) ~= key then
							ok = false
							break
						end
					end
					if not ok then
						break
					end
					z1 += 1
				end
				-- ...then up along Y, a whole slab at a time.
				local y1 = j
				while y1 + 1 < sy do
					local ok = true
					for z = k, z1 do
						for x = i, x1 do
							if keyAt(x, y1 + 1, z) ~= key then
								ok = false
								break
							end
						end
						if not ok then
							break
						end
					end
					if not ok then
						break
					end
					y1 += 1
				end
				-- Mark the box as used.
				for z = k, z1 do
					for y = j, y1 do
						local base = sx * (y + sy * z)
						for x = i, x1 do
							buffer.writeu16(keys, (base + x) * 2, 0)
						end
					end
				end
				table.insert(boxes, { i, j, k, x1, y1, z1, key })
			end
		end
		Yield.step()
	end
	return boxes
end

return BuildGrid
