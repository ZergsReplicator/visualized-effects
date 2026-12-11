--!strict
--!native
--!optimize 2

const Frustum = require("./Frustum")
const Geometry = require("./Geometry")

export type Octree = {
	AddNode: (self: Octree, object: any, cframe: CFrame, size: Vector3?) -> Node,
	UpdateNode: (self: Octree, node: Node, cframe: CFrame?, size: Vector3?) -> (),
	RemoveNode: (self: Octree, node: Node) -> (),
	_ForEachVoxelInBounds: (self: Octree, p0: Vector3, p1: Vector3, createVoxels: boolean?, callback: (Voxel) -> ()) -> (),
	GetNodesInBounds: (self: Octree, p0: Vector3, p1: Vector3) -> {Node},
	ForEachNodeInBounds: (self: Octree, p0: Vector3, p1: Vector3, callback: (Node) -> ()) -> (),
	GetNodesInRadius: (self: Octree, position: Vector3, radius: number) -> {Node},
	ForEachNodeInRadius: (self: Octree, position: Vector3, radius: number, callback: (Node) -> ()) -> (),
	GetNodesInFrustum: (self: Octree, frustum: Frustum) -> {Node},
	ForEachNodeInFrustum: (self: Octree, frustum: Frustum, callback: (Node) -> ()) -> (),
	
	Voxels: {[Vector3]: Voxel},
	_MaxDepth: number,
	_VoxelSizes: {number},
	_VoxelRadii: {number},
}

type Voxel = {
	Parent: Voxel,
	Key: Vector3,
	Center: Vector3,
	Voxels: {Voxel}?,
	Nodes: {Node}?
}

export type Node = {
	Object: any,
	CFrame: CFrame,
	Size: Vector3,
	_MinVoxel: Vector3?,
	_MaxVoxel: Vector3?,
	_MinPos: Vector3?,
	_MaxPos: Vector3?,
	_QueryId: number
}

type Frustum = Frustum.Frustum

const CORNER_VECTORS = {
	vector.create(1, 1, 1),
	vector.create(1, 1, -1),
	vector.create(1, -1, 1),
	vector.create(1, -1, -1),
	vector.create(-1, 1, 1),
	vector.create(-1, 1, -1),
	vector.create(-1, -1, 1),
	vector.create(-1, -1, -1),
}

local queryId = 0

local function RoundToVoxel(position: Vector3, voxelSize: number): Vector3
	return vector.create(
		math.round(position.X / voxelSize),
		math.round(position.Y / voxelSize),
		math.round(position.Z / voxelSize)
	) :: any
end

const Octree = {}
Octree.__index = Octree

--[=[ 
	Returns a new Octree.
]=]
function Octree.new(maxVoxelSize: number?, maxDepth: number?): Octree
	maxVoxelSize = maxVoxelSize or 512
	maxDepth = maxDepth or 3
	
	local voxelSizes, voxelRadii = table.create(maxDepth), table.create(maxDepth)
	
	for i = 1, maxDepth do
		voxelSizes[i] = maxVoxelSize / 2 ^ (i - 1)
		voxelRadii[i] = math.sqrt((voxelSizes[i] :: number / 2) ^ 2 * 3)
	end
	
	return setmetatable({
		Voxels = {},
		_MaxDepth = maxDepth,
		_VoxelSizes = voxelSizes,
		_VoxelRadii = voxelRadii
	}, Octree) :: Octree
end

--[=[ 
	Adds a new node to the octree, inserting it into all voxels it intersects.
]=]
function Octree.AddNode(self: Octree, object: any, cframe: CFrame, size: Vector3?): Node
	local node: Node = {
		Object = object,
		CFrame = cframe,
		Size = size or vector.zero :: any,
		_QueryId = -1
	}
	
	self:UpdateNode(node, cframe, size)
	return node
end

--[=[ 
	Updates a node's position and/or size, adding it to voxels it intersects and removing it from those it no longer does.
]=]
function Octree.UpdateNode(self: Octree, node: Node, cframe: CFrame?, size: Vector3?): ()
	cframe = cframe or node.CFrame
	size = size or node.Size
	
	local pos, right, up, look = cframe.Position, cframe.RightVector, cframe.UpVector, cframe.LookVector
	local halfSize = size / 2
	
	local e = vector.abs(right :: any) * halfSize.X +
		vector.abs(up :: any) * halfSize.Y +
		vector.abs(look :: any) * halfSize.Z :: any
	
	local minPos, maxPos = pos - e, pos + e
	local minSize = self._VoxelSizes[self._MaxDepth]
	local minVoxel, maxVoxel = RoundToVoxel(minPos, minSize), RoundToVoxel(maxPos, minSize)
	
	if minVoxel ~= node._MinVoxel or maxVoxel ~= node._MaxVoxel then
		self:RemoveNode(node)
		
		self:_ForEachVoxelInBounds(minPos, maxPos, true, function(voxel)
			table.insert(voxel.Nodes :: {Node}, node)
		end)
		
		node._MinVoxel = minVoxel
		node._MaxVoxel = maxVoxel
		
		local maxSize = self._VoxelSizes[1]
		local halfVector: Vector3 = vector.one :: any * maxSize
		
		node._MinPos = RoundToVoxel(minPos, maxSize) * maxSize - halfVector
		node._MaxPos = RoundToVoxel(maxPos, maxSize) * maxSize + halfVector
	end
end

--[=[ 
	Removes a node from all voxels that contain it.
]=]
function Octree.RemoveNode(self: Octree, node: Node): ()
	local min, max = node._MinPos, node._MaxPos
	
	if not min or not max then return end
	
	self:_ForEachVoxelInBounds(min, max, false, function(voxel)
		local nodes = voxel.Nodes :: {Node}
		local index = table.find(nodes, node)

		if index then
			local n = #nodes

			if n <= 1 then
				local parent = voxel.Parent

				while parent do
					local voxels = parent.Voxels :: {[Vector3]: Voxel}
					voxels[voxel.Key] = nil

					if not next(voxels) then
						voxel = parent
						parent = voxel.Parent
					else
						break
					end
				end
			else
				nodes[index] = nodes[n]
				nodes[n] = nil
			end
		end
	end)

	node._MinVoxel = nil
	node._MaxVoxel = nil
	node._MinPos = nil
	node._MaxPos = nil
end

--[=[ 
	Runs a callback function for all max-depth voxels intersecting the given bounding box.
]=]
function Octree._ForEachVoxelInBounds(self: Octree, p0: Vector3, p1: Vector3, createVoxels: boolean?, callback: (Voxel) -> ()): ()
	local minA: Vector3, maxA: Vector3 = vector.min(p0 :: any, p1 :: any) :: any, vector.max(p0 :: any, p1 :: any) :: any
	
	local function CheckVoxel(voxel: Voxel, key: Vector3, depth: number): ()
		local isMaxDepth = depth == self._MaxDepth
		local size = self._VoxelSizes[depth]
		local voxels = voxel.Voxels :: {[Vector3]: Voxel}
		
		local center = voxel.Center or key * size
		
		if voxel.Parent then
			center += key * size / 2
		end
		
		if createVoxels and not voxels[key] then
			voxels[key] = {
				Parent = voxel,
				Key = key,
				Center = center,
				Voxels = if isMaxDepth then nil else {},
				Nodes = if isMaxDepth then {} else nil,
			}
		end
		
		local subVoxel = voxels[key]
		
		if not subVoxel then return end
		
		if isMaxDepth then
			callback(subVoxel)
		else
			local center = subVoxel.Center
			local nextSize = self._VoxelSizes[depth + 1]
			local offset = vector.one * nextSize / 2
			
			for _, point: any in CORNER_VECTORS do
				local newCenter = center + point * nextSize / 2
				local minB = newCenter - offset
				local maxB = newCenter + offset
				
				if Geometry.AABB(minA, maxA, minB, maxB) then
					CheckVoxel(subVoxel, point, depth + 1)
				end
			end
		end
	end
	
	local maxSize = self._VoxelSizes[1]
	local minVoxel, maxVoxel = RoundToVoxel(minA, maxSize), RoundToVoxel(maxA, maxSize)
	
	for x = minVoxel.X, maxVoxel.X do
		for y = minVoxel.Y, maxVoxel.Y do
			for z = minVoxel.Z, maxVoxel.Z do
				CheckVoxel(self :: Voxel, vector.create(x, y, z) :: any, 1)
			end
		end
	end
end

--[=[ 
	Returns an array containing every node of voxels intersecting the given bounding box.
	Nodes can be slightly outside of this area, so check the distance afterwards if precision is needed. 
]=]
function Octree.GetNodesInBounds(self: Octree, p0: Vector3, p1: Vector3): {Node}
	local nodes = {}
	
	self:ForEachNodeInBounds(p0, p1, function(node)
		table.insert(nodes, node)
	end)
	
	return nodes
end

--[=[ 
	Runs a callback function for all nodes of voxels intersecting the given bounding box.
	Efficient alternative to GetNodesInBounds when a table isn't needed.
]=]
function Octree.ForEachNodeInBounds(self: Octree, p0: Vector3, p1: Vector3, callback: (Node) -> ()): ()
	queryId += 1
	
	self:_ForEachVoxelInBounds(p0, p1, false, function(voxel)
		for _, node in voxel.Nodes :: {Node} do
			if node._QueryId ~= queryId then
				node._QueryId = queryId
				callback(node)
			end
		end
	end)
end

--[=[ 
	Returns an array containing every node of voxels intersecting the given bounding sphere.
	Nodes can be slightly outside of this area, so check the distance afterwards if precision is needed. 
]=]
function Octree.GetNodesInRadius(self: Octree, position: Vector3, radius: number): {Node}
	local nodes = {}
	
	self:ForEachNodeInRadius(position, radius, function(node)
		table.insert(nodes, node)
	end)
	
	return nodes
end

--[=[ 
	Runs a callback function for all nodes of voxels intersecting the given bounding sphere.
	Efficient alternative to GetNodesInRadius when a table isn't needed.
]=]
function Octree.ForEachNodeInRadius(self: Octree, position: Vector3, radius: number, callback: (Node) -> ()): ()
	queryId += 1
	
	local offset: any = vector.one * radius
	local voxelRadius = self._VoxelRadii[#self._VoxelRadii]
	
	self:_ForEachVoxelInBounds(position - offset, position + offset, false, function(voxel)
		if not Geometry.SphereIntersection(voxel.Center, voxelRadius, position, radius) then return end
		
		for _, node in voxel.Nodes :: {Node} do
			if node._QueryId ~= queryId then
				node._QueryId = queryId
				callback(node)
			end
		end
	end)
end

--[=[ 
	Returns an array containing every node of voxels intersecting the given frustum.
	Nodes can be slightly outside of this area, so check the distance afterwards if precision is needed. 
]=]
function Octree.GetNodesInFrustum(self: Octree, frustum: Frustum): {Node}
	local nodes = {}
	
	self:ForEachNodeInFrustum(frustum, function(node)
		table.insert(nodes, node)
	end)
	
	return nodes
end

--[=[ 
	Runs a callback function for all nodes of voxels intersecting the given frustum.
	Efficient alternative to GetNodesInFrustum when a table isn't needed.
]=]
function Octree.ForEachNodeInFrustum(self: Octree, frustum: Frustum, callback: (Node) -> ()): ()
	queryId += 1
	
	local function CheckVoxel(voxel: Voxel, depth: number)
		if frustum:IsPointInView(voxel.Center, self._VoxelRadii[depth]) then
			if depth == self._MaxDepth then
				for _, node in voxel.Nodes :: {Node} do
					if node._QueryId ~= queryId then
						node._QueryId = queryId
						callback(node)
					end
				end
			else
				for _, voxel in voxel.Voxels :: {[Vector3]: Voxel} do
					CheckVoxel(voxel, depth + 1)
				end
			end
		end
	end
	
	for _, voxel in self.Voxels do
		CheckVoxel(voxel, 1)
	end
end

return Octree
