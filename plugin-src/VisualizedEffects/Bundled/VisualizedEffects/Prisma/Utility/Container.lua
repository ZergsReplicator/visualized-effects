-- Manages folders for the sake of organization. A folder is only destroyed once it has no more users.
-- The only reason this is abstracted from Cache is so that particles with CacheEnabled = false can also be organized
-- in folders as opposed to being parented directly to workspace.

--!strict

export type Container = {
	Release: (self: Container) -> (),
	Destroy: (self: Container) -> (),
	
	Folder: Folder,
	Parent: Instance,
	_Users: number
}

local containers = {} :: {[Instance]: Container}

const Container = {}
Container.__index = Container

--[=[
	Returns the container for the given directory and increases its user count, or creates a new container if none exists.
]=]
function Container.new(parent: Instance?): Container
	parent = parent or workspace
	
	local container = containers[parent]
	
	if not container then
		local folder = Instance.new("Folder")
		folder.Name = "PrismaContainer"
		folder.Parent = parent
		
		container = setmetatable({
			Parent = parent,
			Folder = folder,
			_Users = 0
		}, Container) :: any
		
		containers[parent] = container
	end
	
	container._Users += 1
	return container
end

--[=[
	Lowers the container's user count by 1; If there are zero users, the container will be destroyed.
]=]
function Container.Release(self: Container): ()
	self._Users -= 1
	
	if self._Users <= 0 then
		self:Destroy()
	end
end

--[=[
	Destroys the container.
]=]
function Container.Destroy(self: Container): ()
	self.Folder:Destroy()
	containers[self.Parent] = nil
end

return Container
