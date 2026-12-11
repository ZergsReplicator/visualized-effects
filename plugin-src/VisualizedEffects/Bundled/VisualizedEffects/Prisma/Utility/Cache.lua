--!strict

const Container = require("./Container")

type Container = Container.Container

export type Cache = Container & {
	GetInstance: (self: Cache) -> Instance,
	ReturnInstance: (self: Cache, instance: Instance) -> (),
	
	_Template: Instance,
	_Instances: {[Instance]: boolean},
	_FreeInstances: {Instance},
}

local caches = {} :: {[Instance]: {[Instance]: Cache}}

const Cache = setmetatable({}, Container)
Cache.__index = Cache

--[=[
	Returns the cache for the given template and directory, or creates a new cache if none exists.
]=]
function Cache.new(template: Instance, parent: Instance?): Cache
	parent = parent or workspace
	
	if not caches[parent] then
		caches[parent] = {}
	end
	
	local self = caches[parent][template]
	
	if not self then
		local folder = Instance.new("Folder")
		folder.Name = `Cache_{template.Name}`
		folder.Parent = parent
		
		self = setmetatable({
			Folder = folder,
			Parent = parent,
			_Template = template,
			_Instances = {},
			_FreeInstances = {},
			_Users = 0
		}, Cache) :: any
		
		caches[parent][template] = self
	end
	
	self._Users += 1
	return self
end

--[=[
	Fetches an instance from the Cache, or creates a new one if all instances are in use.
]=]
function Cache.GetInstance(self: Cache): Instance
	local instance = table.remove(self._FreeInstances, #self._FreeInstances) or self._Template:Clone()
	self._Instances[instance] = true
	
	if not instance.Parent then
		instance.Parent = self.Folder
	end
	
	return instance
end

--[=[
	Returns an instance to the Cache, allowing it to be reused later.
]=]
function Cache.ReturnInstance(self: Cache, instance: Instance): ()
	if not self._Instances[instance] then return end
	
	self._Instances[instance] = true
	table.insert(self._FreeInstances, instance)
end

--[=[
	Destroys the cache and all associated instances.
]=]
function Cache.Destroy(self: Cache): ()
	self.Folder:Destroy()
	
	local parent = self.Parent
	local container = caches[parent]
	
	container[self._Template] = nil
	
	if not next(container) then
		caches[parent] = nil
	end
end

return Cache
