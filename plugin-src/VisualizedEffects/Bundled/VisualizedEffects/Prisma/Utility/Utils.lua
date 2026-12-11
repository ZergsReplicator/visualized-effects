--!strict

local random = Random.new()

local cachedCameraPos: Vector3?

const Utils = {}

function Utils.GetCameraPosition(): Vector3?
	if not cachedCameraPos then
		local camera = workspace.CurrentCamera
		
		if camera then
			cachedCameraPos = camera.CFrame.Position
			
			task.defer(function()
				cachedCameraPos = nil
			end)
		end
	end
	
	return cachedCameraPos
end

function Utils.GetCFrame(target: Vector3 | CFrame | BasePart | Model | Attachment | Bone | Camera): CFrame?
	if typeof(target) == "Instance" then
		if target:IsA("BasePart") then
			return target.CFrame
		elseif target:IsA("Model") then
			local primaryPart = target.PrimaryPart
			return primaryPart and primaryPart.CFrame
		elseif target:IsA("Attachment") or target:IsA("Bone") then
			return target.WorldCFrame
		end
	elseif typeof(target) == "Vector3" then
		return CFrame.new(target)
	elseif typeof(target) == "CFrame" then
		return target
	end
	
	return nil
end

function Utils.GetPosition(target: Vector3 | CFrame | BasePart | Attachment | Bone | Camera): Vector3?
	if typeof(target) == "Instance" then
		if target:IsA("Attachment") or target:IsA("Bone") then
			return target.WorldPosition
		elseif target:IsA("Model") then
			local primaryPart = target.PrimaryPart
			return primaryPart and primaryPart.Position
		else
			return target.CFrame.Position
		end
	elseif typeof(target) == "CFrame" then
		return target.Position
	elseif typeof(target) == "Vector3" then
		return target
	else
		return nil
	end
end

function Utils.GetSize(target: Vector3 | BasePart | Model | Attachment | Bone): Vector3?
	if typeof(target) == "Instance" then
		if target:IsA("Attachment") or target:IsA("Bone") then
			return Vector3.zero
		elseif target:IsA("Model") then
			local primaryPart = target.PrimaryPart
			return primaryPart and primaryPart.Size
		else
			return target.Size
		end
	elseif typeof(target) == "Vector3" then
		return target
	end
	
	return nil
end

function Utils.PointOnNumberSequence(sequence: NumberSequence | number, t: number): number
	if typeof(sequence) == "number" then
		return sequence
	elseif t <= 0 then
		return sequence.Keypoints[1].Value
	elseif t >= 1 then
		return sequence.Keypoints[#sequence.Keypoints].Value
	end
	
	for i = 1, #sequence.Keypoints - 1 do
		local keypoint = sequence.Keypoints[i]
		local nextKeypoint = sequence.Keypoints[i + 1]
		
		if t >= keypoint.Time and t < nextKeypoint.Time then
			local alpha = (t - keypoint.Time) / (nextKeypoint.Time - keypoint.Time)
			return keypoint.Value + (nextKeypoint.Value - keypoint.Value) * alpha
		end
	end
	
	return 0
end

function Utils.PointOnColorSequence(sequence: ColorSequence | Color3, t: number): Color3
	if typeof(sequence) == "Color3" then
		return sequence
	elseif t <= 0 then
		return sequence.Keypoints[1].Value
	elseif t >= 1 then
		return sequence.Keypoints[#sequence.Keypoints].Value
	end
	
	for i = 1, #sequence.Keypoints - 1 do
		local keypoint = sequence.Keypoints[i]
		local nextKeypoint = sequence.Keypoints[i + 1]
		
		if t >= keypoint.Time and t < nextKeypoint.Time then
			local alpha = (t - keypoint.Time) / (nextKeypoint.Time - keypoint.Time)
			return Color3.new(
				(nextKeypoint.Value.R - keypoint.Value.R) * alpha + keypoint.Value.R,
				(nextKeypoint.Value.G - keypoint.Value.G) * alpha + keypoint.Value.G,
				(nextKeypoint.Value.B - keypoint.Value.B) * alpha + keypoint.Value.B
			)
		end
	end
	
	return Color3.new()
end

function Utils.GetSizeVectorAt(size: number | Vector3 | NumberSequence | {NumberSequence | number}, at: number): Vector3
	if typeof(size) == "Vector3" then
		return size
	elseif typeof(size) == "number" then
		return Vector3.new(size, size, size)
	elseif typeof(size) == "NumberSequence" then
		local point = Utils.PointOnNumberSequence(size, at)
		return Vector3.new(point, point, point)
	elseif typeof(size) == "table" then
		return Vector3.new(
			Utils.PointOnNumberSequence(size[1], at),
			Utils.PointOnNumberSequence(size[2], at),
			Utils.PointOnNumberSequence(size[3], at)
		)
	else
		return Vector3.one
	end
end

function Utils.GetScaleAt(scale: number | Vector3 | NumberSequence | {NumberSequence | number}, at: number): number
	if typeof(scale) == "number" then
		return scale
	elseif typeof(scale) == "Vector3" then
		return math.max(scale.X, scale.Y, scale.Z)
	elseif typeof(scale) == "NumberSequence" then
		return Utils.PointOnNumberSequence(scale, at)
	elseif typeof(scale) == "table" then
		return math.max(
			Utils.PointOnNumberSequence(scale[1], at),
			Utils.PointOnNumberSequence(scale[2], at),
			Utils.PointOnNumberSequence(scale[3], at)
		)
	else
		return 1
	end
end

function Utils.ConvertNumberSequence(sequence : number | NumberSequence): NumberSequence | number
	if typeof(sequence) == "number" then return sequence end
	
	local keypoints = {}
	local envelopeMult = random:NextNumber(-1, 1)
	
	for _, keypoint in sequence.Keypoints do
		local value = keypoint.Value + keypoint.Envelope * envelopeMult
		table.insert(keypoints, NumberSequenceKeypoint.new(keypoint.Time, value))
	end
	
	return NumberSequence.new(keypoints)
end

function Utils.SimplifyVectorSequence(x: number | NumberSequence, y: number | NumberSequence, z: number | NumberSequence
): number | NumberSequence | Vector3 | {number | NumberSequence}?
	local function SimplifySequence(sequence: number | NumberSequence): number | NumberSequence
		if typeof(sequence) == "number" then return sequence end
		
		local isEqual = true
		local first: number
		
		for _, keypoint in sequence.Keypoints do
			if not first then
				first = keypoint.Value
			end
			
			if keypoint.Envelope > 0 or keypoint.Value ~= first then
				isEqual = false
				break
			end
		end
		
		return isEqual and first or sequence
	end
	
	x = SimplifySequence(x)
	y = SimplifySequence(y)
	z = SimplifySequence(z)
	
	if x == y and y == z then
		return x
	else
		if typeof(x) == "number" and typeof(y) == "number" and typeof(z) == "number" then
			return Vector3.new(x, y, z)
		else
			return {x, y, z}
		end
	end
end

function Utils.RandomInRange(range: number | NumberRange): number
	if typeof(range) == "number" then
		return range
	else
		return random:NextNumber(range.Min, range.Max)
	end
end

return Utils
