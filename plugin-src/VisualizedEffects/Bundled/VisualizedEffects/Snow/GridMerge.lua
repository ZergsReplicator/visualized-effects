--!strict
--[[
	GridMerge
	=========
	Turns a grid of snow heights into as few rectangles as possible.

	Example (numbers are layers of snow):

	    2 2 2 1          [ 2 2 2 ] [1]
	    2 2 2 1    -->   [ 2 2 2 ] [1]      3 parts instead of 12
	    3 3 3 3          [ 3 3 3 3 ]

	This is called "greedy meshing": start at a square, grow right as far as the
	height matches, then grow down as far as the whole row matches.
]]

export type Rectangle = {
	Column: number, -- first column (1-based)
	Row: number, -- first row (1-based)
	Width: number, -- in squares
	Depth: number, -- in squares
	Height: number, -- in layers
}

local GridMerge = {}

-- `heights` is a flat list: the square at (column, row) is heights[column + (row - 1) * columns].
-- Squares with height 0 are skipped.
function GridMerge.rectangles(heights: { number }, columns: number, rows: number): { Rectangle }
	local used: { boolean } = table.create(columns * rows, false)
	local rectangles: { Rectangle } = {}

	local function isFree(index: number, height: number): boolean
		return not used[index] and heights[index] == height
	end

	for row = 1, rows do
		for column = 1, columns do
			local start = column + (row - 1) * columns
			local height = heights[start]

			if height > 0 and not used[start] then
				-- 1. Grow to the right.
				local width = 1
				while column + width <= columns and isFree(start + width, height) do
					width += 1
				end

				-- 2. Grow downward while the whole next row matches.
				local depth = 1
				while row + depth <= rows do
					local rowStart = start + depth * columns
					local rowMatches = true
					for step = 0, width - 1 do
						if not isFree(rowStart + step, height) then
							rowMatches = false
							break
						end
					end
					if not rowMatches then
						break
					end
					depth += 1
				end

				-- 3. Mark the squares as taken.
				for dRow = 0, depth - 1 do
					for dColumn = 0, width - 1 do
						used[start + dRow * columns + dColumn] = true
					end
				end

				table.insert(rectangles, {
					Column = column,
					Row = row,
					Width = width,
					Depth = depth,
					Height = height,
				})
			end
		end
	end

	return rectangles
end

return GridMerge
