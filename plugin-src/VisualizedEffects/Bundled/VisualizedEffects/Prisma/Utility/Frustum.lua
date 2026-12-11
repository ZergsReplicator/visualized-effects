--!strict
--!native
--!optimize 2

const DEFAULT_DISTANCE = 5000

local frustumCache = {} :: {[number]: Frustum}

type Plane = {Normal: Vector3, Dot: number}

local function PlaneFromPoints(p0: Vector3, p1: Vector3, p2: Vector3): Plane
	local normal = (p1 - p0):Cross(p2 - p1).Unit
	
	return {
		Normal = normal,
		Dot = -normal:Dot(p0),
	}
end

const Frustum = {}
Frustum.__index = Frustum

export type Frustum = typeof(setmetatable({} :: {
	Distance: number,
	Planes: {["Near" | "Far" | "Top" | "Bottom" | "Left" | "Right"]: Plane},
	Points: {["Origin" | "FarTopLeft" | "FarTopRight" | "FarBottomLeft" | "FarBottomRight" | "NearTopLeft" | "NearTopRight" | "NearBottomLeft" | "NearBottomRight"]: Vector3}
}, Frustum))

function Frustum.new(camera: Camera, distance: number?): Frustum
	local cframe = camera.CFrame
	local aspectRatio = camera.ViewportSize.X / camera.ViewportSize.Y
	local halfFoV = math.rad(camera.FieldOfView / 2)
	local nearPlaneZ = camera.NearPlaneZ
	local farPlaneZ = distance or DEFAULT_DISTANCE
	
	local halfFarPlaneHeight = 2 * math.tan(halfFoV) * farPlaneZ / 2
	local halfFarPlaneWidth = halfFarPlaneHeight * aspectRatio
	
	local halfNearPlaneHeight = 2 * math.tan(halfFoV) * -nearPlaneZ / 2
	local halfNearPlaneWidth = halfNearPlaneHeight * aspectRatio
	
	local farTopLeft = cframe:PointToWorldSpace(Vector3.new(-halfFarPlaneWidth, halfFarPlaneHeight, -farPlaneZ))
	local farTopRight = cframe:PointToWorldSpace(Vector3.new(halfFarPlaneWidth, halfFarPlaneHeight, -farPlaneZ))
	local farBottomLeft = cframe:PointToWorldSpace(Vector3.new(-halfFarPlaneWidth, -halfFarPlaneHeight, -farPlaneZ))
	local farBottomRight = cframe:PointToWorldSpace(Vector3.new(halfFarPlaneWidth, -halfFarPlaneHeight, -farPlaneZ))
	local nearTopLeft = cframe:PointToWorldSpace(Vector3.new(-halfNearPlaneWidth, halfNearPlaneHeight, nearPlaneZ))
	local nearTopRight = cframe:PointToWorldSpace(Vector3.new(halfNearPlaneWidth, halfNearPlaneHeight, nearPlaneZ))
	local nearBottomLeft = cframe:PointToWorldSpace(Vector3.new(-halfNearPlaneWidth, -halfNearPlaneHeight, nearPlaneZ))
	local nearBottomRight = cframe:PointToWorldSpace(Vector3.new(halfNearPlaneWidth, -halfNearPlaneHeight, nearPlaneZ))
	
	return setmetatable({
		Distance = distance,
		Planes = {
			Near = PlaneFromPoints(nearTopRight, nearBottomRight, nearTopLeft),
			Far = PlaneFromPoints(farTopRight, farTopLeft, farBottomRight),
			Top = PlaneFromPoints(nearTopRight, nearTopLeft, farTopRight),
			Bottom = PlaneFromPoints(nearBottomRight, farBottomRight, nearBottomLeft),
			Left = PlaneFromPoints(nearTopLeft, nearBottomLeft, farTopLeft),
			Right = PlaneFromPoints(nearTopRight, farTopRight, nearBottomRight)
		},
		Points = {
			Origin = cframe.Position,
			FarTopLeft = farTopLeft,
			FarTopRight = farTopRight,
			FarBottomLeft = farBottomLeft,
			FarBottomRight = farBottomRight,
			NearTopLeft = nearTopLeft,
			NearTopRight = nearTopRight,
			NearBottomLeft = nearBottomLeft,
			NearBottomRight = nearBottomRight,
		}
	}, Frustum) :: Frustum
end

function Frustum.fromCurrentCamera(distance: number?): Frustum
	distance = distance or DEFAULT_DISTANCE
	
	local frustum = frustumCache[distance]
	
	if not frustum then
		local camera = workspace.CurrentCamera
		assert(camera, "Unable to get camera frustum: CurrentCamera is nil")
		
		frustum = Frustum.new(camera, distance)
		
		if not next(frustumCache) then
			task.defer(function()
				table.clear(frustumCache)
			end)
		end
		
		frustumCache[distance] = frustum
	end
	
	return frustum
end

function Frustum.IsPointInView(self: Frustum, point: Vector3, radius: number?, distance: number?): boolean
	radius = radius or 0
	
	for _, plane in self.Planes do
		local distance = point:Dot(plane.Normal) + plane.Dot + radius
		
		if distance <= 0 then return false end
	end
	
	return true
end

return Frustum
