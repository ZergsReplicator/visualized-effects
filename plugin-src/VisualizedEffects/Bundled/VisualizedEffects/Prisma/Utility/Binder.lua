--!strict

const CollectionService = game:GetService("CollectionService")
const RunService = game:GetService("RunService")

const State = require("../State")
const Types = require("../Types")
const Emitter = require("../Classes/Emitter")
const Utils = require("../Utility/Utils")

const EMITTER_TAG = "PrismaEmitter"
const EMITTER_DEFAULTS = Emitter.DefaultProperties

local template = Instance.new("Folder")
template.Name = "PrismaEmitter"
template.ExplorerIconContent = Content.fromAssetId(130589878298524)
template.IconTint = Color3.fromRGB(215, 160, 255)

template:SetAttribute("Template", InstanceHandle.new())
template:SetAttribute("EmissionDirection", EMITTER_DEFAULTS["EmissionDirection"])
template:SetAttribute("Shape", EMITTER_DEFAULTS["Shape"])
template:SetAttribute("ShapeStyle", EMITTER_DEFAULTS["ShapeStyle"])
template:SetAttribute("ShapeInOut", EMITTER_DEFAULTS["ShapeInOut"])
template:SetAttribute("ShapePartial", EMITTER_DEFAULTS["ShapePartial"])

template:SetAttribute("Color", ColorSequence.new(Color3.new(1, 1, 1)))
template:SetAttribute("SizeX", NumberSequence.new(1))
template:SetAttribute("SizeY", NumberSequence.new(1))
template:SetAttribute("SizeZ", NumberSequence.new(1))
template:SetAttribute("Reflectance", NumberSequence.new(0))
template:SetAttribute("Transparency", NumberSequence.new(0))

template:SetAttribute("Enabled", EMITTER_DEFAULTS["Enabled"])
template:SetAttribute("Rate", NumberRange.new(EMITTER_DEFAULTS["Rate"]))
template:SetAttribute("Amount", EMITTER_DEFAULTS["Amount"])
template:SetAttribute("Lifetime", EMITTER_DEFAULTS["Lifetime"])
template:SetAttribute("Speed", NumberRange.new(EMITTER_DEFAULTS["Speed"]))

template:SetAttribute("RotationX", NumberRange.new(EMITTER_DEFAULTS["Rotation"].X))
template:SetAttribute("RotationY", NumberRange.new(EMITTER_DEFAULTS["Rotation"].Y))
template:SetAttribute("RotationZ", NumberRange.new(EMITTER_DEFAULTS["Rotation"].Z))
template:SetAttribute("RotSpeedX", NumberRange.new(EMITTER_DEFAULTS["RotSpeed"].X))
template:SetAttribute("RotSpeedY", NumberRange.new(EMITTER_DEFAULTS["RotSpeed"].Y))
template:SetAttribute("RotSpeedZ", NumberRange.new(EMITTER_DEFAULTS["RotSpeed"].Z))
template:SetAttribute("SpreadAngle", EMITTER_DEFAULTS["SpreadAngle"])

template:SetAttribute("Acceleration", EMITTER_DEFAULTS["Acceleration"])
template:SetAttribute("FaceVelocity", EMITTER_DEFAULTS["FaceVelocity"])
template:SetAttribute("LookAt", InstanceHandle.new())
template:SetAttribute("LookAngle", EMITTER_DEFAULTS["LookAngle"])
template:SetAttribute("LookStrength", EMITTER_DEFAULTS["LookStrength"])

template:SetAttribute("Drag", EMITTER_DEFAULTS["Drag"])
template:SetAttribute("RotDrag", EMITTER_DEFAULTS["RotDrag"])
template:SetAttribute("LockedToPart", EMITTER_DEFAULTS["LockedToPart"])
template:SetAttribute("IgnoreAdorneeRotation", EMITTER_DEFAULTS["IgnoreAdorneeRotation"])
template:SetAttribute("TimeScale", EMITTER_DEFAULTS["TimeScale"])
template:SetAttribute("VelocityInheritance", EMITTER_DEFAULTS["VelocityInheritance"])
template:SetAttribute("WindAffectsDrag",  EMITTER_DEFAULTS["WindAffectsDrag"])
template:SetAttribute("GravityInfluence", EMITTER_DEFAULTS["GravityInfluence"])

template:SetAttribute("CollisionsEnabled", EMITTER_DEFAULTS["CollisionsEnabled"])
template:SetAttribute("Elasticity", EMITTER_DEFAULTS["Elasticity"])
template:SetAttribute("Friction", EMITTER_DEFAULTS["Friction"])
template:SetAttribute("CollisionGroup", "Default")

template:SetAttribute("EmissionCullingEnabled", EMITTER_DEFAULTS["EmissionCullingEnabled"])
template:SetAttribute("AdaptiveEmissionEnabled", EMITTER_DEFAULTS["AdaptiveEmissionEnabled"])
template:SetAttribute("MaxEmissionDistance", EMITTER_DEFAULTS["MaxEmissionDistance"])

template:SetAttribute("Framerate", EMITTER_DEFAULTS["Framerate"])
template:SetAttribute("ParticleCullingEnabled", EMITTER_DEFAULTS["ParticleCullingEnabled"])
template:SetAttribute("AdaptiveFramerateEnabled", EMITTER_DEFAULTS["AdaptiveFramerateEnabled"])
template:SetAttribute("CacheEnabled", EMITTER_DEFAULTS["CacheEnabled"])
template:AddTag("PrismaEmitter")

const Binder = {}

function Binder.BindObject(instance: Instance): Types.Emitter
	local emitter = Emitter.fromInstance(instance)
	local connections = emitter._Connections
	
	table.insert(connections, instance.AncestryChanged:Connect(function()
		local parent = instance.Parent
		local adornee = if parent and (parent:IsA("BasePart") or parent:IsA("Attachment") or parent:IsA("Bone")) then parent else nil
		emitter.Adornee = adornee
		emitter:SetDirectory(instance:FindFirstAncestorWhichIsA("ViewportFrame") or instance:FindFirstAncestorWhichIsA("Workspace"))
	end))
	
	for attribute, _ in template:GetAttributes() do
		table.insert(connections, instance:GetAttributeChangedSignal(attribute):Connect(function()
			local value = instance:GetAttribute(attribute)
			
			if attribute == "Template" and value then
				emitter:SetTemplate(value:Get())
			elseif attribute == "SizeX" or attribute == "SizeY" or attribute == "SizeZ" then
				local template = emitter.Template
				local templateSize = if template:IsA("BasePart") then template.Size 
					elseif template:IsA("Model") then Vector3.one * template:GetScale() 
					else Vector3.zero
				
				emitter.Size = Utils.SimplifyVectorSequence(
					instance:GetAttribute("SizeX") or templateSize.X,
					instance:GetAttribute("SizeY") or templateSize.Y,
					instance:GetAttribute("SizeZ") or templateSize.Z
				)
			elseif attribute == "RotationX" or attribute == "RotationY" or attribute == "RotationZ" then
				emitter.Rotation = {
					instance:GetAttribute("RotationX") or 0,
					instance:GetAttribute("RotationY") or 0,
					instance:GetAttribute("RotationZ") or 0
				}
			elseif attribute == "RotSpeedX" or attribute == "RotSpeedY" or attribute == "RotSpeedZ" then
				emitter.RotSpeed = {
					instance:GetAttribute("RotSpeedX") or 0,
					instance:GetAttribute("RotSpeedY") or 0,
					instance:GetAttribute("RotSpeedZ") or 0
				}
			elseif attribute == "LookAt" then
				if typeof(value) == "InstanceHandle" then
					value = (value :: InstanceHandle):Get()
				end
				
				emitter.LookAt = value
			elseif attribute == "LookAngle" then
				emitter.LookAngle = value and CFrame.Angles(
					math.rad(value.X),
					math.rad(value.Y),
					math.rad(value.Z)
				) or CFrame.new()
			elseif attribute == "CollisionGroup" then
				local params = emitter.CollisionParams or RaycastParams.new()
				params.CollisionGroup = value or "Default"
				emitter.CollisionParams = params
			else
				if value == nil then
					value = (EMITTER_DEFAULTS :: any)[attribute]
				end
				
				(emitter :: any)[attribute] = value
			end
		end))
	end
	
	State.TaggedInstances[instance] = emitter
	return emitter
end

function Binder.UnbindObject(instance: Instance): ()
	local emitter = State.TaggedInstances[instance]
	
	if emitter then
		emitter:Destroy()
		State.TaggedInstances[instance] = nil
	end
end

Binder.Template = template

if RunService:IsRunning() then
	for _, instance in CollectionService:GetTagged(EMITTER_TAG) do
		Binder.BindObject(instance)
	end

	CollectionService:GetInstanceAddedSignal(EMITTER_TAG):Connect(Binder.BindObject)
	CollectionService:GetInstanceRemovedSignal(EMITTER_TAG):Connect(Binder.UnbindObject)
end

return Binder
