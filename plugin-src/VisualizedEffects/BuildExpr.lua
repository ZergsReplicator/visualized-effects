--!strict
--[[
	BuildExpr
	=========
	Turns a formula typed by the user into a fast function, for the Formula
	shape and the /gen command. (Plugins can't run typed-in code, so this is a
	small calculator of its own.)

	    local f = BuildExpr.compile("x^2 + z^2 < 1 - y")
	    f(x, y, z, i, j, k)  --> true / false

	  Numbers and  x y z (each -1..1 across the box), i j k (block index from
	  0), r (distance from the centre), pi, e
	  + - * / % ^   < <= > >= == ~= !=   and or not  (also && || !)
	  sin cos tan asin acos atan atan2 sqrt abs floor ceil round min max
	  clamp exp log pow sign noise(x, y, z) frac
	A result counts as "fill this block" when it's true or above 0.
]]

local BuildExpr = {}

type Node = (vars: { number }) -> number

local VAR_INDEX = { x = 1, y = 2, z = 3, i = 4, j = 5, k = 6, r = 7 }
local CONSTANTS = { pi = math.pi, e = math.exp(1), tau = math.pi * 2 }

local FUNCTIONS: { [string]: (...number) -> number } = {
	sin = math.sin, cos = math.cos, tan = math.tan,
	asin = function(v) return math.asin(math.clamp(v, -1, 1)) end,
	acos = function(v) return math.acos(math.clamp(v, -1, 1)) end,
	atan = math.atan, atan2 = math.atan2,
	sqrt = function(v) return math.sqrt(math.max(v, 0)) end,
	abs = math.abs, floor = math.floor, ceil = math.ceil, round = math.round,
	min = math.min, max = math.max,
	clamp = function(v, lo, hi) return math.clamp(v, math.min(lo, hi), math.max(lo, hi)) end,
	exp = math.exp,
	log = function(v) return math.log(math.max(v, 1e-12)) end,
	pow = function(a, b) return a ^ b end,
	sign = math.sign,
	noise = function(a, b, c) return math.noise(a or 0, b or 0, c or 0) end,
	frac = function(v) return v - math.floor(v) end,
}

local function truth(v: number): number
	return if v > 0 then 1 else 0
end

-- Splits the text into tokens: { kind, value }.
local function tokenize(text: string): { { any } }
	local tokens = {}
	local i = 1
	local n = #text
	while i <= n do
		local ch = string.sub(text, i, i)
		if string.match(ch, "%s") then
			i += 1
		elseif string.match(ch, "[%d%.]") then
			local number = string.match(text, "^%d*%.?%d+[eE][%+%-]?%d+", i) or string.match(text, "^%d*%.?%d*", i)
			local value = tonumber(number)
			if not value then
				error(`"{number}" isn't a number`, 0)
			end
			table.insert(tokens, { "num", value })
			i += #(number :: string)
		elseif string.match(ch, "[%a_]") then
			local word = string.match(text, "^[%a_][%w_]*", i) :: string
			table.insert(tokens, { "word", string.lower(word) })
			i += #word
		else
			local two = string.sub(text, i, i + 1)
			if two == "<=" or two == ">=" or two == "==" or two == "~=" or two == "!=" or two == "&&" or two == "||" or two == "**" then
				table.insert(tokens, { "op", two })
				i += 2
			elseif string.match(ch, "[%+%-%*/%%%^<>%(%),!=]") then
				table.insert(tokens, { "op", ch })
				i += 1
			else
				error(`Unexpected "{ch}" in the formula`, 0)
			end
		end
	end
	table.insert(tokens, { "end", "" })
	return tokens
end

-- Precedence climbing parser that builds closures.
local function parse(tokens: { { any } }): Node
	local pos = 1

	local function peek(): { any }
		return tokens[pos]
	end
	local function take(): { any }
		local token = tokens[pos]
		pos += 1
		return token
	end
	local function isOp(value: string): boolean
		local token = tokens[pos]
		return (token[1] == "op" or token[1] == "word") and token[2] == value
	end
	local function expect(value: string)
		if not isOp(value) then
			error(`Expected "{value}" in the formula`, 0)
		end
		pos += 1
	end

	local parseOr: () -> Node

	local function parseAtom(): Node
		local token = take()
		local kind, value = token[1], token[2]
		if kind == "num" then
			local v = value :: number
			return function() return v end
		elseif kind == "op" and value == "(" then
			local inner = parseOr()
			expect(")")
			return inner
		elseif kind == "word" then
			local name = value :: string
			if isOp("(") then
				local fn = FUNCTIONS[name]
				if not fn then
					error(`There's no function called "{name}"`, 0)
				end
				pos += 1
				local args: { Node } = {}
				if not isOp(")") then
					table.insert(args, parseOr())
					while isOp(",") do
						pos += 1
						table.insert(args, parseOr())
					end
				end
				expect(")")
				local count = #args
				if count == 1 then
					local a = args[1]
					return function(vars) return fn(a(vars)) end
				elseif count == 2 then
					local a, b = args[1], args[2]
					return function(vars) return fn(a(vars), b(vars)) end
				elseif count == 3 then
					local a, b, c = args[1], args[2], args[3]
					return function(vars) return fn(a(vars), b(vars), c(vars)) end
				end
				return function(vars)
					local values = table.create(count)
					for index, arg in args do
						values[index] = arg(vars)
					end
					return fn(table.unpack(values))
				end
			end
			local index = VAR_INDEX[name]
			if index then
				return function(vars) return vars[index] end
			end
			local constant = CONSTANTS[name]
			if constant then
				return function() return constant end
			end
			if name == "true" then
				return function() return 1 end
			elseif name == "false" then
				return function() return 0 end
			end
			error(`Unknown name "{name}" (use x, y, z, i, j, k, r)`, 0)
		end
		error(if kind == "end" then "The formula ends too early" else `Unexpected "{value}"`, 0)
	end

	local function parseUnary(): Node
		if isOp("-") then
			pos += 1
			local inner = parseUnary()
			return function(vars) return -inner(vars) end
		elseif isOp("+") then
			pos += 1
			return parseUnary()
		elseif isOp("!") or isOp("not") then
			pos += 1
			local inner = parseUnary()
			return function(vars) return if inner(vars) > 0 then 0 else 1 end
		end
		return parseAtom()
	end

	local function parsePower(): Node
		local base = parseUnary()
		if isOp("^") or isOp("**") then
			pos += 1
			local exponent = parsePower() -- right-associative
			return function(vars)
				local b = base(vars)
				local result = b ^ exponent(vars)
				return if result ~= result then -(math.abs(b) ^ exponent(vars)) else result
			end
		end
		return base
	end

	local function parseProduct(): Node
		local left = parsePower()
		while isOp("*") or isOp("/") or isOp("%") do
			local op = take()[2]
			local a, b = left, parsePower()
			if op == "*" then
				left = function(vars) return a(vars) * b(vars) end
			elseif op == "/" then
				left = function(vars)
					local d = b(vars)
					return if d == 0 then 0 else a(vars) / d
				end
			else
				left = function(vars)
					local d = b(vars)
					return if d == 0 then 0 else a(vars) % d
				end
			end
		end
		return left
	end

	local function parseSum(): Node
		local left = parseProduct()
		while isOp("+") or isOp("-") do
			local op = take()[2]
			local a, b = left, parseProduct()
			if op == "+" then
				left = function(vars) return a(vars) + b(vars) end
			else
				left = function(vars) return a(vars) - b(vars) end
			end
		end
		return left
	end

	local function parseCompare(): Node
		local left = parseSum()
		while isOp("<") or isOp(">") or isOp("<=") or isOp(">=") or isOp("==") or isOp("~=") or isOp("!=") or isOp("=") do
			local op = take()[2]
			local a, b = left, parseSum()
			if op == "<" then
				left = function(vars) return if a(vars) < b(vars) then 1 else 0 end
			elseif op == ">" then
				left = function(vars) return if a(vars) > b(vars) then 1 else 0 end
			elseif op == "<=" then
				left = function(vars) return if a(vars) <= b(vars) then 1 else 0 end
			elseif op == ">=" then
				left = function(vars) return if a(vars) >= b(vars) then 1 else 0 end
			elseif op == "==" or op == "=" then
				left = function(vars) return if math.abs(a(vars) - b(vars)) < 1e-9 then 1 else 0 end
			else
				left = function(vars) return if math.abs(a(vars) - b(vars)) >= 1e-9 then 1 else 0 end
			end
		end
		return left
	end

	local function parseAnd(): Node
		local left = parseCompare()
		while isOp("and") or isOp("&&") do
			pos += 1
			local a, b = left, parseCompare()
			left = function(vars) return if a(vars) > 0 and b(vars) > 0 then 1 else 0 end
		end
		return left
	end

	parseOr = function(): Node
		local left = parseAnd()
		while isOp("or") or isOp("||") do
			pos += 1
			local a, b = left, parseAnd()
			left = function(vars) return if a(vars) > 0 or b(vars) > 0 then 1 else 0 end
		end
		return left
	end

	local root = parseOr()
	if peek()[1] ~= "end" then
		error(`Unexpected "{peek()[2]}" after the end of the formula`, 0)
	end
	return root
end

-- Compiles a formula. Returns a function (x, y, z, i, j, k) -> boolean, or nil and a message.
function BuildExpr.compile(text: string): (((number, number, number, number, number, number) -> boolean)?, string?)
	if string.match(text, "^%s*$") then
		return nil, "Type a formula, like  x^2 + y^2 + z^2 < 1"
	end
	local ok, result = pcall(function()
		return parse(tokenize(text))
	end)
	if not ok then
		return nil, `Formula problem: {result}`
	end
	local root = result :: Node
	local vars = table.create(7, 0)
	local fn = function(x: number, y: number, z: number, i: number, j: number, k: number): boolean
		vars[1], vars[2], vars[3], vars[4], vars[5], vars[6] = x, y, z, i, j, k
		vars[7] = math.sqrt(x * x + y * y + z * z)
		local value = root(vars)
		return value == value and value > 0
	end
	-- Try it once so mistakes like calling a function wrongly show up now.
	local tried, problem = pcall(fn, 0.1, 0.2, 0.3, 1, 2, 3)
	if not tried then
		return nil, `Formula problem: {problem}`
	end
	return fn, nil
end

-- (Exposed for the truthiness rule in the docs above.)
BuildExpr.truth = truth

return BuildExpr
