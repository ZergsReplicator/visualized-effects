-- Geometry/intersection functions mostly borrowed from Bolt:
-- https://devforum.roblox.com/t/bolt-broad-narrow-phase-collision/4639233

--!strict
--!native
--!optimize 2

const FLT_EPSILON = 1.19209290e-07

const Geometry = {}

function Geometry.AABB(minA: Vector3, maxA: Vector3, minB: Vector3, maxB: Vector3): boolean
	return minA.X <= maxB.X and
		maxA.X >= minB.X and
		minA.Y <= maxB.Y and
		maxA.Y >= minB.Y and
		minA.Z <= maxB.Z and
		maxA.Z >= minB.Z
end

function Geometry.BoxIntersection(cframeA: CFrame, sizeA: Vector3, cframeB: CFrame, sizeB: Vector3): boolean
	local diff = cframeB.Position - cframeA.Position
	
	local axa, aya, aza = cframeA.RightVector, cframeA.UpVector, cframeA.LookVector
	local axb, ayb, azb = cframeB.RightVector, cframeB.UpVector, cframeB.LookVector
	
	local halfA = sizeA / 2
	local halfB = sizeB / 2
	
	local hxa, hya, hza = halfA.X, halfA.Y, halfA.Z
	local hxb, hyb, hzb = halfB.X, halfB.Y, halfB.Z
	
	local r00, r01, r02 = vector.dot(axa :: any, axb :: any), vector.dot(axa :: any, ayb :: any), vector.dot(axa :: any, azb :: any)
	local r10, r11, r12 = vector.dot(aya :: any, axb :: any), vector.dot(aya :: any, ayb :: any), vector.dot(aya :: any, azb :: any)
	local r20, r21, r22 = vector.dot(aza :: any, axb :: any), vector.dot(aza :: any, ayb :: any), vector.dot(aza :: any, azb :: any)
	
	local a00, a01, a02 = math.abs(r00) + FLT_EPSILON, math.abs(r01) + FLT_EPSILON, math.abs(r02) + FLT_EPSILON
	local a10, a11, a12 = math.abs(r10) + FLT_EPSILON, math.abs(r11) + FLT_EPSILON, math.abs(r12) + FLT_EPSILON
	local a20, a21, a22 = math.abs(r20) + FLT_EPSILON, math.abs(r21) + FLT_EPSILON, math.abs(r22) + FLT_EPSILON
	
	local dx0 = vector.dot(diff :: any, axa :: any)
	local dy0 = vector.dot(diff :: any, aya :: any)
	local dz0 = vector.dot(diff :: any, aza :: any)
	
	if math.abs(dx0) > hxa + a00*hxb + a01*hyb + a02*hzb then return false end
	if math.abs(dy0) > hya + a10*hxb + a11*hyb + a12*hzb then return false end
	if math.abs(dz0) > hza + a20*hxb + a21*hyb + a22*hzb then return false end
	
	if math.abs(vector.dot(diff :: any, axb :: any)) > hxb + a00*hxa + a10*hya + a20*hza then return false end
	if math.abs(vector.dot(diff :: any, ayb :: any)) > hyb + a01*hxa + a11*hya + a21*hza then return false end
	if math.abs(vector.dot(diff :: any, azb :: any)) > hzb + a02*hxa + a12*hya + a22*hza then return false end
	
	if math.abs(dy0*r20 - dz0*r10) > hya*a20 + hza*a10 + hyb*a02 + hzb*a01 then return false end
	if math.abs(dy0*r21 - dz0*r11) > hya*a21 + hza*a11 + hxb*a02 + hzb*a00 then return false end
	if math.abs(dy0*r22 - dz0*r12) > hya*a22 + hza*a12 + hxb*a01 + hyb*a00 then return false end
	
	if math.abs(dz0*r00 - dx0*r20) > hxa*a20 + hza*a00 + hyb*a12 + hzb*a11 then return false end
	if math.abs(dz0*r01 - dx0*r21) > hxa*a21 + hza*a01 + hxb*a12 + hzb*a10 then return false end
	if math.abs(dz0*r02 - dx0*r22) > hxa*a22 + hza*a02 + hxb*a11 + hyb*a10 then return false end
	
	if math.abs(dx0*r10 - dy0*r00) > hxa*a10 + hya*a00 + hyb*a22 + hzb*a21 then return false end
	if math.abs(dx0*r11 - dy0*r01) > hxa*a11 + hya*a01 + hxb*a22 + hzb*a20 then return false end
	if math.abs(dx0*r12 - dy0*r02) > hxa*a12 + hya*a02 + hxb*a21 + hyb*a20 then return false end
	
	return true
end

function Geometry.BoxSphereIntersection(boxCFrame: CFrame, size: Vector3, spherePos: Vector3, radius: number): boolean
	local relative = boxCFrame:Inverse() * spherePos
	local halfSize = size / 2
	
	local halfX, halfY, halfZ = halfSize.X, halfSize.Y, halfSize.Z
	local relX, relY, relZ = relative.X, relative.Y, relative.Z
	
	local distX = relX > halfX and relX - halfX or relX < -halfX and relX + halfX or 0
	local distY = relY > halfY and relY - halfY or relY < -halfY and relY + halfY or 0
	local distZ = relZ > halfZ and relZ - halfZ or relZ < -halfZ and relZ + halfZ or 0
	
	return distX ^ 2 + distY ^ 2 + distZ ^ 2 <= radius ^ 2
end

function Geometry.SphereIntersection(posA: Vector3, radiusA: number, posB: Vector3, radiusB: number): boolean
	return vector.magnitude(posA - posB :: any) < radiusA + radiusB
end

return Geometry
